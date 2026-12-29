// Awkward situations on purpose: late answers, late windows, a resize, a slow app, and a small drawn game without named controls. Used only by the tests; stays behind and closes by itself.
import AppKit
let log = FileHandle(forWritingAtPath: CommandLine.arguments[1])!
func L(_ s: String) { log.write((s + "\n").data(using: .utf8)!) }
func later(_ ms: Int, _ f: @escaping () -> Void) { DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(ms), execute: f) }
final class Rows: NSView {
    var picked = 0; override var isFlipped: Bool { true }
    override func acceptsFirstMouse(for e: NSEvent?) -> Bool { true }
    override func mouseDown(with e: NSEvent) { usleep(150_000); picked = Int(convert(e.locationInWindow, from: nil).y / 20); L("row \(picked)"); needsDisplay = true }
    override func draw(_ r: NSRect) { NSColor.white.setFill(); bounds.fill(); NSColor.systemBlue.setFill(); NSRect(x: 0, y: Double(picked) * 20, width: bounds.width, height: 20).fill() }
}
final class Game: NSView {
    var state = "menu", x = 0.0; override var isFlipped: Bool { true }
    override func acceptsFirstMouse(for e: NSEvent?) -> Bool { true }
    override func isAccessibilityElement() -> Bool { false }
    override func mouseDown(with e: NSEvent) {
        let p = convert(e.locationInWindow, from: nil)
        if state == "menu", NSRect(x: 90, y: 80, width: 120, height: 40).contains(p) { L("start"); state = "loading"; later(900) { self.state = "play"; L("play") } }
        else if state == "play", NSRect(x: 90, y: 130, width: 120, height: 40).contains(p) { L("jump"); state = "won" } else { L("miss \(state)") }
        needsDisplay = true
    }
    override func draw(_ r: NSRect) {
        NSColor(red: 0.1, green: 0.12, blue: 0.3, alpha: 1).setFill(); bounds.fill()
        func t(_ s: String, _ x: Double, _ y: Double) { (s as NSString).draw(at: NSPoint(x: x, y: y), withAttributes: [.font: NSFont.boldSystemFont(ofSize: 22), .foregroundColor: NSColor.white]) }
        func b(_ s: String, _ y: Double) { NSColor.systemGreen.setFill(); NSBezierPath(roundedRect: NSRect(x: 90, y: y, width: 120, height: 40), xRadius: 8, yRadius: 8).fill(); t(s, 112, y + 6) }
        switch state { case "menu": b("START", 80); case "loading": t("Loading", 100, 90)
        case "play": t("Level 1", 100, 20); b("JUMP", 130); NSColor.orange.setFill(); NSRect(x: x, y: 70, width: 24, height: 24).fill()
        default: t("ชนะแล้ว", 100, 80) }
    }
}
final class D: NSObject, NSApplicationDelegate {
    let spin = NSView(frame: NSRect(x: 420, y: 60, width: 24, height: 24)); var spinning = false, turn = 0
    var w: NSWindow!, label: NSTextField!, extra: [NSWindow] = [], rows: Rows!, game: Game!
    func button(_ t: String, _ x: Double, _ y: Double, _ f: @escaping () -> Void) { let b = Button(title: t, target: nil, action: nil); b.f = f; b.target = b; b.action = #selector(Button.hit); b.frame = NSRect(x: x, y: y, width: 90, height: 28); w.contentView!.addSubview(b) }
    final class Button: NSButton { var f: () -> Void = {}; @objc func hit() { f() } }
    func open(_ name: String) { let n = NSWindow(contentRect: NSRect(x: 300, y: 300, width: 300, height: 120), styleMask: [.titled], backing: .buffered, defer: false); n.isReleasedWhenClosed = false; n.title = name
        let b = Button(title: "ปิด " + name, target: nil, action: nil); b.f = { L("closed " + name); n.close(); self.w.makeMain() }; b.target = b; b.action = #selector(Button.hit); b.frame = NSRect(x: 90, y: 40, width: 120, height: 30); n.contentView!.addSubview(b)
        extra.append(n); n.orderBack(nil); n.makeMain(); L("opened " + name) }
    func applicationDidFinishLaunching(_ n: Notification) {
        w = NSWindow(contentRect: NSRect(x: 200, y: 200, width: 640, height: 400), styleMask: [.titled, .resizable], backing: .buffered, defer: false); w.title = "Stage"
        label = NSTextField(labelWithString: "ready"); label.font = .boldSystemFont(ofSize: 24); label.frame = NSRect(x: 20, y: 350, width: 300, height: 34); w.contentView!.addSubview(label)
        var n = 0
        for (i, ms) in [0, 50, 150, 250].enumerated() { button("late \(ms)", 20 + Double(i) * 95, 300) { n += 1; let k = n; let f = { self.label.stringValue = "answer \(k)"; L("answer \(k)") }; if ms == 0 { f() } else { later(ms, f) } } }
        for (i, ms) in [100, 250].enumerated() { button("win \(ms)", 20 + Double(i) * 95, 260) { later(ms) { self.open("W\(ms)") } } }
        button("two", 210, 260) { self.label.stringValue = "half"; later(80) { self.label.stringValue = "whole"; L("whole") } }
        button("grow", 305, 260) { var f = self.w.frame; f.size.width += 80; f.size.height += 40; self.w.setFrame(f, display: true); L("grown") }
        button("delete", 400, 300) { L("delete row \(self.rows.picked)") }
        button("alert", 400, 260) { later(1) { let a = NSAlert(); a.messageText = "Really?"; a.addButton(withTitle: "Yes"); L("alert"); _ = a.runModal(); L("alert closed") } }
        button("ask", 20, 226) { let a = NSAlert(); a.messageText = "Now?"; a.addButton(withTitle: "Sure"); L("ask"); _ = a.runModal(); L("ask closed") }
        button("spin", 115, 226) { self.spinning.toggle(); self.spin.isHidden = !self.spinning; L("spin") }
        button("slow", 210, 226) { L("slow"); later(1000) { self.button("born", 305, 226) { L("born pressed") } } }
        button("play", 500, 260) { self.game.state = "menu"; self.game.needsDisplay = true }
        rows = Rows(frame: NSRect(x: 500, y: 300, width: 120, height: 80)); game = Game(frame: NSRect(x: 20, y: 20, width: 300, height: 200)); w.contentView!.addSubview(rows); w.contentView!.addSubview(game)
        spin.wantsLayer = true; spin.isHidden = true; w.contentView!.addSubview(spin)
        w.orderBack(nil)
        Timer.scheduledTimer(withTimeInterval: 1.0 / 60, repeats: true) { _ in if self.spinning { self.turn += 1; self.spin.layer!.backgroundColor = self.turn % 4 < 2 ? NSColor.white.cgColor : NSColor.black.cgColor }; if self.game.state == "play" { self.game.x = (self.game.x + 3).truncatingRemainder(dividingBy: 280); self.game.needsDisplay = true } }
        later(180_000) { exit(0) }
    }
}
let a = NSApplication.shared; a.setActivationPolicy(.accessory); let d = D(); a.delegate = d; a.run()
