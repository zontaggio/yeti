import AppKit
if CommandLine.arguments.dropFirst().first == "--filters" { Blocker.build(Array(CommandLine.arguments.dropFirst(2))) }
let app = NSApplication.shared
let browser = Browser()
app.setActivationPolicy(.regular)
app.delegate = browser
app.run()
