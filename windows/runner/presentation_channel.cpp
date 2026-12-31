#include "presentation_channel.h"

#include "monitor_fit.h"

#include <algorithm>
#include <cmath>
#include <set>
#include <stdexcept>
#include <string>
#include <vector>

// gdiplus.h는 min/max를 한정자 없이 쓰는데 이 타깃은 NOMINMAX로 빌드되므로
// std 버전을 먼저 끌어와야 컴파일된다.
using std::max;
using std::min;

#include <objidl.h>
#include <gdiplus.h>
#include <shellapi.h>
#include <shobjidl.h>

#include <flutter/standard_method_codec.h>
#include <flutter/method_result_functions.h>

PresentationChannel* PresentationChannel::s_ = nullptr;

namespace {
// 부모 창 WM_TIMER id: 미디어 레이어·배경 음악 레이어가 옛 레이어를 치울 때 쓴다(서로 달라야 한다).
constexpr UINT_PTR kMediaTimer = 0x4D44;  // 'MD'
constexpr UINT_PTR kBgmTimer = 0x4D45;

// 모니터 목록. 순서 = EnumDisplayMonitors 순서이고 Dart 가 고르는 번호가 이 index 다.
std::vector<HMONITOR> Monitors() {
  std::vector<HMONITOR> out;
  EnumDisplayMonitors(nullptr, nullptr,
    [](HMONITOR mon, HDC, LPRECT, LPARAM lp) -> BOOL {
      reinterpret_cast<std::vector<HMONITOR>*>(lp)->push_back(mon);
      return TRUE;
    }, reinterpret_cast<LPARAM>(&out));
  return out;
}

std::string Utf8(const std::wstring& w) {
  if (w.empty()) return {};
  int n = WideCharToMultiByte(CP_UTF8, 0, w.c_str(), -1, nullptr, 0, nullptr, nullptr);
  if (n <= 0) return {};
  std::string out(static_cast<size_t>(n - 1), '\0');
  WideCharToMultiByte(CP_UTF8, 0, w.c_str(), -1, out.data(), n, nullptr, nullptr);
  return out;
}

bool PngEncoder(CLSID* clsid) {
  UINT count = 0, size = 0;
  Gdiplus::GetImageEncodersSize(&count, &size);
  if (size == 0) return false;
  std::vector<BYTE> buf(size);
  auto* codecs = reinterpret_cast<Gdiplus::ImageCodecInfo*>(buf.data());
  if (Gdiplus::GetImageEncoders(count, size, codecs) != Gdiplus::Ok) return false;
  for (UINT i = 0; i < count; ++i) {
    if (wcscmp(codecs[i].MimeType, L"image/png") == 0) {
      *clsid = codecs[i].Clsid;
      return true;
    }
  }
  return false;
}
}  // namespace

// ── helpers ───────────────────────────────────────────────────────────────────

COLORREF PresentationChannel::HexRgb(const std::string& hex, COLORREF def) {
  if (hex.size() != 7 || hex[0] != '#') return def;
  try {
    int r = std::stoi(hex.substr(1, 2), nullptr, 16);
    int g = std::stoi(hex.substr(3, 2), nullptr, 16);
    int b = std::stoi(hex.substr(5, 2), nullptr, 16);
    return RGB(r, g, b);
  } catch (...) { return def; }
}

std::wstring PresentationChannel::W(const std::string& s) {
  if (s.empty()) return {};
  int n = MultiByteToWideChar(CP_UTF8, 0, s.c_str(), -1, nullptr, 0);
  if (n <= 0) return {};
  std::wstring out(n - 1, L'\0');
  MultiByteToWideChar(CP_UTF8, 0, s.c_str(), -1, out.data(), n);
  return out;
}

UINT PresentationChannel::HFlag(int h) {
  if (h == 0) return DT_LEFT;
  if (h == 2) return DT_RIGHT;
  return DT_CENTER;
}

// ── lifecycle ─────────────────────────────────────────────────────────────────

PresentationChannel::PresentationChannel(HWND main_hwnd)
    : main_hwnd_(main_hwnd) {
  s_ = this;
  Gdiplus::GdiplusStartupInput startup_input;
  Gdiplus::GdiplusStartup(&gdiplus_token_, &startup_input, nullptr);
  Register();
}

PresentationChannel::~PresentationChannel() {
  media_.reset();
  bgm_.reset();
  if (hwnd_) { DestroyWindow(hwnd_); hwnd_ = nullptr; }
  // 싱어 화면도 GDI+ 를 쓰므로 GdiplusShutdown 전에 내린다.
  singer_.reset();
  // 멤버는 소멸자 본문 뒤에 정리되므로, GdiplusShutdown 뒤에 ~Image() 가 돈다.
  // 캐시를 먼저 비워야 이미 내려간 GDI+ 를 건드리지 않는다.
  image_cache_.reset();
  image_cache_path_.clear();
  bg_image_cache_.reset();
  bg_image_cache_path_.clear();
  if (gdiplus_token_) {
    Gdiplus::GdiplusShutdown(gdiplus_token_);
    gdiplus_token_ = 0;
  }
  s_ = nullptr;
}

void PresentationChannel::Register() {
  WNDCLASSEXW wc = {};
  wc.cbSize        = sizeof(wc);
  wc.lpfnWndProc   = WndProc;
  wc.hInstance     = GetModuleHandle(nullptr);
  wc.hCursor       = LoadCursor(nullptr, IDC_ARROW);
  wc.lpszClassName = kClass;
  RegisterClassExW(&wc);
}

// ── channel setup ─────────────────────────────────────────────────────────────

void PresentationChannel::Setup(flutter::FlutterEngine* engine) {
  auto* codec = &flutter::StandardMethodCodec::GetInstance();
  auto* msg   = engine->messenger();

  cmd_ = std::make_unique<Channel>(msg, "worship_slides/presentation", codec);
  cmd_->SetMethodCallHandler(
      [this](const flutter::MethodCall<EV>& call,
             std::unique_ptr<flutter::MethodResult<EV>> result) {
        const auto* data = std::get_if<flutter::EncodableMap>(call.arguments());
        // pointer/zoom 이 같이 쓰는 숫자 읽기 (Dart 는 정수를 int32 로 보낼 수 있다)
        auto num = [&](const char* key, double def) {
          if (!data) return def;
          auto it = data->find(EV(std::string(key)));
          if (it == data->end()) return def;
          if (const auto* d = std::get_if<double>(&it->second)) return *d;
          if (const auto* i = std::get_if<int32_t>(&it->second))
            return static_cast<double>(*i);
          return def;
        };

        // 사용자가 고른 모니터 번호(-1·범위 밖 = 자동).
        HMONITOR chosen = nullptr;
        if (data) {
          auto it = data->find(EV(std::string("screen")));
          const auto* i = it == data->end() ? nullptr : std::get_if<int32_t>(&it->second);
          if (i && *i >= 0) {  // pointer 처럼 자주 오는 호출엔 screen 이 없어 열거하지 않는다
            const auto mons = Monitors();
            if (*i < static_cast<int32_t>(mons.size())) chosen = mons[*i];
          }
        }

        if (call.method_name() == "openFile") {
          // 원본 PPT 를 기본 연결 프로그램으로 연다. explorer 에 경로를 넘기면 쉼표를
          // 구분자로 읽고, cmd start 는 따옴표 처리가 Dart 인자 규칙과 어긋난다.
          // ShellExecuteW 는 경로를 그대로 받는다. 반환값이 32 이하면 실패.
          std::wstring path;
          if (data) {
            auto it = data->find(EV(std::string("path")));
            if (it != data->end()) {
              if (const auto* s = std::get_if<std::string>(&it->second)) path = W(*s);
            }
          }
          const auto code = reinterpret_cast<INT_PTR>(ShellExecuteW(
              main_hwnd_, L"open", path.c_str(), nullptr, nullptr, SW_SHOWNORMAL));
          result->Success(EV(!path.empty() && code > 32));
          return;
        } else if (call.method_name() == "getScreens") {
          const HMONITOR mainMon = MonitorFromWindow(main_hwnd_, MONITOR_DEFAULTTOPRIMARY);
          flutter::EncodableList list;
          for (HMONITOR mon : Monitors()) {
            MONITORINFOEXW info = {};
            info.cbSize = sizeof(info);
            GetMonitorInfoW(mon, &info);
            // szDevice 는 \\.\DISPLAY1 같은 이름이라, 붙어 있는 모니터 이름을 따로 찾는다.
            DISPLAY_DEVICEW dd = {};
            dd.cb = sizeof(dd);
            std::wstring name = EnumDisplayDevicesW(info.szDevice, 0, &dd, 0)
                                    ? dd.DeviceString : info.szDevice;
            flutter::EncodableMap m;
            m[EV("name")]   = EV(Utf8(name));
            m[EV("width")]  = EV(static_cast<int32_t>(info.rcMonitor.right - info.rcMonitor.left));
            m[EV("height")] = EV(static_cast<int32_t>(info.rcMonitor.bottom - info.rcMonitor.top));
            m[EV("main")]   = EV(mon == mainMon);
            list.push_back(EV(m));
          }
          result->Success(EV(list));
          return;
        } else if (call.method_name() == "openWindow") {
          OpenWindow(chosen);
          if (data) { Apply(*data); InvalidateRect(hwnd_, nullptr, TRUE); SyncMedia(); SyncBgm(); }
        } else if (call.method_name() == "updatePage") {
          if (data && hwnd_) {
            Apply(*data);
            InvalidateRect(hwnd_, nullptr, TRUE);
            SyncMedia();
            SyncBgm();
          }
        } else if (call.method_name() == "mediaToggle") {
          if (media_) media_->Run(L"window.toggle&&toggle()");
        } else if (call.method_name() == "bgmToggle") {
          // hold 중이면 레이어 페이지가 무시한다.
          if (bgm_) bgm_->Run(L"window.toggle&&toggle()");
        } else if (call.method_name() == "mediaSeek") {
          const double t = num("t", 0.0);
          if (media_ && std::isfinite(t))
            media_->Run(L"window.seek&&seek(" + std::to_wstring((std::max)(t, 0.0)) + L")");
        } else if (call.method_name() == "zoom") {
          if (data) {
            zoom_on_ = false;
            auto it = data->find(EV(std::string("on")));
            if (it != data->end()) {
              if (const auto* b = std::get_if<bool>(&it->second)) zoom_on_ = *b;
            }
            zoom_x_    = num("x", 0.0);
            zoom_y_    = num("y", 0.0);
            zoom_size_ = (std::max)(num("size", 1.0), 0.01);
            if (hwnd_) InvalidateRect(hwnd_, nullptr, FALSE);
            if (media_) media_->Run(ZoomPointerJs());
          }
        } else if (call.method_name() == "pointer") {
          if (data) {
            std::string mode = "off";
            auto it = data->find(EV(std::string("mode")));
            if (it != data->end()) {
              if (const auto* m = std::get_if<std::string>(&it->second)) mode = *m;
            }
            ptr_mode_ = mode == "hand" ? 1 : (mode == "dot" ? 2 : 0);
            ptr_x_    = num("x", 0.0);
            ptr_y_    = num("y", 0.0);
            ptr_size_ = num("size", 100.0);
            if (hwnd_) InvalidateRect(hwnd_, nullptr, FALSE);
            if (media_) media_->Run(ZoomPointerJs());
          }
        } else if (call.method_name() == "blackout") {
          slide_.blackout = !slide_.blackout;
          if (hwnd_) InvalidateRect(hwnd_, nullptr, TRUE);
          if (media_ && slide_.blackout) {
            media_->Run(L"window.setBlack&&setBlack(true)");
          } else if (media_) {
            // 꺼진 사이 페이지를 넘겼으면 새 미디어로 바뀐다. 같은 미디어면 멈춘 자리에서 다시.
            const bool same = !last_media_.key.empty() && last_media_.key == media_->current_key();
            SyncMedia();
            if (same) media_->Run(L"window.setBlack&&setBlack(false)");
          }
        } else if (call.method_name() == "closeWindow") {
          CloseWindow();
        } else if (call.method_name() == "openSingerWindow") {
          // 내용을 먼저 넣고 연다(첫 화면에 빈 '0 / 0' 이 번쩍이지 않게).
          // 관객 화면이 쓰는 모니터는 피해서 연다.
          if (data) singer_->Update(*data);
          singer_->Open(hwnd_ ? MonitorFromWindow(hwnd_, MONITOR_DEFAULTTONULL)
                              : nullptr,
                        chosen);
        } else if (call.method_name() == "updateSinger") {
          if (data) singer_->Update(*data);
        } else if (call.method_name() == "closeSingerWindow") {
          singer_->Close();
        } else if (call.method_name() == "videoThumbnail") {
          // 배경 영상 모음 썸네일 = 탐색기 썸네일(코덱이 없으면 실패 → 앱은 아이콘만 보인다).
          // ponytail: UI 스레드에서 만든다. 영상마다 한 번(성공하면 파일로 남고, 실패는 Dart 가
          // 실행 동안 기억한다)이고 영상은 앱 폴더에 복사돼 있어 빠르다 — 느리면 작업 스레드로.
          auto str = [&](const char* key) {
            std::wstring out;
            if (!data) return out;
            auto it = data->find(EV(std::string(key)));
            if (it != data->end()) {
              if (const auto* s = std::get_if<std::string>(&it->second)) out = W(*s);
            }
            return out;
          };
          const std::wstring path = str("path"), out = str("out");
          bool ok = false;
          IShellItemImageFactory* factory = nullptr;
          if (!path.empty() && !out.empty() &&
              SUCCEEDED(SHCreateItemFromParsingName(path.c_str(), nullptr,
                                                    IID_PPV_ARGS(&factory)))) {
            HBITMAP hbm = nullptr;
            if (SUCCEEDED(factory->GetImage({384, 216}, SIIGBF_THUMBNAILONLY, &hbm))) {
              CLSID png;
              Gdiplus::Bitmap bmp(hbm, nullptr);
              ok = PngEncoder(&png) && bmp.Save(out.c_str(), &png) == Gdiplus::Ok;
              DeleteObject(hbm);
            }
            factory->Release();
          }
          result->Success(EV(ok));
          return;
        } else {
          result->NotImplemented();
          return;
        }
        result->Success();
      });

  main_ = std::make_unique<Channel>(msg, "worship_slides/presentation_main", codec);

  singer_ = std::make_unique<SingerWindow>(
      main_hwnd_, [this](const std::string& method, const std::string& arg) {
        if (!main_) return;
        main_->InvokeMethod(
            method, arg.empty() ? nullptr : std::make_unique<EV>(arg));
      });
}

// ── window management ─────────────────────────────────────────────────────────

void PresentationChannel::OpenWindow(HMONITOR chosen) {
  if (hwnd_) {
    if (chosen) {
      // 발표 중에 모니터를 바꾸면 그 모니터 전체화면으로 옮긴다.
      MONITORINFO info = { sizeof(info) };
      GetMonitorInfo(chosen, &info);
      full_device_ = MonitorDevice(chosen);
      SetWindowLongPtrW(hwnd_, GWL_STYLE, WS_POPUP | WS_VISIBLE | WS_CLIPCHILDREN);
      SetWindowPos(hwnd_, HWND_TOP, info.rcMonitor.left, info.rcMonitor.top,
                   info.rcMonitor.right - info.rcMonitor.left,
                   info.rcMonitor.bottom - info.rcMonitor.top,
                   SWP_FRAMECHANGED | SWP_SHOWWINDOW);
    }
    SetForegroundWindow(hwnd_);
    return;
  }

  // 이전 발표에서 쓰던 포인터 위치가 남아 있으면 창을 열자마자 엉뚱한 곳에 그려진다.
  ptr_mode_ = 0;  // 0 = 숨김
  ptr_x_ = ptr_y_ = 0.0;

  // Place on secondary monitor when available, else center on primary.
  struct MonInfo { HMONITOR primary; HMONITOR second; };
  MonInfo mi = { MonitorFromWindow(main_hwnd_, MONITOR_DEFAULTTOPRIMARY), nullptr };
  EnumDisplayMonitors(nullptr, nullptr,
    [](HMONITOR mon, HDC, LPRECT, LPARAM lp) -> BOOL {
      auto* m = reinterpret_cast<MonInfo*>(lp);
      if (mon != m->primary) { m->second = mon; return FALSE; }
      return TRUE;
    }, reinterpret_cast<LPARAM>(&mi));
  if (chosen) mi.second = chosen;  // 사용자가 고른 모니터가 우선(메인 창 모니터여도)

  RECT wr;
  DWORD exStyle;
  full_device_ = MonitorDevice(mi.second);
  if (mi.second) {
    MONITORINFO info = { sizeof(info) };
    GetMonitorInfo(mi.second, &info);
    wr = info.rcMonitor;  // full screen including taskbar
    // 항상 위(WS_EX_TOPMOST)로 두지 않는다 — 다른 프로그램 창도 관객 모니터에서 그 위로 올라올 수 있게.
    exStyle = 0;
  } else {
    wr = CenteredRect(mi.primary, 1280, 720);
    exStyle = 0;
  }

  // WS_CLIPCHILDREN: 포인터를 움직일 때마다 다시 그리는 GDI 가 미디어 레이어(자식 창)를 덮어 깜빡이지 않게.
  DWORD style = (mi.second ? WS_POPUP : WS_OVERLAPPEDWINDOW) | WS_CLIPCHILDREN;

  hwnd_ = CreateWindowExW(
      exStyle, kClass, L"발표 화면", style,
      wr.left, wr.top,
      wr.right - wr.left, wr.bottom - wr.top,
      nullptr, nullptr, GetModuleHandle(nullptr), nullptr);

  ShowWindow(hwnd_, SW_SHOW);
  UpdateWindow(hwnd_);
  media_ = std::make_unique<MediaLayer>(hwnd_, kMediaTimer, [this](const std::wstring& json) {
    if (main_) main_->InvokeMethod("mediaState", std::make_unique<EV>(Utf8(json)));
  });
  bgm_ = std::make_unique<MediaLayer>(hwnd_, kBgmTimer, nullptr);
  bgm_key_.clear();
  bgm_hold_ = false;
}

void PresentationChannel::RefitToMonitor() {
  RefitToDevice(hwnd_, full_device_, nullptr, SWP_NOZORDER);
}

void PresentationChannel::CloseWindow() {
  media_.reset();
  bgm_.reset();
  if (hwnd_) { DestroyWindow(hwnd_); hwnd_ = nullptr; }
}

void PresentationChannel::SyncMedia() {
  if (!media_ || slide_.blackout) return;
  double aspect = 0.0;  // 0 = 그대로 (같은 미디어면 처음 읽은 비율을 쓴다)
  if (!last_media_.key.empty() && last_media_.key != media_->current_key() &&
      last_media_.rect.size() == 4 && !slide_.imagePath.empty()) {
    Gdiplus::Image image(slide_.imagePath.c_str());
    if (image.GetLastStatus() == Gdiplus::Ok && image.GetHeight() > 0)
      aspect = static_cast<double>(image.GetWidth()) / image.GetHeight();
  }
  media_->Update(last_media_.key.empty() ? nullptr : &last_media_, aspect);
  // 새 레이어면 지금 확대·포인터로 시작한다(페이지가 뜰 때까지 Run 이 미뤄 둔다).
  media_->Run(ZoomPointerJs());
}

void PresentationChannel::SyncBgm() {
  if (!bgm_) return;
  if (last_bgm_.key != bgm_key_) {
    bgm_->Update(nullptr, 0.0);  // 옛 음악은 페이드 아웃
    bgm_key_ = last_bgm_.key;
    bgm_hold_ = false;
  }
  if (last_bgm_.key.empty()) return;
  if (bgm_->current_key().empty()) {
    if (!last_bgm_hold_) bgm_->Update(&last_bgm_, 0.0);
    bgm_hold_ = last_bgm_hold_;
    return;
  }
  if (last_bgm_hold_ != bgm_hold_) {
    bgm_hold_ = last_bgm_hold_;
    bgm_->Run(bgm_hold_ ? L"window.setBlack&&setBlack(true)" : L"window.setBlack&&setBlack(false)");
  }
}

// 배경 영상 페이지는 가사가 미디어 레이어(WebView2) 안에 있어 GDI 확대·포인터가 그 아래에 가린다.
// 레이어 페이지가 같은 계산으로 그린다. 다른 미디어 페이지엔 함수가 없어 아무 일도 안 한다.
std::wstring PresentationChannel::ZoomPointerJs() const {
  const wchar_t* mode = ptr_mode_ == 1 ? L"hand" : (ptr_mode_ == 2 ? L"dot" : L"off");
  return L"window.setZoom&&setZoom(" + std::wstring(zoom_on_ ? L"true" : L"false") + L"," +
         std::to_wstring(zoom_x_) + L"," + std::to_wstring(zoom_y_) + L"," +
         std::to_wstring(zoom_size_) + L");window.setPtr&&setPtr('" + mode + L"'," +
         std::to_wstring(ptr_x_) + L"," + std::to_wstring(ptr_y_) + L"," +
         std::to_wstring(ptr_size_) + L")";
}

// ── data parsing ──────────────────────────────────────────────────────────────

namespace {
  template<class T>
  const T* Get(const flutter::EncodableMap& m, const char* key) {
    auto it = m.find(flutter::EncodableValue(key));
    if (it == m.end()) return nullptr;
    return std::get_if<T>(&it->second);
  }
  std::string GetStr(const flutter::EncodableMap& m, const char* k, const std::string& d = "") {
    const std::string* v = Get<std::string>(m, k); return v ? *v : d;
  }
  bool GetBool(const flutter::EncodableMap& m, const char* k, bool d = false) {
    const bool* v = Get<bool>(m, k); return v ? *v : d;
  }
  double GetDbl(const flutter::EncodableMap& m, const char* k, double d = 0.0) {
    if (const double* v = Get<double>(m, k)) return *v;
    if (const int* v    = Get<int>(m, k))    return static_cast<double>(*v);
    return d;
  }
  int VOf(const std::string& s) {
    if (s == "top")    return 0;
    if (s == "bottom") return 2;
    return 1;
  }
  int HOf(const std::string& s) {
    if (s == "left")  return 0;
    if (s == "right") return 2;
    return 1;
  }
  // 세로 미세 조정 허용 범위 (인치). Dart kMin/kMaxTextOffsetY 와 같아야 한다.
  double ClampOffsetY(double v) {
    if (std::isnan(v)) return 0.0;
    return std::min(std::max(v, -2.0), 2.0);
  }
}

void PresentationChannel::Apply(const flutter::EncodableMap& data) {
  const bool isBible = GetBool(data, "is_bible");

  slide_.main    = W(GetStr(data, "main_text"));
  slide_.english = W(GetStr(data, "english_text"));
  slide_.extra   = W(GetStr(data, "extra_text"));
  const std::string* ttl = Get<std::string>(data, "title");
  slide_.title   = ttl ? W(*ttl) : std::wstring{};
  slide_.isBible = isBible;
  // style이 없을 때도 유지되도록 아래 early return보다 먼저 읽는다.
  const std::string* img = Get<std::string>(data, "image_path");
  slide_.imagePath = img ? W(*img) : std::wstring{};
  StopAnim();
  if (const auto* anim = Get<flutter::EncodableMap>(data, "anim")) {
    if (!slide_.imagePath.empty()) StartAnim(*anim);
  }

  last_media_ = MediaLayer::Media{};
  if (const auto* m = Get<flutter::EncodableMap>(data, "media")) {
    last_media_.key     = GetStr(*m, "key");
    last_media_.kind    = GetStr(*m, "kind");
    last_media_.html    = GetStr(*m, "html");
    last_media_.fadeOut = GetDbl(*m, "fade_out", 0.0);
    if (last_media_.kind != "youtube") last_media_.path = W(GetStr(*m, "source"));
    last_media_.overlay_dir = W(GetStr(*m, "overlay_dir"));
    last_media_.overlay_js  = W(GetStr(*m, "overlay_js"));
    if (const auto* r = Get<flutter::EncodableList>(*m, "rect")) {
      for (const auto& v : *r) {
        if (const auto* d = std::get_if<double>(&v)) last_media_.rect.push_back(*d);
        else if (const auto* i = std::get_if<int32_t>(&v)) last_media_.rect.push_back(*i);
      }
    }
  }

  last_bgm_ = MediaLayer::Media{};
  last_bgm_hold_ = false;
  if (const auto* b = Get<flutter::EncodableMap>(data, "bgm")) {
    last_bgm_.key     = GetStr(*b, "key");
    last_bgm_.kind    = "audio";
    last_bgm_.html    = GetStr(*b, "html");
    last_bgm_.fadeOut = GetDbl(*b, "fade_out", 0.0);
    last_bgm_.path    = W(GetStr(*b, "source"));
    last_bgm_hold_    = GetBool(*b, "hold");
  }

  const flutter::EncodableMap* style = nullptr;
  auto it = data.find(flutter::EncodableValue("style"));
  if (it != data.end())
    style = std::get_if<flutter::EncodableMap>(&it->second);

  if (!style) return;
  const flutter::EncodableMap& s = *style;

  slide_.bg = HexRgb(GetStr(s, "background_color", "#1b1b1b"), RGB(27,27,27));
  // 항목별 배경이면 페이지마다 달라진다. style 이 통째로 오므로 매번 다시 읽는다.
  const std::string* bg_img = Get<std::string>(s, "background_image_path");
  slide_.bgImagePath = bg_img ? W(*bg_img) : std::wstring{};

  if (isBible) {
    slide_.mainSz  = GetDbl(s, "bible_font_size", 30.0);
    slide_.txt     = HexRgb(GetStr(s, "bible_text_color", "#ffffff"), RGB(255,255,255));
    slide_.boxOffsetY = ClampOffsetY(GetDbl(s, "bible_text_offset_y", 0.0));
    {
      const double ls = GetDbl(s, "bible_line_spacing", 1.0);
      slide_.lineSpacing = std::isnan(ls) ? 1.0 : std::min(std::max(ls, 0.8), 2.0);
      slide_.blockGap = 0.4;
    }
    slide_.vAlign  = VOf(GetStr(s, "bible_text_position", "middle"));
    slide_.hAlign  = HOf(GetStr(s, "bible_text_align", "center"));
    slide_.showTitle  = GetBool(s, "show_bible_title");
    slide_.ttlSz      = GetDbl(s, "bible_title_font_size", 14.0);
    slide_.ttlClr     = HexRgb(GetStr(s, "bible_title_text_color", "#ffffff"), RGB(255,255,255));
    slide_.ttlH       = HOf(GetStr(s, "bible_title_horizontal_position", "right"));
    slide_.ttlV       = VOf(GetStr(s, "bible_title_vertical_position", "bottom"));
    slide_.ttlOffsetY = ClampOffsetY(GetDbl(s, "bible_title_offset_y", 0.0));
  } else {
    slide_.mainSz  = GetDbl(s, "font_size", 30.0);
    slide_.txt     = HexRgb(GetStr(s, "text_color", "#ffffff"), RGB(255,255,255));
    slide_.boxOffsetY = ClampOffsetY(GetDbl(s, "text_offset_y", 0.0));
    {
      const double ls = GetDbl(s, "song_line_spacing", 1.0);
      slide_.lineSpacing = std::isnan(ls) ? 1.0 : std::min(std::max(ls, 0.8), 2.0);
      const double gap = GetDbl(s, "song_block_gap", 0.4);
      slide_.blockGap = std::isnan(gap) ? 0.4 : std::min(std::max(gap, 0.0), 2.0);
    }
    slide_.vAlign  = VOf(GetStr(s, "text_position", "middle"));
    slide_.hAlign  = HOf(GetStr(s, "lyrics_text_align", "center"));
    slide_.showTitle  = GetBool(s, "show_song_title");
    slide_.ttlSz      = GetDbl(s, "title_font_size", 14.0);
    slide_.ttlClr     = HexRgb(GetStr(s, "title_text_color", "#ffffff"), RGB(255,255,255));
    slide_.ttlH       = HOf(GetStr(s, "title_horizontal_position", "right"));
    slide_.ttlV       = VOf(GetStr(s, "title_vertical_position", "bottom"));
    slide_.ttlOffsetY = ClampOffsetY(GetDbl(s, "title_offset_y", 0.0));
  }

  slide_.inclEng    = GetBool(s, "include_english_lyrics", true);
  slide_.eng        = HexRgb(GetStr(s, "english_text_color", "#fff176"), RGB(255,241,118));
  double baseSz     = GetDbl(s, "font_size", 30.0);
  // 설교 부제처럼 따로 정한 크기가 있으면 그 값, 없으면 본문의 0.8 배.
  slide_.engSz      = GetDbl(s, "english_font_size", baseSz * 0.8);
  // 추가 보조 언어(셋째 줄). 크기는 Dart 가 본문 × 비율로 계산해 보낸다.
  slide_.inclExtra  = GetBool(s, "include_extra_lyrics", true);
  slide_.extraClr   = HexRgb(GetStr(s, "extra_text_color", "#80deea"), RGB(128,222,234));
  slide_.extraSz    = GetDbl(s, "extra_font_size", slide_.mainSz * 0.7);
  slide_.fontFamily = W(GetStr(s, "font_family", ""));

  // 사용자가 추가한 폰트(FontLibrary). 이 프로세스에만 올려 두면 CreateFontW 가
  // family 이름으로 찾는다. 한 번 올린 파일은 다시 올리지 않는다.
  static std::set<std::wstring> loaded_fonts;
  if (const auto* files = Get<flutter::EncodableList>(s, "font_files")) {
    for (const auto& v : *files) {
      const auto* f = std::get_if<flutter::EncodableMap>(&v);
      if (!f) continue;
      std::wstring path = W(GetStr(*f, "path"));
      if (!path.empty() && loaded_fonts.insert(path).second)
        AddFontResourceExW(path.c_str(), FR_PRIVATE, 0);
    }
  }
}

// ── rendering ─────────────────────────────────────────────────────────────────

void PresentationChannel::Paint(HDC hdc, RECT cli) const {
  const int W = cli.right, H = cli.bottom;

  if (slide_.blackout) {
    HBRUSH black = CreateSolidBrush(RGB(0, 0, 0));
    FillRect(hdc, &cli, black);
    DeleteObject(black);
    return;
  }

  // Background: 단색을 먼저 깔고(확대해도 빈 곳이 안 생긴다) 배경 이미지를 덮는다.
  HBRUSH bg = CreateSolidBrush(slide_.bg);
  FillRect(hdc, &cli, bg);
  DeleteObject(bg);
  PaintBackgroundImage(hdc, W, H);

  // 이미지 슬라이드는 디자인 설정을 타지 않고 원본 그대로 보여준다.
  // (비율 때문에 남는 여백에는 위에서 깐 배경이 그대로 보인다)
  if (!slide_.imagePath.empty()) {
    if (anim_base_) {
      PaintAnim(hdc, W, H);
    } else {
      PaintImage(hdc, W, H);
    }
    PaintPointer(hdc, W, H);
    return;
  }

  // 확대: 글자까지 같이 커져야 하므로 GDI 월드 변환을 건다. 배경 단색은 위에서
  // 변환 없이 칠했으므로 확대해도 빈 곳이 생기지 않는다(배경 이미지는 macOS 의
  // #stage 와 마찬가지로 PaintBackgroundImage 안에서 같은 확대를 따라간다).
  XFORM saved_xform = {};
  float zs = 1.0f, ztx = 0.0f, zty = 0.0f;
  const bool zoom_applied = ZoomTransform(W, H, &zs, &ztx, &zty);
  if (zoom_applied) {
    SetGraphicsMode(hdc, GM_ADVANCED);
    GetWorldTransform(hdc, &saved_xform);
    XFORM xf = {zs, 0.0f, 0.0f, zs, ztx, zty};
    SetWorldTransform(hdc, &xf);
  }

  SetBkMode(hdc, TRANSPARENT);

  // Font factory: size in "slide points", height scaled to window height
  // fontScale = H / (7.5 * 72) = H / 540  (matches Flutter _PreviewBox)
  auto makeFont = [&](double ptSize, bool bold) -> HFONT {
    int h = -(int)(ptSize * H / 540.0 + 0.5);
    const wchar_t* fname = slide_.fontFamily.empty()
        ? L"\xB9DE\xC740 \xACE0\xB515"  // 맑은 고딕 (fallback)
        : slide_.fontFamily.c_str();
    return CreateFontW(h, 0, 0, 0,
      bold ? FW_BOLD : FW_NORMAL, FALSE, FALSE, FALSE,
      DEFAULT_CHARSET, OUT_DEFAULT_PRECIS, CLIP_DEFAULT_PRECIS,
      CLEARTYPE_QUALITY, DEFAULT_PITCH | FF_DONTCARE, fname);
  };

  // Body box (matches macOS HTML: left=5%, right=95%)
  // 상자 크기는 고정이고, 미세 조정이 그 상자를 통째로 민다.
  const double boxH = 5.4;
  double boxTop  = 0.6 + slide_.boxOffsetY;
  // 성경은 줄이 길어 좌우를 더 쓴다(2%~98%).
  const double sideMargin = slide_.isBible ? 0.02 : 0.05;
  int bodyLeft   = (int)(sideMargin * W);
  int bodyRight  = (int)((1.0 - sideMargin) * W);
  int bodyTop    = (int)(boxTop / 7.5 * H);
  int bodyBottom = (int)((boxTop + boxH) / 7.5 * H);
  int bodyBoxH   = bodyBottom - bodyTop;

  UINT hf = HFlag(slide_.hAlign);
  // 줄 나누기는 DrawText(DT_WORDBREAK)에 맡기지 않는다 — 한글 낱말을 음절 사이에서 끊었다.
  // 미리보기·macOS 와 같은 규칙: 공백에서만 끊고, 상자보다 긴 낱말만 글자 단위로 자른다.
  auto textWidth = [&](const std::wstring& t) -> int {
    SIZE sz = {};
    GetTextExtentPoint32W(hdc, t.c_str(), (int)t.size(), &sz);
    return sz.cx;
  };
  // 한 줄('\n' 없음)을 폭 maxW 안에 들어가는 줄들로 나눈다. 빈 줄도 한 줄이다.
  auto wrapLine = [&](const std::wstring& line, int maxW) -> std::vector<std::wstring> {
    std::vector<std::wstring> rows;
    std::wstring cur;
    bool started = false;
    size_t pos = 0;
    while (true) {
      size_t sp = line.find(L' ', pos);
      std::wstring word = line.substr(pos, sp == std::wstring::npos ? std::wstring::npos : sp - pos);
      std::wstring cand = started ? cur + L" " + word : word;
      if (started && textWidth(cand) <= maxW) {
        cur = cand;
      } else {
        if (started && !cur.empty()) rows.push_back(cur);
        cur = word;
        // 낱말 하나가 상자보다 길 때만 글자 단위로 자른다(서로게이트 쌍은 가르지 않는다).
        while (cur.size() > 1 && textWidth(cur) > maxW) {
          int fit = 0;
          SIZE sz = {};
          GetTextExtentExPointW(hdc, cur.c_str(), (int)cur.size(), max(maxW, 0), &fit, nullptr, &sz);
          size_t cut = (size_t)max(fit, 1);
          if (cut < cur.size() && cur[cut] >= 0xDC00 && cur[cut] <= 0xDFFF)
            cut = cut > 1 ? cut - 1 : cut + 1;
          if (cut >= cur.size()) break;
          rows.push_back(cur.substr(0, cut));
          cur.erase(0, cut);
        }
        started = true;
      }
      if (sp == std::wstring::npos) break;
      pos = sp + 1;
    }
    rows.push_back(cur);
    return rows;
  };

  // 높이 재기(draw=false)와 그리기가 같은 줄 나누기를 쓴다. 줄 피치 = tmHeight × 줄 간격 배율,
  // 남는(모자라는) 높이는 CSS line-height 처럼 줄 위아래에 반씩 나눈다.
  // 성경만: 절 번호 밑으로 줄이 감기도록 내어쓰기(PPTX 와 같은 1.7em).
  // 줄마다 첫 공백 앞(절 번호)은 왼쪽에, 나머지는 번호 폭만큼 들여 그린다.
  auto blockPaint = [&](const std::wstring& text, int y, bool draw, int fontPt) -> int {
    TEXTMETRICW tm = {};
    GetTextMetricsW(hdc, &tm);
    const double pitch = tm.tmHeight * slide_.lineSpacing;
    const int lead = (int)std::lround((pitch - tm.tmHeight) / 2.0);
    auto rowTop = [&](size_t k) { return y + (int)std::lround(static_cast<double>(k) * pitch) + lead; };
    size_t n = 0;  // 지금까지 쌓은 줄 수
    size_t pos = 0;
    while (true) {
      size_t nl = text.find(L'\n', pos);
      std::wstring line = text.substr(pos, nl == std::wstring::npos ? std::wstring::npos : nl - pos);
      std::wstring num, rest = line;
      // 들여쓰기 = 절 번호 + 공백의 실제 글자 폭(글꼴·번호 자릿수에 맞는다).
      int indent = 0;
      if (slide_.isBible) {
        size_t sp = line.find(L' ');
        if (sp != std::wstring::npos) {
          num = line.substr(0, sp);
          rest = line.substr(sp + 1);
          if (!num.empty()) indent = textWidth(num + L" ");
        }
      }
      std::vector<std::wstring> rows = wrapLine(rest, bodyRight - bodyLeft - indent);
      if (draw) {
        if (!num.empty()) {
          RECT r = { bodyLeft, rowTop(n), bodyLeft + indent, rowTop(n) + tm.tmHeight };
          DrawTextW(hdc, num.c_str(), (int)num.size(), &r, DT_LEFT | DT_NOPREFIX | DT_SINGLELINE);
        }
        for (size_t k = 0; k < rows.size(); k++) {
          RECT r = { bodyLeft + indent, rowTop(n + k), bodyRight, rowTop(n + k) + tm.tmHeight };
          DrawTextW(hdc, rows[k].c_str(), (int)rows[k].size(), &r, hf | DT_NOPREFIX | DT_SINGLELINE);
        }
      }
      n += rows.size();
      if (nl == std::wstring::npos) break;
      pos = nl + 1;
    }
    return (int)std::lround(static_cast<double>(n) * pitch);
  };

  // Measure main text
  HFONT mainFont = makeFont(slide_.mainSz, true);
  HFONT old      = (HFONT)SelectObject(hdc, mainFont);

  int mainH = slide_.main.empty() ? 0
      : blockPaint(slide_.main, bodyTop, false, (int)slide_.mainSz);

  // Measure english text
  int engGap = 0, engH = 0;
  HFONT engFont = nullptr;
  RECT  engCalc = {};
  if (slide_.inclEng && !slide_.english.empty()) {
    engGap  = (int)(slide_.mainSz * H / 540.0 * slide_.blockGap + 0.5);
    engFont = makeFont(slide_.engSz, true);
    SelectObject(hdc, engFont);
    engH = blockPaint(slide_.english, bodyTop, false, (int)slide_.engSz);
  }

  // Measure extra text (추가 보조 언어, 셋째 줄). 보조 줄과 같은 간격을 둔다.
  int extraGap = 0, extraH = 0;
  HFONT extraFont = nullptr;
  if (slide_.inclExtra && !slide_.extra.empty()) {
    extraGap  = (int)(slide_.mainSz * H / 540.0 * slide_.blockGap + 0.5);
    extraFont = makeFont(slide_.extraSz, true);
    SelectObject(hdc, extraFont);
    extraH = blockPaint(slide_.extra, bodyTop, false, (int)slide_.extraSz);
  }

  int totalH = mainH + (engFont ? engGap + engH : 0)
             + (extraFont ? extraGap + extraH : 0);

  // Vertical offset
  int startY;
  switch (slide_.vAlign) {
    case 0: startY = bodyTop; break;
    case 2: startY = bodyBottom - totalH; break;
    default: startY = bodyTop + (bodyBoxH - totalH) / 2; break;
  }
  startY = std::max(bodyTop, startY);

  // Draw main text
  SelectObject(hdc, mainFont);
  SetTextColor(hdc, slide_.txt);
  if (!slide_.main.empty()) {
    blockPaint(slide_.main, startY, true, (int)slide_.mainSz);
  }

  // Draw english text
  if (engFont) {
    SelectObject(hdc, engFont);
    SetTextColor(hdc, slide_.eng);
    int ey = startY + mainH + engGap;
    blockPaint(slide_.english, ey, true, (int)slide_.engSz);
  }

  // Draw extra text
  if (extraFont) {
    SelectObject(hdc, extraFont);
    SetTextColor(hdc, slide_.extraClr);
    int xy = startY + mainH + (engFont ? engGap + engH : 0) + extraGap;
    blockPaint(slide_.extra, xy, true, (int)slide_.extraSz);
  }

  SelectObject(hdc, old);
  if (engFont) DeleteObject(engFont);
  if (extraFont) DeleteObject(extraFont);
  DeleteObject(mainFont);

  // Title
  if (slide_.showTitle && !slide_.title.empty()) {
    double ttlBoxH = 0.55 / 7.5 * H;
    double ttlPad  = 0.2  / 7.5 * H;

    double ty;
    switch (slide_.ttlV) {
      case 0: ty = ttlPad; break;
      case 1: ty = (H - ttlBoxH) / 2; break;
      default: ty = H - ttlPad - ttlBoxH; break;
    }
    // 기준선에서 미세 조정만큼 더 민다(인치 → 화면 픽셀).
    ty += slide_.ttlOffsetY / 7.5 * H;

    RECT ttlBox;
    UINT tf;
    int pad = (int)(W * 0.015);
    switch (slide_.ttlH) {
      case 0: // left
        ttlBox = { pad, (int)ty, W - pad, (int)(ty + ttlBoxH) };
        tf = DT_LEFT; break;
      case 1: { // center
        int cw = (int)(W * 10.0 / 13.333);
        ttlBox = { (W - cw) / 2, (int)ty, (W + cw) / 2, (int)(ty + ttlBoxH) };
        tf = DT_CENTER; break;
      }
      default: // right
        ttlBox = { pad, (int)ty, W - pad, (int)(ty + ttlBoxH) };
        tf = DT_RIGHT; break;
    }

    HFONT ttlFont = makeFont(slide_.ttlSz, false);
    old = (HFONT)SelectObject(hdc, ttlFont);
    SetTextColor(hdc, slide_.ttlClr);
    DrawTextW(hdc, slide_.title.c_str(), -1, &ttlBox,
              tf | DT_SINGLELINE | DT_VCENTER | DT_NOPREFIX | DT_END_ELLIPSIS);
    SelectObject(hdc, old);
    DeleteObject(ttlFont);
  }

  if (zoom_applied) SetWorldTransform(hdc, &saved_xform);

  PaintPointer(hdc, W, H);
}

// 배경 이미지를 화면에 꽉 채워 그린다 (CSS background-size: cover, Flutter BoxFit.cover와 동일).
// 넘치는 부분은 HDC 경계에서 잘린다. 확대(zoom)는 macOS 의 #stage 와 마찬가지로 같이 따라간다.
void PresentationChannel::PaintBackgroundImage(HDC hdc, int w, int h) const {
  if (slide_.bgImagePath.empty() || w <= 0 || h <= 0) {
    // 경로가 비면 캐시도 놓아 준다. 큰 배경을 계속 물고 있을 이유가 없다.
    if (slide_.bgImagePath.empty() && bg_image_cache_) {
      bg_image_cache_.reset();
      bg_image_cache_path_.clear();
    }
    return;
  }

  if (!bg_image_cache_ || bg_image_cache_path_ != slide_.bgImagePath) {
    bg_image_cache_ =
        std::make_unique<Gdiplus::Image>(slide_.bgImagePath.c_str());
    bg_image_cache_path_ = slide_.bgImagePath;
  }
  Gdiplus::Image& image = *bg_image_cache_;
  // 파일이 지워졌거나 못 읽는 형식이면 조용히 단색 배경만 남긴다.
  if (image.GetLastStatus() != Gdiplus::Ok) return;

  const UINT iw = image.GetWidth();
  const UINT ih = image.GetHeight();
  if (iw == 0 || ih == 0) return;

  const double scale = (std::max)(static_cast<double>(w) / iw,
                                  static_cast<double>(h) / ih);
  const int dw = static_cast<int>(iw * scale + 0.5);
  const int dh = static_cast<int>(ih * scale + 0.5);

  Gdiplus::Graphics graphics(hdc);
  graphics.SetInterpolationMode(Gdiplus::InterpolationModeHighQualityBicubic);
  float zs = 1.0f, ztx = 0.0f, zty = 0.0f;
  if (ZoomTransform(w, h, &zs, &ztx, &zty)) {
    Gdiplus::Matrix m(zs, 0.0f, 0.0f, zs, ztx, zty);
    graphics.SetTransform(&m);
  }
  graphics.DrawImage(&image, (w - dw) / 2, (h - dh) / 2, dw, dh);
}

// 비율을 유지한 채 화면 가운데에 그린다 (macOS의 object-fit: contain과 동일).
// 디코딩한 이미지는 경로가 같으면 재사용한다. 포인터를 움직이면 매 프레임 다시
// 그리는데, 그때마다 PNG 를 디코딩하면 창이 버벅인다.
void PresentationChannel::PaintImage(HDC hdc, int w, int h) const {
  if (w <= 0 || h <= 0) return;

  if (!image_cache_ || image_cache_path_ != slide_.imagePath) {
    image_cache_ = std::make_unique<Gdiplus::Image>(slide_.imagePath.c_str());
    image_cache_path_ = slide_.imagePath;
  }
  Gdiplus::Image& image = *image_cache_;
  if (image.GetLastStatus() != Gdiplus::Ok) return;

  UINT iw = image.GetWidth();
  UINT ih = image.GetHeight();
  if (iw == 0 || ih == 0) return;

  double scale = (std::min)(static_cast<double>(w) / iw,
                            static_cast<double>(h) / ih);
  int dw = static_cast<int>(iw * scale + 0.5);
  int dh = static_cast<int>(ih * scale + 0.5);

  Gdiplus::Graphics graphics(hdc);
  graphics.SetInterpolationMode(Gdiplus::InterpolationModeHighQualityBicubic);
  float zs = 1.0f, ztx = 0.0f, zty = 0.0f;
  if (ZoomTransform(w, h, &zs, &ztx, &zty)) {
    Gdiplus::Matrix m(zs, 0.0f, 0.0f, zs, ztx, zty);
    graphics.SetTransform(&m);
  }
  graphics.DrawImage(&image, (w - dw) / 2, (h - dh) / 2, dw, dh);
}

void PresentationChannel::StopAnim() {
  if (hwnd_) KillTimer(hwnd_, kAnimTimerId);
  anim_base_.reset();
  anim_layers_.clear();
}

void PresentationChannel::StartAnim(const flutter::EncodableMap& anim) {
  const std::string* base = Get<std::string>(anim, "base");
  const auto* layers = Get<flutter::EncodableList>(anim, "layers");
  if (!base || !layers || !hwnd_) return;
  auto num = [](const flutter::EncodableValue& v) {
    if (const auto* d = std::get_if<double>(&v)) return *d;
    if (const auto* i = std::get_if<int32_t>(&v)) return static_cast<double>(*i);
    if (const auto* l = std::get_if<int64_t>(&v)) return static_cast<double>(*l);
    return 0.0;
  };
  std::vector<AnimLayer> out;
  double end = 0.0;
  for (const auto& lv : *layers) {
    const auto* l = std::get_if<flutter::EncodableMap>(&lv);
    if (!l) return;
    AnimLayer layer;
    layer.image = std::make_unique<Gdiplus::Image>(W(GetStr(*l, "path")).c_str());
    if (layer.image->GetLastStatus() != Gdiplus::Ok) return;  // 못 읽으면 효과 없이
    if (const auto* r = Get<flutter::EncodableList>(*l, "rect")) {
      for (size_t i = 0; i < 4 && i < r->size(); i++) layer.rect[i] = num((*r)[i]);
    }
    const auto* a = Get<flutter::EncodableMap>(*l, "in");
    if (!a) { a = Get<flutter::EncodableMap>(*l, "out"); layer.out = a != nullptr; }
    if (!a) {  // 안 움직이는 층 — 겹침 순서 자리에 그대로 그린다
      out.push_back(std::move(layer));
      continue;
    }
    layer.start = GetDbl(*a, "start");
    layer.dur = (std::max)(GetDbl(*a, "dur"), 1.0);
    if (const auto* e = Get<flutter::EncodableList>(*a, "ease")) {
      if (e->size() == 2) layer.ease = (num((*e)[0]) > 0 ? 1 : 0) | (num((*e)[1]) > 0 ? 2 : 0);
    }
    if (const auto* fx = Get<flutter::EncodableList>(*a, "fx")) {
      for (const auto& fv : *fx) {
        const auto* f = std::get_if<flutter::EncodableMap>(&fv);
        if (!f) continue;
        AnimFx one;
        one.t = GetStr(*f, "t");
        one.shape = GetStr(*f, "shape");
        one.dir = GetStr(*f, "dir");
        auto it = f->find(flutter::EncodableValue("off"));
        if (it != f->end()) {
          if (const auto* list = std::get_if<flutter::EncodableList>(&it->second)) {
            for (size_t i = 0; i < 2 && i < list->size(); i++) one.off[i] = num((*list)[i]);
          } else {
            one.off[0] = num(it->second);
          }
        }
        layer.fx.push_back(one);
      }
    }
    end = (std::max)(end, layer.start + layer.dur);
    out.push_back(std::move(layer));
  }
  auto img = std::make_unique<Gdiplus::Image>(W(*base).c_str());
  if (img->GetLastStatus() != Gdiplus::Ok || out.empty()) return;
  anim_base_ = std::move(img);
  anim_layers_ = std::move(out);
  anim_end_ = end + 20.0;
  anim_t0_ = GetTickCount64();
  SetTimer(hwnd_, kAnimTimerId, 15, nullptr);
}

namespace {
  // 진행 q(0 = 안 보임, 1 = 다 보임)에서 보이는 몫. 모르는 모양이면 false(fade 로).
  bool AnimClip(Gdiplus::GraphicsPath* path, const std::string& shape,
                const std::string& dir, Gdiplus::RectF r, float q) {
    const float x = r.X, y = r.Y, w = r.Width, h = r.Height;
    const float cx = x + w / 2, cy = y + h / 2;
    auto hole = [&](const Gdiplus::RectF& inner) {
      path->AddRectangle(r);
      path->AddRectangle(inner);
    };
    if (shape == "wipe") {
      if (dir == "up") path->AddRectangle(Gdiplus::RectF(x, y + h * (1 - q), w, h * q));
      else if (dir == "left") path->AddRectangle(Gdiplus::RectF(x + w * (1 - q), y, w * q, h));
      else if (dir == "right") path->AddRectangle(Gdiplus::RectF(x, y, w * q, h));
      else path->AddRectangle(Gdiplus::RectF(x, y, w, h * q));
      return true;
    }
    if (shape == "barn") {
      const bool vert = dir.find("Vertical") != std::string::npos;
      if (dir.rfind("in", 0) == 0) {
        hole(vert ? Gdiplus::RectF(x + w * q / 2, y - 1, w * (1 - q), h + 2)
                  : Gdiplus::RectF(x - 1, y + h * q / 2, w + 2, h * (1 - q)));
      } else {
        path->AddRectangle(vert ? Gdiplus::RectF(cx - w * q / 2, y, w * q, h)
                                : Gdiplus::RectF(x, cy - h * q / 2, w, h * q));
      }
      return true;
    }
    if (shape == "box") {
      const float k = dir == "in" ? 1 - q : q;
      const Gdiplus::RectF inner(cx - w * k / 2, cy - h * k / 2, w * k, h * k);
      if (dir == "in") hole(inner); else path->AddRectangle(inner);
      return true;
    }
    if (shape == "diamond" || shape == "circle") {
      const float k = dir == "in" ? 1 - q : q;
      if (dir == "in") path->AddRectangle(r);
      if (shape == "circle") {
        const float rx = w * 0.7072f * k, ry = h * 0.7072f * k;
        path->AddEllipse(cx - rx, cy - ry, rx * 2, ry * 2);
      } else {
        const Gdiplus::PointF pts[4] = {{cx, cy - h * k}, {cx + w * k, cy}, {cx, cy + h * k}, {cx - w * k, cy}};
        path->AddPolygon(pts, 4);
      }
      return true;
    }
    return false;
  }
}

void PresentationChannel::PaintAnim(HDC hdc, int w, int h) const {
  Gdiplus::Image& base = *anim_base_;
  const UINT iw = base.GetWidth(), ih = base.GetHeight();
  if (w <= 0 || h <= 0 || iw == 0 || ih == 0) return;
  const double scale = (std::min)(static_cast<double>(w) / iw, static_cast<double>(h) / ih);
  const float dw = static_cast<float>(iw * scale), dh = static_cast<float>(ih * scale);
  const float dx = (static_cast<float>(w) - dw) / 2, dy = (static_cast<float>(h) - dh) / 2;
  Gdiplus::Graphics g(hdc);
  g.SetInterpolationMode(Gdiplus::InterpolationModeHighQualityBicubic);
  g.SetSmoothingMode(Gdiplus::SmoothingModeAntiAlias);
  float zs = 1.0f, ztx = 0.0f, zty = 0.0f;
  Gdiplus::Matrix zoom;
  if (ZoomTransform(w, h, &zs, &ztx, &zty)) zoom.SetElements(zs, 0.0f, 0.0f, zs, ztx, zty);
  g.SetTransform(&zoom);
  g.DrawImage(&base, dx, dy, dw, dh);

  const double t = static_cast<double>(GetTickCount64() - anim_t0_);
  for (const auto& l : anim_layers_) {
    if (!l.out && t < l.start) continue;           // 아직 안 나타남
    if (l.out && t >= l.start + l.dur) continue;   // 이미 사라짐
    double p = (std::min)((std::max)((t - l.start) / l.dur, 0.0), 1.0);
    if (l.ease == 1) p = p * p;
    else if (l.ease == 2) p = 1 - (1 - p) * (1 - p);
    else if (l.ease == 3) p = p * p * (3 - 2 * p);
    const float q = static_cast<float>(l.out ? 1 - p : p);  // 1 = 제자리
    const Gdiplus::RectF er(dx + static_cast<float>(l.rect[0]) * dw, dy + static_cast<float>(l.rect[1]) * dh,
                            static_cast<float>(l.rect[2]) * dw, static_cast<float>(l.rect[3]) * dh);
    const float ecx = er.X + er.Width / 2, ecy = er.Y + er.Height / 2;
    Gdiplus::Matrix m;
    float el[6];
    zoom.GetElements(el);
    m.SetElements(el[0], el[1], el[2], el[3], el[4], el[5]);
    float alpha = 1.0f;
    Gdiplus::GraphicsPath clip(Gdiplus::FillModeAlternate);
    bool clipped = false;
    for (const auto& f : l.fx) {
      const float k = 1 - q;  // 바깥 상태 몫
      if (f.t == "fade") alpha = q;
      else if (f.t == "move") m.Translate(static_cast<float>(f.off[0]) * dw * k, static_cast<float>(f.off[1]) * dh * k);
    }
    for (const auto& f : l.fx) {
      const float k = 1 - q;
      if (f.t == "rot") m.RotateAt(static_cast<float>(f.off[0]) * k, Gdiplus::PointF(ecx, ecy));
      else if (f.t == "scale") {
        const float sx = 1 + (static_cast<float>(f.off[0]) - 1) * k, sy = 1 + (static_cast<float>(f.off[1]) - 1) * k;
        if (sx <= 0.0001f || sy <= 0.0001f) { alpha = 0; continue; }
        m.Translate(ecx, ecy);
        m.Scale(sx, sy);
        m.Translate(-ecx, -ecy);
      } else if (f.t == "clip") {
        if (!clipped && AnimClip(&clip, f.shape, f.dir, er, q)) clipped = true;
        else if (!clipped) alpha = q;
      }
    }
    if (alpha <= 0.0f) continue;
    g.SetTransform(&m);
    if (clipped) g.SetClip(&clip); else g.ResetClip();
    Gdiplus::ColorMatrix cm = {{{1, 0, 0, 0, 0}, {0, 1, 0, 0, 0}, {0, 0, 1, 0, 0}, {0, 0, 0, alpha, 0}, {0, 0, 0, 0, 1}}};
    Gdiplus::ImageAttributes attrs;
    attrs.SetColorMatrix(&cm);
    g.DrawImage(l.image.get(), Gdiplus::RectF(dx, dy, dw, dh), 0, 0,
                static_cast<Gdiplus::REAL>(l.image->GetWidth()), static_cast<Gdiplus::REAL>(l.image->GetHeight()),
                Gdiplus::UnitPixel, &attrs);
    g.ResetClip();
  }
  g.SetTransform(&zoom);
}

bool PresentationChannel::ZoomTransform(int w, int h, float* scale, float* tx,
                                       float* ty) const {
  if (!zoom_on_ || w <= 0 || h <= 0) return false;

  // 슬라이드가 실제로 그려지는 사각형(비율). 이미지 슬라이드만 레터박스가 생긴다.
  double l = 0.0, t = 0.0, rw = 1.0, rh = 1.0;
  if (!slide_.imagePath.empty() && image_cache_ &&
      image_cache_->GetLastStatus() == Gdiplus::Ok) {
    const UINT iw = image_cache_->GetWidth();
    const UINT ih = image_cache_->GetHeight();
    if (iw > 0 && ih > 0) {
      const double k = (std::min)(static_cast<double>(w) / iw,
                                  static_cast<double>(h) / ih);
      rw = iw * k / w;
      rh = ih * k / h;
      l = (1.0 - rw) / 2.0;
      t = (1.0 - rh) / 2.0;
    }
  }

  // 확대 영역을 창 가운데에 비율 그대로 채운다.
  const double k = (std::min)(1.0 / (zoom_size_ * rw), 1.0 / (zoom_size_ * rh));
  const double cx = (l + (zoom_x_ + zoom_size_ / 2) * rw) * w;
  const double cy = (t + (zoom_y_ + zoom_size_ / 2) * rh) * h;
  *scale = static_cast<float>(k);
  *tx = static_cast<float>(w / 2.0 - k * cx);
  *ty = static_cast<float>(h / 2.0 - k * cy);
  return true;
}

// 발표자 보기에서 보내온 좌표에 포인터를 얹는다. macOS 는 WKWebView 쪽 #ptr 이 같은 일을 한다.
void PresentationChannel::PaintPointer(HDC hdc, int w, int h) const {
  if (ptr_mode_ == 0 || w <= 0 || h <= 0) return;

  // 이미지 슬라이드는 비율을 지켜 가운데 배치되므로(PaintImage) 그 사각형 안에서
  // 좌표를 잡아야 발표자가 가리킨 지점과 맞는다.
  double left = 0.0, top = 0.0, bw = w, bh = h;
  if (!slide_.imagePath.empty() && image_cache_ &&
      image_cache_->GetLastStatus() == Gdiplus::Ok) {
    const UINT iw = image_cache_->GetWidth();
    const UINT ih = image_cache_->GetHeight();
    if (iw > 0 && ih > 0) {
      const double scale = (std::min)(static_cast<double>(w) / iw,
                                      static_cast<double>(h) / ih);
      bw = iw * scale;
      bh = ih * scale;
      left = (w - bw) / 2.0;
      top  = (h - bh) / 2.0;
    }
  }

  float cx = static_cast<float>(left + ptr_x_ * bw);
  float cy = static_cast<float>(top + ptr_y_ * bh);
  // 위치만 확대를 따라간다. 크기까지 키우면 8배 확대에서 화면을 덮어 버린다.
  float zs = 1.0f, ztx = 0.0f, zty = 0.0f;
  if (ZoomTransform(w, h, &zs, &ztx, &zty)) {
    cx = zs * cx + ztx;
    cy = zs * cy + zty;
  }
  const float size = static_cast<float>(ptr_size_);

  Gdiplus::Graphics g(hdc);
  g.SetSmoothingMode(Gdiplus::SmoothingModeAntiAlias);

  if (ptr_mode_ == 2) {
    // 레이저 점: 가운데가 진한 빨강, 바깥으로 갈수록 투명.
    const float r = size / 2.0f;
    Gdiplus::GraphicsPath path;
    path.AddEllipse(cx - r, cy - r, size, size);
    Gdiplus::PathGradientBrush brush(&path);
    brush.SetCenterColor(Gdiplus::Color(242, 255, 64, 64));
    Gdiplus::Color surround[] = {Gdiplus::Color(0, 255, 0, 0)};
    int count = 1;
    brush.SetSurroundColors(surround, &count);
    g.FillEllipse(&brush, cx - r, cy - r, size, size);
    return;
  }

  // 손가락 대신 화살표 커서 모양. GDI 로 이모지를 그릴 수 없어 도형으로 그린다.
  const float s = size / 100.0f;
  Gdiplus::PointF arrow[] = {
      Gdiplus::PointF(cx,             cy),
      Gdiplus::PointF(cx,             cy + 62 * s),
      Gdiplus::PointF(cx + 15 * s,    cy + 47 * s),
      Gdiplus::PointF(cx + 26 * s,    cy + 70 * s),
      Gdiplus::PointF(cx + 38 * s,    cy + 64 * s),
      Gdiplus::PointF(cx + 27 * s,    cy + 42 * s),
      Gdiplus::PointF(cx + 47 * s,    cy + 42 * s),
  };
  const int n = static_cast<int>(sizeof(arrow) / sizeof(arrow[0]));
  Gdiplus::SolidBrush fill(Gdiplus::Color(240, 255, 255, 255));
  Gdiplus::Pen outline(Gdiplus::Color(220, 20, 20, 20), 2.0f * s);
  g.FillPolygon(&fill, arrow, n);
  g.DrawPolygon(&outline, arrow, n);
}

// ── window procedure ──────────────────────────────────────────────────────────

LRESULT CALLBACK PresentationChannel::WndProc(
    HWND hwnd, UINT msg, WPARAM wp, LPARAM lp) {
  switch (msg) {
    case WM_PAINT: {
      PAINTSTRUCT ps;
      HDC hdc = BeginPaint(hwnd, &ps);
      RECT cli; GetClientRect(hwnd, &cli);

      // Double-buffer to avoid flicker
      HDC mdc  = CreateCompatibleDC(hdc);
      HBITMAP bmp = CreateCompatibleBitmap(hdc, cli.right, cli.bottom);
      HBITMAP old = (HBITMAP)SelectObject(mdc, bmp);

      if (s_) s_->Paint(mdc, cli);

      BitBlt(hdc, 0, 0, cli.right, cli.bottom, mdc, 0, 0, SRCCOPY);
      SelectObject(mdc, old);
      DeleteObject(bmp);
      DeleteDC(mdc);
      EndPaint(hwnd, &ps);
      return 0;
    }
    case WM_ERASEBKGND:
      return 1;  // handled in WM_PAINT

    case WM_KEYDOWN:
      // 닫기는 Ctrl+F4 만 — ESC 는 잘못 눌러 발표가 꺼지는 일이 잦아서 뺐다.
      if (wp == VK_F4 && (GetKeyState(VK_CONTROL) & 0x8000)) {
        SendMessage(hwnd, WM_CLOSE, 0, 0);
        return 0;
      }
      break;

    case WM_CLOSE:
      if (s_) {
        if (s_->main_) s_->main_->InvokeMethod("presentationClosed", nullptr);
        s_->media_.reset();
        s_->bgm_.reset();
        s_->hwnd_ = nullptr;
      }
      DestroyWindow(hwnd);
      return 0;

    case WM_SIZE:
      InvalidateRect(hwnd, nullptr, TRUE);
      if (s_ && s_->media_) s_->media_->Layout();
      return 0;

    case WM_DISPLAYCHANGE:
      if (s_) s_->RefitToMonitor();
      break;

    case WM_TIMER:
      if (wp == kAnimTimerId && s_) {
        if (static_cast<double>(GetTickCount64() - s_->anim_t0_) > s_->anim_end_) s_->StopAnim();
        InvalidateRect(hwnd, nullptr, FALSE);
        return 0;
      }
      if (wp == kMediaTimer && s_ && s_->media_) {
        s_->media_->OnTimer();
        return 0;
      }
      if (wp == kBgmTimer && s_ && s_->bgm_) {
        s_->bgm_->OnTimer();
        return 0;
      }
      break;
  }
  return DefWindowProcW(hwnd, msg, wp, lp);
}
