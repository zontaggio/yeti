import AppKit
switch CommandLine.arguments.dropFirst().first { // other lives of the same program: they open no window
case "--filters": Blocker.build(Array(CommandLine.arguments.dropFirst(2)))
case "mcp": Bridge.mcp()
case "do": Bridge.command(Array(CommandLine.arguments.dropFirst(2)))
default: break
}
let app = NSApplication.shared
let browser = Browser()
app.setActivationPolicy(.regular)
app.delegate = browser
app.run()
