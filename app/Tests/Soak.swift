import AppKit
import WebKit

/// SOAK="url url …" MINUTES=60 EVERY=0.5: changes tab without rest and writes, each minute, what the session costs. Not part of test.sh.
func runSoak(_ b: Browser) async {
  setbuf(stdout, nil)
  let env = ProcessInfo.processInfo.environment, urls = env["SOAK"]!.split(separator: " ").compactMap { URL(string: String($0)) }
  let every = Double(env["EVERY"] ?? "") ?? 0.5, end = Date().addingTimeInterval((Double(env["MINUTES"] ?? "") ?? 60) * 60)
  for u in urls { b.open(u, opener: nil, background: false); try? await Task.sleep(for: .seconds(1.5)) }
  for t in b.tabs { if let w = t.web, w.responds(to: Selector(("_setWindowOcclusionDetectionEnabled:"))) { w.setValue(false, forKey: "windowOcclusionDetectionEnabled") } } // a locked Mac counts as a visible window
  var shows = 0, mark = Date(), i = 0
  print("time\tshows\tsurfaces\trenewed\tgpu pid\tawake\tcanvas\tpage")
  while Date() < end {
    i += 1; b.select(b.tabs[i % b.tabs.count]); shows += 1
    try? await Task.sleep(for: .seconds(every))
    if Date() >= mark {
      mark = Date().addingTimeInterval(60)
      let pid = b.current?.web.flatMap(Endurance.graphics) ?? 0
      await Browser.endurance.check(); let n = Browser.endurance.count
      let gl = try? await b.current?.web?.callAsyncJavaScript("const g=document.createElement('canvas').getContext('webgl');if(!g)return 'dead';g.clearColor(1,0,0,1);g.clear(g.COLOR_BUFFER_BIT);const p=new Uint8Array(4);g.readPixels(0,0,1,1,g.RGBA,g.UNSIGNED_BYTE,p);g.getExtension('WEBGL_lose_context')?.loseContext();return p[0]==255?'ok':'dead'", contentWorld: .page) as? String
      print("\(Date().formatted(date: .omitted, time: .standard))\t\(shows)\t\(n)\t\(Browser.endurance.renewed)\t\(pid)\t\(b.tabs.filter(\.awake).count)\t\(gl ?? "?")\t\((try? await b.current?.web?.callAsyncJavaScript("return document.visibilityState", contentWorld: .page) as? String) ?? "?")")
    }
  }
  exit(0)
}
