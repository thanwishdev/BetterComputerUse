// Real macOS drag and drop: words dragged from the left box to the right one through the system's drag session. dnd <log>
import AppKit
FileManager.default.createFile(atPath: CommandLine.arguments[1], contents: nil); let log = FileHandle(forWritingAtPath: CommandLine.arguments[1])!
func L(_ s: String) { log.write((s + "\n").data(using: .utf8)!) }
final class From: NSView, NSDraggingSource { var down: NSPoint?
    override func acceptsFirstMouse(for e: NSEvent?) -> Bool { true }
    override func draw(_ r: NSRect) { NSColor.systemOrange.setFill(); bounds.fill() }
    func draggingSession(_ s: NSDraggingSession, sourceOperationMaskFor c: NSDraggingContext) -> NSDragOperation { .copy }
    func draggingSession(_ s: NSDraggingSession, endedAt p: NSPoint, operation o: NSDragOperation) { L("ended \(o.rawValue)") }
    override func mouseDown(with e: NSEvent) { down = e.locationInWindow }
    override func mouseDragged(with e: NSEvent) { guard let d = down, hypot(e.locationInWindow.x - d.x, e.locationInWindow.y - d.y) > 4 else { return }; down = nil
        let i = NSDraggingItem(pasteboardWriter: "word" as NSString); i.setDraggingFrame(bounds, contents: NSImage(size: bounds.size, flipped: false) { NSColor.orange.setFill(); $0.fill(); return true }); beginDraggingSession(with: [i], event: e, source: self); L("began") } }
final class To: NSView { override init(frame f: NSRect) { super.init(frame: f); registerForDraggedTypes([.string]) }; required init?(coder: NSCoder) { fatalError() }
    override func draw(_ r: NSRect) { NSColor.systemGreen.setFill(); bounds.fill() }
    override func draggingEntered(_ s: NSDraggingInfo) -> NSDragOperation { .copy }
    override func performDragOperation(_ s: NSDraggingInfo) -> Bool { L("DROPPED"); return true } }
let a = NSApplication.shared; a.setActivationPolicy(.accessory)
let w = NSWindow(contentRect: NSRect(x: 200, y: 200, width: 600, height: 300), styleMask: [.titled], backing: .buffered, defer: false); w.title = "DnD"
w.contentView!.addSubview(From(frame: NSRect(x: 40, y: 80, width: 120, height: 120))); w.contentView!.addSubview(To(frame: NSRect(x: 400, y: 60, width: 160, height: 160))); w.orderBack(nil); L("ready")
DispatchQueue.main.asyncAfter(deadline: .now() + 60) { exit(0) }; a.run()
