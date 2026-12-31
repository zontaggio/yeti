import AppKit
import Darwin
import WebKit

/// Keeps a window that stays open for days working. WebKit's graphics process gathers surfaces every time a page is shown
/// or hidden, and past 16,384 of them video and canvas stop. Before that, and only when nobody would notice, Yeti lets that
/// process go: WebKit starts another and the pages draw again by themselves.
final class Endurance {
  struct Facts { var surfaces = 0, away: TimeInterval = 0, busy = false, last: TimeInterval = .infinity }
  static let high = 10_000, critical = 14_500
  /// `away`: seconds without a key or a click in Yeti. `busy`: sound, camera or microphone. `last`: seconds since the last time.
  static func renew(_ f: Facts) -> Bool {
    if f.busy || f.last < 3600 { return false }
    return f.surfaces >= critical ? f.away >= 60 : f.surfaces >= high && f.away >= 300
  }

  /// Surfaces held by a process, counted from its memory map. About 2 ms per thousand, so never on the main thread.
  nonisolated static func surfaces(of pid: pid_t) -> Int {
    var at: UInt64 = 0, n = 0, r = proc_regioninfo(); let size = Int32(MemoryLayout<proc_regioninfo>.size)
    while proc_pidinfo(pid, PROC_PIDREGIONINFO, at, &r, size) == size {
      if r.pri_user_tag == UInt32(VM_MEMORY_IOSURFACE) { n += 1 }
      let next = r.pri_address + r.pri_size; if next <= at { break }; at = next
    }
    return n
  }
  /// A private name; without it nothing is counted and nothing is ended.
  static func graphics(_ w: WKWebView) -> pid_t? {
    guard w.responds(to: Selector(("_gpuProcessIdentifier"))), let p = w.value(forKey: "_gpuProcessIdentifier") as? Int32, p > 0 else { return nil }
    var name = [CChar](repeating: 0, count: 256); proc_name(p, &name, 256)
    return String(cString: name).hasPrefix("com.apple.WebKit.GPU") ? p : nil
  }

  // MARK: the clock

  private var timer: Timer?, last = Date.distantPast, left = Date()
  private(set) var count = 0, renewed = 0
  var every: TimeInterval = 600
  init() {
    NotificationCenter.default.addObserver(forName: NSApplication.didResignActiveNotification, object: nil, queue: .main) { [weak self] _ in MainActor.assumeIsolated { self?.left = Date() } }
  }
  /// Runs only while there is a page.
  func pagesChanged(_ any: Bool) {
    if !any { timer?.invalidate(); timer = nil } else if timer == nil {
      let t = Timer(timeInterval: every, repeats: true) { [weak self] _ in MainActor.assumeIsolated { _ = Task { await self?.check() } } }
      t.tolerance = every / 5; RunLoop.main.add(t, forMode: .common); timer = t
    }
  }
  /// `pretend` is for the tests: thousands of surfaces take hours.
  @discardableResult
  func check(pretend: Int? = nil, away: TimeInterval? = nil) async -> Bool {
    let pages = Browser.all.flatMap(\.tabs).filter(\.awake)
    guard let w = pages.first?.web, let pid = Self.graphics(w) else { return false }
    let real = await Task.detached(priority: .utility) { Self.surfaces(of: pid) }.value
    count = real
    var f = Facts(); f.surfaces = pretend ?? real; f.last = Date().timeIntervalSince(last)
    let idle = CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: CGEventType(rawValue: ~0)!)
    f.away = away ?? (NSApp.isActive ? idle : max(idle, Date().timeIntervalSince(left)))
    guard f.surfaces >= Self.high else { return false }
    for t in pages { let x = await t.facts(); if x.audible || x.capturing { f.busy = true } }
    // The number is asked again: ending the wrong process is the one thing this must never do.
    guard Self.renew(f), Self.graphics(w) == pid else { return false }
    NSLog("Yeti: renewing WebKit's graphics process at \(f.surfaces) surfaces")
    last = Date(); renewed += 1; kill(pid, SIGKILL); return true
  }
}
