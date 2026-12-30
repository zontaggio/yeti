import AppKit
let app = NSApplication.shared
let browser = Browser()
app.setActivationPolicy(.regular)
app.delegate = browser
app.run()
