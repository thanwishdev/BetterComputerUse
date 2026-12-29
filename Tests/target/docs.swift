import AppKit
// Three windows of the same size, like documents: the menu acts on the main one, and items are grey unless the main window allows them.   docs <log>
let log = FileHandle(forWritingAtPath: CommandLine.arguments[1])!
func say(_ s: String) { log.write(Data("\(Date().timeIntervalSince1970) \(s)\n".utf8)) }
final class Wheel: NSView {      // knows nothing of Accessibility and has no scroll bar, like a drawn list
    var y = 0.0; override var isFlipped: Bool { true }
    override func scrollWheel(with e: NSEvent) { let was = y; y = max(0, min(300, y - e.scrollingDeltaY)); if y != was { needsDisplay = true }; say("wheel \(Int(y))") }
    override func draw(_ r: NSRect) { NSColor.white.setFill(); r.fill(); for i in 0..<30 { ((bounds.width > 200 ? "row \(i) of the list" : "row \(i)") as NSString).draw(at: NSPoint(x: 8, y: Double(i) * 22 - y)) } }
    override func isAccessibilityElement() -> Bool { false }
}
final class Doc: NSWindowController, NSTextViewDelegate, NSMenuItemValidation, NSWindowDelegate {
    let name: String, text = NSTextView(frame: NSRect(x: 0, y: 0, width: 420, height: 380)), wheel = Wheel(frame: NSRect(x: 430, y: 0, width: 150, height: 200)); var edited = false, zoom = 1
    init(_ n: String, _ i: Int) {
        name = n
        let w = NSWindow(contentRect: NSRect(x: 200 + i * 30, y: 300 - i * 30, width: 600, height: 400), styleMask: [.titled, .closable], backing: .buffered, defer: false)
        super.init(window: w); w.title = n; w.isReleasedWhenClosed = false; w.delegate = self
        text.string = String(repeating: "line of \(n)\n", count: 8); text.delegate = self; text.isVerticallyResizable = false; text.drawsBackground = true; text.textColor = .black; text.backgroundColor = .white; w.contentView!.addSubview(text); w.contentView!.addSubview(wheel); wheel.clipsToBounds = true; w.orderFrontRegardless()
    }
    required init?(coder: NSCoder) { nil }
    func windowDidBecomeMain(_ n: Notification) { say("main \(name)") }
    func textDidChange(_ n: Notification) { edited = true; DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { self.window!.title = self.name + " - Edited" }; say("edit \(name)") }
    @objc func saveDoc(_ s: Any?) { edited = false; window!.title = name; say("save \(name)") }
    @objc func zoomIn(_ s: Any?) { zoom += 1; text.font = .systemFont(ofSize: 12 + Double(zoom) * 3); say("zoom \(name)") }
    @objc func never(_ s: Any?) { say("never") }
    // the trouble is told a while later, in a window of its own that does not come to the front
    @objc func fails(_ s: Any?) { DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { let n = Doc("Notice", docs.count); docs.append(n); n.text.string = "The printer is out of paper"; n.window!.orderBack(nil); say("notice") } }
    @objc func twin(_ s: Any?) { let n = Doc(name, docs.count); docs.append(n); n.text.string = "the second one"; n.window!.orderBack(nil); say("twin") }
    // like Finder: the new window is there, but the old one is still called the main one
    @objc func newQuiet(_ s: Any?) { let n = Doc("delta", docs.count); docs.append(n); n.window!.makeFirstResponder(n.text); n.window!.orderFront(nil); say("new") }
    @objc func newDoc(_ s: Any?) { DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) { let n = Doc("delta", docs.count); docs.append(n); n.window!.makeFirstResponder(n.text); n.window!.makeKeyAndOrderFront(nil); say("new") } }
    // answers half a second later, as a search box does
    @objc func slow(_ s: Any?) { text.string = "searching\n"; DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { self.text.string = "found 7 things\n"; say("found") } }
    // saves first and closes a while later, as TextEdit does
    @objc func shut(_ s: Any?) { DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { self.window!.close(); say("closed \(self.name)") } }
    func validateMenuItem(_ m: NSMenuItem) -> Bool { m.action == #selector(saveDoc) ? edited : m.action != #selector(never) }
}
/// A large window that draws its own small letters and tells macOS nothing about them, like Roblox Studio.
final class Drawn: NSView {
    var typed = "", value = "0.5"; override var isFlipped: Bool { true }; override var acceptsFirstResponder: Bool { true }; override func isAccessibilityElement() -> Bool { false }
    override func keyDown(with e: NSEvent) { typed += e.characters ?? ""; say("typed \(typed)"); needsDisplay = true }
    override func mouseDown(with e: NSEvent) { say("press"); DispatchQueue.main.asyncAfter(deadline: .now() + 0.7) { self.value = "0.3"; self.needsDisplay = true; say("value") } }
    override func draw(_ r: NSRect) { NSColor.white.setFill(); bounds.fill(); func t(_ s: String, _ x: Double, _ y: Double, _ z: Double) { (s as NSString).draw(at: NSPoint(x: x, y: y), withAttributes: [.font: NSFont.systemFont(ofSize: z), .foregroundColor: NSColor.darkGray]) }
        t("Transparency", 1500, 300, 9); t(value, 1590, 300, 9); t("Search: " + typed, 60, 60, 14) }
}
final class Deaf: NSWindow { override var canBecomeKey: Bool { true } }
NSApplication.shared.setActivationPolicy(.accessory)
let bar = NSMenu(); func menu(_ t: String, _ i: [(String, Selector, String)]) { let m = NSMenu(title: t), h = NSMenuItem(title: t, action: nil, keyEquivalent: ""); for x in i { m.addItem(withTitle: x.0, action: x.1, keyEquivalent: x.2) }; h.submenu = m; bar.addItem(h) }
menu("Docs", [("Quit Docs", #selector(NSApplication.terminate(_:)), "q")]); menu("File", [("Save", #selector(Doc.saveDoc), "s"), ("Never", #selector(Doc.never), ""), ("New", #selector(Doc.newDoc), "n"), ("New Behind", #selector(Doc.newQuiet), ""), ("Send Copy", #selector(Doc.fails), ""), ("Twin", #selector(Doc.twin), ""), ("Close", #selector(Doc.shut), "")]); menu("View", [("Zoom In", #selector(Doc.zoomIn), ""), ("Search", #selector(Doc.slow), "")])
NSApp.mainMenu = bar
var docs: [Doc] = []
// windows only once the app has started, or macOS brings it to the front
final class D: NSObject, NSApplicationDelegate { func applicationDidFinishLaunching(_ n: Notification) { open() } }
var large: NSWindow?
func open() {
    if CommandLine.arguments.contains("drawn") { let w = Deaf(contentRect: NSRect(x: 0, y: 0, width: 1700, height: 900), styleMask: [.titled], backing: .buffered, defer: false), v = Drawn(frame: NSRect(x: 0, y: 0, width: 1700, height: 900)); w.title = "drawn"; w.isReleasedWhenClosed = false; w.contentView = v; w.orderFrontRegardless(); w.makeFirstResponder(v); large = w; say("ready"); return }
    // one document whose lines are short, with much empty space beside them, and a hidden panel kept for later, as TextEdit does
    if CommandLine.arguments.contains("lone") {
        docs = [Doc("lone", 0)]; let w = docs[0].window!; docs[0].text.removeFromSuperview(); docs[0].wheel.frame = NSRect(x: 0, y: 0, width: 600, height: 400)
        let p = NSPanel(contentRect: NSRect(x: 100, y: 100, width: 500, height: 300), styleMask: [.titled], backing: .buffered, defer: false); p.isReleasedWhenClosed = false; p.title = "Open"; p.alphaValue = 0.01; p.orderBack(nil); large = p; DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { p.orderOut(nil) }
        w.makeFirstResponder(docs[0].wheel); say("ready"); return
    }
    docs = ["alpha", "beta", "gamma"].enumerated().map { Doc($1, $0) }
    docs.forEach { d in d.window!.makeFirstResponder(d.text) }
    // a clock at the top right, so that something always changes that has nothing to do with the last step
    let clocks = docs.map { d in let f = NSTextField(labelWithString: "0"); f.frame = NSRect(x: 440, y: 360, width: 100, height: 20); d.window!.contentView!.addSubview(f); return f }
    var n = 0; if CommandLine.arguments.count > 2 { Timer.scheduledTimer(withTimeInterval: 0.15, repeats: true) { _ in n += 1; clocks.forEach { $0.stringValue = "\(n)" } } }
    DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { say("ready") }
}
let d = D(); NSApp.delegate = d
NSApp.run()
