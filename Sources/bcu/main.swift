import AppKit
import BCUKit

// bcu mcp       the MCP server that Claude starts (also without a word)
// bcu engine    the helper that watches and presses windows; started when needed, leaves after 10 quiet minutes
// bcu status    are the two permissions given?
signal(SIGPIPE, SIG_IGN)
setbuf(stdout, nil)
let command = CommandLine.arguments.dropFirst().first
if command == "engine" { Engine.serve() }
if command == "status" {
    do { let r = try await Engine.ask("status", [:]); print("chrome: \(Web.installed), " + (r.content.first?["text"] as? String ?? "?")); exit(0) } catch { print(error); exit(1) }
}
if command == "--background" || command == nil && Bundle.main.bundleURL.pathExtension == "app" {      // the packaged app, opened by the server or by hand: macOS gives permissions to an app, so the helper lives in one
    Engine.onMissing = Permissions.ask
    if command != "--background" { DispatchQueue.main.async { Permissions.ask() } }
    Engine.serve()
}
let server = MCPServer()
var stops: [DispatchSourceSignal] = []
for s in [SIGTERM, SIGINT, SIGHUP] {
    signal(s, SIG_IGN)
    let src = DispatchSource.makeSignalSource(signal: s, queue: .global())
    src.setEventHandler { server.web.close(); exit(0) }
    src.resume(); stops.append(src)
}
await server.run()
