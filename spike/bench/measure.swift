// measure <settle-seconds[,more…]> <binary> [args…] → JSON: ms to first window, phys_footprint MB of every process the app is responsible for
import AppKit
@_silgen_name("responsibility_get_pid_responsible_for_pid") func responsible(_ p: pid_t) -> pid_t
func foot(_ p: pid_t) -> UInt64 {
  var i = rusage_info_v4()
  let r = withUnsafeMutablePointer(to: &i) { $0.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { proc_pid_rusage(p, RUSAGE_INFO_V4, $0) } }
  return r == 0 ? i.ri_phys_footprint : 0
}
let a = CommandLine.arguments
let settles = a[1].split(separator: ",").map { Double($0)! }
typealias DisclaimFn = @convention(c) (UnsafeMutablePointer<posix_spawnattr_t?>, Int32) -> Int32
var attr: posix_spawnattr_t?; posix_spawnattr_init(&attr)
// the child must be responsible for itself, else its helpers count under the terminal
let f = unsafeBitCast(dlsym(UnsafeMutableRawPointer(bitPattern: -2), "responsibility_spawnattrs_setdisclaim"), to: DisclaimFn.self)
_ = f(&attr, 1)
var pid: pid_t = 0
var argv: [UnsafeMutablePointer<CChar>?] = a[2...].map { strdup($0) }; argv.append(nil)
var fa: posix_spawn_file_actions_t?; posix_spawn_file_actions_init(&fa)
posix_spawn_file_actions_addopen(&fa, 1, "/dev/null", O_WRONLY, 0); posix_spawn_file_actions_addopen(&fa, 2, "/dev/null", O_WRONLY, 0)
let t0 = DispatchTime.now().uptimeNanoseconds
posix_spawn(&pid, a[2], &fa, &attr, argv, environ)
var ms = -1.0
for _ in 0..<4000 {
  let l = CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as! [[String: Any]]
  if l.contains(where: { ($0[kCGWindowOwnerPID as String] as? pid_t) == pid && (($0[kCGWindowBounds as String] as? [String: Double])?["Height"] ?? 0) > 300 }) { ms = Double(DispatchTime.now().uptimeNanoseconds - t0) / 1e6; break }
  usleep(2000)
}
var before = 0.0
for settle in settles {
Thread.sleep(forTimeInterval: settle - before); before = settle
var pids = [pid_t](repeating: 0, count: 8192)
let n = Int(proc_listallpids(&pids, Int32(pids.count * 4)))
let mine = pids[0..<n].filter { $0 == pid || responsible($0) == pid }
let mb = Double(mine.map(foot).reduce(0, +)) / 1048576
print(String(format: "{\"ms\":%.0f,\"mb\":%.0f,\"shell_mb\":%.1f,\"procs\":%d}", ms, mb, Double(foot(pid)) / 1048576, mine.count))
}
kill(pid, SIGTERM); usleep(1_500_000); kill(pid, SIGKILL)
