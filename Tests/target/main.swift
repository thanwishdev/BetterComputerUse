// A small window with every kind of control, used only by the tests. It opens behind other windows and closes by itself.
import AppKit
let log = FileHandle(forWritingAtPath: CommandLine.arguments[1])!
func L(_ s: String) { log.write((s + "\n").data(using: .utf8)!) }
final class Canvas: NSView {
    var dots: [NSPoint] = []
    override var isFlipped: Bool { true }
    override func acceptsFirstMouse(for e: NSEvent?) -> Bool { true }
    override func mouseDown(with e: NSEvent) { let p = convert(e.locationInWindow, from: nil); dots.append(p); needsDisplay = true; L("canvas \(Int(p.x)),\(Int(p.y)) x\(e.clickCount)") }
    override func mouseUp(with e: NSEvent) { let p = convert(e.locationInWindow, from: nil); dots.append(p); needsDisplay = true; L("up \(Int(p.x)),\(Int(p.y))") }
    override func rightMouseDown(with e: NSEvent) { L("right") }
    var turned = 0, tilted = 0
    override func rightMouseDragged(with e: NSEvent) { turned += Int(e.deltaX); tilted += Int(e.deltaY) }      // as a 3D view does: how far, not where
    override func rightMouseUp(with e: NSEvent) { L("turned \(turned),\(tilted)"); turned = 0; tilted = 0 }
    override func draw(_ r: NSRect) { NSColor.systemTeal.setFill(); bounds.fill(); NSColor.red.setFill(); for d in dots { NSRect(x: d.x - 4, y: d.y - 4, width: 8, height: 8).fill() } }
}
final class D: NSObject, NSApplicationDelegate {
    var w: NSWindow!, toast: NSTextField!
    @objc func save() { L("save"); toast.isHidden = false; DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { self.toast.isHidden = true } }
    @objc func wipe() { L("wiped") }   // on purpose shows nothing, to see whether an approved action is repeated
    @objc func menuHit() { L("menu") }
    func applicationDidFinishLaunching(_ n: Notification) {
        let m = NSMenu(), a = NSMenuItem(), f = NSMenuItem(title: "File", action: nil, keyEquivalent: ""), fm = NSMenu(title: "File")
        a.submenu = NSMenu(); m.addItem(a); f.submenu = fm; let x = NSMenuItem(title: "ส่งออก…", action: #selector(menuHit), keyEquivalent: ""); x.target = self; fm.addItem(x); m.addItem(f); NSApp.mainMenu = m
        w = NSWindow(contentRect: NSRect(x: 160, y: 160, width: 620, height: 420), styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false); w.title = "BCU Test"
        let v = w.contentView!
        let b = NSButton(title: "บันทึก", target: self, action: #selector(save)); b.frame = NSRect(x: 20, y: 370, width: 110, height: 30)
        let off = NSButton(title: "ปิดใช้งาน", target: nil, action: nil); off.isEnabled = false; off.frame = NSRect(x: 140, y: 370, width: 110, height: 30)
        let del = NSButton(title: "ลบทั้งหมด", target: self, action: #selector(wipe)); del.frame = NSRect(x: 20, y: 205 + 18, width: 110, height: 28); v.addSubview(del)
        let t = NSTextField(frame: NSRect(x: 20, y: 325, width: 280, height: 26)); t.setAccessibilityLabel("ชื่อ")
        let s = NSSecureTextField(frame: NSRect(x: 20, y: 290, width: 280, height: 26)); s.setAccessibilityLabel("รหัสผ่าน")
        let c = Canvas(frame: NSRect(x: 320, y: 230, width: 280, height: 170))
        toast = NSTextField(labelWithString: "บันทึกแล้ว 7Q"); toast.frame = NSRect(x: 20, y: 240, width: 240, height: 30); toast.font = .boldSystemFont(ofSize: 20); toast.isHidden = true
        let sc = NSScrollView(frame: NSRect(x: 20, y: 20, width: 580, height: 200)), tv = NSTextView(frame: NSRect(x: 0, y: 0, width: 560, height: 200)); sc.hasVerticalScroller = true; tv.string = (1...80).map { "บรรทัดที่ \($0)" }.joined(separator: "\n"); tv.isVerticallyResizable = true; tv.setAccessibilityLabel("บันทึกย่อ"); sc.documentView = tv
        for q in [b, off, t, s, c, toast!, sc] as [NSView] { v.addSubview(q) }
        w.orderBack(nil)
        Timer.scheduledTimer(withTimeInterval: 0.2, repeats: true) { _ in self.state = "field=\(t.stringValue)|secret=\(s.stringValue.count)|scroll=\(Int(sc.contentView.bounds.minY))|len=\(tv.string.count)" }
        DispatchQueue.main.asyncAfter(deadline: .now() + 90) { exit(0) }
    }
    var state = "" { didSet { if state != oldValue { L(state) } } }
}
let a = NSApplication.shared; a.setActivationPolicy(CommandLine.arguments.contains("front") ? .regular : .accessory); let d = D(); a.delegate = d; a.run()
