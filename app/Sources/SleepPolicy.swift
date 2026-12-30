import Foundation

/// Everything the decision needs, gathered beforehand so the rule itself stays pure and testable.
struct TabFacts {
  var visible = false
  var loading = false
  var audible = false
  var capturing = false      // camera or microphone
  var downloading = false
  var typed = false          // text, a chosen file or a drawing that exists only in the page
  var popupPending = false   // either end of a window.open pair, such as a sign-in
  var oneTime = false        // reached by POST or by a sign-in callback: a reload would not reproduce it
  var restorable = true      // http(s) only; blob: and data: pages exist only in memory
  var unknown = false        // the page did not answer: never guess
  var idle: TimeInterval = 0
}

enum Pressure { case normal, warning, critical }

enum SleepDecision: Equatable {
  case sleep
  case stay(String)
}

func decideSleep(_ f: TabFacts, pressure: Pressure, lowPower: Bool) -> SleepDecision {
  if f.visible { return .stay("it is on screen") }
  if f.capturing { return .stay("using the camera or microphone") }
  if f.audible { return .stay("playing sound") }
  if f.downloading { return .stay("downloading a file") }
  if f.typed { return .stay("it holds typed text") }
  if f.popupPending { return .stay("talking to another open tab") }
  if f.oneTime { return .stay("came from a form or sign-in") }
  if !f.restorable { return .stay("it cannot be reloaded") }
  if f.loading { return .stay("loading") }
  if f.unknown { return .stay("the page did not answer") }
  let wait: TimeInterval
  switch pressure {
  case .critical: wait = 0
  case .warning: wait = 5 * 60
  case .normal: wait = lowPower ? 10 * 60 : 30 * 60
  }
  return f.idle >= wait ? .sleep : .stay("used recently")
}
