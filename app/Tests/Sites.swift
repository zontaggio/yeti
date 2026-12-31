import AppKit
import WebKit

/// SITES="url url …" SHOTS=<folder>: opens real sites one by one, photographs each and says what it loaded. Needs the network; not part of test.sh.
func runSites(_ b: Browser) async {
  setbuf(stdout, nil)
  let env = ProcessInfo.processInfo.environment, wait = { (s: Double) in _ = try? await Task.sleep(for: .seconds(s)) }
  b.engine.ready {}; for _ in 0..<80 where !Blocker.shared.full && env["YETI_FILTERS"] == nil { await wait(0.5) }
  print("full lists:", Blocker.shared.full, "\nms\trequests\tMB\tsite")
  for u in env["SITES"]!.split(separator: " ").compactMap({ URL(string: String($0)) }) {
    let t0 = Date(), t = b.open(u, opener: nil, background: false); await wait(0.3)
    while t.web?.isLoading == true, Date().timeIntervalSince(t0) < 15 { await wait(0.05) }
    let ms = Int(Date().timeIntervalSince(t0) * 1000); await wait(3)
    let r = try? await t.web?.callAsyncJavaScript("const e=performance.getEntriesByType('resource');return e.length+'\\t'+(e.reduce((s,x)=>s+(x.encodedBodySize||0),0)/1e6).toFixed(1)", contentWorld: .page) as? String
    print("\(ms)\t\(r ?? "?")\t\(t.host)\t\(t.failure ?? "")")
    if let i = try? await t.web?.takeSnapshot(configuration: nil), let d = i.tiffRepresentation { try? NSBitmapImageRep(data: d)?.representation(using: .jpeg, properties: [.compressionFactor: 0.6])?.write(to: URL(fileURLWithPath: env["SHOTS"]! + "/\(t.host).jpg")) }
    b.close(t, undoable: false); await wait(0.3)
  }
  exit(0)
}
