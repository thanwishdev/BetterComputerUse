import AppKit
import Carbon.HIToolbox

/// Mouse and keyboard events. With a pid they go straight to that app and the real mouse stays put; without, they drive the real screen.
public struct Input {
    public static let mark: Int64 = 0x42435531      // lets us tell our own events from the person's
    public var pid: pid_t?
    public var window: CGWindowID?
    public var frame = CGRect.zero
    public init(pid: pid_t? = nil, window: CGWindowID? = nil, frame: CGRect = .zero) { self.pid = pid; self.window = window; self.frame = frame }

    private typealias SetLocation = @convention(c) (CGEvent, CGPoint) -> Void
    private static let setLocation: SetLocation? = {
        guard let h = dlopen("/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight", RTLD_NOW), let s = dlsym(h, "CGEventSetWindowLocation") ?? dlsym(h, "SLEventSetWindowLocation") else { return nil }
        return unsafeBitCast(s, to: SetLocation.self)
    }()
    private typealias GetPsn = @convention(c) (pid_t, UnsafeMutableRawPointer) -> Int32
    private typealias PostRecord = @convention(c) (UnsafeRawPointer, UnsafeRawPointer) -> Int32
    private static let focusCalls: (GetPsn, PostRecord)? = {
        guard let a = dlopen("/System/Library/Frameworks/ApplicationServices.framework/ApplicationServices", RTLD_NOW), let s = dlopen("/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight", RTLD_NOW),
              let g = dlsym(a, "GetProcessForPID"), let p = dlsym(s, "SLPSPostEventRecordTo") else { return nil }
        return (unsafeBitCast(g, to: GetPsn.self), unsafeBitCast(p, to: PostRecord.self))
    }()
    /// Lets an app in the background treat its window as the one in use (or stop doing so). SwiftUI rows and gestures ignore clicks without it.
    /// Only that app is told: the person's front app, window order and keyboard stay as they are.
    public func inUse(_ on: Bool) {
        guard let pid, let window, let (psnOf, post) = Input.focusCalls else { return }
        var psn = [UInt32](repeating: 0, count: 2), b = [UInt8](repeating: 0, count: 0xf8)
        guard psnOf(pid, &psn) == 0 else { return }
        b[4] = 0xf8; b[8] = 0x0d; b[0x8a] = on ? 1 : 2
        withUnsafeBytes(of: window) { for i in 0..<4 { b[0x3c + i] = $0[i] } }
        _ = post(psn, b)
        guard on else { return }
        // without this the first click only wakes the window and is swallowed; 0xff is a position outside everything, so nothing is pressed
        b[0x8a] = 0; b[0x3a] = 0x10; for i in 0x20..<0x30 { b[i] = 0xff }
        b[8] = 1; _ = post(psn, b); b[8] = 2; _ = post(psn, b)
    }
    static let source = CGEventSource(stateID: .hidSystemState)

    private func post(_ e: CGEvent) {
        e.setIntegerValueField(.eventSourceUserData, value: Input.mark)
        if let pid { e.postToPid(pid) } else { e.post(tap: .cghidEventTap) }
    }
    public func mouse(_ t: NSEvent.EventType, _ p: CGPoint, count: Int = 1, by d: CGSize? = nil) {
        if let window, pid != nil {
            // An event that carries its own window and its position inside that window reaches views in windows that are behind others.
            let local = CGPoint(x: p.x - frame.minX, y: p.y - frame.minY)
            let down = t == .leftMouseDown || t == .rightMouseDown || t == .leftMouseDragged || t == .rightMouseDragged
            guard let e = NSEvent.mouseEvent(with: t, location: CGPoint(x: local.x, y: frame.height - local.y), modifierFlags: [], timestamp: now(), windowNumber: Int(window), context: nil, eventNumber: Int.random(in: 1...30000), clickCount: count, pressure: down ? 1 : 0)?.cgEvent else { return }
            e.location = p
            Input.setLocation?(e, local)
            e.setIntegerValueField(.mouseEventWindowUnderMousePointer, value: Int64(window))
            e.setIntegerValueField(.mouseEventWindowUnderMousePointerThatCanHandleThisEvent, value: Int64(window))
            if let d { e.setIntegerValueField(.mouseEventDeltaX, value: Int64(d.width)); e.setIntegerValueField(.mouseEventDeltaY, value: Int64(d.height)) }      // a 3D view turns by how far the mouse went, not by where it is
            post(e); return
        }
        let types: [NSEvent.EventType: CGEventType] = [.leftMouseDown: .leftMouseDown, .leftMouseUp: .leftMouseUp, .rightMouseDown: .rightMouseDown, .rightMouseUp: .rightMouseUp, .mouseMoved: .mouseMoved, .leftMouseDragged: .leftMouseDragged]
        guard let ct = types[t], let e = CGEvent(mouseEventSource: Input.source, mouseType: ct, mouseCursorPosition: p, mouseButton: t == .rightMouseDown || t == .rightMouseUp ? .right : .left) else { return }
        e.setIntegerValueField(.mouseEventClickState, value: Int64(count)); post(e)
    }
    public func click(_ p: CGPoint, right: Bool = false, count: Int = 1, drawn: Bool = false) {
        if pid == nil, drawn, let at = CGEvent(source: nil)?.location, hypot(at.x - p.x, at.y - p.y) > 3 {      // a button drawn by a game: it must see the pointer arrive before the press, and the press must last some pictures
            mouse(.mouseMoved, CGPoint(x: p.x - 6, y: p.y - 4), count: 0); usleep(40_000); mouse(.mouseMoved, p, count: 0); usleep(40_000)
            for n in 1...count { mouse(right ? .rightMouseDown : .leftMouseDown, p, count: n); usleep(50_000); mouse(right ? .rightMouseUp : .leftMouseUp, p, count: n); if n < count { usleep(45_000) } }
            return
        }
        if pid == nil { mouse(.mouseMoved, p, count: 0); usleep(12_000) }
        for n in 1...count {
            mouse(right ? .rightMouseDown : .leftMouseDown, p, count: n); usleep(18_000)
            mouse(right ? .rightMouseUp : .leftMouseUp, p, count: n); if n < count { usleep(45_000) }
        }
    }
    static let slowDrag = ProcessInfo.processInfo.environment["BCU_SLOW_DRAG"] != nil
    public func drag(_ a: CGPoint, _ b: CGPoint, right: Bool = false) {
        if pid == nil { mouse(.mouseMoved, a, count: 0) }
        let quick = pid != nil && !Input.slowDrag      // a window in the background: nobody watches the pointer, so only the app's own needs count
        mouse(right ? .rightMouseDown : .leftMouseDown, a); usleep(quick ? 30_000 : 60_000)
        let n = quick ? 10 : 16; var was = a
        for i in 1...n {
            let k = Double(i) / Double(n), p = CGPoint(x: a.x + (b.x - a.x) * k, y: a.y + (b.y - a.y) * k)
            mouse(right ? .rightMouseDragged : .leftMouseDragged, p, by: CGSize(width: p.x.rounded() - was.x.rounded(), height: p.y.rounded() - was.y.rounded())); was = p; usleep(quick ? (right ? 16_000 : 5_000) : 12_000)
        }
        usleep(quick ? 25_000 : 40_000); mouse(right ? .rightMouseUp : .leftMouseUp, b)
    }
    public func scroll(_ p: CGPoint, dx: Int, dy: Int) {
        if pid == nil { mouse(.mouseMoved, p, count: 0) }
        if pid == nil { swipe(p, dx, dy); return }
        // as a trackpad would, for the same reason as in swipe: a plain wheel event of ours never arrives while a mouse helper runs
        var parts: [(Int, Int)] = [], left = (dx, dy)
        while left.0 != 0 || left.1 != 0 { let s = (max(-120, min(120, left.0)), max(-120, min(120, left.1))); parts.append(s); left = (left.0 - s.0, left.1 - s.1) }
        for i in 0...(parts.count + 1) {      // 1 = begins, 2 = moves, 4 = ends
            let s = i == 0 || i > parts.count ? (0, 0) : parts[i - 1]
            guard let e = CGEvent(scrollWheelEvent2Source: Input.source, units: .pixel, wheelCount: 2, wheel1: Int32(-s.1), wheel2: Int32(-s.0), wheel3: 0) else { return }
            e.location = p; e.setIntegerValueField(.scrollWheelEventScrollPhase, value: i == 0 ? 1 : i > parts.count ? 4 : 2)
            if let window {
                e.setIntegerValueField(CGEventField(rawValue: 51)!, value: Int64(window))      // the window the event belongs to; without it AppKit hands it to no view
                Input.setLocation?(e, CGPoint(x: p.x - frame.minX, y: p.y - frame.minY))
                e.setIntegerValueField(.mouseEventWindowUnderMousePointer, value: Int64(window)); e.setIntegerValueField(.mouseEventWindowUnderMousePointerThatCanHandleThisEvent, value: Int64(window))
            }
            post(e); usleep(12_000)
        }
    }
    /// A small turn of the wheel where the pointer already is; the pointer does not move.
    public func nudge(_ dy: Int, phase: Int64 = 2) { if let e = CGEvent(scrollWheelEvent2Source: Input.source, units: .pixel, wheelCount: 1, wheel1: Int32(-dy), wheel2: 0, wheel3: 0) { if let p = CGEvent(source: nil)?.location { e.location = p }; e.setIntegerValueField(.scrollWheelEventScrollPhase, value: phase); post(e) } }
    /// Sent as a trackpad would: mouse helpers such as Mos catch plain wheel events, turn them round, stretch them, or drop ours altogether. A long way takes bigger steps, not more time.
    private func swipe(_ p: CGPoint, _ dx: Int, _ dy: Int) {
        let n = max(1, min(24, max(abs(dx), abs(dy)) / 40)); var sent = (0, 0)
        for i in 0...(n + 1) {      // 1 = begins, 2 = moves, 4 = ends
            let to = i > n ? (dx, dy) : (dx * i / n, dy * i / n)
            guard let e = CGEvent(scrollWheelEvent2Source: Input.source, units: .pixel, wheelCount: 2, wheel1: Int32(sent.1 - to.1), wheel2: Int32(sent.0 - to.0), wheel3: 0) else { return }
            e.location = p; e.setIntegerValueField(.scrollWheelEventScrollPhase, value: i == 0 ? 1 : i > n ? 4 : 2); post(e); sent = to; usleep(12_000)
        }
    }
    /// Types whole characters, so Thai vowels and tone marks stay with their consonant.
    public func type(_ s: String, stop: () -> Bool = { false }) {
        for c in s {
            if stop() { return }
            if c == "\n" { key("return"); continue }
            if c == "\t" { key("tab"); continue }
            let u = Array(String(c).utf16)
            for down in [true, false] {
                guard let e = CGEvent(keyboardEventSource: Input.source, virtualKey: 0, keyDown: down) else { continue }
                e.flags = []
                e.keyboardSetUnicodeString(stringLength: u.count, unicodeString: u); post(e)
            }
            usleep(pid == nil ? 4000 : 6000)
        }
    }
    static let codes: [String: Int] = {
        var d: [String: Int] = ["return": kVK_Return, "enter": kVK_Return, "tab": kVK_Tab, "space": kVK_Space, "escape": kVK_Escape, "esc": kVK_Escape, "backspace": kVK_Delete, "delete": kVK_Delete, "forwarddelete": kVK_ForwardDelete,
            "up": kVK_UpArrow, "down": kVK_DownArrow, "left": kVK_LeftArrow, "right": kVK_RightArrow, "home": kVK_Home, "end": kVK_End, "pageup": kVK_PageUp, "pagedown": kVK_PageDown,
            "-": kVK_ANSI_Minus, "=": kVK_ANSI_Equal, "plus": kVK_ANSI_Equal, "[": kVK_ANSI_LeftBracket, "]": kVK_ANSI_RightBracket, ",": kVK_ANSI_Comma, ".": kVK_ANSI_Period, "/": kVK_ANSI_Slash, ";": kVK_ANSI_Semicolon, "'": kVK_ANSI_Quote, "\\": kVK_ANSI_Backslash, "`": kVK_ANSI_Grave]
        let l = [("a", kVK_ANSI_A), ("b", kVK_ANSI_B), ("c", kVK_ANSI_C), ("d", kVK_ANSI_D), ("e", kVK_ANSI_E), ("f", kVK_ANSI_F), ("g", kVK_ANSI_G), ("h", kVK_ANSI_H), ("i", kVK_ANSI_I), ("j", kVK_ANSI_J), ("k", kVK_ANSI_K), ("l", kVK_ANSI_L), ("m", kVK_ANSI_M), ("n", kVK_ANSI_N), ("o", kVK_ANSI_O), ("p", kVK_ANSI_P), ("q", kVK_ANSI_Q), ("r", kVK_ANSI_R), ("s", kVK_ANSI_S), ("t", kVK_ANSI_T), ("u", kVK_ANSI_U), ("v", kVK_ANSI_V), ("w", kVK_ANSI_W), ("x", kVK_ANSI_X), ("y", kVK_ANSI_Y), ("z", kVK_ANSI_Z),
            ("0", kVK_ANSI_0), ("1", kVK_ANSI_1), ("2", kVK_ANSI_2), ("3", kVK_ANSI_3), ("4", kVK_ANSI_4), ("5", kVK_ANSI_5), ("6", kVK_ANSI_6), ("7", kVK_ANSI_7), ("8", kVK_ANSI_8), ("9", kVK_ANSI_9)]
        for (k, v) in l { d[k] = v }
        for (i, v) in [kVK_F1, kVK_F2, kVK_F3, kVK_F4, kVK_F5, kVK_F6, kVK_F7, kVK_F8, kVK_F9, kVK_F10, kVK_F11, kVK_F12].enumerated() { d["f\(i + 1)"] = v }
        return d
    }()
    @discardableResult
    public func key(_ combo: String) -> Bool {
        let p = combo.lowercased().split(separator: "+").map { $0.trimmingCharacters(in: .whitespaces) }
        guard let k = p.last, let code = Input.codes[k] else { return false }
        var f = CGEventFlags()
        for m in p.dropLast() { switch m { case "cmd", "command": f.insert(.maskCommand); case "shift": f.insert(.maskShift); case "alt", "option", "opt": f.insert(.maskAlternate); case "ctrl", "control": f.insert(.maskControl); case "fn": f.insert(.maskSecondaryFn); default: return false } }
        for down in [true, false] {
            guard let e = CGEvent(keyboardEventSource: Input.source, virtualKey: CGKeyCode(code), keyDown: down) else { return false }
            e.flags = f; post(e); usleep(8000)
        }
        return true
    }
    /// Let go of anything still held, used by the stop button.
    public static func releaseAll() {
        let p = CGEvent(source: nil)?.location ?? .zero
        if CGEventSource.buttonState(.hidSystemState, button: .left) { let i = Input(); i.mouse(.leftMouseUp, p) }
        for c in [kVK_Command, kVK_Shift, kVK_Option, kVK_Control] { let e = CGEvent(keyboardEventSource: source, virtualKey: CGKeyCode(c), keyDown: false); e?.flags = []; e?.setIntegerValueField(.eventSourceUserData, value: mark); e?.post(tap: .cghidEventTap) }
    }
}

extension Input {
    private static let extra = ["shift": kVK_Shift, "ctrl": kVK_Control, "control": kVK_Control, "alt": kVK_Option, "option": kVK_Option]
    static func code(_ k: String) -> Int? { codes[k.lowercased()] ?? extra[k.lowercased()] }
    /// One half of a key press.
    func half(_ code: Int, down: Bool, again: Bool = false) {
        guard let e = CGEvent(keyboardEventSource: Input.source, virtualKey: CGKeyCode(code), keyDown: down) else { return }
        e.flags = !down ? [] : code == kVK_Shift ? .maskShift : code == kVK_Control ? .maskControl : code == kVK_Option ? .maskAlternate : []
        if again { e.setIntegerValueField(.keyboardEventAutorepeat, value: 1) }
        e.setIntegerValueField(.eventSourceUserData, value: Input.mark); if let pid { e.postToPid(pid) } else { e.post(tap: .cghidEventTap) }
    }
}
