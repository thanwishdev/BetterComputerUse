// The app of the test of 27 Dec: buttons whose result comes late, a popover with a field, a drawn list, a right-click menu, a field.
import AppKit
let logURL = URL(fileURLWithPath: CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "/tmp/bench.log")
FileManager.default.createFile(atPath: logURL.path, contents: nil)
let h = try! FileHandle(forWritingTo: logURL); let t0 = Date()
func log(_ s: String) { h.write("\(String(format: "%.3f", Date().timeIntervalSince(t0))) \(s)\n".data(using: .utf8)!) }
final class Draw: NSView { var boxAt = CGPoint(x: 40, y: 40), drag: CGPoint?, off: CGFloat = 0
  override var isFlipped: Bool { true }; override var acceptsFirstResponder: Bool { true }; override func acceptsFirstMouse(for e: NSEvent?) -> Bool { true }
  override func draw(_ r: NSRect) { NSColor.white.setFill(); bounds.fill(); for i in 0..<100 { let y = CGFloat(i) * 24 - off; if y > -24, y < bounds.height { ("Drawn \(i + 1)" as NSString).draw(at: CGPoint(x: 150, y: y), withAttributes: [.foregroundColor: NSColor.black]) } }; NSColor.systemBlue.setFill(); NSRect(x: boxAt.x, y: boxAt.y, width: 40, height: 40).fill() }
  func p(_ e: NSEvent) -> CGPoint { convert(e.locationInWindow, from: nil) }
  override func mouseDown(with e: NSEvent) { let q = p(e); log("\(window!.title) draw down \(Int(q.x)),\(Int(q.y)) clicks \(e.clickCount)"); if NSRect(x: boxAt.x, y: boxAt.y, width: 40, height: 40).contains(q) { drag = CGPoint(x: q.x - boxAt.x, y: q.y - boxAt.y) } }
  override func mouseDragged(with e: NSEvent) { if let d = drag { let q = p(e); boxAt = CGPoint(x: q.x - d.x, y: q.y - d.y); needsDisplay = true } }
  override func mouseUp(with e: NSEvent) { if drag != nil { log("\(window!.title) box at \(Int(boxAt.x)),\(Int(boxAt.y))"); drag = nil } }
  override func scrollWheel(with e: NSEvent) { off = min(max(0, off - e.scrollingDeltaY), 2400 - bounds.height); needsDisplay = true; log("\(window!.title) draw scroll to \(Int(off))") }
  override func menu(for e: NSEvent) -> NSMenu? { let m = NSMenu(); for t in ["Copy box", "Colour box"] { let i = NSMenuItem(title: t, action: #selector(pick(_:)), keyEquivalent: ""); i.target = self; m.addItem(i) }; log("\(window!.title) context menu"); return m }
  @objc func pick(_ i: NSMenuItem) { log("\(window!.title) chose \(i.title)") } }
final class Win: NSObject, NSTableViewDataSource, NSTableViewDelegate, NSTextFieldDelegate, NSTextViewDelegate { let w: NSWindow, out = NSTextField(labelWithString: "nothing yet"), late = NSTextField(labelWithString: ""), name = NSTextField(), text = NSTextView(), draw = Draw(), table = NSTableView(); var n = 0
  init(_ title: String, _ at: CGPoint) { w = NSWindow(contentRect: NSRect(x: at.x, y: at.y, width: 760, height: 560), styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false); super.init(); w.title = title; w.isReleasedWhenClosed = false; let c = w.contentView!
    func add(_ v: NSView, _ x: CGFloat, _ y: CGFloat, _ ww: CGFloat, _ hh: CGFloat) { v.frame = NSRect(x: x, y: 560 - y - hh, width: ww, height: hh); v.autoresizingMask = [.minYMargin]; c.addSubview(v) }
    for (i, t) in ["Press me", "Late", "Stages", "Popover"].enumerated() { let b = NSButton(title: t, target: self, action: #selector(hit(_:))); add(b, 16 + CGFloat(i) * 110, 12, 100, 28) }
    add(out, 470, 16, 280, 20); add(late, 470, 40, 280, 20); add(NSTextField(labelWithString: "Name"), 16, 52, 50, 20); name.delegate = self; name.setAccessibilityLabel("Name"); add(name, 70, 50, 240, 24)
    let s = NSScrollView(); s.hasVerticalScroller = true; text.isRichText = false; text.delegate = self; text.isVerticallyResizable = true; text.autoresizingMask = [.width]; text.frame = NSRect(x: 0, y: 0, width: 350, height: 160); s.documentView = text; add(s, 16, 86, 360, 160)
    let ts = NSScrollView(); ts.hasVerticalScroller = true; let col = NSTableColumn(identifier: .init("a")); col.title = "Items"; col.width = 330; table.addTableColumn(col); table.dataSource = self; table.delegate = self; ts.documentView = table; add(ts, 16, 260, 360, 280); add(draw, 390, 86, 354, 454) }
  func numberOfRows(in t: NSTableView) -> Int { 200 }
  func tableView(_ t: NSTableView, viewFor c: NSTableColumn?, row: Int) -> NSView? { NSTextField(labelWithString: "Item \(row + 1)") }
  func tableViewSelectionDidChange(_ n: Notification) { log("\(w.title) row \(table.selectedRow + 1)") }
  func controlTextDidChange(_ n: Notification) { log("\(w.title) name=\(name.stringValue)") }
  func textDidChange(_ n: Notification) { log("\(w.title) text=\(text.string.replacingOccurrences(of: "\n", with: "|"))") }
  var pop: NSPopover?
  @objc func hit(_ b: NSButton) { log("\(w.title) button \(b.title)")
    switch b.title { case "Press me": n += 1; out.stringValue = "pressed \(n)"
    case "Late": late.stringValue = ""; DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) { self.late.stringValue = "late result ready"; log("\(self.w.title) late shown") }
    case "Stages": late.stringValue = "stage one"; DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { self.late.stringValue = "stage two done"; log("\(self.w.title) stage two shown") }
    default: let p = NSPopover(), v = NSViewController(); v.view = NSView(frame: NSRect(x: 0, y: 0, width: 220, height: 60)); let f = NSTextField(frame: NSRect(x: 10, y: 16, width: 200, height: 24)); f.placeholderString = "Find"; f.target = self; f.action = #selector(found(_:)); v.view.addSubview(f); p.contentViewController = v; p.behavior = .transient; p.show(relativeTo: b.bounds, of: b, preferredEdge: .maxY); pop = p } }
  @objc func found(_ f: NSTextField) { log("\(w.title) find=\(f.stringValue)") }
  @objc func save(_ s: Any?) { log("\(w.title) SAVE"); out.stringValue = "saved" } }
final class App: NSObject, NSApplicationDelegate { var ws: [Win] = []
  func applicationDidFinishLaunching(_ n: Notification) { ws = [Win("Alpha", CGPoint(x: 100, y: 500)), Win("Beta", CGPoint(x: 160, y: 440)), Win("Gamma", CGPoint(x: 220, y: 380))]; ws.forEach { $0.w.orderBack(nil) }; log("ready") }
  @objc func save(_ s: Any?) { (ws.first { $0.w == NSApp.mainWindow } ?? ws.first { $0.w == NSApp.keyWindow })?.save(s) ?? log("SAVE no window") }
  @objc func side(_ s: Any?) { let w = ws[1].w, k = NSWindow(contentRect: NSRect(x: w.frame.maxX - 40, y: w.frame.minY + 100, width: 160, height: 200), styleMask: [.borderless], backing: .buffered, defer: false); k.isReleasedWhenClosed = false; k.backgroundColor = .orange; w.addChildWindow(k, ordered: .above); log("side") }
  @objc func panel(_ s: Any?) { log("PANEL \(NSApp.mainWindow?.title ?? "none")") }
  @objc func quit(_ s: Any?) { log("quit"); NSApp.terminate(nil) } }
let a = NSApplication.shared, d = App(); a.delegate = d; a.setActivationPolicy(.accessory)
let bar = NSMenu(); func menu(_ t: String, _ i: [NSMenuItem]) { let m = NSMenu(title: t), it = NSMenuItem(title: t, action: nil, keyEquivalent: ""); i.forEach { m.addItem($0) }; it.submenu = m; bar.addItem(it) }
func item(_ t: String, _ s: Selector?, _ k: String) -> NSMenuItem { let i = NSMenuItem(title: t, action: s, keyEquivalent: k); if s == #selector(App.save) || s == #selector(App.side) || s == #selector(App.panel) || s == #selector(App.quit) { i.target = d }; return i }
menu("Bench", [item("Quit Bench", #selector(App.quit), "q")]); menu("File", [item("Save", #selector(App.save), "s"), item("Settings…", #selector(App.panel), ","), item("Side", #selector(App.side), ""), item("Never", nil, "")])
menu("Edit", [item("Undo", Selector(("undo:")), "z"), item("Copy", #selector(NSText.copy(_:)), "c"), item("Select All", #selector(NSText.selectAll(_:)), "a")]); a.mainMenu = bar; a.run()
