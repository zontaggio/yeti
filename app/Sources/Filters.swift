import Foundation

/// Turns the filter lists people keep for ad blockers (EasyList's format) into WebKit's own rules, which run inside the engine:
/// no script of ours sees the page. What WebKit cannot express is left out, never approximated into blocking more.
struct Filters {
  private var blocks: [[String: Any]] = [], allows: [[String: Any]] = []
  private var hidden: [String: Set<String>] = [:]           // selector → sites where it must stay; "" = none
  private var perSite: [String: (sites: [String], selectors: [String])] = [:], kept: [String: Set<String>] = [:]
  private var bare: [String] = []                            // sites whose elements are never hidden
  private(set) var taken = 0, skipped = 0

  mutating func add(_ list: String) {
    for l in list.split(whereSeparator: \.isNewline).map({ $0.trimmingCharacters(in: .whitespaces) }) {
      if l.isEmpty || l.hasPrefix("!") || l.hasPrefix("[") { continue }
      if element(l) ?? network(l) { taken += 1 } else { skipped += 1 }
    }
  }

  // MARK: elements

  /// nil when the line is not about hiding elements.
  private mutating func element(_ l: String) -> Bool? {
    guard let r = l.range(of: "#(@|\\?|\\$|@\\?|@\\$|%|@%)?#", options: .regularExpression) else { return nil }
    let mark = l[r], s = String(l[r.upperBound...]), sites = l[..<r.lowerBound].split(separator: ",").map(String.init)
    if mark == "##", s.hasPrefix("+js") || s.hasPrefix("^") { return false }
    guard mark == "##" || mark == "#@#", s.count < 400, s.allSatisfy(\.isASCII), !s.contains("{"), !s.contains(":-abp"), !s.contains(":style("),
      !["has-text(", ":contains(", ":xpath(", ":upward(", ":matches-", ":remove(", ":nth-ancestor(", ":min-text", ":watch-attr", ":others("].contains(where: s.contains) else { return false }
    let on = sites.filter { !$0.hasPrefix("~") }.compactMap(Self.site), off = sites.filter { $0.hasPrefix("~") }.compactMap { Self.site(String($0.dropFirst())) }
    if on.count + off.count != sites.count, on.isEmpty { return false }
    if mark == "#@#" { if on.isEmpty { return false }; kept[s, default: []].formUnion(on); return true }
    if on.isEmpty { hidden[s, default: []].formUnion(off); return true }
    if !off.isEmpty { return false } // WebKit takes sites in or sites out, not both
    let k = on.sorted().joined(separator: ",")
    perSite[k, default: (on.sorted(), [])].selectors.append(s); return true
  }
  private static func site(_ s: String) -> String? {
    let s = s.lowercased(); guard !s.isEmpty, !s.contains("*"), !s.contains("/"), s.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "." || $0 == "-" || $0 == "_") }) else { return nil }
    return "*" + s
  }

  // MARK: requests

  private static let kinds: [String: [String]] = [
    "script": ["script"], "image": ["image"], "stylesheet": ["style-sheet"], "css": ["style-sheet"], "font": ["font"], "media": ["media"], "object": ["media"],
    "xmlhttprequest": ["fetch"], "xhr": ["fetch"], "websocket": ["websocket"], "ping": ["ping"], "beacon": ["ping"], "subdocument": ["document"], "frame": ["document"], "other": ["other"], "popup": ["popup"]]
  private static let every = ["document", "image", "style-sheet", "script", "font", "media", "fetch", "websocket", "ping", "other", "svg-document"]

  private mutating func network(_ line: String) -> Bool {
    let allow = line.hasPrefix("@@"); var p = allow ? String(line.dropFirst(2)) : line, t: [String: Any] = [:]
    if p.hasPrefix("/"), p.dropFirst().contains("/"), p.range(of: "^/.*/(\\$|$)", options: .regularExpression) != nil, p.range(of: "[\\\\()|\\[{]", options: .regularExpression) != nil { return false } // a regular expression
    if let d = p.lastIndex(of: "$"), d != p.index(before: p.endIndex) {
      let options = p[p.index(after: d)...].split(separator: ",").map(String.init); p = String(p[..<d])
      var yes: Set<String> = [], no: Set<String> = []
      for o in options {
        let off = o.hasPrefix("~"), n = off ? String(o.dropFirst()) : o
        switch n {
        case "third-party", "3p": t["load-type"] = [off ? "first-party" : "third-party"]
        case "1p", "first-party": t["load-type"] = [off ? "third-party" : "first-party"]
        case "match-case": t["url-filter-is-case-sensitive"] = true
        case "important": break
        case "all": yes.formUnion(Self.every)
        case "elemhide", "generichide", "ghide", "ehide", "document", "doc":
          guard allow, !off, options.count == 1, p.hasPrefix("||"), let s = Self.site(String(p.dropFirst(2).prefix { $0 != "^" && $0 != "/" })), p.dropFirst(2).drop(while: { $0 != "^" && $0 != "/" }).count <= 1 else { return false }
          bare.append(s); if n == "document" || n == "doc" { allows.append(["trigger": ["url-filter": ".*", "if-domain": [s]], "action": ["type": "ignore-previous-rules"]]) }
          return true
        case _ where n.hasPrefix("domain="):
          let l = n.dropFirst(7).split(separator: "|").map(String.init), on = l.filter { !$0.hasPrefix("~") }, out = l.filter { $0.hasPrefix("~") }
          let a = on.compactMap(Self.site), b = out.compactMap { Self.site(String($0.dropFirst())) }
          if !on.isEmpty { if a.isEmpty || !out.isEmpty { return false }; t["if-domain"] = a } else { if b.count != out.count { return false }; t["unless-domain"] = b }
        default: guard let k = Self.kinds[n] else { return false }; if off { no.formUnion(k) } else { yes.formUnion(k) }
        }
      }
      if yes == ["popup"] { t["resource-type"] = ["popup"] } else if !yes.isEmpty { t["resource-type"] = yes.sorted() } else if !no.isEmpty { t["resource-type"] = Self.every.filter { !no.contains($0) } }
    }
    guard let f = Self.pattern(p) else { return false }
    t["url-filter"] = f
    if allow { allows.append(["trigger": t, "action": ["type": "ignore-previous-rules"]]) } else { blocks.append(["trigger": t, "action": ["type": "block"]]) }
    return true
  }
  /// `||ads.com^*/x` → a pattern in the small language WebKit compiles.
  static func pattern(_ s: String) -> String? {
    var s = Substring(s), out = "", tail = ""
    guard s.allSatisfy(\.isASCII) else { return nil }
    if s.hasPrefix("||") { s = s.dropFirst(2); out = "^[^:]+://+([^:/]+\\.)?" } else if s.hasPrefix("|") { s = s.dropFirst(); out = "^" }
    if s.hasSuffix("|") { s = s.dropLast(); tail = "$" }
    while s.hasPrefix("*") { s = s.dropFirst(); if out.hasPrefix("^[") { return nil }; out = "" }
    while s.hasSuffix("*") { s = s.dropLast() }
    if s.hasSuffix("^") { s = s.dropLast(); tail = s.contains("/") ? "" : "[/:?]" } // an address may end right there
    guard s.count > 2 else { return nil } // too short to mean anything
    for c in s {
      switch c {
      case "*": out += ".*"
      case "^": out += "[^a-zA-Z0-9_.%-]"
      case ".", "+", "?", "$", "{", "}", "(", ")", "[", "]", "|", "\\": out += "\\" + String(c)
      default: out.append(c)
      }
    }
    return out + tail
  }

  // MARK: result

  /// Two lists: what to stop loading and what to hide. An exception only reaches the rules above it in its own list.
  func json() -> [(name: String, json: String)] {
    // Going to a page on purpose is never blocked, only what a page loads.
    let front: [[String: Any]] = [["trigger": ["url-filter": ".*", "resource-type": ["document"], "load-context": ["top-frame"]], "action": ["type": "ignore-previous-rules"]]]
    func hide(_ s: String, _ t: [String: Any] = [:]) -> [String: Any] { ["trigger": t.merging(["url-filter": ".*"]) { $1 }, "action": ["type": "css-display-none", "selector": s]] }
    var looks: [[String: Any]] = [], plain: [String] = []
    for (s, off) in hidden.sorted(by: { $0.key < $1.key }) { let o = off.union(kept[s] ?? []); if o.isEmpty { plain.append(s) } else { looks.append(hide(s, ["unless-domain": o.sorted()])) } }
    for i in stride(from: 0, to: plain.count, by: 40) { looks.append(hide(plain[i..<min(i + 40, plain.count)].joined(separator: ", "))) }
    for (_, v) in perSite.sorted(by: { $0.key < $1.key }) {
      let l = v.selectors.filter { s in kept[s].map { $0.isDisjoint(with: v.sites) } ?? true }
      if !l.isEmpty { looks.append(hide(l.joined(separator: ", "), ["if-domain": v.sites])) }
    }
    if !bare.isEmpty { looks.append(["trigger": ["url-filter": ".*", "if-domain": bare], "action": ["type": "ignore-previous-rules"]]) }
    return [("requests", blocks + allows + front), ("elements", looks)].map { n, l in (n, String(decoding: (try? JSONSerialization.data(withJSONObject: l)) ?? Data("[]".utf8), as: UTF8.self)) }
  }
}
