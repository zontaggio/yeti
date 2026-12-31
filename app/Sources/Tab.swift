import AppKit
import WebKit

/// Waits for a page to answer, but never for ever: one hung site must not stop the others from sleeping.
func within<T>(_ seconds: Double = 5, _ ask: (@escaping (T?) -> Void) -> Void) async -> T? {
  await withCheckedContinuation { c in
    var done = false
    let answer = { (v: T?) in if !done { done = true; c.resume(returning: v) } }
    ask(answer)
    DispatchQueue.main.asyncAfter(deadline: .now() + seconds) { answer(nil) }
  }
}

/// A tab is a small record. The page (`web`) exists only while it is needed.
final class Tab: NSObject {
  let id: UUID
  var title: String, url: URL?
  var home: URL?            // set = pinned; the address a pin goes back to
  var stashed = false       // resting on ice
  var seen = Date()
  var group: Group?
  weak var opener: Tab?
  var jar: WKWebsiteDataStore?       // an agent's own cookies; nil for the person's
  var handed = false                 // to the person, who was asked to do something in it
  var alone: Bool { jar != nil && !handed && group?.agent != nil } // an agent is at work: nobody is there to answer a dialog
  var frames: [WKFrameInfo] = [], said: [String] = []  // what an agent needs to know of its page
  var popup = false         // made by window.open, so it may still talk to its opener
  unowned let app: Browser

  private(set) var web: WKWebView?
  private var state: Data?, session: Data?, reading: String?
  private var watch: [NSKeyValueObservation] = []
  private var curtain: NSImageView?
  private var sleeping = false, crashes: [Date] = []
  var typed = false, fromForm = false, downloads = 0
  private(set) var failure: String?  // why the page did not open
  private var emptyPage: WKNavigation?   // the one we load under that message

  var pinned: Bool { home != nil }
  var awake: Bool { web != nil }
  var host: String { url?.scheme == Extensions.scheme ? app.extensions.name(of: url?.host()) ?? "extension" : Links.host(url) }
  var name: String { title.isEmpty ? (host.isEmpty ? "New tab" : host) : title }
  /// The picture taken when the page went to sleep.
  var still: NSImage? { awake ? nil : NSImage(contentsOf: picture) }
  private var picture: URL { app.store.pictures.appending(path: id.uuidString + ".jpg") }

  init(_ app: Browser, url: URL?, title: String = "", id: UUID = UUID()) { self.app = app; self.url = url; self.title = title; self.id = id }
  convenience init(_ app: Browser, saved s: SavedTab) {
    self.init(app, url: s.url, title: s.title, id: s.id)
    home = s.home; stashed = s.stashed; seen = s.seen; state = s.state
  }
  var saved: SavedTab { SavedTab(id: id, title: title, url: url, home: home, stashed: stashed, seen: seen, state: state ?? (web?.interactionState as? Data), group: group?.id) }

  // MARK: page life

  /// `config` comes from WebKit when a page opens a window; otherwise we make our own.
  @discardableResult
  func wake(_ config: WKWebViewConfiguration? = nil) -> WKWebView {
    if let web { return web }
    let w = Page(frame: app.pageBounds, configuration: config ?? app.extensions.configuration(for: url) ?? app.engine.configuration(jar))
    w.tab = self
    w.navigationDelegate = self; w.uiDelegate = self
    w.allowsBackForwardNavigationGestures = true
    w.isInspectable = true
    w.autoresizingMask = [.width, .height]
    web = w; typed = false
    watch = [
      w.observe(\.title) { [weak self] w, _ in self?.changed { if let t = w.title, !t.isEmpty { $0.title = t; if let u = $0.url, $0.failure == nil { $0.app.store.retitle(u, t) } } } },
      w.observe(\.url) { [weak self] w, _ in self?.changed { if let u = w.url { $0.url = u } } },
      w.observe(\.isLoading) { [weak self] _, _ in self?.changed { _ in } },
      w.observe(\.canGoBack) { [weak self] _, _ in self?.changed { _ in } },
      w.observe(\.themeColor) { [weak self] _, _ in self?.app.retint() },
      w.observe(\.underPageBackgroundColor) { [weak self] _, _ in self?.app.retint() },
    ]
    app.livePagesChanged()
    if config != nil { return w }
    if let state {
      if let img = (try? Data(contentsOf: picture)).flatMap(NSImage.init(data:)) { drawCurtain(img, on: w) }
      try? FileManager.default.removeItem(at: picture)
      let go = { [weak self, weak w] in
        guard let self, let w, self.web === w else { return }
        w.interactionState = state
        // A state WebKit no longer accepts must not leave a blank page.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { if self.web === w, w.url == nil, !w.isLoading, let u = self.url { w.load(URLRequest(url: u)) } }
      }
      // sessionStorage goes back before the page runs, or checkouts and some sign-ins start over.
      if let session { w.restoreData(session) { _ in go() } } else { go() }
      session = nil
    } else if let url { w.load(URLRequest(url: url)) }
    return w
  }

  func go(_ u: URL) {
    url = u; title = ""; state = nil; session = nil; reading = nil
    if failure != nil { failure = nil; app.failureChanged(self) }
    // An extension's page and a site's page are set up differently, so one cannot turn into the other.
    if let web, (web.url?.scheme == Extensions.scheme) == (u.scheme == Extensions.scheme) { web.load(URLRequest(url: u)) } else { close(); wake(); app.pageChanged() }
  }

  /// Makes the page again in place. One with typed text is left as it is.
  func renew() {
    guard let w = web, !typed, let s = w.interactionState as? Data else { return }
    state = s; close(); wake(); app.pageChanged()
  }

  private func changed(_ f: (Tab) -> Void) { f(self); app.tabChanged(self) }

  private func drawCurtain(_ img: NSImage, on w: WKWebView) {
    let v = NSImageView(frame: w.bounds); v.image = img; v.imageScaling = .scaleAxesIndependently; v.autoresizingMask = [.width, .height]
    w.addSubview(v); curtain = v
    DispatchQueue.main.asyncAfter(deadline: .now() + 4) { [weak v] in v?.removeFromSuperview() }
  }
  private func liftCurtain() {
    guard let c = curtain else { return }
    curtain = nil
    DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
      NSAnimationContext.runAnimationGroup({ $0.duration = 0.12; c.animator().alphaValue = 0 }, completionHandler: { c.removeFromSuperview() })
    }
  }

  func facts() async -> TabFacts {
    var f = TabFacts()
    guard let web else { return f }
    f.visible = app.current === self
    f.loading = web.isLoading
    f.capturing = web.cameraCaptureState != .none || web.microphoneCaptureState != .none
    f.downloading = downloads > 0
    f.typed = typed; f.oneTime = fromForm || Links.isCallback(web.url)
    f.popupPending = app.tabs.contains { $0.popup && $0.opener === self && $0.awake } || (popup && opener != nil)
    f.restorable = web.url.map { ["http", "https", "file"].contains($0.scheme ?? "") } ?? true
    f.idle = Date().timeIntervalSince(seen)
    let media: Bool? = await within { answer in web.requestMediaPlaybackState { answer($0 == .playing) } }
    // The public state also says "playing" for the muted videos that half the web autoplays. WebKit knows whether there is sound;
    // the call is private, so without it any playing media keeps the page awake.
    let sound = web.responds(to: Selector(("_isPlayingAudio"))) ? web.value(forKey: "_isPlayingAudio") as? Bool : nil
    f.audible = sound ?? (media == true); f.unknown = media == nil
    return f
  }

  /// Saves everything that can be saved, checks again, and only then lets the page go.
  func trySleep(pressure: Pressure, picture given: NSImage? = nil) async -> SleepDecision {
    guard let w = web, !sleeping else { return .stay("already asleep") }
    sleeping = true; defer { sleeping = false }
    let low = ProcessInfo.processInfo.isLowPowerModeEnabled
    let first = decideSleep(await facts(), pressure: pressure, lowPower: low)
    guard first == .sleep else { return first }
    var img = given
    if given == nil, pressure != .critical, app.store.keeps { // a picture costs memory at the moment there is least
      let cfg = WKSnapshotConfiguration(); cfg.afterScreenUpdates = false; cfg.snapshotWidth = NSNumber(value: min(1000, Double(w.bounds.width)))
      img = await within { answer in w.takeSnapshot(with: cfg) { i, _ in answer(i) } }
    }
    let place: String? = await within { answer in w.evaluateJavaScript(Reading.find, in: nil, in: Engine.world) { answer((try? $0.get()) as? String) } }
    let saved: Data? = await within { answer in w.fetchData(of: .sessionStorage) { d, e in answer(e == nil ? d ?? Data() : nil) } }
    guard let storage = saved else { return .stay("the session could not be saved") }
    // The person may have come back, or typed, while we were saving.
    let second = decideSleep(await facts(), pressure: pressure, lowPower: low)
    guard second == .sleep, web === w else { return second }
    guard let s = w.interactionState as? Data else { return .stay("the history could not be saved") }
    state = s; session = storage.isEmpty ? nil : storage; reading = place
    try? FileManager.default.removeItem(at: picture)
    if app.store.keeps, let t = img?.tiffRepresentation, let jpg = NSBitmapImageRep(data: t)?.representation(using: .jpeg, properties: [.compressionFactor: 0.6]) { try? jpg.write(to: picture) }
    close()
    app.tabChanged(self)
    return .sleep
  }

  /// Ends the page. The record stays.
  func close() {
    guard let w = web else { return }
    watch = []; curtain = nil; failure = nil
    w.navigationDelegate = nil; w.uiDelegate = nil
    w.stopLoading(); w.removeFromSuperview()
    web = nil
    app.livePagesChanged()
  }
  /// Site data was cleared: nothing kept for waking may bring it back.
  func scrub() { state = nil; session = nil; reading = nil; try? FileManager.default.removeItem(at: picture) }
  func forget() { close(); state = nil; session = nil; reading = nil; try? FileManager.default.removeItem(at: picture) }

  /// Back past the first page returns to the tab that opened this one.
  var canGoBack: Bool { web?.canGoBack == true || opener != nil }
  func back() {
    if web?.canGoBack == true { web?.goBack(); return }
    guard let o = opener, app.tabs.contains(where: { $0 === o }) else { return }
    if typed || popup { app.select(o) } else { app.close(self, thenShow: o) }
  }
}

// MARK: - navigation

extension Tab: WKNavigationDelegate, WKUIDelegate, WKDownloadDelegate {
  func webView(_ w: WKWebView, decidePolicyFor a: WKNavigationAction, decisionHandler done: @escaping (WKNavigationActionPolicy) -> Void) {
    guard let u = a.request.url else { return done(.cancel) }
    if a.shouldPerformDownload { return done(.download) }
    let scheme = u.scheme?.lowercased() ?? ""
    if !["http", "https", "about", "blob", "data", "file", Extensions.scheme].contains(scheme) {
      done(.cancel)
      if alone { said.append("The page tried to open another app: \(u.absoluteString.prefix(80))"); return }
      if a.sourceFrame.isMainFrame || a.navigationType == .linkActivated { app.openOutside(u, from: host) }
      return
    }
    let main = a.targetFrame?.isMainFrame == true
    if a.navigationType == .linkActivated, a.modifierFlags.contains(.command) || a.buttonNumber == 2 {
      done(.cancel); app.open(Links.clean(u), opener: self, background: !a.modifierFlags.contains(.shift)); return
    }
    if main {
      // Only links the person clicked: rewriting a redirect can break a sign-in.
      if a.navigationType == .linkActivated, a.request.httpMethod == "GET", Links.clean(u) != u { done(.cancel); w.load(URLRequest(url: Links.clean(u))); return }
      fromForm = a.request.httpMethod == "POST"
      app.engine.apply(to: w, host: Links.host(u))
    }
    done(.allow)
  }
  func webView(_ w: WKWebView, decidePolicyFor r: WKNavigationResponse, decisionHandler done: @escaping (WKNavigationResponsePolicy) -> Void) {
    let attached = (r.response as? HTTPURLResponse)?.value(forHTTPHeaderField: "Content-Disposition")?.lowercased().hasPrefix("attachment") == true
    done(!r.canShowMIMEType || attached ? .download : .allow)
  }
  func webView(_ w: WKWebView, didCommit n: WKNavigation!) {
    typed = false
    if n !== emptyPage, failure != nil { failure = nil; app.failureChanged(self) }
    app.tabChanged(self)
  }
  func webView(_ w: WKWebView, didFinish n: WKNavigation!) {
    liftCurtain(); state = nil
    if failure != nil { return app.tabChanged(self) } // a page that did not open is not history
    if let r = reading { reading = nil; w.callAsyncJavaScript(Reading.restore, arguments: ["saved": r], in: nil, in: Engine.world) { _ in } }
    if jar == nil, let u = w.url { app.store.visit(u, w.title ?? "") } // the history is the person's
    let h = host
    if app.store.icon(h) == nil {
      w.evaluateJavaScript("(()=>{const l=[...document.querySelectorAll('link[rel~=icon],link[rel=apple-touch-icon]')].filter(x=>!/svg/.test(x.type+x.href));return (l.find(x=>/32|48|64/.test(x.sizes))||l[0]||{href:location.origin+'/favicon.ico'}).href})()", in: nil, in: .defaultClient) { [weak self] r in
        guard let self, case .success(let v) = r, let s = v as? String, let u = URL(string: s), u.scheme?.hasPrefix("http") == true else { return }
        self.app.store.fetchIcon(u, host: h) { [weak self] in if let self { self.app.tabChanged(self) } }
      }
    }
    app.tabChanged(self)
  }
  func webView(_ w: WKWebView, didFailProvisionalNavigation n: WKNavigation!, withError e: Error) {
    let e = e as NSError
    liftCurtain()
    // Cancelled, or turned into a download: nothing went wrong.
    if e.code == NSURLErrorCancelled || (e.domain == "WebKitErrorDomain" && e.code == 102) { return }
    fail(w, e.localizedDescription, at: e.userInfo[NSURLErrorFailingURLErrorKey] as? URL)
  }
  private func fail(_ w: WKWebView, _ why: String, at u: URL?) {
    // An empty page keeps the address, reload and history working; the app draws the message over it.
    failure = why
    emptyPage = w.loadSimulatedRequest(URLRequest(url: u ?? url ?? URL(string: "about:blank")!), responseHTML: "<!doctype html><meta charset=utf-8><title>It didn’t open</title>")
    app.failureChanged(self)
  }
  func webView(_ w: WKWebView, didFail n: WKNavigation!, withError e: Error) { liftCurtain() }
  func webViewWebContentProcessDidTerminate(_ w: WKWebView) {
    guard app.current === self else { state = w.interactionState as? Data; close(); return app.tabChanged(self) }
    // Once is bad luck; three times in a minute is the page, and reloading for ever would only heat the Mac.
    crashes = crashes.filter { $0.timeIntervalSinceNow > -60 } + [Date()]
    if crashes.count < 3 { w.reload() } else { crashes = []; fail(w, "This page keeps crashing.", at: url) }
  }
  func webView(_ w: WKWebView, didReceive c: URLAuthenticationChallenge, completionHandler done: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void) {
    let m = c.protectionSpace.authenticationMethod
    guard m == NSURLAuthenticationMethodHTTPBasic || m == NSURLAuthenticationMethodHTTPDigest else { return done(.performDefaultHandling, nil) }
    let user = NSTextField(frame: NSRect(x: 0, y: 30, width: 240, height: 24)), pass = NSSecureTextField(frame: NSRect(x: 0, y: 0, width: 240, height: 24))
    user.placeholderString = "User"; pass.placeholderString = "Password"
    let box = NSView(frame: NSRect(x: 0, y: 0, width: 240, height: 54)); box.addSubview(user); box.addSubview(pass)
    ask("\(c.protectionSpace.host) asks you to sign in", "", ["Sign in", "Cancel"], box) { ok in
      ok ? done(.useCredential, URLCredential(user: user.stringValue, password: pass.stringValue, persistence: .forSession)) : done(.cancelAuthenticationChallenge, nil)
    }
  }

  // MARK: windows, dialogs, permissions

  func webView(_ w: WKWebView, createWebViewWith c: WKWebViewConfiguration, for a: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
    let t = app.open(nil, opener: self, background: alone && app.current !== self, config: c)
    t.popup = true; t.url = a.request.url
    return t.web
  }
  func webViewDidClose(_ w: WKWebView) { app.close(self, thenShow: opener, undoable: false) }

  /// In an agent's own tab nobody is there to answer: it is told, and the page goes on.
  private func ask(_ title: String, _ text: String, _ buttons: [String], _ extra: NSView? = nil, _ done: @escaping (Bool) -> Void) {
    if alone { let ok = extra == nil; said.append("\(title): “\(text.prefix(300))”. Answered \(ok ? buttons[0] : "Cancel")"); return done(ok) }
    let a = NSAlert(); a.messageText = title; a.informativeText = String(text.prefix(2000)); a.accessoryView = extra
    buttons.forEach { a.addButton(withTitle: $0) }
    app.select(self)
    a.beginSheetModal(for: app.window) { done($0 == .alertFirstButtonReturn) }
    if let extra { a.window.initialFirstResponder = extra.subviews.first ?? extra }
  }
  func webView(_ w: WKWebView, runJavaScriptAlertPanelWithMessage m: String, initiatedByFrame f: WKFrameInfo, completionHandler done: @escaping () -> Void) {
    ask("\(f.securityOrigin.host) says", m, ["OK"]) { _ in done() }
  }
  func webView(_ w: WKWebView, runJavaScriptConfirmPanelWithMessage m: String, initiatedByFrame f: WKFrameInfo, completionHandler done: @escaping (Bool) -> Void) {
    ask("\(f.securityOrigin.host) asks", m, ["OK", "Cancel"], nil, done)
  }
  func webView(_ w: WKWebView, runJavaScriptTextInputPanelWithPrompt p: String, defaultText d: String?, initiatedByFrame f: WKFrameInfo, completionHandler done: @escaping (String?) -> Void) {
    let t = NSTextField(frame: NSRect(x: 0, y: 0, width: 260, height: 24)); t.stringValue = d ?? ""
    ask("\(f.securityOrigin.host) asks", p, ["OK", "Cancel"], t) { done($0 ? t.stringValue : nil) }
  }
  func webView(_ w: WKWebView, runOpenPanelWith p: WKOpenPanelParameters, initiatedByFrame f: WKFrameInfo, completionHandler done: @escaping ([URL]?) -> Void) {
    if alone { said.append("The page wants a file. Only the user can choose one: use ask_user"); return done(nil) }
    let o = NSOpenPanel(); o.allowsMultipleSelection = p.allowsMultipleSelection; o.canChooseDirectories = p.allowsDirectories
    // A chosen file lives only in the page until it is sent.
    o.beginSheetModal(for: app.window) { [weak self] r in if r == .OK { self?.typed = true }; done(r == .OK ? o.urls : nil) }
  }
  func webView(_ w: WKWebView, requestMediaCapturePermissionFor o: WKSecurityOrigin, initiatedByFrame f: WKFrameInfo, type: WKMediaCaptureType, decisionHandler done: @escaping (WKPermissionDecision) -> Void) { done(alone ? .deny : .prompt) }

  // MARK: downloads

  func webView(_ w: WKWebView, navigationAction: WKNavigationAction, didBecome d: WKDownload) { downloads += 1; d.delegate = self; app.keep(d, for: self) }
  func webView(_ w: WKWebView, navigationResponse: WKNavigationResponse, didBecome d: WKDownload) { downloads += 1; d.delegate = self; app.keep(d, for: self) }
  func download(_ d: WKDownload, decideDestinationUsing r: URLResponse, suggestedFilename name: String, completionHandler done: @escaping (URL?) -> Void) {
    let safe = (name as NSString).lastPathComponent, ext = (safe as NSString).pathExtension, stem = (safe as NSString).deletingPathExtension
    if alone { said.append("The page offered a file, \(safe), which agents cannot download"); return done(nil) }
    var u = app.downloadsDir.appending(path: safe), n = 2
    while FileManager.default.fileExists(atPath: u.path) { u = app.downloadsDir.appending(path: ext.isEmpty ? "\(stem) \(n)" : "\(stem) \(n).\(ext)"); n += 1 }
    app.downloadStarted(d, u); done(u)
  }
  func downloadDidFinish(_ d: WKDownload) { downloads -= 1; app.downloadEnded(d, error: nil) }
  func download(_ d: WKDownload, didFailWithError e: Error, resumeData: Data?) { downloads -= 1; app.downloadEnded(d, error: e) }
}

/// WebKit's view, plus the menu items extensions add.
final class Page: WKWebView {
  weak var tab: Tab?
  var rules: [WKContentRuleList] = []  // the blocker's, as this page has them
  override func willOpenMenu(_ m: NSMenu, with e: NSEvent) {
    super.willOpenMenu(m, with: e)
    guard let tab else { return }
    let more = tab.app.extensions.pageMenu(tab)
    if !more.isEmpty { m.addItem(.separator()); more.forEach(m.addItem) }
  }
}

// How extensions see a tab.
extension Tab: WKWebExtensionTab {
  func window(for c: WKWebExtensionContext) -> (any WKWebExtensionWindow)? { app }
  func indexInWindow(for c: WKWebExtensionContext) -> Int { app.tabs.firstIndex { $0 === self } ?? NSNotFound }
  func parentTab(for c: WKWebExtensionContext) -> (any WKWebExtensionTab)? { opener }
  func webView(for c: WKWebExtensionContext) -> WKWebView? { web }
  func title(for c: WKWebExtensionContext) -> String? { title }
  func url(for c: WKWebExtensionContext) -> URL? { url }
  func isPinned(for c: WKWebExtensionContext) -> Bool { pinned }
  func isSelected(for c: WKWebExtensionContext) -> Bool { app.current === self }
  func isLoadingComplete(for c: WKWebExtensionContext) -> Bool { web?.isLoading != true }
  func loadURL(_ u: URL, for c: WKWebExtensionContext, completionHandler done: @escaping ((any Error)?) -> Void) { go(u); done(nil) }
  func activate(for c: WKWebExtensionContext, completionHandler done: @escaping ((any Error)?) -> Void) { app.select(self); done(nil) }
  func close(for c: WKWebExtensionContext, completionHandler done: @escaping ((any Error)?) -> Void) { app.close(self); done(nil) }
  // The person already agreed when installing; asking at every click would only teach them to say yes.
  func shouldGrantPermissionsOnUserGesture(for c: WKWebExtensionContext) -> Bool { true }
}

/// Shared WebKit setup, built on first use: a blank start touches none of it.
final class Engine: NSObject, WKScriptMessageHandler {
  static let world = WKContentWorld.world(name: "yeti")
  // One message per document, and only that something was typed: never what.
  static let typedScript = """
    (()=>{const on=['input','change','drop','pointerdown'],f=e=>{if(e.type=='pointerdown'&&e.target.tagName!='CANVAS')return;on.forEach(n=>removeEventListener(n,f,true));webkit.messageHandlers.typed.postMessage(0)};on.forEach(n=>addEventListener(n,f,true))})()
    """
  weak var app: Browser?

  /// Pages wait for the blocker and for extensions, so both see the first page too.
  func ready(_ go: @escaping () -> Void) { Blocker.shared.ready { [self] in app?.extensions.ready(go) } }
  func configuration(_ agents: WKWebsiteDataStore? = nil) -> WKWebViewConfiguration {
    let c = WKWebViewConfiguration()
    let v = ProcessInfo.processInfo.operatingSystemVersion // Safari carries the number of its macOS
    c.applicationNameForUserAgent = "Version/\(v.majorVersion).\(v.minorVersion) Safari/605.1.15"
    c.preferences.isElementFullscreenEnabled = true
    c.preferences.inactiveSchedulingPolicy = .throttle // suspending would stop a sign-in or upload left in the background
    if let s = agents ?? app?.jar { c.websiteDataStore = s }
    if agents == nil { c.webExtensionController = app?.extensions.controller } else { // extensions belong to the person's own pages
      c.userContentController.addUserScript(WKUserScript(source: AgentPage.early, injectionTime: .atDocumentStart, forMainFrameOnly: true, in: .page))
      c.userContentController.addUserScript(WKUserScript(source: "webkit.messageHandlers.frame.postMessage(0)", injectionTime: .atDocumentStart, forMainFrameOnly: false, in: Engine.world))
      c.userContentController.add(Relay(self), contentWorld: Engine.world, name: "frame")
    }
    c.userContentController.addUserScript(WKUserScript(source: Engine.typedScript, injectionTime: .atDocumentStart, forMainFrameOnly: false, in: Engine.world))
    c.userContentController.add(Relay(self), contentWorld: Engine.world, name: "typed")
    return c
  }
  /// Sites the person excepted from the blocker.
  func apply(to w: WKWebView, host: String) {
    guard let w = w as? Page else { return }
    let c = w.configuration.userContentController, want = app?.unblocked.contains(host) == true ? [] : Blocker.shared.lists
    if w.rules == want { return }
    w.rules.forEach(c.remove); want.forEach(c.add); w.rules = want // one by one: extensions keep theirs in the same place
  }
  func userContentController(_ c: WKUserContentController, didReceive m: WKScriptMessage) {
    guard let t = app?.tabs.first(where: { $0.web === m.webView }) else { return }
    if m.name == "typed" { t.typed = true } else if m.frameInfo.isMainFrame { t.frames = [] } else { t.frames.append(m.frameInfo) }
  }
  /// WebKit keeps message handlers strongly; this breaks the cycle.
  private final class Relay: NSObject, WKScriptMessageHandler {
    weak var to: Engine?
    init(_ e: Engine) { to = e }
    func userContentController(_ c: WKUserContentController, didReceive m: WKScriptMessage) { to?.userContentController(c, didReceive: m) }
  }
}

/// Back to the sentence: a sleeping tab remembers the paragraph being read, not only a pixel offset,
/// so it still lands there when the window, the font or what is above it has changed. Kept in memory only.
enum Reading {
  static let blocks = "p,li,h1,h2,h3,h4,blockquote,pre,dd,td"
  static let find = """
    (()=>{const B='\(blocks)',T=e=>e.textContent.replace(/\\s+/g,' ').trim();
    for(const min of [0,-1e9])for(let y=20;y<innerHeight*.7;y+=24)for(const x of [.5,.35,.65]){const e=document.elementFromPoint(innerWidth*x,y)?.closest(B);
      if(e){const t=T(e),r=e.getBoundingClientRect();if(t.length>=40&&r.top>=min)return JSON.stringify({t:t.slice(0,200),dy:r.top,p:location.pathname})}}
    return null})()
    """
  static let restore = """
    const s=JSON.parse(saved);if(s.p!==location.pathname)return;
    const T=e=>e.textContent.replace(/\\s+/g,' ').trim();let stop=false;
    ['wheel','keydown','pointerdown','touchstart'].forEach(n=>addEventListener(n,()=>stop=true,{capture:true,passive:true,once:true}));
    for(const wait of [0,250,700,1500]){await new Promise(r=>setTimeout(r,wait));if(stop)return;
      const m=[...document.querySelectorAll('\(blocks)')].filter(e=>T(e).slice(0,200)===s.t);if(m.length!==1)continue;
      const d=m[0].getBoundingClientRect().top-s.dy;if(Math.abs(d)<3)continue;
      let p=m[0].parentElement;while(p&&!(p.scrollHeight>p.clientHeight+4&&/auto|scroll/.test(getComputedStyle(p).overflowY)))p=p.parentElement;
      (p&&p!==document.body?p:document.scrollingElement).scrollTop+=d}
    """
}
