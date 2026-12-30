import Foundation

enum Links {
  static let junk: Set<String> = ["fbclid", "gclid", "gbraid", "wbraid", "dclid", "msclkid", "twclid", "ttclid", "yclid", "igshid", "mc_eid", "mc_cid", "_hsenc", "_hsmi", "vero_id"]

  /// Removes tracking parameters only. Returns the same URL when there is nothing to remove, so signed links keep their exact bytes.
  static func clean(_ url: URL) -> URL {
    guard url.scheme?.hasPrefix("http") == true, var c = URLComponents(url: url, resolvingAgainstBaseURL: false),
      let q = c.percentEncodedQueryItems else { return url }
    // A signature may cover the whole query, so a signed link is left exactly as it came.
    if q.contains(where: { let n = $0.name.lowercased(); return n.contains("signature") || n == "sig" || n == "hmac" || n.hasPrefix("x-amz-") || n.hasPrefix("x-goog-") }) { return url }
    let kept = q.filter { !junk.contains($0.name.lowercased()) && !$0.name.lowercased().hasPrefix("utm_") }
    if kept.count == q.count { return url }
    c.percentEncodedQueryItems = kept.isEmpty ? nil : kept
    return c.url ?? url
  }

  /// What the person typed: an address, or words to search for.
  static func resolve(_ text: String) -> URL? {
    let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
    if t.isEmpty { return nil }
    if let u = URL(string: t), let s = u.scheme?.lowercased(), ["http", "https", "file", "about"].contains(s) { return clean(u) }
    if !t.contains(" ") {
      let host = String(t.prefix { $0 != "/" && $0 != "?" && $0 != "#" })
      let name = host.split(separator: ":").first.map(String.init) ?? host
      let local = name == "localhost" || name.range(of: #"^\d{1,3}(\.\d{1,3}){3}$"#, options: .regularExpression) != nil
      let tld = name.split(separator: ".", omittingEmptySubsequences: false).last ?? ""
      let looksLikeHost = name.contains(".") && !name.hasPrefix(".") && tld.count >= 2 && tld.allSatisfy(\.isLetter)
      if local || looksLikeHost, let u = URL(string: (local ? "http://" : "https://") + t) { return clean(u) }
    }
    var c = URLComponents(string: "https://www.google.com/search")!
    c.queryItems = [URLQueryItem(name: "q", value: t)]
    c.percentEncodedQuery = c.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
    return c.url
  }

  /// Sign-in callbacks carry one-use codes.
  static func isCallback(_ url: URL?) -> Bool {
    guard let url, let q = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems else { return false }
    let names = Set(q.map { $0.name.lowercased() })
    return names.contains("code") && names.contains("state") || names.contains("samlresponse")
  }

  static func host(_ url: URL?) -> String {
    guard let h = url?.host() else { return url?.scheme ?? "" }
    return h.hasPrefix("www.") ? String(h.dropFirst(4)) : h
  }
  /// "docs.github.com" → "Github", for a name nobody typed.
  static func short(_ host: String) -> String {
    let p = host.split(separator: "."); guard p.count > 1, !p.allSatisfy({ $0.allSatisfy(\.isNumber) }) else { return host }
    let two = p.count > 2 && p[p.count - 1].count == 2 && p[p.count - 2].count <= 3 // co.uk, com.br
    return p[p.count - (two ? 3 : 2)].capitalized
  }
}

/// Third-party requests to pure tracking and ad hosts. Short on purpose: WebKit enforces it, no script runs in the page.
enum Blocklist {
  static let hosts = """
  doubleclick.net googlesyndication.com googleadservices.com google-analytics.com googletagmanager.com googletagservices.com adservice.google.com
  facebook.com/tr ads-twitter.com analytics.twitter.com bat.bing.com clarity.ms ads.linkedin.com px.ads.linkedin.com snap.licdn.com analytics.tiktok.com
  amazon-adsystem.com adnxs.com criteo.com criteo.net taboola.com outbrain.com pubmatic.com rubiconproject.com openx.net casalemedia.com
  adsrvr.org adform.net smartadserver.com sharethrough.com teads.tv 3lift.com bidswitch.net lijit.com sovrn.com media.net moatads.com
  scorecardresearch.com quantserve.com chartbeat.com chartbeat.net hotjar.com fullstory.com mouseflow.com crazyegg.com mixpanel.com amplitude.com segment.io segment.com
  demdex.net omtrdc.net everesttech.net bluekai.com krxd.net rlcdn.com agkn.com tapad.com mathtag.com turn.com zedo.com yieldmo.com gumgum.com indexww.com
  adsafeprotected.com doubleverify.com serving-sys.com id5-sync.com liadm.com permutive.com zemanta.com revcontent.com mgid.com adroll.com
  """.split(whereSeparator: \.isWhitespace).map(String.init)

  static var json: String {
    let rules: [[String: Any]] = hosts.map {
      let p = $0.replacingOccurrences(of: ".", with: "\\.")
      return ["trigger": ["url-filter": "^https?://([^/]+\\.)?\(p)[/:?]", "load-type": ["third-party"]], "action": ["type": "block"]]
    }
    return String(decoding: try! JSONSerialization.data(withJSONObject: rules), as: UTF8.self)
  }
  static var version: String { "yeti-\(hosts.count)-1" }
}
