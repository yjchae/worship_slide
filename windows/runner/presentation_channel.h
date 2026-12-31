#pragma once

#include <windows.h>
#include <memory>
#include <string>

#include <flutter/flutter_engine.h>
#include <flutter/method_channel.h>
#include <flutter/encodable_value.h>

#include "media_layer.h"
#include "singer_window.h"

// gdiplus.h 는 NOMINMAX 충돌 때문에 .cpp 에서 순서를 맞춰 include 한다.
// 여기서는 전방 선언만 하고, 소멸은 타입이 완전한 .cpp 쪽에서 이뤄진다.
namespace Gdiplus {
class Image;
}

class PresentationChannel {
 public:
  explicit PresentationChannel(HWND main_hwnd);
  ~PresentationChannel();
  void Setup(flutter::FlutterEngine* engine);

 private:
  using EV      = flutter::EncodableValue;
  using Channel = flutter::MethodChannel<EV>;

  struct Slide {
    // extra = 추가 보조 언어(셋째 줄).
    std::wstring main, english, extra, title, fontFamily;
    // 외부 PPT에서 구운 페이지 이미지. 비어 있지 않으면 텍스트 대신 이 이미지만 그린다.
    std::wstring imagePath;
    // 슬라이드 배경 이미지. 비어 있으면 bg 단색만 깔린다.
    // 항목별 배경을 쓰면 페이지마다 달라질 수 있다(전역 디자인 값이 아니다).
    std::wstring bgImagePath;
    bool    isBible  = false, showTitle = false, inclEng = true, inclExtra = true;
    bool    blackout = false;
    COLORREF bg      = RGB(27, 27, 27);
    COLORREF txt     = RGB(255, 255, 255);
    COLORREF eng     = RGB(255, 241, 118);
    COLORREF extraClr = RGB(128, 222, 234);
    COLORREF ttlClr  = RGB(255, 255, 255);
    double   mainSz  = 30.0, engSz = 24.0, extraSz = 21.0, ttlSz = 14.0;
    // 본문 세로 미세 조정 (인치, + = 아래로). 고정 크기 상자를 통째로 민다.
    double   boxOffsetY = 0.0;
    // 줄 간격 배율(1.0 = 그대로, 0.8~2.0). 찬양과 성경이 따로다.
    double   lineSpacing = 1.0;
    double   blockGap    = 0.4;  // 보조 블록 앞 틈 = 본문 글자 크기 × 이 값
    int      vAlign  = 1;     // 0=top 1=center 2=bottom
    int      hAlign  = 1;     // 0=left 1=center 2=right
    int      ttlH    = 2;     // 0=left 1=center 2=right
    int      ttlV    = 2;     // 0=top 1=middle 2=bottom
    // 제목 세로 미세 조정 (인치, + = 아래로). 기준선에서 더 민다.
    double   ttlOffsetY = 0.0;
  };

  // chosen: 사용자가 고른 모니터(nullptr = 자동). 이미 열려 있으면 그 모니터로 옮긴다.
  void OpenWindow(HMONITOR chosen);
  void CloseWindow();
  // 화면 설정이 바뀌면(WM_DISPLAYCHANGE) 전체화면을 그 모니터의 지금 크기로 다시 맞춘다.
  void RefitToMonitor();
  void Apply(const flutter::EncodableMap& data);
  // 지금 페이지의 미디어(last_media_)를 레이어에 넘긴다. 화면이 꺼져 있으면 미룬다.
  void SyncMedia();
  // 지금 페이지의 그룹 배경 음악(last_bgm_)을 음악 레이어에 넘긴다. 블랙아웃과 무관하다.
  void SyncBgm();
  std::wstring ZoomPointerJs() const;
  void Paint(HDC hdc, RECT cli) const;
  // 단색 + (있으면) 배경 이미지. 이미지는 화면을 꽉 채운다(CSS background-size: cover).
  void PaintBackgroundImage(HDC hdc, int w, int h) const;
  void PaintImage(HDC hdc, int w, int h) const;
  void PaintPointer(HDC hdc, int w, int h) const;
  // 편집 페이지 클릭 단계 효과(Dart SlidePageData.anim, 기획 planning/ppt-animation/plan.md).
  // 재생하는 동안 바탕 그림 위에 움직이는 요소 층을 그리고, 끝나면 단계 그림(image_path) 그대로.
  void PaintAnim(HDC hdc, int w, int h) const;
  void StartAnim(const flutter::EncodableMap& anim);
  void StopAnim();
  // 확대 변환(px 기준). 확대가 꺼져 있으면 false. 이미지 슬라이드는 레터박스 안쪽
  // 사각형을 기준으로 잡아 발표자 미리보기와 같은 영역이 나오게 한다.
  bool ZoomTransform(int w, int h, float* scale, float* tx, float* ty) const;

  static LRESULT CALLBACK WndProc(HWND, UINT, WPARAM, LPARAM);
  static void Register();
  static COLORREF HexRgb(const std::string& hex, COLORREF def);
  static std::wstring W(const std::string& utf8);
  static UINT HFlag(int h);

  HWND main_hwnd_ = nullptr;
  HWND hwnd_      = nullptr;
  // 전체화면으로 띄운 모니터 장치 이름(monitor_fit.h). 일반 창이면 빈 문자열.
  std::wstring full_device_;
  ULONG_PTR gdiplus_token_ = 0;  // 이미지 슬라이드 렌더링용 GDI+ 토큰
  Slide slide_;

  // 발표자 보기에서 보내온 관객 화면 포인터. 0=숨김 1=손가락 2=레이저 점.
  int    ptr_mode_ = 0;
  double ptr_x_    = 0.0;   // 0~1
  double ptr_y_    = 0.0;   // 0~1
  double ptr_size_ = 100.0; // px

  // 관객 화면 확대 영역(슬라이드 기준 0~1). 슬라이드와 같은 비율이라 크기 하나면 되고,
  // 배율은 1/zoom_size_ 다.
  bool   zoom_on_   = false;
  double zoom_x_    = 0.0;
  double zoom_y_    = 0.0;
  double zoom_size_ = 1.0;

  // 포인터를 움직이면 매 프레임 다시 그리는데, 이미지 슬라이드를 그때마다
  // 디코딩하면 창이 버벅인다. 경로가 같으면 디코딩한 것을 재사용한다.
  mutable std::unique_ptr<Gdiplus::Image> image_cache_;
  mutable std::wstring image_cache_path_;
  // 배경 이미지도 같은 이유로 캐시한다. 슬라이드 이미지와 동시에 쓰일 수 있어 따로 둔다.
  mutable std::unique_ptr<Gdiplus::Image> bg_image_cache_;
  mutable std::wstring bg_image_cache_path_;
  struct AnimFx {
    std::string t, shape, dir;
    double off[2] = {0.0, 0.0};  // move: 화면 비율 차이, scale: 배율, rot: off[0] 도
  };
  struct AnimLayer {
    std::unique_ptr<Gdiplus::Image> image;  // 슬라이드 전체 크기 투명 PNG
    double rect[4] = {0.0, 0.0, 1.0, 1.0};  // 요소 바깥 상자(0~1) — 자르기·회전·크기의 기준
    bool out = false;
    double start = 0.0, dur = 1.0;  // ms
    int ease = 0;                   // 0 직선 1 천천히 시작 2 천천히 끝 3 둘 다
    std::vector<AnimFx> fx;
  };
  std::unique_ptr<Gdiplus::Image> anim_base_;
  std::vector<AnimLayer> anim_layers_;
  ULONGLONG anim_t0_ = 0;
  double anim_end_ = 0.0;
  static constexpr UINT_PTR kAnimTimerId = 0x414E;  // 'AN'
  std::unique_ptr<Channel> cmd_;
  std::unique_ptr<Channel> main_;
  // 싱어용 화면(현재 + 다음 페이지). 관객 화면과 따로 뜨는 두 번째 창.
  std::unique_ptr<SingerWindow> singer_;
  // 슬라이드 위 동영상·음악·유튜브(WebView2). 발표 창과 같이 만들고 같이 없앤다.
  std::unique_ptr<MediaLayer> media_;
  MediaLayer::Media last_media_;  // key 가 비면 이 페이지엔 미디어가 없다
  // 그룹 배경 음악(소리 전용 두 번째 레이어). 같은 key 면 페이지·그룹이 바뀌어도 그대로 두고,
  // hold(자체 미디어 페이지)면 setBlack 으로 잠시 멈춘다. 처음부터 hold 면 띄우지 않고 기다린다.
  std::unique_ptr<MediaLayer> bgm_;
  MediaLayer::Media last_bgm_;   // key 가 비면 이 페이지엔 배경 음악이 없다
  bool last_bgm_hold_ = false;
  std::string bgm_key_;          // 지금 원하는 음악(아직 안 띄웠어도)
  bool bgm_hold_ = false;

  static PresentationChannel* s_;
  static constexpr wchar_t kClass[] = L"WorshipPresentation";
};
