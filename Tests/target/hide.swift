// Put in front of every test window's source by Tests/build.sh. All its windows, dialogs and menus go under the desktop picture, so the person never sees them. BCU_SHOW=1 shows them. BCU_BACK=1 puts them behind all other windows instead: at times macOS sends no new pictures of what lies under the desktop picture (seen 28 Dec, both old and new builds), so timing cannot be measured there; keep a large window in front.
import AppKit
private enum Hidden {
    static let base = Int(CGWindowLevelForKey(.desktopWindow)) - 19      // the engine knows these levels and reads them as the ordinary ones
    static func level(_ l: Int) -> Int { l < base + 20 ? l : base + ([0, 3, 8].contains(l) ? l : 15) }
    typealias SetLevel = @convention(c) (NSWindow, Selector, Int) -> Void
    typealias Order = @convention(c) (NSWindow, Selector, Int, Int) -> Void
    typealias Plain = @convention(c) (NSWindow, Selector, AnyObject?) -> Void
    typealias Bare = @convention(c) (NSWindow, Selector) -> Void
    static func swap<T>(_ n: String, _ make: (T, Selector) -> Any) { let s = NSSelectorFromString(n); guard let m = class_getInstanceMethod(NSWindow.self, s) else { return }; method_setImplementation(m, imp_implementationWithBlock(make(unsafeBitCast(method_getImplementation(m), to: T.self), s))) }
    static func behind() {
        for n in ["orderFront:", "makeKeyAndOrderFront:"] { swap(n) { (f: Plain, s) in { (w: NSWindow, x: AnyObject?) in if w.level == .normal { w.orderBack(x); w.makeKey() } else { f(w, s, x) } } as @convention(block) (NSWindow, AnyObject?) -> Void } }
        swap("orderFrontRegardless") { (f: Bare, s) in { (w: NSWindow) in if w.level == .normal { w.orderBack(nil) } else { f(w, s) } } as @convention(block) (NSWindow) -> Void }
    }
    static func on() {
        swap("setLevel:") { (f: SetLevel, s) in { (w: NSWindow, l: Int) in f(w, s, level(l)) } as @convention(block) (NSWindow, Int) -> Void }
        swap("orderWindow:relativeTo:") { (f: Order, s) in { (w: NSWindow, a: Int, b: Int) in w.level = w.level; f(w, s, a, b) } as @convention(block) (NSWindow, Int, Int) -> Void }
        for n in ["orderBack:", "orderFront:", "makeKeyAndOrderFront:"] { swap(n) { (f: Plain, s) in { (w: NSWindow, x: AnyObject?) in w.level = w.level; f(w, s, x) } as @convention(block) (NSWindow, AnyObject?) -> Void } }
        swap("orderFrontRegardless") { (f: Bare, s) in { (w: NSWindow) in w.level = w.level; f(w, s) } as @convention(block) (NSWindow) -> Void }
    }
}
if ProcessInfo.processInfo.environment["BCU_BACK"] != nil { Hidden.behind() } else if ProcessInfo.processInfo.environment["BCU_SHOW"] == nil { Hidden.on() }
