import AppKit
import CryptoKit
import Security

/// Keeps Yeti current from its own GitHub releases. Each one is signed with a key that is not on GitHub, so a stolen account
/// or a tampered download cannot reach anybody. The new copy waits aside and takes its place when Yeti quits.
final class Updates {
  static let shared = Updates()
  struct Offer: Codable { var build: Int, version: String, minimum: String, url: URL, sha256: String, signature: String }
  static let key = "Kvs9YiTWUfeCCMqcjld7nESlxYoK4BtlaBITtPgQm2Y="
  private static let feed = URL(string: "https://github.com/zontaggio/yeti/releases/latest/download/update.json")!
  private(set) var ready: String?   // the version waiting for Yeti to quit
  private var timer: Timer?, busy = false
  private var aside: URL { browser.store.dir.appending(path: "Update") }
  private var staged: URL { aside.appending(path: "Yeti.app") }
  var on: Bool { get { !UserDefaults.standard.bool(forKey: "noUpdates") } set { UserDefaults.standard.set(!newValue, forKey: "noUpdates") } }

  /// Only a copy in an Applications folder replaces itself. One built from source belongs to whoever built it.
  var installed: Bool { ["/Applications/", URL.homeDirectory.path + "/Applications/"].contains { Bundle.main.bundlePath.hasPrefix($0) } }
  func start() {
    try? FileManager.default.removeItem(at: aside)
    guard installed else { return }
    let t = Timer(timeInterval: 86400, repeats: true) { _ in MainActor.assumeIsolated { if Updates.shared.on { Updates.shared.check() } } }
    t.tolerance = 3600; RunLoop.main.add(t, forMode: .common); timer = t
    DispatchQueue.main.asyncAfter(deadline: .now() + 20) { if self.on { self.check() } }
  }

  /// `aloud`: the person asked, so silence would be rude.
  func check(aloud: Bool = false) {
    if busy { return }; if ready != nil { return tell() }
    busy = true
    Task {
      defer { busy = false }
      do {
        let o = try await Self.newest(Self.feed)
        guard let o else { if aloud { browser.sidebar.say("Yeti \(Self.version) is the latest") }; return }
        guard installed else { if aloud { browser.sidebar.say("Yeti \(o.version) is out") { browser.open(URL(string: "https://github.com/zontaggio/yeti/releases/latest"), opener: nil, background: false) } }; return }
        if aloud { browser.sidebar.say("Fetching Yeti \(o.version)…") }
        try await stage(o); tell()
      } catch { NSLog("Yeti: update: \(error.localizedDescription)"); if aloud { browser.sidebar.say("No update: \(error.localizedDescription)") } }
    }
  }
  private func tell() { if let ready { browser.sidebar.say("Yeti \(ready) is ready. Click to restart") { self.restart() } } }
  static var version: String { Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "" }
  static var build: Int { Int(Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "") ?? 0 }

  struct Oops: LocalizedError { var errorDescription: String?; init(_ s: String) { errorDescription = s } }
  private static let net: URLSession = { let c = URLSessionConfiguration.ephemeral; c.httpCookieStorage = nil; c.requestCachePolicy = .reloadIgnoringLocalCacheData; return URLSession(configuration: c) }()
  /// nil when there is nothing newer for this Mac.
  static func newest(_ feed: URL, key: String = key, than mine: Int = build) async throws -> Offer? {
    let (d, r) = try await net.data(from: feed)
    guard (r as? HTTPURLResponse)?.statusCode == 200, d.count < 10_000 else { throw Oops("the release list did not answer") }
    let o = try JSONDecoder().decode(Offer.self, from: d)
    let said = Data("yeti-update\n\(o.build)\n\(o.version)\n\(o.minimum)\n\(o.sha256)\n\(o.url.absoluteString)".utf8)
    guard let k = Data(base64Encoded: key), let s = Data(base64Encoded: o.signature), try Curve25519.Signing.PublicKey(rawRepresentation: k).isValidSignature(s, for: said) else { throw Oops("the signature does not match") }
    let need = o.minimum.split(separator: ".").compactMap { Int($0) }
    guard o.build > mine, ProcessInfo.processInfo.isOperatingSystemAtLeast(OperatingSystemVersion(majorVersion: need.first ?? 0, minorVersion: need.dropFirst().first ?? 0, patchVersion: 0)) else { return nil }
    return o
  }
  func stage(_ o: Offer) async throws {
    let fm = FileManager.default, (file, _) = try await Self.net.download(from: o.url)
    defer { try? fm.removeItem(at: file) }
    guard SHA256.hash(data: try Data(contentsOf: file, options: .mappedIfSafe)).map({ String(format: "%02x", $0) }).joined() == o.sha256 else { throw Oops("the download is not what was signed") }
    try? fm.removeItem(at: aside); try fm.createDirectory(at: aside, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
    guard await run("/usr/bin/ditto", ["-x", "-k", file.path, aside.path]), let b = Bundle(url: staged), b.bundleIdentifier == Bundle.main.bundleIdentifier, Int(b.infoDictionary?["CFBundleVersion"] as? String ?? "") == o.build else { throw Oops("the package is not Yeti") }
    // A copy the person signed stays signed by them: 1Password and the Mac's permissions go by that.
    if let id = Self.signer { guard await run("/usr/bin/codesign", ["--force", "--sign", id, staged.path]) else { throw Oops("Yeti \(o.version) could not be signed as this copy is") } }
    guard await run("/usr/bin/codesign", ["--verify", "--deep", "--strict", staged.path]) else { throw Oops("the new copy is damaged") }
    ready = o.version
  }
  /// The certificate this copy was signed with, by its fingerprint; nil for a copy signed by nobody.
  static var signer: String? {
    var c: SecCode?, s: SecStaticCode?, i: CFDictionary?
    guard SecCodeCopySelf([], &c) == errSecSuccess, let c, SecCodeCopyStaticCode(c, [], &s) == errSecSuccess, let s, SecCodeCopySigningInformation(s, SecCSFlags(rawValue: kSecCSSigningInformation), &i) == errSecSuccess,
      let leaf = ((i as? [String: Any])?[kSecCodeInfoCertificates as String] as? [SecCertificate])?.first else { return nil }
    return Insecure.SHA1.hash(data: SecCertificateCopyData(leaf) as Data).map { String(format: "%02X", $0) }.joined()
  }
  private func run(_ tool: String, _ a: [String]) async -> Bool {
    await withCheckedContinuation { c in
      let p = Process(); p.executableURL = URL(fileURLWithPath: tool); p.arguments = a; p.standardOutput = FileHandle.nullDevice; p.standardError = FileHandle.nullDevice
      p.terminationHandler = { c.resume(returning: $0.terminationStatus == 0) }
      do { try p.run() } catch { p.terminationHandler = nil; c.resume(returning: false) }
    }
  }

  /// As Yeti quits. The old copy goes only once the new one is in its place.
  @discardableResult
  func swap(into home: URL = Bundle.main.bundleURL) -> Bool {
    guard ready != nil else { return false }
    let fm = FileManager.default, next = home.deletingLastPathComponent().appending(path: ".Yeti-\(UUID().uuidString).app")
    // Yeti marks every file it writes as downloaded. This one was proved to be ours, so macOS need not ask about it.
    func trust(_ a: URL) { for case let f as URL in fm.enumerator(at: a, includingPropertiesForKeys: nil) ?? .init() { removexattr(f.path, "com.apple.quarantine", XATTR_NOFOLLOW) }; removexattr(a.path, "com.apple.quarantine", 0) }
    do { try fm.copyItem(at: staged, to: next); trust(next); _ = try fm.replaceItemAt(home, withItemAt: next); try? fm.removeItem(at: aside); ready = nil; return true }
    catch { try? fm.removeItem(at: next); NSLog("Yeti: update not installed: \(error.localizedDescription)"); return false }
  }
  private var again = false
  func restart() { again = true; NSApp.terminate(nil); again = false }
  /// The last thing before leaving.
  func leave() {
    swap(); guard again else { return }
    let p = Process(); p.executableURL = URL(fileURLWithPath: "/bin/sh"); p.arguments = ["-c", "while kill -0 $0 2>/dev/null; do sleep 0.1; done; open \"$1\"", "\(ProcessInfo.processInfo.processIdentifier)", Bundle.main.bundlePath]; try? p.run()
  }
}
