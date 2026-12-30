import AppKit
import WebKit

/// REAL=<folder>: installs real extensions from the Chrome store and photographs what happens. Needs the network; not part of test.sh.
func runReal(_ b: Browser) async {
  setbuf(stdout, nil)
  let env = ProcessInfo.processInfo.environment, wait = { (s: Double) in _ = try? await Task.sleep(for: .seconds(s)) }
  let names = ["eimadpbcbfnmbkopoojfekhnkhdbieeh": "dark-reader", "ddkjiahejlhfcafbddmgiahcphecmpfh": "ubol", "aeblfdkhhhdcdjpifhhbdiojplfjncoa": "1password", "nngceckbapebfimnlniiiahkandclblb": "bitwarden"]
  await wait(3)
  if env["AGAIN"] != nil { print("reopened with", b.extensions.list.map { "\($0.record.name) \($0.record.version) errors=\($0.context.errors.count)" }); await wait(3); await shoot(b, "ext-reopened"); exit(0) }
  let ids = env["ONLY"].map { [$0] } ?? Array(names.keys)
  if env["ONLY"] == nil {
    b.open(URL(string: "https://chromewebstore.google.com/detail/dark-reader/eimadpbcbfnmbkopoojfekhnkhdbieeh"), opener: nil, background: false); await wait(6); await shoot(b, "ext-store")
    b.extensions.addFromStore("eimadpbcbfnmbkopoojfekhnkhdbieeh"); for _ in 0..<60 where b.window.attachedSheet == nil { await wait(0.25) }
    await wait(0.6); if let s = b.window.attachedSheet { await shoot(b, "ext-question", window: s); b.window.endSheet(s, returnCode: .alertSecondButtonReturn) }; await wait(1)
    print("cancel installs nothing:", b.extensions.list.isEmpty)
  }
  for id in ids { do { try await b.extensions.addFromStoreNow(id); print("installed", names[id] ?? id) } catch { print("FAILED", id, error.localizedDescription) } }
  let t = b.open(URL(string: env["PAGE"] ?? "https://en.wikipedia.org/wiki/Yeti"), opener: nil, background: false); await wait(8); await shoot(b, "ext-page")
  for x in b.extensions.list {
    let n = names[x.record.id] ?? "x", before = b.tabs.count
    b.select(t); await wait(0.5); b.extensions.perform(x.context); await wait(5)
    let a = x.context.action(for: b.current)
    if b.tabs.count > before { print(n, "opened a tab:", b.current?.url?.absoluteString.prefix(90) ?? ""); await shoot(b, "ext-" + n) } else if let p = a?.popupPopover, let w = p.contentViewController?.view.window, let pw = a?.popupWebView {
      print(n, "popup", p.isShown, pw.frame.size, w.frame)
      if let i = try? await pw.takeSnapshot(configuration: nil) { try? NSBitmapImageRep(data: i.tiffRepresentation!)?.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: env["REAL"]! + "/ext-\(n).png")) }
      a?.closePopup()
    } else { print(n, "no popup") }
    print(n, "errors:", x.context.errors.map { String($0.localizedDescription.prefix(110)) })
  }
  b.save(now: true); exit(0)
}
