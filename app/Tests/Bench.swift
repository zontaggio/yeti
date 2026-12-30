import AppKit

/// BENCH="url url …": opens every site for real, then at 12 s lets all but the one in front sleep, by the normal rules under critical pressure.
func runBench(_ b: Browser) async {
  let urls = ProcessInfo.processInfo.environment["BENCH"]!.split(separator: " ").compactMap { URL(string: String($0)) }
  for u in urls.dropFirst() { b.open(u, opener: nil, background: true) }
  b.open(urls[0], opener: nil, background: false)
  try? await Task.sleep(for: .seconds(Double(ProcessInfo.processInfo.environment["WAIT"] ?? "") ?? 12))
  var log = "awake before: \(b.tabs.filter(\.awake).count)\n"
  for t in b.tabs where t !== b.current { log += "\(t.host): \(await t.trySleep(pressure: .critical))\n" }
  try? log.write(toFile: ProcessInfo.processInfo.environment["YETI_HOME"]! + "/bench.txt", atomically: true, encoding: .utf8)
}
