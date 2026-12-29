import os
import AppKit
import ApplicationServices

/// Reads and presses controls through macOS Accessibility.
public struct AXNode {
    public let el: AXUIElement
    public init(_ e: AXUIElement) { el = e }
    public func raw(_ k: String) -> CFTypeRef? { var v: CFTypeRef?; return AXUIElementCopyAttributeValue(el, k as CFString, &v) == .success ? v : nil }
    public func str(_ k: String) -> String? {
        if let s = raw(k) as? String { return s.isEmpty ? nil : s }
        if let n = raw(k) as? NSNumber { return n.stringValue }
        return nil
    }
    public var role: String { str(kAXRoleAttribute) ?? "" }
    public var subrole: String { str(kAXSubroleAttribute) ?? "" }
    public var kids: [AXNode] { (raw(kAXChildrenAttribute) as? [AXUIElement] ?? []).map(AXNode.init) }
    public var parent: AXNode? { raw(kAXParentAttribute).map { AXNode($0 as! AXUIElement) } }
    public var enabled: Bool { (raw(kAXEnabledAttribute) as? Bool) ?? true }
    public var secret: Bool { subrole == "AXSecureTextField" }
    public var frame: CGRect? {
        guard let p = raw(kAXPositionAttribute), let s = raw(kAXSizeAttribute) else { return nil }
        var pt = CGPoint.zero, sz = CGSize.zero
        guard AXValueGetValue(p as! AXValue, .cgPoint, &pt), AXValueGetValue(s as! AXValue, .cgSize, &sz) else { return nil }
        return CGRect(origin: pt, size: sz)
    }
    public var actions: [String] { var a: CFArray?; return AXUIElementCopyActionNames(el, &a) == .success ? (a as? [String] ?? []) : [] }
    public func can(_ k: String) -> Bool { var b = DarwinBoolean(false); return AXUIElementIsAttributeSettable(el, k as CFString, &b) == .success && b.boolValue }
    @discardableResult public func act(_ a: String) -> Bool { AXUIElementPerformAction(el, a as CFString) == .success }
    /// Press. An app that opens a dialog while pressed answers late; the press still happened, so it must not be repeated another way.
    func press(_ action: String = kAXPressAction) -> Bool {
        AXUIElementSetMessagingTimeout(el, 1)
        let t = now(), r = AXUIElementPerformAction(el, action as CFString)
        return r == .success || r == .cannotComplete && now() - t > 0.5        // an answer that fails at once means the press never arrived
    }
    private static let idOf: (@convention(c) (AXUIElement, UnsafeMutablePointer<CGWindowID>) -> AXError)? = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "_AXUIElementGetWindow").map { unsafeBitCast($0, to: (@convention(c) (AXUIElement, UnsafeMutablePointer<CGWindowID>) -> AXError).self) }
    /// Which window of the window list this is. Two windows can have the same place and size, so the frame does not tell.
    var windowID: CGWindowID? { var id: CGWindowID = 0; return AXNode.idOf?(el, &id) == .success && id != 0 ? id : nil }
    /// Several facts in one question instead of one question each.
    func many(_ k: [String]) -> [CFTypeRef?] {
        var v: CFArray?
        let r = AXUIElementCopyMultipleAttributeValues(el, k as CFArray, [], &v)
        if r == .notImplemented { return k.map { raw($0) } }
        // an app that does not answer now will not answer each single question either
        guard r == .success, let a = v as? [CFTypeRef], a.count == k.count else { return k.map { _ in nil } }
        return a.map { CFGetTypeID($0) == AXValueGetTypeID() && AXValueGetType($0 as! AXValue) == .axError ? nil : $0 }
    }
    static func rect(_ p: CFTypeRef?, _ s: CFTypeRef?) -> CGRect? {
        var pt = CGPoint.zero, sz = CGSize.zero
        guard let p, let s, CFGetTypeID(p) == AXValueGetTypeID(), CFGetTypeID(s) == AXValueGetTypeID(), AXValueGetValue(p as! AXValue, .cgPoint, &pt), AXValueGetValue(s as! AXValue, .cgSize, &sz) else { return nil }
        return CGRect(origin: pt, size: sz)
    }
    @discardableResult public func set(_ k: String, _ v: CFTypeRef) -> Bool { AXUIElementSetAttributeValue(el, k as CFString, v) == .success }
    /// Words a person would use for this control.
    public var names: [String] {
        var a = [kAXTitleAttribute, kAXDescriptionAttribute, "AXPlaceholderValue", kAXHelpAttribute, kAXIdentifierAttribute].compactMap { str($0) }
        if let t = raw(kAXTitleUIElementAttribute) { let n = AXNode(t as! AXUIElement); a += [n.str(kAXValueAttribute), n.str(kAXTitleAttribute)].compactMap { $0 } }
        if role == kAXStaticTextRole || role == kAXPopUpButtonRole || role == "AXCell", let v = str(kAXValueAttribute) { a.append(v) }
        return a
    }
    public var label: String { String((names.first ?? "").prefix(80)) }

    public static func norm(_ s: String) -> String { s.precomposedStringWithCanonicalMapping.lowercased().split(whereSeparator: \.isWhitespace).joined(separator: " ").replacingOccurrences(of: "…", with: "...") }
    static let pressable: Set<String> = [kAXButtonRole, kAXCheckBoxRole, kAXRadioButtonRole, kAXPopUpButtonRole, kAXMenuButtonRole, kAXMenuItemRole, "AXLink", kAXTextFieldRole, kAXTextAreaRole, kAXComboBoxRole, "AXTab", "AXSwitch", kAXDisclosureTriangleRole, kAXSliderRole, kAXRowRole, "AXCell"]

    /// The one control at a point, going down level by level. nil as soon as two of them lie on top of each other, because only the screen knows which is in front.
    func only(at p: CGPoint) -> AXNode? {
        var n = self
        for _ in 0..<40 {
            let k = n.kids
            if k.isEmpty { return n }
            let over = k.filter { $0.frame?.contains(p) == true }
            if over.count > 1 { return nil }
            guard let x = over.first else { return n }
            n = x
        }
        return nil
    }
    /// Moves the scroll bar itself: most windows ignore the wheel while they are behind others. Under this control, the innermost list at the point.
    func scroll(at p: CGPoint, dx: Int, dy: Int) -> String? {
        var area: AXNode?
        walk { n in if n.role == kAXScrollAreaRole, n.frame?.contains(p) == true { area = n }; return true }   // the innermost one wins
        guard let area, let view = area.frame else { return nil }
        var done: String?
        for (d, k, tall) in [(dy, kAXVerticalScrollBarAttribute, true), (dx, kAXHorizontalScrollBarAttribute, false)] where d != 0 {
            guard let b = area.raw(k).map({ AXNode($0 as! AXUIElement) }), b.can(kAXValueAttribute), let v = (b.raw(kAXValueAttribute) as? NSNumber)?.doubleValue else { continue }
            let sizes = area.kids.filter { $0.role != kAXScrollBarRole }.compactMap { $0.frame.map { tall ? $0.height : $0.width } }
            // SwiftUI lists the rows themselves instead of one tall page
            let kids = area.kids.filter { $0.role != kAXScrollBarRole }.compactMap(\.frame), all = kids.reduce(CGRect.null) { $0.union($1) }
            var extra = max(sizes.max() ?? 0, all.isNull ? 0 : tall ? all.height : all.width) - (tall ? view.height : view.width)
            // a list may only be as tall as what is seen of it; its rows tell the rest
            if extra <= 1, tall, let l = area.kids.first(where: { [kAXOutlineRole, kAXTableRole, kAXListRole].contains($0.role) }) { let rows = l.kids; if rows.count > 2, let a = rows.first?.frame, let near = l.raw(kAXVisibleRowsAttribute) as? [AXUIElement], near.count < rows.count { extra = max(a.height, view.height / CGFloat(max(1, near.count))) * CGFloat(rows.count) - view.height } }
            guard extra > 1 else { continue }
            let to = max(0, min(1, v + Double(d) / extra))
            if b.set(kAXValueAttribute, NSNumber(value: to)) { done = to == v ? " (already at the end)" : to >= 1 || to <= 0 ? " (reached the end)" : "" }
        }
        return done
    }
    /// Every control under this one, breadth first, within a time limit.
    public func walk(limit: Int = 6000, seconds: Double = 1.5, _ f: (AXNode) -> Bool) {
        var q = [self], i = 0
        let t = now()
        while i < q.count, i < limit, now() - t < seconds { let n = q[i]; i += 1; if !f(n) { return }; q += n.kids.filter { $0.role != kAXApplicationRole } }   // a locked screen makes an app its own child
    }
    /// The best match by name. Everything about a control is asked in one question. Unless all are wanted, rows of lists that are out of view are searched only when nothing in view has exactly this name.
    public func find(_ text: String, nth: Int?, all wanted: Bool = false, near only: Bool = false, enough: Int = 100, least: Int = 1) -> (AXNode, Int)? {
        let k = AXNode.norm(text), whole = wanted || nth != nil, t = now()
        let ask = [kAXRoleAttribute, kAXTitleAttribute, kAXDescriptionAttribute, "AXPlaceholderValue", kAXHelpAttribute, kAXIdentifierAttribute, kAXTitleUIElementAttribute, kAXValueAttribute, kAXPositionAttribute, kAXSizeAttribute, kAXChildrenAttribute]
        func word(_ v: CFTypeRef?) -> String? { if let s = v as? String { return s.isEmpty ? nil : s }; return (v as? NSNumber)?.stringValue }
        var best: [(Int, AXNode)] = [], q = [self], i = 0, later: [AXNode] = []
        while true {
            if i == q.count {
                if only || later.isEmpty || best.contains(where: { $0.0 >= enough }) { break }
                q = later; later = []; i = 0
            }
            guard i < 6000, now() - t < 1.5 else { break }
            let n = q[i], v = n.many(ask), role = v[0] as? String ?? ""; i += 1
            if role != kAXApplicationRole || i == 1 {
                var names = v[1...5].compactMap(word)
                if let e = v[6], CFGetTypeID(e) == AXUIElementGetTypeID() { let b = AXNode(e as! AXUIElement); names += [b.str(kAXValueAttribute), b.str(kAXTitleAttribute)].compactMap { $0 } }
                if role == kAXStaticTextRole || role == kAXPopUpButtonRole || role == "AXCell", let x = word(v[7]) { names.append(x) }
                let press = AXNode.pressable.contains(role)
                var s = 0
                for x in names.map(AXNode.norm) {
                    if x == k { s = max(s, press ? 100 : 70) } else if x.hasPrefix(k) { s = max(s, press ? 60 : 30) } else if x.contains(k), x.count < 300 { s = max(s, press ? 50 : 20) }
                }
                if s > 0, let f = AXNode.rect(v[8], v[9]), f.width > 0, f.height > 0 { best.append((s, n)) }
                let kids = (v[10] as? [AXUIElement] ?? []).map(AXNode.init)
                if !whole, kids.count > 12, [kAXOutlineRole, kAXTableRole, kAXListRole].contains(role), let near = n.raw(kAXVisibleRowsAttribute) as? [AXUIElement] ?? n.raw(kAXVisibleChildrenAttribute) as? [AXUIElement], !near.isEmpty, near.count < kids.count {
                    q += near.map(AXNode.init); let seen = Set(near); later += kids.filter { !seen.contains($0.el) }
                } else { q += kids }
            }
        }
        guard let top = best.map(\.0).max(), top >= least else { return nil }
        let all = best.filter { $0.0 == top }.map(\.1), at = (nth ?? 1) - 1
        return all.indices.contains(at) ? (all[at], all.count) : nil
    }
    public static func at(_ p: CGPoint, pid: pid_t? = nil) -> AXNode? {
        let root = pid.map { AXUIElementCreateApplication($0) } ?? AXUIElementCreateSystemWide()
        AXUIElementSetMessagingTimeout(root, 0.25)
        var e: AXUIElement?
        return AXUIElementCopyElementAtPosition(root, Float(p.x), Float(p.y), &e) == .success ? e.map(AXNode.init) : nil
    }
    private static let told = OSAllocatedUnfairLock(initialState: [pid_t: Double]())
    public static func app(_ pid: pid_t) -> AXNode {
        let e = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(e, 1.0)
        // Electron apps build their tree only when asked; once in a while is enough
        if told.withLock({ let old = $0[pid] ?? 0; if now() - old < 5 { return false }; $0[pid] = now(); return true }) { AXUIElementSetAttributeValue(e, "AXManualAccessibility" as CFString, kCFBooleanTrue) }
        return AXNode(e)
    }
    public var focused: AXNode? { raw(kAXFocusedUIElementAttribute).map { AXNode($0 as! AXUIElement) } }
}

/// Raised once, from any thread.
final class Flag { private let l = OSAllocatedUnfairLock(initialState: false); func up() { l.withLock { $0 = true } }; var isUp: Bool { l.withLock { $0 } } }

extension AXNode {
    /// How much of the scrolling thing under this point can be seen at once.
    static func pane(_ p: CGPoint, pid: pid_t?, window: CGFloat) -> CGFloat {
        var n = AXNode.at(p, pid: pid), i = 0
        while let a = n, a.role != kAXScrollAreaRole, i < 25 { n = a.parent; i += 1 }
        if let f = n?.frame, n?.role == kAXScrollAreaRole, f.height > 40 { return min(f.height, window) }
        return window
    }
    /// A long scroll jumps over rows nobody has looked at; say so, or they are taken for not there.
    static func passed(_ dy: Int, _ high: CGFloat) -> String { abs(dy) <= Int(high) ? "" : " - NOTE only about \(Int(high)) are visible at a time, so what lay in between went by unseen" }
}

extension AXNode {
    /// The menu lying open at this point, such as one from a right click.
    static func menu(at p: CGPoint, pid: pid_t?) -> AXNode? {
        var n = AXNode.at(p, pid: pid), i = 0
        while let a = n, i < 4 { if a.role == kAXMenuRole { return a }; n = a.parent; i += 1 }
        return nil
    }
    /// An item of a menu that lies open in a window behind others: a click from outside only closes the menu there, so the item is chosen directly.
    var isOpenMenuItem: Bool { role == kAXMenuItemRole && parent?.role == kAXMenuRole }
    /// How far the innermost list at this point can still go down, in points; nil when it does not tell.
    func below(_ p: CGPoint) -> CGFloat? {
        var area: AXNode?
        walk { n in if n.role == kAXScrollAreaRole, n.frame?.contains(p) == true { area = n }; return true }
        guard let area, let view = area.frame, area.raw(kAXVerticalScrollBarAttribute) != nil else { return nil }
        let all = area.kids.filter { $0.role != kAXScrollBarRole }.compactMap(\.frame).reduce(CGRect.null) { $0.union($1) }
        return all.isNull ? nil : max(0, all.maxY - view.maxY)
    }
    /// The end of a list is only the end if nothing more loads there.
    func ending(_ p: CGPoint, _ how: String, _ dy: Int) async -> String {
        guard dy > 0, how.contains("the end") else { return how }
        let t = now()
        while now() - t < 0.7 { if let b = below(p), b > 20 { return " - NOTE more rows loaded at the bottom; this is not the end, scroll on" }; try? await Task.sleep(nanoseconds: 40_000_000) }
        return how
    }
}
