import AppKit
import WebKit
let app = NSApplication.shared
app.setActivationPolicy(.regular)
let w = NSWindow(contentRect: NSRect(x: 200, y: 200, width: 1100, height: 720), styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
let root = NSView(frame: w.contentLayoutRect)
w.contentView = root
var views: [WKWebView] = []
for u in CommandLine.arguments.dropFirst() {
  let v = WKWebView(frame: NSRect(x: 220, y: 0, width: 880, height: 720))
  v.load(URLRequest(url: URL(string: u)!)); root.addSubview(v); views.append(v)
}
w.makeKeyAndOrderFront(nil)
app.run()
