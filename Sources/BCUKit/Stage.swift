import AppKit
import SwiftUI

/// Shows the person what is being done, when they asked to watch: glass with light in it closes round each control as it is used, and a line of the same glass under the window says what the job is.
/// The work is not slowed down for it. All of it is drawn in a clear window of our own above the real one; it takes no clicks and goes away by itself. The app is not changed, the person's own pointer does not move, and the pictures Claude gets contain none of it.
@MainActor public final class Stage: NSObject {
    public static let shared = Stage()
    private var panel: NSPanel?, area = CGRect.null, link: CADisplayLink?
    private let root = CALayer(), scene = Scene()
    private var place: CGRect?, spot: CGPoint?, covers: [(place: CGRect, layer: CALayer)] = [], inks: [Ink] = [], over = 0.0, idle = 0.0, count = 0, below: (id: Int, at: CGRect)?, asked = 0.0
    private static let stays = 2.0      // how long everything stays after the last step

    // MARK: the clear window; places are points from the top left of the main screen, as Accessibility gives them

    private final class Clear: NSPanel {
        /// The system draws glass clear only in the active window, and frosted elsewhere. This window is never active, so it says it is, for looks only.
        @objc(_hasActiveAppearance) dynamic func looksActive() -> Bool { true }
        @objc(_hasKeyAppearance) dynamic func looksKey() -> Bool { true }
    }
    private func open(_ window: CGRect) {
        let want = CGRect(x: window.minX - 60, y: window.minY - 60, width: window.width + 120, height: window.height + 170), tall = NSScreen.screens.first?.frame.height ?? 0
        if panel == nil {
            GlowView.warm()
            let p = Clear(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
            p.isOpaque = false; p.backgroundColor = .clear; p.hasShadow = false; p.ignoresMouseEvents = true; p.hidesOnDeactivate = false; p.isReleasedWhenClosed = false; p.animationBehavior = .none
            p.level = ProcessInfo.processInfo.environment["BCU_STAGE"].flatMap(Int.init).map(NSWindow.Level.init(rawValue:)) ?? .floating      // tests put it out of sight
            p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle, .transient]; p.appearance = NSAppearance(named: .darkAqua)      // the glass has its own dark body, so words read the same over anything
            final class Flipped: NSView { override var isFlipped: Bool { true } }
            let v = Flipped(), under = Flipped(), glass = NSHostingView(rootView: Surface(m: scene)); under.layer = root; under.wantsLayer = true; root.isGeometryFlipped = true; glass.sizingOptions = []; glass.safeAreaRegions = []
            root.actions = ["sublayers": NSNull()]      // otherwise the whole picture fades into the next one whenever a light goes
            p.contentView = v; for i in [under, glass] { i.autoresizingMask = [.width, .height]; v.addSubview(i); i.frame = v.bounds }; panel = p
        }
        if want != area { area = want; panel?.setFrame(CGRect(x: want.minX, y: tall - want.maxY, width: want.width, height: want.height), display: false); uncover(); place = nil; spot = nil; scene.rings = [] }
        if NSApp?.isHidden == true { NSApp.unhideWithoutActivation() }      // the helper is started hidden, and macOS shows no window of a hidden app
        if panel?.isVisible != true { panel?.orderFrontRegardless() }
        below = MacApps.unseen ? nil : Stage.under(window); asked = now()
        if link == nil { link = panel?.displayLink(target: self, selector: #selector(tick)); link?.preferredFrameRateRange = .init(minimum: 60, maximum: 120, preferred: 120); link?.add(to: .main, forMode: .common) }
        // under the window where there is room, otherwise inside at the bottom
        let screen = NSScreen.screens.first { $0.frame.contains(CGPoint(x: window.midX, y: tall - window.midY)) } ?? NSScreen.main, below = window.maxY + 12 + Line.tall < tall - (screen?.visibleFrame.minY ?? 0)
        let c = CGPoint(x: window.midX - want.minX, y: (below ? window.maxY + 12 + Line.tall / 2 : window.maxY - Line.tall / 2 - 18) - want.minY); if scene.middle != c { scene.middle = c }
        idle = now() + Stage.stays
    }
    public func clear() { link?.invalidate(); link = nil; uncover(); inks.forEach { $0.removeFromSuperlayer() }; inks = []; place = nil; spot = nil; scene.rings = []; below = nil; say("", .working); panel?.orderOut(nil) }
    private func here(_ r: CGRect) -> CGRect { r.offsetBy(dx: -area.minX, dy: -area.minY) }
    private func quiet(_ f: () -> Void) { CATransaction.begin(); CATransaction.setDisableActions(true); f(); CATransaction.commit() }
    private func say(_ w: String?, _ f: Scene.Face) { if let w, w != scene.words { scene.words = w }; if f != scene.face { scene.face = f }; scene.feel.face = f }
    private func way(_ a: CGPoint?, _ b: CGPoint?) -> CGVector { guard let a, let b, hypot(b.x - a.x, b.y - a.y) > 4 else { return .zero }; let d = hypot(b.x - a.x, b.y - a.y); return CGVector(dx: (b.x - a.x) / d, dy: (b.y - a.y) / d) }
    private func middle(_ r: CGRect) -> CGPoint { CGPoint(x: r.midX, y: r.midY) }
    private func leave(to: CGRect? = nil) { place = nil; for r in scene.rings { r.feel.leave(to: way(spot, to.map(middle))) } }
    private func ring(_ r: CGRect, _ radius: Double) { count += 1; place = r; scene.rings.append(.init(id: count, rect: here(r), radius: radius, feel: Feel(from: way(middle(r), spot)))); spot = middle(r) }
    /// The window the light lies on: the uppermost ordinary one at this place.
    private static func under(_ r: CGRect) -> (id: Int, at: CGRect)? {
        for w in CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? [] where w[kCGWindowLayer as String] as? Int == 0 {
            guard let b = (w[kCGWindowBounds as String] as? NSDictionary).flatMap({ CGRect(dictionaryRepresentation: $0) }), let id = w[kCGWindowNumber as String] as? Int, b.insetBy(dx: -2, dy: -2).contains(r) else { continue }
            return (id, b)
        }
        return nil
    }
    /// Closed or moved away: light must not hang in the air.
    private func left() -> Bool {
        guard let u = below else { return false }
        guard let w = (CGWindowListCopyWindowInfo([.optionIncludingWindow], CGWindowID(u.id)) as? [[String: Any]])?.first, w[kCGWindowIsOnscreen as String] as? Bool == true, let b = (w[kCGWindowBounds as String] as? NSDictionary).flatMap({ CGRect(dictionaryRepresentation: $0) }) else { return true }
        return abs(b.minX - u.at.minX) > 2 || abs(b.minY - u.at.minY) > 2
    }
    @objc private func tick() {
        let t = now(); if t > idle + 0.5 { clear(); return }
        if t - asked > 0.05 { asked = t; if left() { clear(); return } }
        if t > idle, !scene.words.isEmpty || place != nil { leave(); say("", scene.face) }      // it melts away, then the window goes
        if over > 0, t > over { over = 0; leave() }
        inks.removeAll { i in if i.draw() { return false }; i.removeFromSuperlayer(); return true }
        if scene.rings.contains(where: \.feel.over) { scene.rings.removeAll(where: \.feel.over) }
        GlowView.tick(motion: !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion)
    }

    // MARK: what can be shown

    /// Say what the job is; the last control is let go. Whoever calls goes on with other things meanwhile.
    public func start(_ r: CGRect?, in window: CGRect, words: String, writes: Bool = false) {
        open(window); over = 0; if !words.isEmpty { say(words, .working) } else { say(nil, .working) }
        guard place != r else { return }; leave(to: r)
        if let r { if !writes, r.height < 130 { ring(r, min(r.height / 2, 8)) } else { spot = middle(r) } }      // the light sets off now, while the place is still being looked at: that costs no time
    }
    /// The light closes round a button, and the real press falls in the same moment. A field gets no frame: its letters are the light, and the Mac marks the field itself. `before`: how a field looks now.
    public func land(_ r: CGRect, radius: Double, before: CGImage? = nil) async {
        if before == nil, r.height < 130 { 
            if place == nil { ring(r, radius) } else if let i = scene.rings.indices.last { place = r; scene.rings[i].rect = here(r); scene.rings[i].radius = radius }
            if let f = scene.rings.last?.feel { let rest = f.born + 0.11 - now(); if rest > 0 { try? await Task.sleep(nanoseconds: UInt64(rest * 1e9)) } }      // it has closed round the control when that is pressed
        }
        scene.rings.last?.feel.press(); scene.feel.press(); idle = now() + Stage.stays
        guard let before else { return }
        quiet {      // the field stays as it was until light has passed over its new words
            let l = CALayer(), i = r.height > 60 ? 0.0 : 3.0; l.frame = here(r).insetBy(dx: i, dy: i); l.contents = before; l.contentsRect = CGRect(x: i / r.width, y: i / r.height, width: 1 - 2 * i / r.width, height: 1 - 2 * i / r.height); uncover(r); root.insertSublayer(l, at: 0); covers.append((r, l))      // the frame of the field stays the app's own
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { [weak self] in self?.lift(l) }      // the one before finishes by itself
        }
    }
    /// The words have arrived in the field: they come up letter by letter as light and take their own colour. Nobody waits for it.
    @discardableResult public func words(_ r: CGRect, before: CGImage, after: CGImage) -> Bool {
        guard let c = covers.last(where: { $0.place == r })?.layer, let ink = Stage.ink(before, after), let l = Ink(before, after, here(r), ink: ink, scale: Double(panel?.backingScaleFactor ?? 2)) else { return false }
        idle = now() + Stage.stays; quiet { root.addSublayer(l); inks.append(l); _ = l.draw() }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { [weak self] in self?.lift(c) }      // the first picture of the letters is up by now
        return true
    }
    /// Each field has its own cover: when this Mac is busy, the answer of one can come after the next was begun.
    public func uncover(_ r: CGRect? = nil) { for c in covers where r == nil || c.place == r { lift(c.layer) } }
    private func lift(_ l: CALayer) { l.removeFromSuperlayer(); covers.removeAll { $0.layer === l } }
    /// The job, or this part of it, has worked.
    public func done() { guard panel?.isVisible == true else { return }; say(nil, .done); idle = now() + Stage.stays; over = now() + 0.45 }
    /// To the place where something is dropped.
    public func move(_ p: CGPoint) { idle = now() + Stage.stays; leave(to: CGRect(x: p.x, y: p.y, width: 0, height: 0)); ring(CGRect(x: p.x - 16, y: p.y - 16, width: 32, height: 32), 16) }
    /// Something is wrong: the light turns coral and the words say what.
    public func wrong(in window: CGRect, words: String) { uncover(); open(window); over = 0; say(words, .failed); scene.rings.last?.feel.face = .failed; idle = now() + 4 }

    // MARK: pictures

    nonisolated static func raw(_ i: CGImage, _ w: Int, _ h: Int) -> [UInt8]? {
        var p = [UInt8](repeating: 0, count: w * h * 4)
        return p.withUnsafeMutableBytes { q -> Bool in
            guard let c = CGContext(data: q.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return false }
            c.draw(i, in: CGRect(x: 0, y: 0, width: w, height: h)); return true
        } ? p : nil
    }
    /// How round the corners of a control are, read from its picture: how far along its top edge its own colour begins.
    nonisolated static func round(_ i: CGImage, points: Double) -> Double? {
        let w = i.width, h = i.height; guard w > 12, h > 12, w * h < 6_000_000, let p = raw(i, w, h) else { return nil }
        let k = Double(w) / points, y = min(h - 1, Int(k * 1.5))
        for x in 0..<(w / 2) where (0..<3).contains(where: { abs(Int(p[(y * w + x) * 4 + $0]) - Int(p[$0])) > 14 }) { let far = Double(x) / k; return min(Double(h) / k / 2, far * far / 3 + far + 1) }      // 1.5 points down, a circle of radius r begins about r - sqrt(3r) in
        return nil
    }
    /// Where in its picture a control is really drawn: Accessibility often gives a little more room than one sees. From 0 to 1, or nothing when it fills the picture.
    nonisolated static func fit(_ i: CGImage) -> CGRect? {
        let w = i.width, h = i.height; guard w > 12, h > 12, w * h < 2_000_000, let p = raw(i, w, h) else { return nil }
        var x0 = w, x1 = -1, y0 = h, y1 = -1
        for y in 0..<h { for x in 0..<w { let q = (y * w + x) * 4; if (0..<3).contains(where: { abs(Int(p[q + $0]) - Int(p[$0])) > 14 }) { x0 = min(x0, x); x1 = max(x1, x); y0 = min(y0, y); y1 = max(y1, y) } } }
        guard x1 - x0 > w / 2, y1 - y0 > h / 2 else { return nil }      // only words on an empty ground: keep the whole place
        return CGRect(x: Double(x0) / Double(w), y: Double(y0) / Double(h), width: Double(x1 - x0 + 1) / Double(w), height: Double(y1 - y0 + 1) / Double(h))
    }
    /// Where new strokes stand, from 0 to 1 across the picture. Nothing when much of the field changed: then it was not only words.
    nonisolated static func ink(_ a: CGImage, _ b: CGImage) -> CGRect? {
        let w = b.width, h = b.height; guard w > 24, h > 24, w * h < 6_000_000, let p = raw(a, w, h), let q = raw(b, w, h) else { return nil }
        var n = 0, x0 = w, x1 = 0, y0 = h, y1 = 0; let m = 10       // the outermost points hold the frame that shows which field is in use
        for y in m..<(h - m) { for x in m..<(w - m) {
            let i = (y * w + x) * 4; guard max(abs(Int(p[i]) - Int(q[i])), abs(Int(p[i + 1]) - Int(q[i + 1])), abs(Int(p[i + 2]) - Int(q[i + 2]))) > 40 else { continue }
            n += 1; x0 = min(x0, x); x1 = max(x1, x); y0 = min(y0, y); y1 = max(y1, y)
        } }
        return n > 12 && n * 2 < w * h ? CGRect(x: Double(x0) / Double(w), y: Double(y0) / Double(h), width: Double(x1 - x0) / Double(w), height: Double(y1 - y0) / Double(h)) : nil
    }
    /// Cut a place on the screen out of a sharp picture of the area `whole`.
    nonisolated static func cut(_ i: CGImage, _ r: CGRect, of whole: CGRect) -> CGImage? {
        let k = Double(i.width) / whole.width; return i.cropping(to: CGRect(x: (r.minX - whole.minX) * k, y: (r.minY - whole.minY) * k, width: r.width * k, height: r.height * k).integral)
    }
}

/// What the line says when Claude gave no words of its own: short, and in the language of the Mac.
enum Says {
    nonisolated(unsafe) private static var thai = Locale.preferredLanguages.first?.hasPrefix("th") == true      // or the language Claude last used here
    private static func name(_ s: [String: Any], _ k: String) -> String? { (s[k] as? String).flatMap { $0.isEmpty || $0.hasPrefix("css=") ? nil : $0.count > 40 ? $0.prefix(39) + "…" : $0 } }
    static func now(_ s: [String: Any]) -> String {
        if let own = s["say"] as? String, !own.isEmpty { thai = own.unicodeScalars.contains { (0x0E00...0x0E7F).contains($0.value) }; return String(own.prefix(80)) }
        let t = name(s, "target"), x = name(s, "text"); func say(_ en: String, _ th: String) -> String { thai ? th : en }
        switch s["do"] as? String ?? "" {
        case "click", "double_click", "right_click": return t.map { say("Click \($0)", "กด \($0)") } ?? say("Click here", "กดตรงนี้")
        case "fill", "type": return t.map { say("Fill in \($0)", "กรอก \($0)") } ?? say("Type", "พิมพ์ข้อความ")      // never the text itself: it may be private
        case "select": return x.map { say("Choose \($0)", "เลือก \($0)") } ?? ""
        case "menu": return x.map { say("Choose \($0)", "เลือกเมนู \($0)") } ?? ""
        case "key": return x.map { k in let sign = ["cmd": "⌘", "command": "⌘", "shift": "⇧", "alt": "⌥", "option": "⌥", "ctrl": "⌃", "control": "⌃"], p = k.split(separator: "+").map(String.init); return say("Press ", "กดปุ่ม ") + p.map { sign[$0.lowercased()] ?? ($0.count == 1 ? $0.uppercased() : $0) }.joined() } ?? ""
        case "scroll": return say("Scroll", "เลื่อนดู"); case "drag": return say("Drag", "ลาก"); case "goto", "new_tab": return say("Open a page", "เปิดหน้าเว็บ"); case "back": return say("Go back", "ย้อนกลับ")
        default: return ""
        }
    }
    /// Here the step itself is named, not the whole job.
    static func wrong(_ s: [String: Any], words: Bool) -> String {
        if words, s["do"] as? String == "check", let x = name(s, "text") { return thai ? "ไม่พบ “\(x)”" : "“\(x)” did not appear" }
        var s = s; s["say"] = nil
        let w = now(s); return w.isEmpty ? (thai ? "ผลยังไม่ถูกต้อง" : "The result is not right yet") : (thai ? "ไม่สำเร็จ: " : "Didn’t work: ") + w
    }
}
