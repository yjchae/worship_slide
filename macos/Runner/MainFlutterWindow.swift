import AVFoundation
import Cocoa
import FlutterMacOS
import Speech
import UniformTypeIdentifiers
import Vision
import WebKit

// ── 발표 창 ──────────────────────────────────────────────────────────────────

extension NSScreen {
  /// 해상도가 바뀌어도 그대로인 모니터 번호. NSScreen 객체는 화면 설정이 바뀌면 새로 만들어진다.
  var displayID: CGDirectDisplayID? {
    (deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value
  }

  static func with(displayID id: CGDirectDisplayID?) -> NSScreen? {
    guard let id = id else { return nil }
    return screens.first { $0.displayID == id }
  }

  /// 화면 설정(해상도·모니터 꽂기/빼기)이 바뀔 때 selector 를 부른다. 창이 닫힐 때 removeObserver.
  /// 프로젝터는 연결 직후 해상도를 다시 잡는 일이 흔한데, 그러면 창이 옛 크기로 남아 화면 밖으로
  /// 넘친다(가사가 구석에 걸쳐 보였다). 발표·싱어 창이 화면 설정이 바뀔 때 이걸로 다시 맞춘다.
  static func observeChanges(_ target: Any, _ selector: Selector) {
    NotificationCenter.default.addObserver(
      target, selector: selector,
      name: NSApplication.didChangeScreenParametersNotification, object: nil)
  }

  /// 전체화면 창을 그 모니터(id)의 지금 크기로. 모니터가 (잠깐) 없으면 그대로 둔다 — 프로젝터는
  /// 해상도를 다시 잡으며 잠깐 빠졌다 돌아오는 일이 흔하고, 돌아오면 다음 알림에서 맞춘다.
  static func refit(_ window: NSWindow?, toDisplay id: CGDirectDisplayID?) {
    guard let window = window, let screen = with(displayID: id), window.frame != screen.frame else { return }
    window.setFrame(screen.frame, display: true)
  }

  /// 이 화면 가운데 w x h 일반 창 자리(화면보다 크면 줄인다).
  func centeredFrame(width: CGFloat, height: CGFloat) -> NSRect {
    let base = visibleFrame
    let w = min(width, base.width), h = min(height, base.height)
    return NSRect(x: base.midX - w / 2, y: base.midY - h / 2, width: w, height: h)
  }
}

class PresentationWindowController: NSWindowController, NSWindowDelegate, WKNavigationDelegate {
  private var webView: WKWebView!
  private var keyMonitor: Any?
  /// 창이 닫힐 때 한 번 호출된다. 창 닫힘을 NotificationCenter 옵저버로 받으면 창마다 하나씩
  /// 쌓이고(제거를 안 함) 해제된 창 주소로 남아 다음 발표에서 오작동한다.
  var onClose: (() -> Void)?
  /// 미디어 레이어의 재생 위치 JSON(문자열 그대로). 발표 보기 재생바가 받는다.
  var onMediaState: ((String) -> Void)?
  convenience init() {
    let rect = NSRect(x: 0, y: 0, width: 1280, height: 720)
    let window = NSWindow(contentRect: rect, styleMask: [.titled, .resizable], backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false
    window.backgroundColor = .black
    // .stationary: 보조 모니터 Spaces 전환 때 창이 다시 합성되며 번쩍이는 것을 줄이는 시험(실기 미확인).
    window.collectionBehavior = [.fullScreenAuxiliary, .stationary]
    self.init(window: window)

    let config = WKWebViewConfiguration()
    config.preferences.setValue(true, forKey: "allowFileAccessFromFileURLs")
    webView = WKWebView(frame: window.contentView!.bounds, configuration: config)
    // 다시 그려지는 순간 흰 바탕이 비치지 않게 검정으로.
    webView.setValue(false, forKey: "drawsBackground")
    if #available(macOS 12.0, *) { webView.underPageBackgroundColor = .black }
    webView.autoresizingMask = [.width, .height]
    webView.navigationDelegate = self
    window.contentView!.addSubview(webView)
    window.delegate = self
    NSScreen.observeChanges(self, #selector(screensChanged))
  }

  /// 전체화면으로 띄운 모니터(해상도가 바뀌어도 그대로인 번호). 일반 창이면 nil.
  private var fullScreenDisplay: CGDirectDisplayID?

  @objc private func screensChanged() {
    #if DEBUG
    NSLog("[audience] screensChanged frame=\(String(describing: window?.frame)) display=\(String(describing: fullScreenDisplay))")
    #endif
    NSScreen.refit(window, toDisplay: fullScreenDisplay)
  }

  func windowWillClose(_ notification: Notification) {
    NotificationCenter.default.removeObserver(
      self, name: NSApplication.didChangeScreenParametersNotification, object: nil)
    if let monitor = keyMonitor {
      NSEvent.removeMonitor(monitor)
      keyMonitor = nil
    }
    // 페이드를 기다리지 않고 바로 끊는다 — 창이 사라졌는데 소리만 남으면 안 된다.
    if let view = mediaView { Self.stopMedia(view) }
    mediaView = nil
    mediaKey = nil
    if let view = bgmView { Self.stopMedia(view) }
    bgmView = nil
    bgmKey = nil
    onClose?()
  }

  func windowDidResize(_ notification: Notification) {
    layoutMedia()
  }

  func show(on screen: NSScreen? = nil) {
    place(on: screen)
    window?.makeKeyAndOrderFront(nil)
    watchKeys()
  }

  func watchKeys() {
    keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
      // 발표 창이 키 윈도우일 때만 여기서 처리한다. 메인 창의 키는 Flutter 로 그대로 넘긴다.
      // 닫기는 Ctrl+F4(118) 만 — ESC 는 잘못 눌러 발표가 꺼지는 일이 잦아서 삼킨다.
      // ⌃F4 는 macOS 기본 단축키(다음 창으로 포커스)라 시스템이 먼저 가져갈 수 있어 ⌘F4 도 받는다.
      guard event.window === self?.window else { return event }
      if event.keyCode == 118, !event.modifierFlags.isDisjoint(with: [.control, .command]) {
        self?.window?.close()
        return nil
      }
      if event.keyCode == 53 { return nil }
      return event
    }
  }

  /// 발표 중에 모니터를 바꿀 때도 쓴다. 키 포커스는 건드리지 않는다 — 발표 중에 옮기면서
  /// 포커스를 가져가면 메인 창의 넘기기 단축키가 멈춘다.
  func place(on screen: NSScreen?) {
    guard let window = self.window else { return }
    fullScreenDisplay = screen?.displayID
    if let screen = screen {
      // 보조 모니터: 전체화면
      // 레벨은 .normal — 항상 맨 위(.screenSaver)로 두면 다른 프로그램 창을 관객 모니터에 띄워도 그 아래에 깔렸다.
      window.styleMask = [.borderless]
      window.level = .normal
      window.setFrame(screen.frame, display: true)
    } else {
      // 기본 모니터만 있을 때: 1280x720 중앙 창
      window.styleMask = [.titled, .resizable]
      window.level = .normal
      let mainScreen = NSScreen.main ?? NSScreen.screens[0]
      window.setFrame(mainScreen.centeredFrame(width: 1280, height: 720), display: true)
    }
    window.orderFrontRegardless()
  }

  private var _isBlackout = false
  private var _lastData: [String: Any]? = nil
  // 발표자 보기에서 보내온 포인터. 슬라이드를 다시 그릴 때도 유지해야 해서 들고 있는다.
  private var _ptrMode = "off"
  private var _ptrX = 0.0
  private var _ptrY = 0.0
  private var _ptrSize = 100.0

  // 발표자 보기에서 지정한 확대 영역(슬라이드 기준 0~1). 슬라이드와 같은 비율이라
  // 크기 하나면 되고, 배율은 1/size 다.
  private var _zoomOn = false
  private var _zoomX = 0.0
  private var _zoomY = 0.0
  private var _zoomSize = 1.0

  func setZoom(on: Bool, x: Double, y: Double, size: Double) {
    _zoomOn = on; _zoomX = x; _zoomY = y; _zoomSize = max(size, 0.01)
    webView.evaluateJavaScript(zoomCall(), completionHandler: nil)
    // 배경 영상 페이지는 가사가 미디어 레이어에 있어서 레이어도 확대한다(다른 미디어 페이지엔 함수가 없다).
    mediaView?.evaluateJavaScript(zoomCall(), completionHandler: nil)
  }

  private func pointerCall() -> String {
    return "window.setPtr&&setPtr('\(_ptrMode)',\(_ptrX),\(_ptrY),\(_ptrSize))"
  }

  private func zoomCall() -> String {
    return "window.setZoom&&setZoom(\(_zoomOn),\(_zoomX),\(_zoomY),\(_zoomSize))"
  }

  func setPointer(mode: String, x: Double, y: Double, size: Double) {
    _ptrMode = mode; _ptrX = x; _ptrY = y; _ptrSize = size
    // 마우스가 움직일 때마다 페이지를 다시 로드하면 깜빡이므로 JS 로만 옮긴다.
    let js = pointerCall()
    webView.evaluateJavaScript(js, completionHandler: nil)
    mediaView?.evaluateJavaScript(js, completionHandler: nil)
  }

  /// 슬라이드 웹뷰에 마지막으로 올린 HTML(같으면 다시 안 읽는다).
  private var _loadedHTML: String?
  /// 지금 띄운 이미지 페이지의 바탕(배경 색·배경 그림). 이미지 페이지가 아니면 nil.
  /// 그 문서를 다 읽은 뒤(didFinish)에만 채운다 — 읽는 중엔 swapImage 가 없거나 옛 문서에서 돈다.
  private var _loadedImageShell: String?
  private var _pendingImageShell: (nav: WKNavigation?, shell: String)?

  /// 새로 읽은 문서가 다 읽히면 부를 효과 JS(`playAnim`).
  private var _pendingAnimJS: (nav: WKNavigation?, js: String)?

  /// Dart `SlidePageData.anim` → `playAnim(...)` JS 와 바탕 그림 data URI. 그림을 못 읽으면 nil(효과 없이).
  private func animCall(_ raw: Any?, final finalSrc: String) -> (js: String, base: String)? {
    guard let anim = raw as? [String: Any], let basePath = anim["base"] as? String,
          let base = dataURI(basePath), let layers = anim["layers"] as? [[String: Any]] else { return nil }
    var out: [[String: Any]] = []
    for layer in layers {
      guard let path = layer["path"] as? String, let src = dataURI(path) else { return nil }
      var l = layer
      l["src"] = src
      l.removeValue(forKey: "path")
      out.append(l)
    }
    let cfg: [String: Any] = ["base": base, "final": finalSrc, "layers": out]
    guard let json = try? JSONSerialization.data(withJSONObject: cfg),
          let text = String(data: json, encoding: .utf8) else { return nil }
    return ("window.playAnim&&playAnim(\(text))", base)
  }

  private func dataURI(_ path: String) -> String? {
    guard let bytes = try? Data(contentsOf: URL(fileURLWithPath: path)) else { return nil }
    let ext = (path as NSString).pathExtension.lowercased()
    let mime = ext == "jpg" || ext == "jpeg" ? "image/jpeg" : "image/png"
    return "data:\(mime);base64,\(bytes.base64EncodedString())"
  }

  private func load(_ html: String, imageShell: String? = nil) {
    _pendingAnimJS = nil
    _loadedHTML = html
    _loadedImageShell = nil
    let nav = webView.loadHTMLString(html, baseURL: nil)
    _pendingImageShell = imageShell.map { (nav, $0) }
  }

  // data: Dart의 SlidePageData.toJson() 결과 ([String:Any])
  func updatePage(data: [String: Any]) {
    _lastData = data
    // 배경 음악은 블랙아웃과 무관하다(꺼진 사이 그룹 밖으로 넘기면 그대로 따라간다).
    updateBgm(data["bgm"] as? [String: Any])
    if _isBlackout { return }
    let page = imagePage(data)
    let html = buildHTML(data: data, image: page)
    // 같은 HTML 이면 다시 읽지 않는다(다시 읽으면 번쩍인다). 확대·포인터는 HTML 이 아니라 JS 로 따로 오므로 영향 없고,
    // 블랙아웃 토글은 아래 _loadedHTML 을 직접 갱신한다. 미디어는 HTML 과 무관하게 늘 맞춘다.
    let skip = html == _loadedHTML
    #if DEBUG
    NSLog("[audience] updatePage skip=\(skip) len=\(html.count)")
    #endif
    if !skip {
      // 바탕이 같은 이미지 페이지끼리(PPT 애니메이션 단계·편집 페이지 단계)는 문서를 다시 읽지 않고 그림만 바꾼다.
      // 다시 읽으면 새 문서가 그림을 다 풀기 전에 한두 프레임 먼저 그려져(실측 5~23ms) 배경만 번쩍여 화면이 떨려 보였다.
      let anim = page?.src == nil ? nil : animCall(data["anim"], final: page!.src!)
      if let page = page, let src = page.src, page.shell == _loadedImageShell {
        _loadedHTML = html
        webView.evaluateJavaScript(anim?.js ?? "window.swapImage&&swapImage('\(src)')", completionHandler: nil)
      } else if let page = page, let anim = anim {
        // 문서를 새로 읽을 땐 바탕 그림으로 읽고 다 읽은 뒤 효과를 튼다(끝 그림이 먼저 번쩍이지 않게).
        let baseHTML = buildImageHTML(bgColor: page.bgColor, bgImageCSS: page.bgImageCSS, src: anim.base)
        load(baseHTML, imageShell: page.shell)
        _loadedHTML = html
        _pendingAnimJS = (_pendingImageShell?.nav, anim.js)
      } else {
        load(html, imageShell: page?.src == nil ? nil : page?.shell)
      }
    }
    updateMedia(data["media"] as? [String: Any])
  }

  // ── 미디어 레이어 ─────────────────────────────────────────────────────
  // 동영상·음악·유튜브는 슬라이드 WKWebView 위에 얹은 두 번째 WKWebView 에서 튼다.
  // 슬라이드는 페이지·디자인이 바뀔 때마다 HTML 을 통째로 다시 굽는데, 그때마다 재생이
  // 처음으로 돌아가면 안 되기 때문이다. 같은 key 면 레이어를 그대로 둔다.
  // 페이드는 레이어 페이지(Dart mediaPlayerHtml)의 JS 가 한다. 여기선 부르기만 한다.

  private var mediaView: WKWebView?
  private var mediaKey: String?
  private var mediaKind = ""
  private var mediaRect: [Double]?
  private var mediaFadeOut = 0.0
  private var mediaAspect = 16.0 / 9.0  // PPT 안 동영상 레터박스용 페이지 이미지 비율
  // 배경 영상(가사 뒤 반복 재생) 레이어에 지금 띄운 가사 PNG 를 바꾸는 JS. 같은 영상으로 페이지만
  // 넘어가면 레이어는 그대로 두고 이것만 다시 부른다(Dart SlideBackdrop).
  private var mediaOverlayJs: String?

  private func updateMedia(_ media: [String: Any]?) {
    let key = media?["key"] as? String
    if key == mediaKey {
      layoutMedia()
      if let js = media?["overlay_js"] as? String, js != mediaOverlayJs {
        mediaOverlayJs = js
        applyOverlay(js, attempt: 0)
      }
      return
    }
    retireMedia()
    guard let media = media, let key = key, let html = media["html"] as? String,
          let content = window?.contentView else { return }

    let config = WKWebViewConfiguration()
    config.mediaTypesRequiringUserActionForPlayback = []  // 소리 있는 자동 재생
    // 페이드 아웃 중인 옛 레이어도 위치를 보내므로 지금 레이어 것만 넘긴다.
    config.userContentController.add(MediaMessageProxy { [weak self] message in
      guard let self = self, message.webView === self.mediaView,
            let json = message.body as? String else { return }
      self.onMediaState?(json)
    }, name: "media")
    // 지금 확대·포인터 상태로 시작한다(배경 영상 레이어만 쓴다). 이후 바뀌면 setZoom·setPointer 가 넘긴다.
    config.userContentController.addUserScript(WKUserScript(
      source: "\(zoomCall());\(pointerCall());",
      injectionTime: .atDocumentEnd, forMainFrameOnly: true))
    let view = WKWebView(frame: .zero, configuration: config)
    // 투명 — 동영상이 페이드 아웃하면 아래 슬라이드가 비친다(그대로 겹쳐 넘어간다).
    view.setValue(false, forKey: "drawsBackground")
    content.addSubview(view, positioned: .above, relativeTo: webView)
    mediaView = view
    mediaKey = key
    mediaKind = media["kind"] as? String ?? ""
    mediaOverlayJs = media["overlay_js"] as? String  // 첫 가사 PNG 는 페이지 HTML 에 들어 있다
    mediaRect = (media["rect"] as? [NSNumber])?.map { $0.doubleValue }
    mediaFadeOut = (media["fade_out"] as? NSNumber)?.doubleValue ?? 0
    mediaAspect = 16.0 / 9.0
    if mediaRect != nil, let path = _lastData?["image_path"] as? String,
       let rep = NSImageRep(contentsOfFile: path), rep.pixelsHigh > 0 {
      mediaAspect = Double(rep.pixelsWide) / Double(rep.pixelsHigh)
    }
    layoutMedia()

    if mediaKind == "youtube" {
      // 유튜브는 출처(Referer) 없는 페이지에서 재생을 막는다(오류 153). file:// 도 출처가 없다.
      view.loadHTMLString(html, baseURL: URL(string: "https://localhost/"))
    } else {
      // 로컬 파일은 file:// 페이지여야 읽힌다. loadHTMLString(baseURL: nil) 은 못 읽는다.
      let url = FileManager.default.temporaryDirectory
        .appendingPathComponent("worship_media_\(UUID().uuidString).html")
      do {
        try html.write(to: url, atomically: true, encoding: .utf8)
        view.loadFileURL(url, allowingReadAccessTo: URL(fileURLWithPath: "/"))
      } catch {
        NSLog("[media] 임시 HTML 을 쓰지 못했습니다: \(error)")
      }
    }
  }

  // ── 그룹 배경 음악 레이어 ───────────────────────────────────────────────
  // 미디어 레이어와 따로 도는 소리 전용 WKWebView(1×1, 재생바 메시지 없음). 같은 key(음악·볼륨)면
  // 페이지·그룹이 바뀌어도 그대로 두고, hold(자체 미디어 페이지)면 setBlack 으로 잠시 멈췄다 이어 간다.
  // 처음부터 hold 면 띄우지 않고 기다린다(소리가 잠깐 났다 멈추지 않게). 블랙아웃은 건드리지 않는다.

  private var bgmView: WKWebView?
  private var bgmKey: String?  // 지금 페이지가 원하는 음악(아직 안 띄웠어도)
  private var bgmHold = false
  private var bgmFadeOut = 0.0

  private func updateBgm(_ bgm: [String: Any]?) {
    let key = bgm?["key"] as? String
    let hold = bgm?["hold"] as? Bool ?? false
    if key != bgmKey {
      retireBgm()
      bgmKey = key
      bgmHold = false
    }
    guard let bgm = bgm, key != nil else { return }
    if bgmView == nil {
      if !hold, let html = bgm["html"] as? String { startBgm(html, fadeOut: bgm["fade_out"]) }
      bgmHold = hold
      return
    }
    if hold != bgmHold {
      bgmHold = hold
      bgmView?.evaluateJavaScript("window.setBlack&&setBlack(\(hold))", completionHandler: nil)
    }
  }

  private func startBgm(_ html: String, fadeOut: Any?) {
    guard let content = window?.contentView else { return }
    let config = WKWebViewConfiguration()
    config.mediaTypesRequiringUserActionForPlayback = []
    let view = WKWebView(frame: NSRect(x: 0, y: 0, width: 1, height: 1), configuration: config)
    view.setValue(false, forKey: "drawsBackground")
    // 숨기면(isHidden) WebKit 이 재생을 멈출 수 있어 한 점짜리로 얹는다(음악 페이지와 같다).
    content.addSubview(view, positioned: .above, relativeTo: webView)
    bgmView = view
    bgmFadeOut = (fadeOut as? NSNumber)?.doubleValue ?? 0
    let url = FileManager.default.temporaryDirectory
      .appendingPathComponent("worship_media_\(UUID().uuidString).html")
    do {
      try html.write(to: url, atomically: true, encoding: .utf8)
      view.loadFileURL(url, allowingReadAccessTo: URL(fileURLWithPath: "/"))
    } catch {
      NSLog("[bgm] 임시 HTML 을 쓰지 못했습니다: \(error)")
    }
  }

  private func retireBgm() {
    guard let old = bgmView else { return }
    bgmView = nil
    old.evaluateJavaScript("window.fadeOut&&fadeOut()", completionHandler: nil)
    DispatchQueue.main.asyncAfter(deadline: .now() + bgmFadeOut + 0.2) {
      Self.stopMedia(old)
    }
  }

  /// 발표 보기 '배경 음악 멈춤/재생'. hold 중이면 레이어 페이지가 무시한다.
  func toggleBgm() {
    bgmView?.evaluateJavaScript("window.toggle&&toggle()", completionHandler: nil)
  }

  /// 가사 PNG 바꾸기. 레이어 페이지가 아직 읽히는 중이면(setOverlay 가 없어 false) 잠시 뒤 다시 부른다 —
  /// 그냥 버리면 다음 페이지로 넘길 때까지 첫 페이지 가사가 남는다. 그 사이 레이어·페이지가 바뀌면 그만둔다.
  private func applyOverlay(_ js: String, attempt: Int) {
    guard let view = mediaView else { return }
    view.evaluateJavaScript(js) { [weak self, weak view] result, _ in
      guard (result as? Bool) != true, attempt < 25, let self = self, let view = view,
            view === self.mediaView, self.mediaOverlayJs == js else { return }
      DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) {
        guard view === self.mediaView, self.mediaOverlayJs == js else { return }
        self.applyOverlay(js, attempt: attempt + 1)
      }
    }
  }

  /// 지금 레이어를 페이드 아웃시키고 다 줄어들면 치운다. 새 레이어는 바로 뜨므로 겹쳐 넘어간다.
  private func retireMedia() {
    guard let old = mediaView else { return }
    mediaView = nil
    mediaKey = nil
    old.evaluateJavaScript("window.fadeOut&&fadeOut()", completionHandler: nil)
    // 그 사이 창이 닫혀도(self 가 없어도) 치우도록 self 를 잡지 않는다.
    DispatchQueue.main.asyncAfter(deadline: .now() + mediaFadeOut + 0.2) {
      Self.stopMedia(old)
    }
  }

  private static func stopMedia(_ view: WKWebView) {
    let page = view.url
    // 빈 페이지로 바꿔 재생을 확실히 끊는다(뷰가 늦게 해제돼도 소리가 안 남는다).
    view.configuration.userContentController.removeScriptMessageHandler(forName: "media")
    view.loadHTMLString("", baseURL: nil)
    view.removeFromSuperview()
    if let url = page, url.isFileURL, url.lastPathComponent.hasPrefix("worship_media_") {
      try? FileManager.default.removeItem(at: url)
    }
  }

  private func layoutMedia() {
    guard let view = mediaView, let bounds = window?.contentView?.bounds else { return }
    if mediaKind == "audio" {
      // 소리만 — 화면엔 안 보이게 한 점짜리. 숨기면(isHidden) WebKit 이 재생을 멈출 수 있다.
      view.frame = NSRect(x: 0, y: 0, width: 1, height: 1)
      return
    }
    guard let r = mediaRect, r.count == 4 else { view.frame = bounds; return }
    // PPT 안 동영상: 슬라이드 좌표(0~1)를 레터박스 안쪽 사각형으로. 이미지 슬라이드가
    // object-fit:contain 이라 창 비율이 다르면 위아래(좌우)가 남는다.
    let aspect = mediaAspect
    let w = Double(bounds.width), h = Double(bounds.height)
    let sw = min(w, h * aspect), sh = sw / aspect
    let left = (w - sw) / 2, top = (h - sh) / 2
    // Cocoa 는 아래가 0 이다.
    view.frame = NSRect(
      x: left + r[0] * sw,
      y: h - (top + (r[1] + r[3]) * sh),
      width: r[2] * sw,
      height: r[3] * sh)
  }

  /// 발표 보기 미디어 버튼: 재생 중이면 페이드 아웃 후 멈춤, 멈춰 있으면 페이드 인.
  func toggleMedia() {
    mediaView?.evaluateJavaScript("window.toggle&&toggle()", completionHandler: nil)
  }

  func seekMedia(to seconds: Double) {
    guard seconds.isFinite else { return }
    mediaView?.evaluateJavaScript("window.seek&&seek(\(max(seconds, 0)))", completionHandler: nil)
  }

  func toggleBlackout() {
    _isBlackout = !_isBlackout
    if _isBlackout {
      let style = (_lastData?["style"] as? [String: Any]) ?? [:]
      let bgColor = style["background_color"] as? String ?? "#1b1b1b"
      let html = """
      <!DOCTYPE html><html><head><meta charset="utf-8">
      <style>*{margin:0;padding:0;}body{width:100vw;height:100vh;background:\(bgColor);}</style>
      </head><body></body></html>
      """
      load(html)
      mediaView?.evaluateJavaScript("window.setBlack&&setBlack(true)", completionHandler: nil)
    } else {
      if let d = _lastData {
        let page = imagePage(d)
        load(buildHTML(data: d, image: page), imageShell: page?.src == nil ? nil : page?.shell)
        // 꺼진 사이 페이지를 넘겼으면 새 미디어로 바뀐다. 같은 미디어면 멈춘 자리에서 다시.
        let media = d["media"] as? [String: Any]
        let same = (media?["key"] as? String) == mediaKey
        updateMedia(media)
        if same {
          mediaView?.evaluateJavaScript("window.setBlack&&setBlack(false)", completionHandler: nil)
        }
      }
    }
  }

  func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
    if webView === self.webView, let pending = _pendingImageShell, pending.nav === navigation {
      _loadedImageShell = pending.shell
      _pendingImageShell = nil
    }
    if webView === self.webView, let pending = _pendingAnimJS, pending.nav === navigation {
      _pendingAnimJS = nil
      webView.evaluateJavaScript(pending.js, completionHandler: nil)
    }
  }

  func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
    // 슬라이드 문서가 죽었으면 다음 페이지는 그림만 바꾸지 말고 통째로 읽는다.
    if webView === self.webView { _loadedHTML = nil; _loadedImageShell = nil }
  }

  // ── HTML 슬라이드 렌더링 ────────────────────────────────────────────────
  // Flutter _PreviewBox 좌표계: slideH=7.5, fontScale = h/(slideH*72) = h/540
  // CSS: font-size: calc(N / 540 * 100vh)

  private var customFontKey = ""
  private var customFontCSS = ""

  private func fontFaceCSS(family: String, files: [[String: Any]]) -> String {
    // 사용자가 추가한 폰트(FontLibrary): Dart 가 파일 경로와 굵기를 같이 보낸다.
    // 배경 이미지처럼 data URI 로 박는다 — WebKit 은 사용자 설치 폰트를 안 보여 줄 수 있다.
    if !files.isEmpty {
      // 페이지마다 HTML 을 새로 굽으므로 인코딩한 CSS 를 한 벌 기억해 둔다.
      // ponytail: 슬라이드 넘길 때마다 수 MB 를 WebKit 이 다시 파싱한다. 느리면 HTML 을 파일로 쓰고 loadFileURL 로.
      let key = family + files.map { ($0["path"] as? String) ?? "" }.joined(separator: "|")
      if key == customFontKey { return customFontCSS }
      customFontKey = key
      customFontCSS = files.compactMap { f -> String? in
        guard let path = f["path"] as? String,
              let data = try? Data(contentsOf: URL(fileURLWithPath: path)) else { return nil }
        let weight = (f["weight"] as? Int) ?? 400
        let format = path.lowercased().hasSuffix(".otf") ? "opentype" : "truetype"
        return "@font-face{font-family:'\(family)';src:url('data:font/\(format);base64,\(data.base64EncodedString())') format('\(format)');font-weight:\(weight);}\n"
      }.joined()
      return customFontCSS
    }
    let map: [String: [String]] = [
      "Pretendard":    ["Pretendard-Regular.ttf", "Pretendard-Bold.ttf"],
      "NanumGothic":   ["NanumGothic-Regular.ttf", "NanumGothic-Bold.ttf"],
      "NanumMyeongjo": ["NanumMyeongjo-Regular.ttf", "NanumMyeongjo-Bold.ttf"],
    ]
    guard let files = map[family],
          let resourceURL = Bundle.main.resourceURL else { return "" }
    let fontsURL = resourceURL
      .appendingPathComponent("flutter_assets")
      .appendingPathComponent("assets")
      .appendingPathComponent("fonts")
    var css = ""
    let weights = [400, 700]
    for (i, file) in files.enumerated() {
      let fileURL = fontsURL.appendingPathComponent(file)
      css += "@font-face{font-family:'\(family)';src:url('\(fileURL.absoluteString)');font-weight:\(weights[i]);}\n"
    }
    return css
  }

  private func backgroundImageCSS(path: String?) -> String {
    guard let path = path, !path.isEmpty,
          let data = try? Data(contentsOf: URL(fileURLWithPath: path)) else { return "" }
    let ext = (path as NSString).pathExtension.lowercased()
    let mime = ext == "png" ? "image/png" : "image/jpeg"
    let b64 = data.base64EncodedString()
    return "background-image:url('data:\(mime);base64,\(b64)');background-size:cover;background-position:center;"
  }

  // 외부 PPT에서 구운 페이지 이미지 한 장을 화면에 꽉 채워 보여준다.
  // 관객 화면 포인터 (발표자 보기에서 마우스를 움직이면 여기에 표시된다)
  static let pointerCSS = """
      html{overflow:hidden;}
      /* 슬라이드 내용은 이 안에. body 배경은 캔버스로 전파돼 transform 이 안 먹으므로
         배경 이미지도 여기에 둔다. #ptr 은 이 밖에 있어야 확대해도 커지지 않는다. */
      #stage{position:absolute;left:0;top:0;width:100%;height:100%;
             transform-origin:0 0;overflow:hidden;}
      #ptr{position:absolute;display:none;pointer-events:none;z-index:99;
           transform:translate(-50%,-50%);line-height:1;text-align:center;}
      #ptr.dot{border-radius:50%;
        background:radial-gradient(circle,rgba(255,64,64,.95) 0%,rgba(255,0,0,.55) 45%,rgba(255,0,0,0) 72%);}
  """
  static let pointerHTML = "<div id=\"ptr\"></div>"

  /// 편집 페이지 클릭 단계 효과 재생(기획 `planning/ppt-animation/plan.md`). Dart `SlidePageData.anim` 을 받아
  /// 바탕 그림 위에 움직이는 요소 층(슬라이드 전체 크기 투명 PNG)을 Web Animations 로 재생하고, 끝나면 단계 그림(final)으로 바꿔 끼운다.
  /// fx: fade / clip(wipe·barn·box·diamond·circle, 나머지는 fade 로) / move / scale / rot. 나타내기는 off → 제자리, 끝내기는 반대.
  static let animScript = """
    window.cancelAnim=function(){
      clearTimeout(window.__animTimer); window.__animTok=(window.__animTok||0)+1;
      var b=document.getElementById('animbox'); if(b) b.remove();
    };
    function __ease(e){
      if(!e) return 'linear';
      return e[0]&&e[1] ? 'ease-in-out' : e[0] ? 'ease-in' : e[1] ? 'ease-out' : 'linear';
    }
    function __pct(v){ return (v*100)+'%'; }
    function __poly(pts, evenodd){
      return 'polygon('+(evenodd?'evenodd,':'')+pts.map(function(q){return __pct(q[0])+' '+__pct(q[1]);}).join(',')+')';
    }
    function __rectPts(x0,y0,x1,y1){ return [[x0,y0],[x1,y0],[x1,y1],[x0,y1]]; }
    // 진행 p(0 = 안 보임, 1 = 다 보임)에서 요소 상자 r=[x,y,w,h](0~1) 안 보이는 몫. 모르는 모양 = null(fade 로).
    function __clip(shape, dir, r, p){
      var x=r[0], y=r[1], w=r[2], h=r[3], X=x+w, Y=y+h, cx=x+w/2, cy=y+h/2;
      var full=__rectPts(x,y,X,Y);
      if(shape==='wipe'){
        if(dir==='up') return __poly(__rectPts(x,Y-h*p,X,Y));
        if(dir==='left') return __poly(__rectPts(X-w*p,y,X,Y));
        if(dir==='right') return __poly(__rectPts(x,y,x+w*p,Y));
        return __poly(__rectPts(x,y,X,y+h*p));
      }
      if(shape==='barn'){
        var vert=(dir||'').indexOf('Vertical')>=0, inward=(dir||'').indexOf('in')===0;
        if(inward){
          var hole=vert?__rectPts(x+w*p/2,y-1,X-w*p/2,Y+1):__rectPts(x-1,y+h*p/2,X+1,Y-h*p/2);
          return __poly(full.concat(full.slice(0,1),hole,hole.slice(0,1)),true);
        }
        return __poly(vert?__rectPts(cx-w*p/2,y,cx+w*p/2,Y):__rectPts(x,cy-h*p/2,X,cy+h*p/2));
      }
      var ring=function(inner){ return __poly(full.concat(full.slice(0,1),inner,inner.slice(0,1)),true); };
      if(shape==='box'){
        if(dir==='in'){ var q=1-p; return ring(__rectPts(cx-w*q/2,cy-h*q/2,cx+w*q/2,cy+h*q/2)); }
        return __poly(__rectPts(cx-w*p/2,cy-h*p/2,cx+w*p/2,cy+h*p/2));
      }
      if(shape==='diamond'||shape==='circle'){
        var n=shape==='diamond'?4:36, k=dir==='in'?1-p:p, rx=(shape==='diamond'?w:w*0.7072)*k, ry=(shape==='diamond'?h:h*0.7072)*k, pts=[];
        for(var i=0;i<n;i++){ var a=Math.PI*2*i/n; pts.push([cx+rx*Math.sin(a),cy-ry*Math.cos(a)]); }
        return dir==='in' ? ring(pts) : __poly(pts);
      }
      return null;
    }
    // 효과 바깥 상태(off)와 제자리 상태의 CSS.
    function __states(fx, r){
      var off={opacity:1}, on={opacity:1}, tOff=[], fade=false;
      fx.forEach(function(f){
        var o=f.off;
        if(f.t==='fade') fade=true;
        else if(f.t==='clip'){
          var a=__clip(f.shape,f.dir,r,0), b=__clip(f.shape,f.dir,r,1);
          if(a){ off.clipPath=a; on.clipPath=b; } else fade=true;
        }
        else if(f.t==='move'&&o) tOff.unshift('translate('+__pct(o[0])+','+__pct(o[1])+')');
        else if(f.t==='rot'&&typeof o==='number') tOff.push('rotate('+o+'deg)');
        else if(f.t==='scale'&&o) tOff.push('scale('+Math.max(o[0],0.0001)+','+Math.max(o[1],0.0001)+')');
      });
      if(fade) off.opacity=0;
      if(tOff.length){ off.transform=tOff.join(' '); on.transform=tOff.map(function(t){
        return t.indexOf('translate')===0?'translate(0,0)':t.indexOf('rotate')===0?'rotate(0deg)':'scale(1,1)'; }).join(' '); }
      return {off:off, on:on};
    }
    window.playAnim=function(cfg){
      cancelAnim();
      var tok=window.__animTok;
      window.__swapSrc=cfg.final;
      var load=function(src){ var i=new Image(); i.src=src; return i; };
      var base=load(cfg.base), fin=load(cfg.final), layers=cfg.layers.map(function(l){ return load(l.src); });
      var all=[base,fin].concat(layers);
      Promise.all(all.map(function(i){ return i.decode().catch(function(){}); })).then(function(){
        if(window.__animTok!==tok||window.__swapSrc!==cfg.final) return;
        var st=document.getElementById('stage'), im=document.querySelector('#stage img');
        if(!st||!im) return;
        im.replaceWith(base);
        var rr=__rect(), box=document.createElement('div');
        box.id='animbox';
        box.style.cssText='position:absolute;pointer-events:none;left:'+__pct(rr.l)+';top:'+__pct(rr.t)+';width:'+__pct(rr.w)+';height:'+__pct(rr.h)+';';
        var end=0;
        cfg.layers.forEach(function(l,i){
          var a=l['in']||l.out, out=!l['in'], el=layers[i], r=l.rect;
          if(!a){ el.style.cssText='position:absolute;left:0;top:0;width:100%;height:100%;'; box.appendChild(el); return; }
          var s=__states(a.fx||[], r), d=Math.max(a.dur||0,1), t0=a.start||0;
          el.style.cssText='position:absolute;left:0;top:0;width:100%;height:100%;transform-origin:'+__pct(r[0]+r[2]/2)+' '+__pct(r[1]+r[3]/2)+';';
          el.animate(out?[s.on,s.off]:[s.off,s.on], {duration:d, delay:t0, fill:'both', easing:__ease(a.ease)});
          // 나타날 요소는 시작 전엔 안 보인다(PowerPoint 와 같게). 투명도 효과가 없을 때만 — 있으면 위 효과가 맡는다.
          if(!out && s.off.opacity!==0) el.animate([{visibility:'hidden'},{visibility:'visible'}], {duration:1, delay:t0, fill:'both'});
          if(out) el.animate([{visibility:'visible'},{visibility:'hidden'}], {duration:1, delay:t0+d, fill:'forwards'});
          end=Math.max(end,t0+d);
          box.appendChild(el);
        });
        st.appendChild(box);
        var z=window.__z; setZoom(z.on,z.x,z.y,z.s);
        window.__animTimer=setTimeout(function(){
          if(window.__animTok!==tok) return;
          var cur=document.querySelector('#stage img'); if(cur) cur.replaceWith(fin);
          box.remove();
        }, end+20);
      });
    };
  """

  private func pointerScript() -> String {
    return """
    window.__z={on:false,x:0,y:0,s:1};
    // 이미지 슬라이드는 object-fit:contain 이라 창 안에서 레터박스가 생긴다.
    // 슬라이드 좌표(0~1)를 창 좌표(0~1)로 옮기려면 이 사각형이 필요하다.
    function __rect(){
      var img=document.querySelector('#stage img'), r={l:0,t:0,w:1,h:1};
      if(img && img.naturalWidth && img.naturalHeight){
        var cw=window.innerWidth, ch=window.innerHeight;
        var k=Math.min(cw/img.naturalWidth, ch/img.naturalHeight);
        r.w=img.naturalWidth*k/cw; r.h=img.naturalHeight*k/ch;
        r.l=(1-r.w)/2; r.t=(1-r.h)/2;
      }
      return r;
    }
    // 확대 영역을 창 가운데에 비율 그대로 채운다. 확대가 꺼져 있으면 항등 변환.
    function __zoomFit(){
      var r=__rect(), z=window.__z;
      if(!z.on) return {k:1,cx:0.5,cy:0.5};
      var k=Math.min(1/(z.s*r.w), 1/(z.s*r.h));
      return {k:k, cx:r.l+(z.x+z.s/2)*r.w, cy:r.t+(z.y+z.s/2)*r.h};
    }
    window.setZoom=function(on,x,y,size){
      window.__z={on:on,x:x,y:y,s:size};
      var st=document.getElementById('stage');
      if(st){
        if(!on){ st.style.transform='none'; }
        else {
          var f=__zoomFit();
          st.style.transform='translate('+((0.5-f.k*f.cx)*100)+'vw,'
                            +((0.5-f.k*f.cy)*100)+'vh) scale('+f.k+')';
        }
      }
      if(window.__p) setPtr(window.__p[0],window.__p[1],window.__p[2],window.__p[3]);
    };
    window.setPtr=function(mode,x,y,size){
      window.__p=[mode,x,y,size];
      var e=document.getElementById('ptr'); if(!e) return;
      if(mode==='off'){ e.style.display='none'; return; }
      var r=__rect(), f=__zoomFit();
      // 위치만 확대를 따라가고 크기는 그대로 둔다(확대 배율만큼 커지면 화면을 덮는다).
      var px=r.l+x*r.w, py=r.t+y*r.h;
      px=0.5+f.k*(px-f.cx); py=0.5+f.k*(py-f.cy);
      e.className = mode;
      e.style.display='block';
      e.style.left=(px*100)+'%'; e.style.top=(py*100)+'%';
      if(mode==='hand'){
        e.style.width='auto'; e.style.height='auto';
        e.style.fontSize=size+'px'; e.textContent='\u{1F446}';
      } else {
        e.textContent=''; e.style.fontSize='0';
        e.style.width=size+'px'; e.style.height=size+'px';
      }
    };
    setPtr('\(_ptrMode)',\(_ptrX),\(_ptrY),\(_ptrSize));
    \(zoomCall());
    \(Self.animScript)
    // 같은 바탕의 다음 이미지 페이지: 새 그림을 다 푼 뒤에 바꿔 끼운다(그 사이엔 지금 그림 그대로).
    // 빠르게 넘기면 마지막 것만 끼운다.
    window.swapImage=function(src){
      if(window.cancelAnim) cancelAnim();
      window.__swapSrc=src;
      var n=new Image(); n.src=src;
      var put=function(){
        var im=document.querySelector('#stage img');
        if(!im || window.__swapSrc!==src) return;
        im.replaceWith(n);
        var z=window.__z; setZoom(z.on,z.x,z.y,z.s);
      };
      n.decode().then(put, put);
    };
    // data: URI 이미지는 이 스크립트가 도는 시점엔 아직 디코딩 전이라 naturalWidth 가 0 이다.
    // 레터박스 계산이 어긋나므로 로드가 끝나면 확대·포인터를 다시 적용한다.
    (function(){
      var im=document.querySelector('#stage img');
      if(im && !im.complete){
        im.addEventListener('load', function(){
          var z=window.__z; setZoom(z.on,z.x,z.y,z.s);
        });
      }
    })();
    """
  }

  /// 이미지 페이지의 바탕(배경 색·배경 그림 CSS)과 그림 data URI(못 읽으면 nil). 이미지 페이지가 아니면 nil.
  typealias ImagePage = (bgColor: String, bgImageCSS: String, src: String?, shell: String)

  private func imagePage(_ data: [String: Any]) -> ImagePage? {
    guard let imagePath = data["image_path"] as? String, !imagePath.isEmpty else { return nil }
    let style = (data["style"] as? [String: Any]) ?? [:]
    let bgColor = style["background_color"] as? String ?? "#1b1b1b"
    let bgImageCSS = backgroundImageCSS(path: style["background_image_path"] as? String)
    return (bgColor, bgImageCSS, dataURI(imagePath), bgColor + "|" + bgImageCSS)
  }

  // bgImageCSS: 원본 이미지가 슬라이드를 꽉 채우지 못할 때 남는 여백에 깔리는 배경.
  // PPTX 내보내기·미리보기와 같게 보이도록 여기서도 배경 이미지를 깐다.
  private func buildImageHTML(bgColor: String, bgImageCSS: String, src: String?) -> String {
    guard let src = src else {
      return """
      <!DOCTYPE html><html><head><meta charset="utf-8">
      <style>*{margin:0;padding:0;}
      body{width:100vw;height:100vh;background:\(bgColor);\(bgImageCSS)}</style>
      </head><body></body></html>
      """
    }
    // decoding=sync: 다른 페이지에서 첫 이미지 장으로 넘어갈 때(문서를 새로 읽음) 큰 그림을 WebKit 이 따로 풀어
    // 한두 프레임 배경만 보이지 않게 그리는 순간 푼다. 같은 바탕끼리는 swapImage 가 decode() 뒤에 바꾼다.
    return """
    <!DOCTYPE html><html><head><meta charset="utf-8">
    <style>
      *{margin:0;padding:0;}
      body{width:100vw;height:100vh;background:\(bgColor);overflow:hidden;position:relative;}
      #stage{\(bgImageCSS)}
      img{width:100%;height:100%;object-fit:contain;display:block;}
      \(Self.pointerCSS)
    </style></head><body>
      <div id="stage"><img decoding="sync" src="\(src)"></div>
      \(Self.pointerHTML)
      <script>\(pointerScript())</script>
    </body></html>
    """
  }

  /// [image] = 미리 읽어 둔 [imagePage] 결과(그림을 두 번 읽지 않게).
  private func buildHTML(data: [String: Any], image: ImagePage?) -> String {
    if let page = image {
      return buildImageHTML(bgColor: page.bgColor, bgImageCSS: page.bgImageCSS, src: page.src)
    }

    let mainText = escapeHtml((data["main_text"] as? String) ?? "")
    let englishText = escapeHtml((data["english_text"] as? String) ?? "")
    let extraText = escapeHtml((data["extra_text"] as? String) ?? "")
    let titleText = escapeHtml((data["title"] as? String) ?? "")
    let isBible = (data["is_bible"] as? Bool) ?? false
    let style = (data["style"] as? [String: Any]) ?? [:]

    let bgColor = style["background_color"] as? String ?? "#1b1b1b"
    let fontFamily = style["font_family"] as? String ?? "Pretendard"
    let bgImageCSS = backgroundImageCSS(path: style["background_image_path"] as? String)

    let fontSize = isBible
      ? ((style["bible_font_size"] as? Double) ?? 30)
      : ((style["font_size"] as? Double) ?? 30)

    let textColor = isBible
      ? (style["bible_text_color"] as? String ?? "#ffffff")
      : (style["text_color"] as? String ?? "#ffffff")

    let includeEnglish = (style["include_english_lyrics"] as? Bool) ?? true
    let englishColor = style["english_text_color"] as? String ?? "#fff176"
    // 설교 부제처럼 따로 정한 크기가 있으면 그 값, 없으면 본문의 0.8 배.
    let englishFontSize = (style["english_font_size"] as? Double)
      ?? ((style["font_size"] as? Double) ?? 30) * 0.8
    // 추가 보조 언어(셋째 줄). 크기는 Dart 가 본문 × 비율로 계산해 보낸다.
    let includeExtra = (style["include_extra_lyrics"] as? Bool) ?? true
    let extraColor = style["extra_text_color"] as? String ?? "#80deea"
    let extraFontSize = (style["extra_font_size"] as? Double) ?? fontSize * 0.7

    // 본문 상자는 크기가 고정이고, 미세 조정(text_offset_y)이 그 상자를 통째로
    // 위아래로 민다. 미리보기(Dart)·PPTX 와 같은 규칙이다.
    let rawOffsetY = isBible
      ? ((style["bible_text_offset_y"] as? Double) ?? 0)
      : ((style["text_offset_y"] as? Double) ?? 0)
    let bodyOffsetY = rawOffsetY.isNaN ? 0 : min(max(rawOffsetY, -2.0), 2.0)
    let bodyBoxTopPct  = (0.6 + bodyOffsetY) / 7.5 * 100
    let bodyBoxHeightPct = 5.4 / 7.5 * 100
    // 줄 간격 배율(1.0 = 그대로). 찬양과 성경이 따로다. 미리보기·PPTX 와 같은 범위.
    let rawLineSpacing =
      (style[isBible ? "bible_line_spacing" : "song_line_spacing"] as? Double) ?? 1.0
    let lineSpacing = rawLineSpacing.isNaN ? 1.0 : min(max(rawLineSpacing, 0.8), 2.0)
    let mainLineHeight = String(format: "%.4f", 1.25 * lineSpacing)
    let subLineHeight = String(format: "%.4f", 1.3 * lineSpacing)
    // 보조 블록 앞 틈. 찬양은 본문 글자 크기 × song_block_gap(미리보기·Windows·PPTX 와 같다), 성경은 0.4em 고정.
    // 넘쳐서 글자를 줄일 때 틈도 같이 줄도록 그 블록 글자 크기 기준 em 으로 바꿔 쓴다.
    let rawBlockGap = (style["song_block_gap"] as? Double) ?? 0.4
    let blockGap = rawBlockGap.isNaN ? 0.4 : min(max(rawBlockGap, 0), 2.0)
    func blockGapEm(_ size: Double) -> String {
      String(format: "%.4f", isBible ? 0.4 : blockGap * fontSize / max(size, 1))
    }

    let textPositionKey = isBible ? "bible_text_position" : "text_position"
    let justifyContent: String
    switch style[textPositionKey] as? String ?? "middle" {
    case "top": justifyContent = "flex-start"
    case "bottom": justifyContent = "flex-end"
    default: justifyContent = "center"
    }

    let textAlignKey = isBible ? "bible_text_align" : "lyrics_text_align"
    let textAlign: String
    switch style[textAlignKey] as? String ?? "center" {
    case "left": textAlign = "left"
    case "right": textAlign = "right"
    default: textAlign = "center"
    }

    let showTitleKey = isBible ? "show_bible_title" : "show_song_title"
    let showTitle = (style[showTitleKey] as? Bool ?? false) && !titleText.isEmpty
    let titleFontSizeKey = isBible ? "bible_title_font_size" : "title_font_size"
    let titleFontSize = (style[titleFontSizeKey] as? Double) ?? 14
    let titleColorKey = isBible ? "bible_title_text_color" : "title_text_color"
    let titleColor = style[titleColorKey] as? String ?? "#b3ffffff"

    let titleHPosKey = isBible ? "bible_title_horizontal_position" : "title_horizontal_position"
    let titleVPosKey = isBible ? "bible_title_vertical_position" : "title_vertical_position"
    let titleHPos = style[titleHPosKey] as? String ?? "right"
    let titleVPos = style[titleVPosKey] as? String ?? "bottom"

    // 제목도 본문과 같다. 기준선(상단/중단/하단)에서 미세 조정만큼 더 민다.
    // 화면 높이 = 슬라이드 7.5인치이므로 인치를 vh 로 바꿔 calc() 에 끼워 넣는다.
    // 부호는 연산자로 내보낸다("+ -3vh" 같은 모양을 피한다).
    let titleOffsetKey = isBible ? "bible_title_offset_y" : "title_offset_y"
    let rawTitleOffsetY = (style[titleOffsetKey] as? Double) ?? 0
    let titleOffsetY = rawTitleOffsetY.isNaN
      ? 0 : min(max(rawTitleOffsetY, -2.0), 2.0)
    let titleOffsetVh = String(format: "%.4fvh", abs(titleOffsetY / 7.5 * 100))
    let down = titleOffsetY >= 0
    // 아래로 밀면 top 은 커지고 bottom 은 작아진다.
    let titleShiftTop = "\(down ? "+" : "-") \(titleOffsetVh)"
    let titleShiftBottom = "\(down ? "-" : "+") \(titleOffsetVh)"

    let titleHorizCSS: String
    switch titleHPos {
    case "left": titleHorizCSS = "left:1.5%;text-align:left;"
    case "center": titleHorizCSS = "left:50%;transform:translateX(-50%);text-align:center;"
    default: titleHorizCSS = "right:1.5%;text-align:right;"
    }
    let titleVertCSS: String
    switch titleVPos {
    case "top": titleVertCSS = "top:calc(1.5% \(titleShiftTop));"
    case "middle":
      titleVertCSS = "top:50%;transform:translateY(calc(-50% \(titleShiftTop)));"
    default: titleVertCSS = "bottom:calc(1.5% \(titleShiftBottom));"
    }

    // 가운데+중단은 transform 이 겹친다(뒤에 오는 쪽이 앞을 덮는다). 한 번에 쓴다.
    let titlePositionCSS: String
    if titleHPos == "center" && titleVPos == "middle" {
      titlePositionCSS = "left:50%;top:50%;text-align:center;"
        + "transform:translate(-50%,calc(-50% \(titleShiftTop)));"
    } else {
      titlePositionCSS = "\(titleHorizCSS)\(titleVertCSS)"
    }

    // 성경만 절마다 블록으로 감싸 번호 밑으로 줄이 감기게 한다(내어쓰기). 찬양은 <br> 그대로.
    func linesHTML(_ t: String) -> String {
      isBible
        ? t.components(separatedBy: "\n").map { line -> String in
            guard let sp = line.firstIndex(of: " ") else { return "<div class=\"v\"><span class=\"t\">\(line.isEmpty ? "&nbsp;" : line)</span></div>" }
            return "<div class=\"v\"><span class=\"n\">\(line[..<sp])&nbsp;</span><span class=\"t\">\(line[line.index(after: sp)...])</span></div>"
          }.joined()
        : t.replacingOccurrences(of: "\n", with: "<br>")
    }
    let englishSection = (includeEnglish && !englishText.isEmpty) ? """
      <div class="english-text">\(linesHTML(englishText))</div>
    """ : ""

    let extraSection = (includeExtra && !extraText.isEmpty) ? """
      <div class="extra-text">\(linesHTML(extraText))</div>
    """ : ""

    let titleSection = showTitle ? """
      <div style="position:absolute;\(titlePositionCSS)
        color:\(titleColor);font-size:calc(\(titleFontSize)/540*100vh);
        max-width:96%;overflow:hidden;text-overflow:ellipsis;white-space:nowrap;">
        \(titleText)
      </div>
    """ : ""

    return """
    <!DOCTYPE html><html><head><meta charset="utf-8">
    <style>
      \(fontFaceCSS(family: fontFamily, files: (style["font_files"] as? [[String: Any]]) ?? []))
      *{margin:0;padding:0;box-sizing:border-box;}
      body{width:100vw;height:100vh;background:\(bgColor);position:relative;
           overflow:hidden;font-family:'\(fontFamily)',sans-serif;}
      #stage{\(bgImageCSS)}
      .body-box{position:absolute;left:\(isBible ? 2 : 5)%;width:\(isBible ? 96 : 90)%;
        top:\(String(format:"%.4f",bodyBoxTopPct))%;
        height:\(String(format:"%.4f",bodyBoxHeightPct))%;
        display:flex;flex-direction:column;
        justify-content:\(justifyContent);align-items:center;overflow:visible;}
      .main-text{color:\(textColor);font-size:calc(\(fontSize)/540*100vh);
        font-weight:700;line-height:\(mainLineHeight);text-align:\(textAlign);
        white-space:pre-wrap;word-break:keep-all;overflow-wrap:break-word;width:100%;}
      .english-text{color:\(englishColor);font-size:calc(\(englishFontSize)/540*100vh);
        font-weight:700;line-height:\(subLineHeight);text-align:\(textAlign);
        margin-top:\(blockGapEm(englishFontSize))em;white-space:pre-wrap;word-break:keep-all;overflow-wrap:break-word;width:100%;}
      .extra-text{color:\(extraColor);font-size:calc(\(extraFontSize)/540*100vh);
        font-weight:700;line-height:\(subLineHeight);text-align:\(textAlign);
        margin-top:\(blockGapEm(extraFontSize))em;white-space:pre-wrap;word-break:keep-all;overflow-wrap:break-word;width:100%;}
      .v{display:flex;}.v .n{flex:none;white-space:pre;}.v .t{flex:1;min-width:0;word-break:keep-all;overflow-wrap:break-word;}
      \(Self.pointerCSS)
    </style></head><body>
      <div id="stage">
        <div class="body-box">
          <div class="main-text">\(linesHTML(mainText))</div>
          \(englishSection)
          \(extraSection)
        </div>
        \(titleSection)
      </div>
      \(Self.pointerHTML)
    <script>
    \(pointerScript())
    requestAnimationFrame(function(){
      var box = document.querySelector('.body-box');
      if (!box) return;
      var boxH = box.offsetHeight;
      var totalH = 0;
      for (var i = 0; i < box.children.length; i++) {
        totalH += box.children[i].offsetHeight
          + parseFloat(getComputedStyle(box.children[i]).marginTop);
      }
      if (totalH <= boxH * 1.01) return;
      // 상자째 scale 하면 폭까지 줄어 좌우가 빈다 — 글자만 줄여 상자 폭으로 다시 감는다.
      var kids = Array.prototype.slice.call(box.children);
      var base = kids.map(function(k){ return parseFloat(getComputedStyle(k).fontSize); });
      var f = 1;
      for (var n = 0; n < 60 && totalH > boxH * 1.01; n++) {
        f *= 0.97;
        totalH = 0;
        kids.forEach(function(k, i){
          k.style.fontSize = (base[i] * f) + 'px';
          totalH += k.offsetHeight + parseFloat(getComputedStyle(k).marginTop);
        });
      }
    });
    </script>
    </body></html>
    """
  }

  private func escapeHtml(_ text: String) -> String { htmlEscape(text) }
}

// ── 싱어 화면 ────────────────────────────────────────────────────────────────
// 관객용 발표 창과 별도로 뜨는 두 번째 창. 싱어가 보기 쉽게 디자인(배경·폰트·위치)은
// 무시하고 "현재 페이지(크게) + 다음 페이지(작게)"를 고정 레이아웃으로 그린다.
// 일반 창으로 열리므로 원하는 모니터로 끌어 놓고 더블클릭(또는 F)으로 전체화면을 켠다.

class SingerWindowController: NSWindowController, NSWindowDelegate {
  private var webView: WKWebView!
  private var keyMonitor: Any?
  private var isFullScreen = false
  private var windowedFrame: NSRect?
  private var lastData: [String: Any] = [:]

  /// 사용자가 창을 닫았을 때 한 번 호출된다.
  var onClose: (() -> Void)?
  /// 싱어 화면에 포커스가 있을 때 누른 넘기기 키("next"/"prev")를 Dart 로 넘긴다.
  var onNavigate: ((String) -> Void)?

  convenience init() {
    let window = SingerWindow(
      contentRect: NSRect(x: 0, y: 0, width: 960, height: 600),
      styleMask: [.titled, .closable, .resizable, .miniaturizable],
      backing: .buffered,
      defer: false
    )
    window.title = "싱어 화면"
    window.isReleasedWhenClosed = false
    window.backgroundColor = NSColor(red: 0.05, green: 0.06, blue: 0.07, alpha: 1)
    window.collectionBehavior = [.fullScreenAuxiliary]
    self.init(window: window)

    // 더블클릭은 페이지 JS 가 알려 준다(WKWebView 는 마우스 이벤트를 내부에서 먼저 먹는다).
    let config = WKWebViewConfiguration()
    config.userContentController.add(
      SingerMessageProxy { [weak self] in self?.toggleFullScreen() }, name: "singer")
    webView = WKWebView(frame: window.contentView!.bounds, configuration: config)
    webView.autoresizingMask = [.width, .height]
    window.contentView!.addSubview(webView)
    window.delegate = self
    NSScreen.observeChanges(self, #selector(screensChanged))
  }

  private var fullScreenDisplay: CGDirectDisplayID?

  @objc private func screensChanged() {
    if isFullScreen { NSScreen.refit(window, toDisplay: fullScreenDisplay) }
  }

  func windowWillClose(_ notification: Notification) {
    NotificationCenter.default.removeObserver(
      self, name: NSApplication.didChangeScreenParametersNotification, object: nil)
    if let monitor = keyMonitor {
      NSEvent.removeMonitor(monitor)
      keyMonitor = nil
    }
    webView.configuration.userContentController.removeScriptMessageHandler(forName: "singer")
    onClose?()
  }

  /// screen 이 있으면 그 모니터 전체화면, 없으면 기준 모니터 가운데 일반 창.
  /// 키 포커스는 가져가지 않는다 — 메인 창에서 넘기기 단축키가 계속 먹어야 한다.
  func show(fullScreenOn screen: NSScreen?, near reference: NSScreen?) {
    guard let window = self.window else { return }
    let base = reference ?? NSScreen.main ?? NSScreen.screens[0]
    window.setFrame(base.centeredFrame(width: 960, height: 600), display: true)
    window.orderFrontRegardless()
    if let screen = screen { enterFullScreen(on: screen) }

    keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
      guard let self = self, event.window === self.window else { return event }
      switch event.keyCode {
      case 53:  // ESC: 전체화면 풀기만. 닫기는 Ctrl+F4(잘못 눌러 꺼지는 사고 방지)
        if self.isFullScreen { self.exitFullScreen() }
      case 118 where !event.modifierFlags.isDisjoint(with: [.control, .command]):  // ⌃/⌘F4
        self.window?.close()
      case 3:   // F
        self.toggleFullScreen()
      case 124, 125, 49, 121:  // → ↓ Space PageDown
        self.onNavigate?("next")
      case 123, 126, 116:      // ← ↑ PageUp
        self.onNavigate?("prev")
      default:
        return event
      }
      return nil
    }
  }

  func toggleFullScreen() {
    if isFullScreen { exitFullScreen() }
    else if let screen = window?.screen ?? NSScreen.main { enterFullScreen(on: screen) }
  }

  private func enterFullScreen(on screen: NSScreen) {
    guard let window = window, !isFullScreen else { return }
    windowedFrame = window.frame
    isFullScreen = true
    fullScreenDisplay = screen.displayID
    window.styleMask = [.borderless]
    window.level = .screenSaver
    window.setFrame(screen.frame, display: true)
  }

  /// 발표 중에 사용자가 고른 모니터로 옮긴다(그 모니터 전체화면).
  func moveFullScreen(to screen: NSScreen) {
    if isFullScreen, let id = screen.displayID, fullScreenDisplay == id { return }  // 이미 거기면 깜빡이지 않게
    exitFullScreen()
    enterFullScreen(on: screen)
  }

  private func exitFullScreen() {
    guard let window = window, isFullScreen else { return }
    isFullScreen = false
    window.styleMask = [.titled, .closable, .resizable, .miniaturizable]
    window.title = "싱어 화면"
    window.level = .normal
    // 일반 창일 때 있던 모니터가 빠졌으면(제목줄이 어느 화면에도 없으면) 메인 화면 가운데로.
    if let frame = windowedFrame, NSScreen.screens.contains(where: {
      $0.visibleFrame.contains(NSPoint(x: frame.midX, y: frame.maxY - 10))
    }) {
      window.setFrame(frame, display: true)
    } else if let base = NSScreen.main ?? NSScreen.screens.first {
      window.setFrame(base.centeredFrame(width: 960, height: 600), display: true)
    }
  }

  func update(data: [String: Any]) {
    lastData = data
    webView.loadHTMLString(buildHTML(), baseURL: nil)
  }

  // ── HTML ──────────────────────────────────────────────────────────────

  /// 코드 줄(`chord_lines`)을 JS 에 넣을 JSON 으로. 없으면 nil. Dart 는 '싱어 코드'가 꺼져 있으면 안 싣는다.
  private func chordLinesJSON(_ page: [String: Any]?) -> String? {
    guard let page = page, let lines = page["chord_lines"] as? [Any], !lines.isEmpty,
          JSONSerialization.isValidJSONObject(lines),
          let data = try? JSONSerialization.data(withJSONObject: lines),
          let json = String(data: data, encoding: .utf8) else { return nil }
    // <script> 안에 넣으므로 가사의 '</script>' 가 스크립트를 끝내지 않게.
    return json.replacingOccurrences(of: "</", with: "<\\/")
  }

  /// 송폼 칩(`form: ["V2","PC"]`). 현재 칸은 채움, 다음 칸은 테두리만(`.next`). 칸 좌상단에 얹고 클릭·글자 맞춤에 안 끼어든다.
  private func formChipsHTML(_ page: [String: Any]?) -> String {
    guard let labels = page?["form"] as? [Any] else { return "" }
    let chips = labels.compactMap { $0 as? String }.filter { !$0.isEmpty }
      .map { "<span>\(htmlEscape($0))</span>" }.joined()
    return chips.isEmpty ? "" : "<div class=\"form\">\(chips)</div>"
  }

  private func pageHTML(_ page: [String: Any]?, emptyLabel: String, chordSlot: String) -> String {
    guard let page = page else {
      return "<div class=\"placeholder\">\(emptyLabel)</div>"
    }
    if let path = page["image_path"] as? String, !path.isEmpty,
       let data = try? Data(contentsOf: URL(fileURLWithPath: path)) {
      let ext = (path as NSString).pathExtension.lowercased()
      let mime = ext == "jpg" || ext == "jpeg" ? "image/jpeg" : "image/png"
      // decoding=sync: 큰 그림은 WebKit 이 따로 풀어 문서를 다시 읽을 때 한두 프레임 빈 칸이 보인다 — 그리는 순간 풀게 한다.
      return "<img decoding=\"sync\" src=\"data:\(mime);base64,\(data.base64EncodedString())\">"
    }
    let sub = htmlEscape((page["english_text"] as? String) ?? "")
    let subHTML = sub.isEmpty ? "" : "<div class=\"sub\">\(sub)</div>"
    // 코드 악보: 줄은 스크립트가 chord_lines 로 채운다. 코드만 있는 페이지(관객 화면엔 빈 페이지)도 보인다.
    if chordLinesJSON(page) != nil {
      return "<div class=\"fit\"><div class=\"main\" id=\"chords-\(chordSlot)\"></div>\(subHTML)</div>"
    }
    if (page["is_blank"] as? Bool) ?? false {
      return "<div class=\"placeholder\">빈 화면</div>"
    }
    let main = htmlEscape((page["main_text"] as? String) ?? "")
    return "<div class=\"fit\"><div class=\"main\">\(main)</div>\(subHTML)</div>"
  }

  private func buildHTML() -> String {
    let current = lastData["current"] as? [String: Any]
    let next = lastData["next"] as? [String: Any]
    let pageNumber = (lastData["page_number"] as? Int) ?? 0
    let totalPages = (lastData["total_pages"] as? Int) ?? 0
    let blackout = (lastData["blackout"] as? Bool) ?? false
    let title = htmlEscape((current?["title"] as? String) ?? "")
    let nextTitle = htmlEscape((next?["title"] as? String) ?? "")
    // 다음 페이지가 다른 곡·말씀이면 그 제목을 같이 알려 준다.
    let nextLabel = (!nextTitle.isEmpty && nextTitle != title) ? "다음 · \(nextTitle)" : "다음"
    let badge = blackout ? "<span class=\"badge\">관객 화면 꺼짐</span>" : ""
    // 조를 바꿨을 때만 온다(중립색, 제목 바로 오른쪽 — 시계 경고색과 떨어뜨린다).
    let keyLabel = htmlEscape((current?["key_label"] as? String) ?? "")
    let keyBadge = keyLabel.isEmpty ? "" : "<span class=\"key\">\(keyLabel)</span>"
    let currentChords = chordLinesJSON(current) ?? "null"
    let nextChords = chordLinesJSON(next) ?? "null"
    let chordConfig = "{current:\(currentChords),next:\(nextChords)}"
    // 시계·경과 시간. 페이지를 다시 읽은 순간부터 JS 가 이어서 센다(Dart 는 매초 보내지 않는다).
    let clock = lastData["clock"] as? [String: Any]
    let clockShow = (clock?["show"] as? Bool) ?? false
    let clockRun = (clock?["running"] as? Bool) ?? false
    let clockMs = (clock?["elapsed_ms"] as? NSNumber)?.int64Value ?? 0
    let clockTarget = (clock?["target_ms"] as? NSNumber)?.int64Value ?? 0
    let clockConfig = "{show:\(clockShow),ms:\(clockMs),run:\(clockRun),target:\(clockTarget)}"

    return """
    <!DOCTYPE html><html><head><meta charset="utf-8">
    <style>
      *{margin:0;padding:0;box-sizing:border-box;}
      html,body{width:100vw;height:100vh;overflow:hidden;background:#0d0f12;color:#fff;
        font-family:-apple-system,'Apple SD Gothic Neo','Pretendard',sans-serif;}
      body{display:flex;flex-direction:column;padding:2.2vh 2.4vw;gap:1.6vh;}
      header{display:flex;align-items:center;gap:1.2vw;font-size:2.6vh;color:#9aa4b1;flex:none;}
      header .title{flex:0 1 auto;min-width:0;white-space:nowrap;overflow:hidden;text-overflow:ellipsis;font-weight:600;}
      header .grow{flex:1;}
      header .key{flex:none;font-size:2.2vh;font-weight:700;color:#8b95a2;border:1px solid #8b95a2;
        border-radius:999px;padding:.1em .7em;white-space:nowrap;}
      header .page{font-variant-numeric:tabular-nums;font-weight:700;color:#e6e9ee;}
      header .clock{font-variant-numeric:tabular-nums;font-weight:700;color:#c3cad4;white-space:nowrap;}
      .clock .warn{color:#ffb547;} .clock .over{color:#ff6b6b;}
      .badge{background:#e5484d;color:#fff;border-radius:999px;padding:.2em .8em;font-size:2.2vh;font-weight:700;}
      .label{font-size:2.3vh;color:#8b95a2;font-weight:600;flex:none;
        white-space:nowrap;overflow:hidden;text-overflow:ellipsis;
        border-top:1px solid #3a424d;padding-top:1.4vh;margin-top:.6vh;}
      .box{position:relative;border-radius:1.4vh;overflow:hidden;display:flex;
        align-items:center;justify-content:center;padding:2vh 3vw;min-height:0;}
      .current{flex:63;background:#1b2028;border:2px solid #5a6472;}
      .next{flex:37;background:#0f1215;border:1px solid #232930;}
      .fit{width:100%;max-height:100%;text-align:center;line-height:1.3;font-weight:700;}
      .main,.sub{white-space:pre;}
      .wrap .main,.wrap .sub{white-space:pre-wrap;word-break:keep-all;}
      .sub{color:#ffd54f;font-size:.78em;margin-top:.45em;}
      .next .main{color:#c3cad4;}
      .next .sub{color:#b8a25a;}
      .w{white-space:nowrap;}
      .seg{display:inline-block;text-align:left;}
      .seg .ch{display:block;font-size:.55em;line-height:1.15;color:#FFA94D;padding-right:.4em;white-space:pre;}
      .seg .ly{display:block;white-space:pre;}
      .cl.only{font-size:.55em;line-height:1.15;color:#FFA94D;}
      .next .seg .ch,.next .cl.only{color:#B07A40;}
      .form{position:absolute;left:1.2vh;top:1.2vh;display:flex;gap:4px;pointer-events:none;}
      .form span{font-size:max(1.8vh,12px);font-weight:700;line-height:1;padding:.35em .6em;border-radius:6px;
        color:#EDEDF0;background:rgba(147,165,204,.2);border:1px solid #4A5268;white-space:nowrap;}
      .next .form{transform-origin:left top;transform:scale(.75);}
      .next .form span{background:transparent;color:#9A9AA6;}
      .placeholder{color:#59626e;font-size:3.4vh;font-weight:600;}
      img{max-width:100%;max-height:100%;object-fit:contain;display:block;}
    </style></head><body>
      <header><span class="title">\(title)</span>\(keyBadge)<span class="grow"></span>\(badge)<span class="clock" id="clock"></span><span class="page">\(pageNumber) / \(totalPages)</span></header>
      <div class="box current">\(formChipsHTML(current))\(pageHTML(current, emptyLabel: "빈 화면", chordSlot: "current"))</div>
      <div class="label">\(nextLabel)</div>
      <div class="box next">\(formChipsHTML(next))\(pageHTML(next, emptyLabel: "마지막 페이지", chordSlot: "next"))</div>
    <script>
    // 코드 줄 {t, c:[[오프셋, 이름]...]} — 휴대폰 싱어 화면(singer_web_server.dart chordLine)과 같은 규칙.
    // 오프셋은 t 안 UTF-16 위치라 JS 문자열 그대로 자른다. 낱말(.w)은 줄바꿈하지 않는다.
    var CHORD_LINES=\(chordConfig);
    function el(tag, cls, text){ var e=document.createElement(tag); if(cls) e.className=cls;
      if(text!=null) e.textContent=text; return e; }
    function chordLine(l){
      var t=l.t||'', c=l.c||[], d=el('div','cl');
      if(!t){ d.className='cl only'; d.textContent=c.map(function(p){ return p[1]; }).join('  '); return d; }
      var at={};
      c.forEach(function(p){ var o=Math.max(0,Math.min(t.length,p[0])); (at[o]=at[o]||[]).push(p[1]); });
      var word=null, tgt=null;
      function newWord(){ word=el('span','w'); d.appendChild(word); }
      for(var i=0;i<=t.length;i++){
        if(at[i]){
          if(!word) newWord();
          var s=el('span','seg'); s.appendChild(el('span','ch',at[i].join(' ')));
          tgt=el('span','ly'); s.appendChild(tgt); word.appendChild(s);
        }
        if(i===t.length) break;
        var ch=t.charAt(i);
        if(ch===' ' && !at[i]){ word=null; tgt=null; d.appendChild(document.createTextNode(' ')); continue; }
        if(!word){ newWord(); tgt=null; }
        if(!tgt){ tgt=document.createTextNode(''); word.appendChild(tgt); }
        if(tgt.nodeType===3) tgt.appendData(ch); else tgt.textContent+=ch;
      }
      // 줄 끝 코드처럼 글 없는 조각도 가사 줄 높이를 갖게(폭 없는 공백).
      Array.prototype.forEach.call(d.querySelectorAll('.ly'),function(e){
        if(!e.textContent) e.textContent=String.fromCharCode(8203);
      });
      return d;
    }
    ['current','next'].forEach(function(k){
      var box=document.getElementById('chords-'+k), lines=CHORD_LINES[k];
      if(box && lines) lines.forEach(function(l){ box.appendChild(chordLine(l)); });
    });
    // 상자에 꼭 맞는 가장 큰 글자 크기를 찾는다(이분 탐색). 창 크기가 바뀌면 다시 맞춘다.
    function fitAll(){
      document.querySelectorAll('.box').forEach(function(box){
        var el=box.querySelector('.fit'); if(!el) return;
        var cs=getComputedStyle(box);
        var w=box.clientWidth-parseFloat(cs.paddingLeft)-parseFloat(cs.paddingRight);
        var h=box.clientHeight-parseFloat(cs.paddingTop)-parseFloat(cs.paddingBottom);
        function fit(){
          var lo=8, hi=Math.max(12, h*0.45);
          for(var i=0;i<18;i++){
            var mid=(lo+hi)/2; el.style.fontSize=mid+'px';
            if(el.scrollHeight<=h+1 && el.scrollWidth<=w+1) lo=mid; else hi=mid;
          }
          el.style.fontSize=lo+'px';
          return lo;
        }
        // 원본 줄 그대로(관객 화면과 줄 수가 같게) 맞추되, 긴 줄 때문에 글씨가 너무 작아지면
        // (창 높이의 3.5% 미만) 그때만 자동 줄바꿈을 허용한다 — 긴 성경 구절 같은 경우.
        el.classList.remove('wrap');
        if(fit() < window.innerHeight*0.035){ el.classList.add('wrap'); fit(); }
      });
    }
    fitAll(); window.addEventListener('resize', fitAll);
    document.addEventListener('dblclick', function(){
      window.webkit.messageHandlers.singer.postMessage('toggleFullScreen');
    });
    var CLOCK=\(clockConfig), loadedAt=Date.now();
    function two(n){ return (n<10?'0':'')+n; }
    function drawClock(){
      var box=document.getElementById('clock');
      if(!CLOCK.show){ box.textContent=''; return; }
      var ms=CLOCK.ms+(CLOCK.run?Date.now()-loadedAt:0), sec=Math.floor(ms/1000);
      var now=new Date(), h=now.getHours();
      var time=(h<12?'오전 ':'오후 ')+((h%12)||12)+':'+two(now.getMinutes());
      var cls=CLOCK.target>0 && ms>CLOCK.target ? 'over' : (CLOCK.target>0 && ms>=CLOCK.target*0.8 ? 'warn' : '');
      box.textContent=time+' · ';
      var e=document.createElement('span'); e.className=cls;
      e.textContent=two(Math.floor(sec/60))+':'+two(sec%60); box.appendChild(e);
      if(CLOCK.target>0) box.appendChild(document.createTextNode(' / '+two(Math.floor(CLOCK.target/60000))+':00'));
    }
    drawClock(); setInterval(drawClock,500);
    </script>
    </body></html>
    """
  }
}

/// borderless 창은 기본으로 키 윈도우가 못 되어 전체화면에서 ESC·화살표가 안 들어온다.
private class SingerWindow: NSWindow {
  override var canBecomeKey: Bool { true }
}

/// userContentController 는 핸들러를 강하게 잡으므로 컨트롤러를 직접 넣지 않고
/// 클로저만 든 얇은 객체를 넣는다(컨트롤러 ↔ 웹뷰 순환 참조 방지).
/// WKUserContentController 는 핸들러를 강하게 잡는다. 컨트롤러를 직접 넘기면 순환 참조라 클로저로 감싼다.
private class MediaMessageProxy: NSObject, WKScriptMessageHandler {
  private let onMessage: (WKScriptMessage) -> Void

  init(onMessage: @escaping (WKScriptMessage) -> Void) { self.onMessage = onMessage }

  func userContentController(
    _ controller: WKUserContentController, didReceive message: WKScriptMessage
  ) {
    onMessage(message)
  }
}

private class SingerMessageProxy: NSObject, WKScriptMessageHandler {
  private let onToggle: () -> Void

  init(onToggle: @escaping () -> Void) { self.onToggle = onToggle }

  func userContentController(
    _ controller: WKUserContentController, didReceive message: WKScriptMessage
  ) {
    onToggle()
  }
}

private func htmlEscape(_ text: String) -> String {
  text
    .replacingOccurrences(of: "&", with: "&amp;")
    .replacingOccurrences(of: "<", with: "&lt;")
    .replacingOccurrences(of: ">", with: "&gt;")
    .replacingOccurrences(of: "\"", with: "&quot;")
}

// ── MainFlutterWindow ─────────────────────────────────────────────────────

// ── 악보 가사 OCR (Vision) ───────────────────────────────────────────────────
//
// 오선·가사 줄 찾기는 Python(ppt_tool sheet --ocr-lines)이 하고, 잘라 낸 가사 줄
// 이미지 읽기만 여기서 한다. Tesseract 보다 손글씨풍 가사 글꼴을 훨씬 잘 읽는다.
// 한국어는 Vision 의 정확 모드 3번째 판(macOS 13 이상)부터 된다.

enum SheetTextRecognizer {
  static let languages = ["ko-KR", "en-US"]

  /// 이 Mac 의 Vision 이 한국어 가사를 읽을 수 있는지.
  static var isAvailable: Bool {
    guard #available(macOS 13.0, *) else { return false }
    let request = makeRequest()
    let supported = (try? request.supportedRecognitionLanguages()) ?? []
    return supported.contains("ko-KR")
  }

  @available(macOS 13.0, *)
  private static func makeRequest() -> VNRecognizeTextRequest {
    let request = VNRecognizeTextRequest()
    request.revision = VNRecognizeTextRequestRevision3
    request.recognitionLevel = .accurate
    request.recognitionLanguages = languages
    // 사전 교정: 실제 악보 사진에서 켠 쪽이 나았다(97% → 98%, '믿응'→'믿음' 등).
    // 줄 이미지는 Python 이 잘라 주므로 음절이 떨어져 있어도 낱말로 잘못 바꾸는 일은 못 봤다.
    request.usesLanguageCorrection = true
    return request
  }

  /// 이미지 경로마다 찾은 글 덩어리 목록. 좌표는 0~1, 위가 0 (Python 쪽 약속).
  static func recognize(paths: [String]) -> [String: [[String: Any]]] {
    guard #available(macOS 13.0, *) else { return [:] }
    var out: [String: [[String: Any]]] = [:]
    let lock = NSLock()
    DispatchQueue.concurrentPerform(iterations: paths.count) { index in
      let path = paths[index]
      let found = observations(at: path)
      lock.lock()
      out[path] = found
      lock.unlock()
    }
    return out
  }

  @available(macOS 13.0, *)
  private static func observations(at path: String) -> [[String: Any]] {
    let request = makeRequest()
    let handler = VNImageRequestHandler(url: URL(fileURLWithPath: path), options: [:])
    do {
      try handler.perform([request])
    } catch {
      NSLog("[sheet-ocr] %@: %@", path, error.localizedDescription)
      return []
    }
    return (request.results ?? []).compactMap { observation in
      guard let best = observation.topCandidates(1).first else { return nil }
      // Vision 좌표는 아래가 0 이라 뒤집는다.
      let box = observation.boundingBox
      return [
        "text": best.string,
        "confidence": Double(best.confidence),
        "x": Double(box.minX),
        "y": Double(1 - box.maxY),
        "w": Double(box.width),
        "h": Double(box.height),
      ]
    }
  }
}

// ── 성경 음성 검색 (Speech) ─────────────────────────────────────────────────
//
// 켜 두는 동안 마이크를 계속 듣는다. 말이 1.2초 끊기면 그 마디를 마무리해 `final` 로 넘기고
// 바로 새 요청으로 잇는다(서버 인식은 요청 하나가 약 1분이라 50초마다도 끊는다).
// 한국어 온디바이스 인식이 되는 Mac 이면 음성이 애플 서버로 나가지 않는다.

final class BibleSpeechListener {
  private let channel: FlutterMethodChannel
  private let recognizer = SFSpeechRecognizer(locale: Locale(identifier: "ko-KR"))
  private let engine = AVAudioEngine()
  private let lock = NSLock()
  private var request: SFSpeechAudioBufferRecognitionRequest?
  private var task: SFSpeechRecognitionTask?
  private var hints: [String] = []
  private var running = false
  private var silenceTimer: Timer?
  private var capTimer: Timer?
  private var lastText = ""
  private var startedAt = Date()
  // 요청이 시작하자마자 계속 실패하면(장치·권한 문제) 멈춘다.
  private var quickFailures = 0
  // 켜고 끌 때마다 올린다. 미뤄 둔 새 요청(restart)이 그 사이 껐다 켠 뒤에 또 돌지 않게.
  private var generation = 0

  init(channel: FlutterMethodChannel) {
    self.channel = channel
    // 입력 장치가 바뀌면(프로젝터·에어팟·USB 마이크를 꽂거나 뺌) 엔진이 멈추고 탭도 더는 소리를 안 준다.
    // 그대로 두면 '듣는 중' 으로 보이면서 아무것도 못 듣는다 → 새 장치로 다시 켠다.
    NotificationCenter.default.addObserver(
      forName: .AVAudioEngineConfigurationChange, object: engine, queue: .main
    ) { [weak self] _ in
      self?.reconnect()
    }
  }

  private func reconnect() {
    guard running else { return }
    if engine.isRunning { engine.stop() }
    do {
      try startEngine()
    } catch {
      NSLog("[voice] 입력 장치 바뀜, 다시 못 켬: %@", error.localizedDescription)
      stop()
      channel.invokeMethod("error", arguments: ["message": error.localizedDescription])
      return
    }
    // 들은 말이 있으면 넘기고 새 요청으로 잇는다(옛 요청은 옛 장치 형식이다).
    if !lastText.isEmpty {
      channel.invokeMethod("final", arguments: ["text": lastText])
    }
    quickFailures = 0
    generation += 1
    task?.cancel()
    restart()
  }

  func start(hints: [String], result: @escaping FlutterResult) {
    self.hints = hints
    if running { result(nil); return }
    SFSpeechRecognizer.requestAuthorization { status in
      DispatchQueue.main.async {
        guard status == .authorized else {
          result(FlutterError(code: "denied", message: "음성 인식 권한이 없습니다. 시스템 설정 > 개인정보 보호 및 보안 > 음성 인식에서 허용해 주세요.", details: nil))
          return
        }
        AVCaptureDevice.requestAccess(for: .audio) { granted in
          DispatchQueue.main.async {
            guard granted else {
              result(FlutterError(code: "denied", message: "마이크 권한이 없습니다. 시스템 설정 > 개인정보 보호 및 보안 > 마이크에서 허용해 주세요.", details: nil))
              return
            }
            guard let recognizer = self.recognizer, recognizer.isAvailable else {
              result(FlutterError(code: "unavailable", message: "이 Mac 에서 한국어 음성 인식을 쓸 수 없습니다.", details: nil))
              return
            }
            do {
              try self.startEngine()
            } catch {
              result(FlutterError(code: "audio", message: error.localizedDescription, details: nil))
              return
            }
            self.running = true
            self.quickFailures = 0
            self.generation += 1
            self.beginRequest()
            result(nil)
          }
        }
      }
    }
  }

  func stop() {
    running = false
    generation += 1
    silenceTimer?.invalidate()
    capTimer?.invalidate()
    task?.cancel()
    task = nil
    setRequest(nil)?.endAudio()
    if engine.isRunning { engine.stop() }
    engine.inputNode.removeTap(onBus: 0)
  }

  private func startEngine() throws {
    let input = engine.inputNode
    let format = input.outputFormat(forBus: 0)
    // 입력 장치가 없으면 0 이다. 그대로 installTap 하면 Swift 가 못 잡는 예외로 앱이 죽는다.
    guard format.sampleRate > 0, format.channelCount > 0 else {
      throw NSError(domain: "BibleSpeech", code: 1, userInfo: [
        NSLocalizedDescriptionKey: "마이크(소리 입력 장치)가 없습니다. 마이크를 연결하거나 시스템 설정 > 사운드 > 입력에서 골라 주세요.",
      ])
    }
    input.removeTap(onBus: 0)
    input.installTap(onBus: 0, bufferSize: 1024, format: format) { [weak self] buffer, _ in
      guard let self else { return }
      self.lock.lock()
      let request = self.request
      self.lock.unlock()
      request?.append(buffer)
    }
    engine.prepare()
    try engine.start()
  }

  /// 지금 요청을 바꾸고 옛 요청을 돌려준다. 오디오 탭(다른 스레드)이 같이 읽어서 잠근다.
  @discardableResult
  private func setRequest(_ new: SFSpeechAudioBufferRecognitionRequest?) -> SFSpeechAudioBufferRecognitionRequest? {
    lock.lock()
    defer { lock.unlock() }
    let old = request
    request = new
    return old
  }

  private func beginRequest() {
    guard running, let recognizer else { return }
    task?.cancel()
    let req = SFSpeechAudioBufferRecognitionRequest()
    req.shouldReportPartialResults = true
    req.contextualStrings = hints
    if recognizer.supportsOnDeviceRecognition { req.requiresOnDeviceRecognition = true }
    setRequest(req)
    lastText = ""
    startedAt = Date()
    var delivered = false
    capTimer?.invalidate()
    capTimer = Timer.scheduledTimer(withTimeInterval: 50, repeats: false) { [weak self] _ in
      guard let self, self.isCurrent(req) else { return }
      req.endAudio()
    }
    task = recognizer.recognitionTask(with: req) { [weak self] res, err in
      DispatchQueue.main.async {
        guard let self, self.running, self.isCurrent(req) else { return }
        if let res {
          let text = res.bestTranscription.formattedString
          if res.isFinal {
            if !delivered, !text.isEmpty {
              delivered = true
              self.channel.invokeMethod("final", arguments: ["text": text])
            }
            self.quickFailures = 0
            self.restart()
            return
          }
          if text != self.lastText {
            self.lastText = text
            self.channel.invokeMethod("partial", arguments: ["text": text])
            self.armSilence(req)
          }
        } else if let err {
          // 말이 없었거나 시간 제한 — 들은 말이 있으면 넘기고 새 요청으로 잇는다.
          if !delivered, !self.lastText.isEmpty {
            delivered = true
            self.channel.invokeMethod("final", arguments: ["text": self.lastText])
          }
          if Date().timeIntervalSince(self.startedAt) < 1 {
            self.quickFailures += 1
          } else {
            self.quickFailures = 0
          }
          if self.quickFailures >= 5 {
            NSLog("[voice] %@", err.localizedDescription)
            self.stop()
            self.channel.invokeMethod("error", arguments: ["message": err.localizedDescription])
            return
          }
          self.restart()
        }
      }
    }
  }

  private func isCurrent(_ req: SFSpeechAudioBufferRecognitionRequest) -> Bool {
    lock.lock()
    defer { lock.unlock() }
    return request === req
  }

  private func armSilence(_ req: SFSpeechAudioBufferRecognitionRequest) {
    silenceTimer?.invalidate()
    silenceTimer = Timer.scheduledTimer(withTimeInterval: 1.2, repeats: false) { [weak self] _ in
      guard let self, self.isCurrent(req) else { return }
      req.endAudio()
    }
  }

  private func restart() {
    silenceTimer?.invalidate()
    task = nil
    setRequest(nil)
    // 빨리 실패하면 잠깐 쉬었다 잇는다(같은 오류로 바쁘게 돌지 않게).
    let delay = quickFailures > 0 ? 0.5 : 0
    let gen = generation
    DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
      guard let self, self.generation == gen else { return }
      self.beginRequest()
    }
  }
}

class MainFlutterWindow: NSWindow {
  private var presentationController: PresentationWindowController?
  private var singerController: SingerWindowController?
  private var mainPresentationChannel: FlutterMethodChannel?
  private var speechListener: BibleSpeechListener?

  override func awakeFromNib() {
    let flutterViewController = FlutterViewController()
    let windowFrame = self.frame
    self.contentViewController = flutterViewController
    self.setFrame(windowFrame, display: true)
    // 작은 화면에서도 준비·발표 도구를 사용할 수 있도록 창 크기를 제한한다.
    self.minSize = NSSize(width: 800, height: 600)
    if self.frame.size.width < self.minSize.width || self.frame.size.height < self.minSize.height {
      self.setContentSize(self.minSize)
      self.center()
    }

    RegisterGeneratedPlugins(registry: flutterViewController)

    // ── 저장 다이얼로그 채널 ──────────────────────────────────────────────
    let savePanelChannel = FlutterMethodChannel(
      name: "worship_slides/save_panel",
      binaryMessenger: flutterViewController.engine.binaryMessenger)
    savePanelChannel.setMethodCallHandler { [weak self] call, result in
      guard call.method == "showPptxSavePanel" else { result(FlutterMethodNotImplemented); return }
      let arguments = call.arguments as? [String: Any]
      let panel = NSSavePanel()
      panel.title = arguments?["title"] as? String ?? "Save PPTX"
      let ext = arguments?["extension"] as? String ?? "pptx"
      panel.nameFieldStringValue = arguments?["fileName"] as? String ?? "worship_slides.\(ext)"
      panel.allowedContentTypes = [UTType(filenameExtension: ext) ?? .data]
      panel.allowsOtherFileTypes = false
      panel.isExtensionHidden = false
      panel.canCreateDirectories = true
      let finish: (NSApplication.ModalResponse) -> Void = { response in
        guard response == .OK, let url = panel.url else { result(nil); return }
        if url.pathExtension.lowercased() == ext { result(url.path); return }
        result(url.deletingPathExtension().appendingPathExtension(ext).path)
      }
      if let window = self { panel.beginSheetModal(for: window, completionHandler: finish) }
      else { finish(panel.runModal()) }
    }

    // ── 발표 채널 ─────────────────────────────────────────────────────────
    let messenger = flutterViewController.engine.binaryMessenger

    // ── 악보 OCR 채널 ─────────────────────────────────────────────────────
    let ocrChannel = FlutterMethodChannel(name: "worship_slides/ocr", binaryMessenger: messenger)
    ocrChannel.setMethodCallHandler { call, result in
      switch call.method {
      case "isAvailable":
        result(SheetTextRecognizer.isAvailable)
      case "recognize":
        let paths = (call.arguments as? [String: Any])?["paths"] as? [String] ?? []
        // 줄 수십 장을 읽는 데 몇 초 걸린다. 메인 스레드를 막지 않게 뒤에서 읽는다.
        DispatchQueue.global(qos: .userInitiated).async {
          let found = SheetTextRecognizer.recognize(paths: paths)
          DispatchQueue.main.async { result(found) }
        }
      case "clipboardImage":
        // 클립보드는 앱이 직접 읽는다. ppt_tool(Pillow → osascript)이 읽으면 macOS 의 붙여넣기 허용 창이
        // 화면에 안 뜬 채 멈춘다. 복사한 파일이면 그 경로, 그림이면 임시 PNG 경로, 없으면 nil.
        let board = NSPasteboard.general
        let suffixes: Set<String> = ["png", "jpg", "jpeg", "bmp", "tif", "tiff", "pdf"]
        if let urls = board.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL],
           let url = urls.first(where: { suffixes.contains($0.pathExtension.lowercased()) }) {
          result(url.path)
        } else if let image = NSImage(pasteboard: board),
                  let tiff = image.tiffRepresentation,
                  let png = NSBitmapImageRep(data: tiff)?.representation(using: .png, properties: [:]) {
          let url = FileManager.default.temporaryDirectory.appendingPathComponent("worship_sheet_clipboard.png")
          do {
            try png.write(to: url)
            result(url.path)
          } catch {
            result(nil)
          }
        } else {
          result(nil)
        }
      default:
        result(FlutterMethodNotImplemented)
      }
    }
    // ── 성경 음성 검색 채널 ───────────────────────────────────────────────
    let speechChannel = FlutterMethodChannel(name: "worship_slides/speech", binaryMessenger: messenger)
    let speech = BibleSpeechListener(channel: speechChannel)
    speechListener = speech
    speechChannel.setMethodCallHandler { call, result in
      switch call.method {
      case "start":
        let hints = (call.arguments as? [String: Any])?["hints"] as? [String] ?? []
        speech.start(hints: hints, result: result)
      case "stop":
        speech.stop()
        result(nil)
      default:
        result(FlutterMethodNotImplemented)
      }
    }

    mainPresentationChannel = FlutterMethodChannel(
      name: "worship_slides/presentation_main", binaryMessenger: messenger)

    let presentationChannel = FlutterMethodChannel(
      name: "worship_slides/presentation", binaryMessenger: messenger)

    presentationChannel.setMethodCallHandler { [weak self] call, result in
      guard let self = self else { return }
      // Dart 가 Map 으로 보냄 (FlutterStandardMessageCodec)
      let data = call.arguments as? [String: Any]
      // 사용자가 고른 모니터(NSScreen.screens 순서). -1·범위 밖이면 자동.
      let chosen: NSScreen? = {
        guard let i = data?["screen"] as? Int, i >= 0, i < NSScreen.screens.count else { return nil }
        return NSScreen.screens[i]
      }()

      switch call.method {
      case "getScreens":
        result(NSScreen.screens.map { screen -> [String: Any] in
          [
            "name": screen.localizedName,
            "width": Int(screen.frame.width),
            "height": Int(screen.frame.height),
            "main": screen == self.screen,
          ]
        })

      case "openWindow":
        if let ctrl = self.presentationController {
          // 이미 열려 있으면 고른 모니터로 옮기기만 한다.
          if let screen = chosen { ctrl.place(on: screen) }
          else { ctrl.window?.makeKeyAndOrderFront(nil) }
        } else {
          let ctrl = PresentationWindowController()
          ctrl.onClose = { [weak self] in
            self?.presentationController = nil
            self?.mainPresentationChannel?.invokeMethod("presentationClosed", arguments: nil)
          }
          ctrl.onMediaState = { [weak self] json in
            self?.mainPresentationChannel?.invokeMethod("mediaState", arguments: json)
          }
          self.presentationController = ctrl
          let screens = NSScreen.screens
          ctrl.show(on: chosen ?? (screens.count > 1 ? screens[1] : nil))
        }
        if let d = data { self.presentationController?.updatePage(data: d) }
        result(nil)

      case "updatePage":
        if let d = data { self.presentationController?.updatePage(data: d) }
        result(nil)

      case "zoom":
        if let d = data {
          self.presentationController?.setZoom(
            on: d["on"] as? Bool ?? false,
            x: d["x"] as? Double ?? 0,
            y: d["y"] as? Double ?? 0,
            size: d["size"] as? Double ?? 1)
        }
        result(nil)

      case "pointer":
        if let d = data {
          self.presentationController?.setPointer(
            mode: d["mode"] as? String ?? "off",
            x: d["x"] as? Double ?? 0,
            y: d["y"] as? Double ?? 0,
            size: d["size"] as? Double ?? 100)
        }
        result(nil)

      case "blackout":
        self.presentationController?.toggleBlackout()
        result(nil)

      case "mediaToggle":
        self.presentationController?.toggleMedia()
        result(nil)

      case "bgmToggle":
        self.presentationController?.toggleBgm()
        result(nil)

      case "mediaSeek":
        self.presentationController?.seekMedia(to: (data?["t"] as? NSNumber)?.doubleValue ?? 0)
        result(nil)

      case "closeWindow":
        self.presentationController?.window?.close()
        self.presentationController = nil
        result(nil)

      case "openSingerWindow":
        if let ctrl = self.singerController {
          if let screen = chosen { ctrl.moveFullScreen(to: screen) }
          else { ctrl.window?.orderFrontRegardless() }
        } else {
          let ctrl = SingerWindowController()
          ctrl.onClose = { [weak self] in
            self?.singerController = nil
            self?.mainPresentationChannel?.invokeMethod("singerClosed", arguments: nil)
          }
          ctrl.onNavigate = { [weak self] direction in
            self?.mainPresentationChannel?.invokeMethod("singerKey", arguments: direction)
          }
          self.singerController = ctrl
          // 고른 모니터가 없으면: 관객 화면도 메인 창 모니터도 아닌 모니터에 전체화면으로.
          // 그런 모니터도 없으면 메인 창 옆에 일반 창으로 띄우고 사용자가 원하는 모니터로 옮긴다.
          let taken = [self.screen, self.presentationController?.window?.screen]
          let free = NSScreen.screens.first { !taken.contains($0) }
          ctrl.show(fullScreenOn: chosen ?? free, near: self.screen)
        }
        if let d = data { self.singerController?.update(data: d) }
        result(nil)

      case "updateSinger":
        if let d = data { self.singerController?.update(data: d) }
        result(nil)

      case "closeSingerWindow":
        // close() 가 windowWillClose → onClose 를 부르면 Dart 에 singerClosed 가 한 번
        // 더 가지만, Dart 쪽은 이미 닫힌 상태라 아무 일도 안 한다.
        self.singerController?.window?.close()
        self.singerController = nil
        result(nil)

      case "videoThumbnail":
        // 배경 영상 모음 썸네일. 1초 지점(짧으면 첫 화면) 한 장을 PNG 로 쓴다.
        guard let path = data?["path"] as? String, let out = data?["out"] as? String else {
          result(false)
          return
        }
        DispatchQueue.global(qos: .userInitiated).async {
          let gen = AVAssetImageGenerator(asset: AVURLAsset(url: URL(fileURLWithPath: path)))
          gen.appliesPreferredTrackTransform = true
          gen.maximumSize = CGSize(width: 384, height: 216)
          let frame = (try? gen.copyCGImage(at: CMTime(seconds: 1, preferredTimescale: 600), actualTime: nil))
            ?? (try? gen.copyCGImage(at: .zero, actualTime: nil))
          var ok = false
          if let cg = frame,
             let png = NSBitmapImageRep(cgImage: cg).representation(using: .png, properties: [:]) {
            ok = (try? png.write(to: URL(fileURLWithPath: out))) != nil
          }
          DispatchQueue.main.async { result(ok) }
        }

      default:
        result(FlutterMethodNotImplemented)
      }
    }

    super.awakeFromNib()
  }
}
