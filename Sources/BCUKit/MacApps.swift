import AppKit
import ScreenCaptureKit

/// Looks at and works in Mac apps without bringing them forward. One of these exists per Mac: it owns every window stream.
public actor MacApps {
    struct Open { let eye: Eye; var used: Double; var lastReturn: Double }
    var eyes: [CGWindowID: Open] = [:]
    public init() {}
    static let timing = ProcessInfo.processInfo.environment["BCU_TIMING"] != nil      // tests: how long each step took
    /// The last picture each session got of each app. Positions in the next call refer to it, and "what changed" is measured from it.
    struct Given { let window: CGWindowID, size: CGSize, jpeg: Data, at: Double, inUse: Bool }
    var given: [String: Given] = [:], shown: [String: CGWindowID] = [:]      // the picture per window, and which window was shown last
    var busy: [CGWindowID: Int] = [:]           // calls at work in a window; its stream must stay
    func stopAll() async { for (id, k) in awake { rest(id, k.at) }; let all = eyes.values.map(\.eye); eyes = [:]; for e in all { await e.stop() } }
    func hold(_ id: CGWindowID, _ n: Int) { let k = (busy[id] ?? 0) + n; busy[id] = k > 0 ? k : nil; eyes[id]?.used = now() }
    private var told: [String: Double] = [:]      // when the last answer about an app was given
    private var known: [String: Set<CGWindowID>] = [:]      // windows an answer has already told about
    func give(_ session: String, _ a: NSRunningApplication, _ id: CGWindowID, _ e: Eye, _ d: Data, inUse: Bool = false) {
        shown["\(session)/\(a.processIdentifier)"] = id
        given["\(session)/\(id)"] = Given(window: id, size: e.area.size, jpeg: d, at: now(), inUse: inUse)
        if given.count > 40 { given = given.filter { now() - $0.value.at < 3600 } }
    }
    /// What one call has done so far.
    final class Turn {
        var began = now()               // when the last step started
        var hit = now()                 // when it really pressed, after finding the control: changes count from here
        var sent = now()                // when the press was done: waiting counts from here
        var mark = now()                // when the last step that does something started; "wait for a change" counts from there
        var control: CGRect?            // the button that was pressed, on the screen; its own glow is not yet the answer
        var events = false              // the last step sent mouse or key events, which an app handles later than a direct press
        var seen: Given?
        var acted: CGRect?? = nil       // the last step that does something, and the button it pressed
        var moving = false              // most of the window never rests, as in a game
        var restless: Set<Int> = []     // the part that never rests, such as a spinner
        var list: AXNode?               // the drop-down that the step before opened
        var menuShut = 0.0              // when a list was closed; for a moment longer it swallows real clicks
        var there: Set<CGWindowID> = []         // the app's windows that were open before the last press
        var windows: (pid: pid_t, there: Set<CGWindowID>)?       // what was open before the call; a new one is what will be shown, so the old one need not come to rest
        var base: Shot?                 // the picture from before the last step that does something
        /// The last step has changed something that can be seen, more than its own button or the colours of a window that comes into use.
        func shown(_ e: Eye) -> Bool {
            guard let b = base, let l = e.history.latest else { return false }
            let top = 40 * e.pixels.width / max(1, e.points.width)
            return Images.differs(b.jpeg, l.jpeg, in: CGRect(x: 0, y: top, width: e.pixels.width, height: e.pixels.height - top)) > 60
        }
        var lateSince = false           // a step ran in an app that leaves old panels standing, and it has not been made to draw since
        var unsure = false              // a step ran since the window's place was last checked
    }
    /// With the display asleep macOS gives no program a picture of any window. Say so at once instead of waiting for one.
    static func awakeOrThrow() throws {
        if CGDisplayIsAsleep(CGMainDisplayID()) != 0 { throw BCUError("The Mac's display is asleep, and macOS makes no pictures of windows until it wakes. Nothing was pressed. Try again when the display is on, or do work that needs no window first.") }
    }
    static var locked: Bool { (CGSessionCopyCurrentDictionary() as? [String: Any])?["CGSSessionScreenIsLocked"] != nil }
    var awake: [pid_t: (input: Input, at: Double)] = [:]        // apps told to think they are in use, until the end of the call

    /// An app that was started a moment ago needs a little time before macOS lists it.
    func app(_ q: String) async throws -> NSRunningApplication {
        let t = now()
        while true {
            do { let a = try pick(q); if !a.isFinishedLaunching, now() - t < 4 { try await Task.sleep(nanoseconds: 100_000_000); continue }; return a }
            catch let e as BCUError where e.description.contains("is not running") && now() - t < 3 { try await Task.sleep(nanoseconds: 150_000_000) }
        }
    }
    /// macOS updates its own list late in a long-running helper, so apps that own a window are added from the window list, which is always current.
    static func running() -> [NSRunningApplication] {
        var all = NSWorkspace.shared.runningApplications.filter { !$0.isTerminated }
        var known = Set(all.map(\.processIdentifier))
        for w in list() {
            if let p = (w[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value, known.insert(p).inserted, let a = NSRunningApplication(processIdentifier: p), !a.isTerminated { all.append(a) }
        }
        return all
    }
    private func pick(_ q: String) throws -> NSRunningApplication {
        let k = AXNode.norm(q), all = MacApps.running().filter { $0.activationPolicy != .prohibited }
        let path = q.contains("/") ? URL(fileURLWithPath: (q as NSString).expandingTildeInPath).resolvingSymlinksInPath().path : nil
        let hit = all.first { path != nil && [$0.bundleURL, $0.executableURL].contains { $0?.resolvingSymlinksInPath().path == path } } ?? all.first { $0.bundleIdentifier?.lowercased() == k } ?? all.first { AXNode.norm($0.localizedName ?? "") == k } ?? all.first { "\($0.processIdentifier)" == k }
            ?? all.first { AXNode.norm($0.localizedName ?? "").contains(k) } ?? all.first { AXNode.norm($0.localizedName ?? "").replacingOccurrences(of: " ", with: "") == k.replacingOccurrences(of: " ", with: "") }
        // an installed copy and a fresh build often run side by side; never guess between them
        if let h = hit, "\(h.processIdentifier)" != k, path == nil {
            let same = all.filter { $0.localizedName == h.localizedName && $0.activationPolicy == h.activationPolicy }
            if same.count > 1 { throw BCUError("\(same.count) copies of \(h.localizedName ?? q) are running. Give the pid as app:\n" + same.map(MacApps.about).joined(separator: "\n")) }
        }
        guard let a = hit else { throw BCUError("\"\(q)\" is not running. Open apps: \(all.filter { $0.activationPolicy == .regular }.compactMap(\.localizedName).joined(separator: ", "))") }
        if Guard.blockedApps.contains(a.bundleIdentifier ?? "") { throw BCUError("\(a.localizedName ?? q) holds passwords or system permissions, so it is off limits.") }
        return a
    }
    /// Which build this is: "Notes, pid 812, started 9 s ago, /path/Notes.app"
    /// Ended, also when whoever started it has not taken note yet.
    static func gone(_ p: pid_t) -> Bool {
        if kill(p, 0) != 0 { return true }
        var i = kinfo_proc(), n = MemoryLayout<kinfo_proc>.stride, m: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_PID, p]
        return sysctl(&m, 4, &i, &n, nil, 0) == 0 && (n == 0 || Int32(i.kp_proc.p_stat) == SZOMB)
    }
    static func about(_ a: NSRunningApplication) -> String {
        var i = kinfo_proc(), n = MemoryLayout<kinfo_proc>.stride, m: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_PID, a.processIdentifier]
        var age = ""
        if sysctl(&m, 4, &i, &n, nil, 0) == 0, n > 0 {
            let s = Int(Date().timeIntervalSince1970) - i.kp_proc.p_starttime.tv_sec
            age = ", started " + (s < 120 ? "\(s) s" : s < 7200 ? "\(s / 60) min" : "\(s / 3600) h") + " ago"
        }
        let file = a.executableURL, built = file.flatMap { try? FileManager.default.attributesOfItem(atPath: $0.path)[.modificationDate] as? Date }
        var old = ""
        if let built, n > 0, built.timeIntervalSince1970 > Double(i.kp_proc.p_starttime.tv_sec) + 1 { old = " - WARNING: a newer build is on disk; this is the OLD version, start it again" }
        return "\(a.localizedName ?? "?"), pid \(a.processIdentifier)\(age), \((a.bundleURL ?? file)?.path ?? "")\(old)"
    }
    /// One of the steps asks the app to quit.
    static func quits(_ steps: [[String: Any]]) -> Bool {
        steps.contains { s in
            let t = (s["text"] as? String ?? "").lowercased(), last = t.split(separator: ">").last.map { $0.trimmingCharacters(in: .whitespaces) } ?? ""
            return s["do"] as? String == "menu" ? ["quit", "exit", "ออกจาก", "เลิก"].contains { last.hasPrefix($0) } : s["do"] as? String == "key" && Guard.quits(t)
        }
    }
    /// The words stand there by themselves, not inside a longer word. Only Latin letters tell where a word ends.
    static func whole(_ s: String, _ k: String) -> Bool {
        let all = AXNode.norm(s); var from = all.startIndex
        func letter(_ c: Character) -> Bool { c.isASCII && c.isLetter }
        while !k.isEmpty, let r = all.range(of: k, range: from..<all.endIndex) {
            let a = r.lowerBound > all.startIndex && letter(k.first!) && letter(all[all.index(before: r.lowerBound)]), b = r.upperBound < all.endIndex && letter(k.last!) && letter(all[r.upperBound])
            if !a, !b { return true }
            from = all.index(after: r.lowerBound)
        }
        return false
    }
    /// The words that were looked for, with what stands around them.
    static func around(_ all: String, _ want: String) -> String {
        let one = all.replacingOccurrences(of: "\n", with: " ")
        guard one.count > 120, let r = one.range(of: want.replacingOccurrences(of: "\n", with: " "), options: [.caseInsensitive, .diacriticInsensitive]) else { return String(one.prefix(120)) }
        let a = one.index(r.lowerBound, offsetBy: -40, limitedBy: one.startIndex) ?? one.startIndex, b = one.index(r.upperBound, offsetBy: 40, limitedBy: one.endIndex) ?? one.endIndex
        return (a > one.startIndex ? "..." : "") + one[a..<b].prefix(200) + (b < one.endIndex ? "..." : "")
    }
    /// What macOS wrote down about a crash that just happened.
    func crash(_ name: String, pid: Int32) async -> String {
        let dir = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Logs/DiagnosticReports"), t = now()
        while now() - t < 8 {
            let new = ((try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.contentModificationDateKey])) ?? []).filter { $0.pathExtension == "ips" && $0.lastPathComponent.hasPrefix(name) && ((try? $0.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast).timeIntervalSinceNow > -30 }
            for f in new {
                guard let s = try? String(contentsOf: f, encoding: .utf8), let cut = s.firstIndex(of: "\n"), let o = (try? JSONSerialization.jsonObject(with: Data(s[cut...].utf8))) as? [String: Any], (o["pid"] as? NSNumber)?.int32Value == pid else { continue }
                let e = o["exception"] as? [String: Any] ?? [:], images = o["usedImages"] as? [[String: Any]] ?? []
                let notes = (o["asi"] as? [String: Any] ?? [:]).values.compactMap { ($0 as? [String])?.joined(separator: " ") }.joined(separator: " ")
                let th = (o["threads"] as? [[String: Any]] ?? []).first { $0["triggered"] as? Bool == true }
                let mine = (th?["frames"] as? [[String: Any]] ?? []).filter { x in (x["imageIndex"] as? Int).map { $0 < images.count && images[$0]["name"] as? String == name } ?? false }.prefix(5).map { x in "\(x["symbol"] ?? "?")" + ((x["sourceFile"] as? String).map { " (\($0):\(x["sourceLine"] ?? "?"))" } ?? "") }
                return "\(e["type"] ?? "") \(e["signal"] ?? "") \(notes.prefix(300))\nIn your code:\n- " + mine.joined(separator: "\n- ") + "\nFull report: \(f.path)"
            }
            try? await Task.sleep(nanoseconds: 200_000_000)
        }
        return "No crash report was written; it may have quit by itself."
    }
    /// One window as the window list describes it. That list answers in a few ms; asking ScreenCaptureKit for the same takes 100 to 300.
    /// Windows made to stay under the desktop picture (this project's tests) are read as the ordinary windows they stand for.
    static func level(_ l: Int) -> Int { let b = Int(CGWindowLevelForKey(.desktopWindow)) - 19; return l >= b && l < b + 19 ? l - b : l }
    struct Win { let windowID: CGWindowID, pid: pid_t, title: String?, frame: CGRect, isOnScreen: Bool, layer: Int }
    /// Finding the app and finding its window happen back to back, so they share one answer for a moment.
    private static let listLock = NSLock()
    private static var listed: (at: Double, all: [[String: Any]]) = (0, [])
    static func list() -> [[String: Any]] {
        listLock.withLock {
            if now() - listed.at > 0.02 { let l = CGWindowListCopyWindowInfo(.optionAll, kCGNullWindowID) as? [[String: Any]] ?? []; listed = (now(), l) }
            return listed.all
        }
    }
    /// The Caps Lock and language bubble beside the text cursor is a window of the app too (up to 84 x 77, no title), but nothing one could use or must answer.
    private static func bubble(_ d: [String: Any], _ f: CGRect) -> Bool { f.width <= 100 && f.height <= 90 && (d[kCGWindowName as String] as? String ?? "").isEmpty }
    /// While it shows, macOS draws the whole picture of the window smaller and to the side.
    static func bubbles(_ p: pid_t) -> Bool { list().contains { d in (d[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value == p && (d[kCGWindowIsOnscreen as String] as? NSNumber)?.boolValue == true && d[kCGWindowBounds as String].flatMap { CGRect(dictionaryRepresentation: $0 as! CFDictionary) }.map { $0.width > 40 && bubble(d, $0) } ?? false } }
    static func windows() -> [Win] {
        list().compactMap { d in
            // 0 is a normal window, 3 a floating one, 8 an alert that must be answered first
            guard let layer = (d[kCGWindowLayer as String] as? NSNumber).map({ MacApps.level($0.intValue) }), [0, 3, 8].contains(layer), let id = (d[kCGWindowNumber as String] as? NSNumber)?.uint32Value, let p = (d[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value,
                  let b = d[kCGWindowBounds as String], let f = CGRect(dictionaryRepresentation: b as! CFDictionary) else { return nil }
            if MacApps.bubble(d, f) { return nil }
            return Win(windowID: id, pid: p, title: d[kCGWindowName as String] as? String, frame: f, isOnScreen: (d[kCGWindowIsOnscreen as String] as? NSNumber)?.boolValue ?? false, layer: layer)
        }
    }
    private func twin(_ a: NSRunningApplication, _ w: Win, _ title: String?) -> String { title != nil ? twins[a.processIdentifier].map { n in
        let ws = (AXNode.app(a.processIdentifier).raw(kAXWindowsAttribute) as? [AXUIElement] ?? []).map(AXNode.init).filter { AXNode.norm($0.str(kAXTitleAttribute) ?? "").contains(AXNode.norm(title!)) }
        return "\nNOTE \(n) windows fit this title; this is #\(w.windowID), the one last in use. To choose, give window as one of: " + ws.compactMap { x in x.windowID.map { "#\($0)" + ((x.str(kAXDocumentAttribute).flatMap { URL(string: $0)?.path }).map { " (\($0))" } ?? "") } }.joined(separator: ", ")
    } ?? "" : "" }
    func window(_ a: NSRunningApplication, title: String?, answers: UnsafeMutablePointer<Bool>? = nil) throws -> Win {
        let app = AXNode.app(a.processIdentifier), m = app.many([kAXMainWindowAttribute, kAXFocusedWindowAttribute]).map { v in v.flatMap { CFGetTypeID($0) == AXUIElementGetTypeID() ? AXNode($0 as! AXUIElement) : nil } }
        answers?.pointee = m[0] != nil || m[1] != nil
        let main = m[0]?.windowID, focus = m[1]?.windowID, frame = main == nil ? m[0]?.frame : nil
        let w = MacApps.windows().filter { $0.pid == a.processIdentifier && $0.frame.width > 60 && $0.frame.height > 40 && ($0.layer == 0 || $0.isOnScreen && ($0.layer == 8 || $0.windowID == main || $0.windowID == focus)) }
        if let t = title.map(AXNode.norm) { let same = w.filter { $0.isOnScreen && AXNode.norm($0.title ?? "").contains(t) }; twins[a.processIdentifier] = same.count > 1 && same.filter({ AXNode.norm($0.title ?? "") == t }).count != 1 ? same.count : nil }
        if let t = title, t.hasPrefix("#"), let id = UInt32(t.dropFirst()) { guard let x = w.first(where: { $0.windowID == id }) else { throw BCUError("window \(t) is gone") }; twins[a.processIdentifier] = nil; return x }
        let named = title.map { t in w.contains { AXNode.norm($0.title ?? "") == AXNode.norm(t) } ? w.filter { AXNode.norm($0.title ?? "") == AXNode.norm(t) } : w.filter { AXNode.norm($0.title ?? "").contains(AXNode.norm(t)) } } ?? w
        // an alert first, then the window the app itself calls its main one, then visible ones, then the largest
        guard let pick = named.max(by: { x, y in
            func s(_ v: Win) -> Double { (v.layer == 8 ? 1e10 : 0) + (v.windowID == main || v.frame == frame ? 1e9 : 0) + (v.isOnScreen ? 1e8 : 0) + v.frame.width * v.frame.height }
            return s(x) < s(y)
        }) else { throw BCUError(title == nil ? "\(a.localizedName ?? "The app") has no open window." : "No window title contains \"\(title!)\". Windows: \(w.compactMap(\.title).filter { !$0.isEmpty }.joined(separator: " | "))") }
        return pick
    }
    private func opened(_ a: NSRunningApplication, title: String?) async throws -> Win {
        let young = a.launchDate.map { -$0.timeIntervalSinceNow < 6 } ?? false, t = now()
        while true { do { return try window(a, title: title) } catch { if !young || now() - t > 3 { throw error }; try await Task.sleep(nanoseconds: 150_000_000) } }
    }
    func eye(_ w: Win, steady: Bool = false) async throws -> Eye {
        for (id, o) in eyes where id != w.windowID && busy[id] == nil && now() - o.used > 60 { await o.eye.stop(); eyes[id] = nil }
        if var o = eyes[w.windowID] {
            o.used = now(); eyes[w.windowID] = o; if steady { await o.eye.hold() }
            if o.eye.running { if o.eye.points != w.frame { try await o.eye.refresh() } else { try await o.eye.revive() } } else { try await o.eye.start() }
            return o.eye
        }
        let e = Eye(.window(w.windowID)); if steady { await e.hold() }
        try await e.start()
        eyes[w.windowID] = Open(eye: e, used: now(), lastReturn: 0)
        return e
    }
    public func closeIdle() async -> Int {
        for (id, o) in eyes where busy[id] == nil && now() - o.used > 60 { await o.eye.stop(); eyes[id] = nil }
        return eyes.count
    }

    public func list() async throws -> Reply {
        let ws = MacApps.windows()
        var r = Reply(), out: [String] = []
        for a in MacApps.running() where a.activationPolicy == .regular || a.activationPolicy == .accessory && ws.contains(where: { $0.pid == a.processIdentifier && $0.layer == 0 && $0.isOnScreen && $0.frame.width > 200 && $0.frame.height > 100 && !($0.title ?? "").isEmpty }) {
            if Guard.blockedApps.contains(a.bundleIdentifier ?? "") { continue }
            let t = ws.filter { $0.pid == a.processIdentifier && $0.frame.width > 60 && $0.frame.height > 40 && !($0.title ?? "").isEmpty }
            out.append("\(a.localizedName ?? "?") [\(a.bundleIdentifier ?? "\(a.processIdentifier)")]" + (t.isEmpty ? "" : ": " + t.map { "\"\($0.title ?? "")\" \(Int($0.frame.width))x\(Int($0.frame.height))\($0.isOnScreen ? "" : " (hidden, minimised or on another desktop)")" }.joined(separator: ", ")))
        }
        r.text(out.joined(separator: "\n")); return r
    }

    public func look(app q: String, title: String?, zoom: [Double]?, replay: Double?, elements: Bool, saveTo: String?, session: String = "") async throws -> Reply {
        try MacApps.awakeOrThrow()
        let a = try await app(q), w = try await opened(a, title: title), e = try await eye(w)
        hold(w.windowID, 1); defer { hold(w.windowID, -1) }
        var r = Reply()
        if let replay {
            let s = e.history.since(now() - min(12, replay))
            for (t, d) in Images.film(s, ended: now()) { r.text(t); r.image(d) }
            if s.isEmpty { r.text("Nothing changed in the last \(Int(replay)) s.") }
            return r
        }
        if let z = zoom {
            guard z.count == 4, z[2] > 2, z[3] > 2 else { throw BCUError("zoom is [x,y,width,height]") }
            let full = try await e.still(), k = Double(full.width) / e.pixels.width
            guard let c = full.cropping(to: CGRect(x: z[0] * k, y: z[1] * k, width: z[2] * k, height: z[3] * k)), let d = Images.jpeg(Images.fit(c, max: 1500), quality: 0.88) else { throw BCUError("that area is outside the window") }
            try save(d, saveTo); r.text("Close-up"); r.image(d); return r
        }
        if MacApps.late(a) { await repaint(a, e) }
        if now() - (e.history.latest?.t ?? 0) < 0.15 { await e.rested(quiet: 0.13, limit: 0.8) }
        guard let s = e.history.latest else { throw BCUError(!MacApps.windows().contains { $0.windowID == w.windowID && $0.isOnScreen } ? "The window \"\(w.title ?? "")\" is closed or hidden now." : "macOS gives no picture of this window. It may be minimised, or a tab behind another tab of the same window.") }
        try save(s.jpeg, saveTo)
        r.text("\(MacApps.about(a))\nWindow \"\(w.title ?? "")\" \(Int(e.pixels.width))x\(Int(e.pixels.height))" + (saveTo.map { " (saved to \($0))" } ?? "") + twin(a, w, title)); r.image(s.jpeg)
        if elements { r.text("Controls:\n" + controls(a, e).joined(separator: "\n")) }
        eyes[w.windowID]?.lastReturn = now(); give(session, a, w.windowID, e, s.jpeg)
        others(a, session, &r, all: true)
        return r
    }
    /// Words a person can read in the window.
    func words(_ a: NSRunningApplication, _ e: Eye) -> [String] { words(from: root(a, e), in: e.points, seconds: 1.5) }
    func words(from top: AXNode, in area: CGRect, seconds: Double) -> [String] {
        var out: [String] = []
        let keys = [kAXRoleAttribute, kAXPositionAttribute, kAXSizeAttribute, kAXValueAttribute, kAXTitleAttribute, kAXDescriptionAttribute, kAXChildrenAttribute]
        var q = [top], i = 0
        let t = now()
        while i < q.count, i < 6000, out.count < 1500, now() - t < seconds {
            let n = q[i], v = n.many(keys); i += 1
            q += (v[6] as? [AXUIElement] ?? []).map(AXNode.init).filter { i > 3 || $0.role != kAXApplicationRole }
            guard let f = AXNode.rect(v[1], v[2]), f.intersects(area) else { continue }
            let words = v[3...5].compactMap { x -> String? in (x as? String) ?? (x as? NSNumber)?.stringValue }.filter { !$0.isEmpty }
            if !words.isEmpty, v[0] as? String != kAXTextFieldRole || !n.secret { out += words }
        }
        return out
    }
    private func save(_ d: Data, _ p: String?) throws {
        guard let p else { return }
        let u = URL(fileURLWithPath: (p as NSString).expandingTildeInPath)
        try FileManager.default.createDirectory(at: u.deletingLastPathComponent(), withIntermediateDirectories: true); try d.write(to: u)
    }
    func root(_ a: NSRunningApplication, _ e: Eye) -> AXNode {
        let app = AXNode.app(a.processIdentifier)
        // macOS leaves windows on another desktop out of the list, but still answers for the main and focused one
        let ws = (app.raw(kAXWindowsAttribute) as? [AXUIElement] ?? []).map(AXNode.init) + [kAXMainWindowAttribute, kAXFocusedWindowAttribute].compactMap { app.raw($0).map { AXNode($0 as! AXUIElement) } }
        return ws.first { $0.windowID != nil && $0.windowID == e.windowID } ?? ws.first { w in w.frame.map { abs($0.minX - e.points.minX) < 3 && abs($0.minY - e.points.minY) < 3 && abs($0.width - e.points.width) < 3 } ?? false } ?? app
    }
    private func controls(_ a: NSRunningApplication, _ e: Eye) -> [String] {
        var out: [String] = []
        root(a, e).walk { n in
            if AXNode.pressable.contains(n.role), !n.label.isEmpty || n.role == kAXTextFieldRole || n.role == kAXTextAreaRole, let f = n.frame, f.intersects(e.points) {
                let p = toPicture(CGPoint(x: f.midX, y: f.midY), e)
                out.append("\(n.role.dropFirst(2)) \"\(n.label)\" @\(Int(p.x)),\(Int(p.y))\(n.enabled ? "" : " disabled")\(e.points.contains(CGPoint(x: f.midX, y: f.midY)) ? "" : " OUTSIDE the window, a person cannot see it")")
            }
            return out.count < 120
        }
        return out
    }
    private func toPicture(_ p: CGPoint, _ e: Eye) -> CGPoint { { let r = e.area; return CGPoint(x: (p.x - r.minX) * e.pixels.width / r.width, y: (p.y - r.minY) * e.pixels.height / r.height) }() }
    private func toScreen(_ x: Double, _ y: Double, _ e: Eye) throws -> CGPoint {
        guard x >= 0, y >= 0, x <= e.pixels.width, y <= e.pixels.height else { throw BCUError("\(Int(x)),\(Int(y)) is outside the \(Int(e.pixels.width))x\(Int(e.pixels.height)) picture") }
        let r = e.area; return CGPoint(x: r.minX + x * r.width / e.pixels.width, y: r.minY + y * r.height / e.pixels.height)
    }

    private func pressable(at p: CGPoint, _ a: NSRunningApplication, _ e: Eye) -> (node: AXNode, name: String, glows: CGRect?)? {
        var found: AXUIElement?
        let hit = AXUIElementCopyElementAtPosition(AXUIElementCreateApplication(a.processIdentifier), Float(p.x), Float(p.y), &found) == .success ? found.map(AXNode.init) : nil
        // macOS names only the app itself while the window is on another desktop or the screen is locked; the window's own tree still knows
        guard let n = hit.flatMap({ $0.role == kAXApplicationRole ? nil : $0 }) ?? root(a, e).only(at: p) else { return nil }
        // it must be a plain button in this very window, not one of another window of the app that lies on top
        let v = n.many([kAXRoleAttribute, kAXEnabledAttribute, kAXPositionAttribute, kAXSizeAttribute, kAXWindowAttribute, kAXTitleAttribute, kAXDescriptionAttribute])
        guard let role = v[0] as? String, [kAXButtonRole, kAXCheckBoxRole, kAXRadioButtonRole].contains(role), (v[1] as? NSNumber)?.boolValue ?? true, let r = AXNode.rect(v[2], v[3]), r.contains(p) else { return nil }
        guard let w = v[4], CFGetTypeID(w) == AXUIElementGetTypeID() else { return nil }
        let q = AXNode(w as! AXUIElement).many([kAXPositionAttribute, kAXSizeAttribute])
        guard let f = AXNode.rect(q[0], q[1]), abs(f.minX - e.points.minX) < 3, abs(f.minY - e.points.minY) < 3, abs(f.width - e.points.width) < 3, abs(f.height - e.points.height) < 3 else { return nil }
        let name = [v[5], v[6]].compactMap { $0 as? String }.first { !$0.isEmpty } ?? ""
        return (n, String(name.prefix(80)), role == kAXButtonRole ? r : nil)
    }

    private var menus: [pid_t: AXNode] = [:], righted: [pid_t: (p: CGPoint, at: Double)] = [:], twins: [pid_t: Int] = [:]
    private func scrollBar(at p: CGPoint, dx: Int, dy: Int, _ a: NSRunningApplication, _ e: Eye) -> String? { root(a, e).scroll(at: p, dx: dx, dy: dy) }

    /// A menu acts on the window its app calls the main one, and its items are grey until that window allows them. So the window that was named is made the main one first.
    private func menu(_ a: NSRunningApplication, _ path: String, _ e: Eye, wake: () async throws -> Void) async throws -> String {
        let app = AXNode.app(a.processIdentifier), id = e.windowID
        func mainNow() -> Bool { app.raw(kAXMainWindowAttribute).flatMap { AXNode($0 as! AXUIElement).windowID }.map { $0 == id } ?? false }
        // before the first look at the menu: what an app out of use answers (grey) is kept for a while
        try await wake()
        let front = MacApps.windows().first { $0.windowID == id }?.layer == 0
        if front, !mainNow() {
            var t = now(); while !mainNow(), now() - t < 0.15 { try await Task.sleep(nanoseconds: 8_000_000) }
            if !mainNow() { root(a, e).set(kAXMainAttribute, kCFBooleanTrue); t = now(); while !mainNow(), now() - t < 0.3 { try await Task.sleep(nanoseconds: 8_000_000) } }
            if !mainNow(), app.raw(kAXMainWindowAttribute) != nil, (app.raw(kAXWindowsAttribute) as? [AXUIElement])?.count ?? 0 > 1 { throw BCUError("the menu would act on another window of this app; nothing was chosen. Click in this window first, then use menu in the same call") }
        }
        var n = try item(a, path)
        if !n.enabled { try await Task.sleep(nanoseconds: 450_000_000); n = try item(a, path) }      // the answer may still be the kept one
        guard n.enabled else { throw BCUError("\"\(path)\" is greyed out for this window") }
        guard n.press() else { throw BCUError("\"\(path)\" could not be chosen") }
        return "menu \(path)"
    }
    private func item(_ a: NSRunningApplication, _ path: String) throws -> AXNode {
        let parts = path.split(separator: ">").map { AXNode.norm(String($0)) }
        guard parts.count >= 2, let bar = AXNode.app(a.processIdentifier).raw(kAXMenuBarAttribute) else { throw BCUError("menu needs text such as \"File > Save\"") }
        var n = AXNode(bar as! AXUIElement)
        for (i, p) in parts.enumerated() {
            var kids = n.kids
            if i > 0 { kids = kids.flatMap { $0.role == kAXMenuRole ? $0.kids : [$0] } }
            func t(_ x: AXNode) -> String { AXNode.norm(x.str(kAXTitleAttribute) ?? "") }
            guard let k = kids.first(where: { t($0) == p }) ?? kids.first(where: { t($0).hasPrefix(p) }) else { throw BCUError("no menu item \"\(p)\". There are: \(kids.compactMap { $0.str(kAXTitleAttribute) }.joined(separator: ", "))") }
            n = k
        }
        return n
    }

    /// Alerts and sheets grow into place. Their final size is what positions must refer to.
    private func grown(_ w: Win) async -> Win {
        var last = w, same = now(); let t = now()
        while now() - same < 0.05, now() - t < 0.5 {
            try? await Task.sleep(nanoseconds: 21_000_000)
            guard let n = MacApps.windows().first(where: { $0.windowID == w.windowID }) else { return last }
            if n.frame != last.frame { last = n; same = now() }
        }
        return last
    }
    /// A right click opens its menu a moment later, outside the window's own tree. Remember it, so its items can be found by name.
    private func noteMenu(_ p: CGPoint, _ a: NSRunningApplication) async {
        righted[a.processIdentifier] = (p, now())
        let t = now(); menus[a.processIdentifier] = nil
        // a busy app takes longer than a moment; once its window is there, the menu is looked for where it really is
        while true {
            let f = MacApps.menuWindow(a.processIdentifier)
            for q in [CGPoint(x: p.x + 10, y: p.y + 12)] + (f.map { [CGPoint(x: $0.midX, y: $0.minY + 16)] } ?? []) { if let m = AXNode.menu(at: q, pid: a.processIdentifier) { menus[a.processIdentifier] = m; righted[a.processIdentifier] = (CGPoint(x: q.x - 10, y: q.y - 12), now()); return } }
            if now() - t > (f == nil ? 0.6 : 1.2) { return }
            try? await Task.sleep(nanoseconds: 15_000_000)
        }
    }
    /// Some apps know nothing about the rows of a list that are out of view. Go through it page by page, as a person would, and back to where it was if it is not there.
    private func page(_ q: String, _ a: NSRunningApplication, _ e: Eye) async -> (AXNode, Int)? {
        var lists: [(AXNode, AXNode, Double, Double)] = []      // the list, its scroll bar, where it was, one page
        root(a, e).walk(limit: 1500, seconds: 0.4) { n in
            if [kAXOutlineRole, kAXTableRole, kAXListRole].contains(n.role), let near = n.raw(kAXVisibleRowsAttribute) as? [AXUIElement] ?? n.raw(kAXVisibleChildrenAttribute) as? [AXUIElement], let bar = n.parent?.raw(kAXVerticalScrollBarAttribute).map({ AXNode($0 as! AXUIElement) }), bar.can(kAXValueAttribute), let v = (bar.raw(kAXValueAttribute) as? NSNumber)?.doubleValue {
                let kids = n.kids, all = kids.count, seen = Set(near)
                // only when rows out of view have no names or no size (SwiftUI); otherwise the search has read them all already
                func silent(_ r: AXNode) -> Bool { var said = false; r.walk(limit: 12, seconds: 0.1) { if !$0.names.isEmpty, let f = $0.frame, f.width > 0, f.height > 0 { said = true }; return !said }; return !said }
                if near.count > 1, all > near.count + 2, let far = kids.last(where: { !seen.contains($0.el) && $0.role != kAXColumnRole && $0.role != "AXHeader" }), silent(far) { lists.append((n, bar, v, 0.85 * Double(near.count) / Double(all - near.count))) }
            }
            return lists.count < 3
        }
        let t = now()
        for (list, bar, was, step) in lists {
            var v = 0.0
            // often the row has its name but no place yet: go straight to it
            let k = AXNode.norm(q), rows = list.kids.filter { $0.role == kAXRowRole }, shown = (list.raw(kAXVisibleRowsAttribute) as? [AXUIElement])?.count ?? 0
            if shown > 0, rows.count > shown, let i = rows.firstIndex(where: { r in guard now() - t < 1.5 else { return false }; var hit = false; r.walk(limit: 30, seconds: 0.1) { if $0.names.contains(where: { AXNode.norm($0) == k }) { hit = true }; return !hit }; return hit }) {
                bar.set(kAXValueAttribute, NSNumber(value: min(1, max(0, (Double(i) - Double(shown) / 2) / Double(rows.count - shown))))); try? await Task.sleep(nanoseconds: 70_000_000)
                if let f = list.find(q, nth: nil, near: true, least: 70) { return f }
            }
            while now() - t < 6 {
                bar.set(kAXValueAttribute, NSNumber(value: min(1, v))); try? await Task.sleep(nanoseconds: 70_000_000)
                if let f = list.find(q, nth: nil, near: true, least: 70) { return f }      // the whole name: a part of it could be some other row
                if v >= 1 { break }
                v += step
            }
            bar.set(kAXValueAttribute, NSNumber(value: was))
        }
        return nil
    }
    private func menuOpen(_ id: pid_t) -> Bool { menus[id]?.frame != nil }
    private func rest(_ id: pid_t, _ at: Double) {
        guard let k = awake[id], k.at == at else { return }
        awake[id] = nil; menus[id] = nil
        // by now the person may have taken the app over themselves
        if NSRunningApplication(processIdentifier: id)?.isActive != true { k.input.inUse(false) }
    }
    /// The keyboard is in a field. An app that is told it is out of use closes such fields (a name being changed, a search bar, a pop-up), and the next words would go elsewhere.
    private static func writing(_ id: pid_t) -> Bool { AXNode.app(id).focused.map { [kAXTextFieldRole, kAXTextAreaRole, kAXComboBoxRole, "AXSearchField"].contains($0.role) } ?? false }
    /// Where keys go now: the window named, or a sheet or pop-up that belongs to it.
    private static func inside(_ n: AXNode, _ id: CGWindowID) -> Bool {
        var x: AXNode? = n, i = 0
        while let y = x, i < 40 { if y.windowID == id, y.role == kAXWindowRole || y.role == kAXSheetRole { return true }; x = y.parent; i += 1 }
        return false
    }
    private func choose(_ n: AXNode, _ a: NSRunningApplication, _ turn: Turn) async throws {
        let had = MacApps.open(a.processIdentifier)
        guard await press(n, a, turn) else { throw BCUError("the menu item could not be chosen") }
        menus[a.processIdentifier] = nil
        let t = now(); while had.count > 1, had.isSubset(of: MacApps.open(a.processIdentifier)), now() - t < 0.8 { try await Task.sleep(nanoseconds: 15_000_000) }
        turn.menuShut = now()
    }
    /// The window of a menu that lies open: level 101, or 15 for the hidden test windows.
    static func menuWindow(_ p: pid_t) -> CGRect? {
        list().lazy.filter { ($0[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value == p && ($0[kCGWindowIsOnscreen as String] as? NSNumber)?.boolValue == true && [101, 15].contains(MacApps.level(($0[kCGWindowLayer as String] as? NSNumber)?.intValue ?? 0)) }
            .compactMap { $0[kCGWindowBounds as String].flatMap { CGRect(dictionaryRepresentation: $0 as! CFDictionary) } }.first { $0.height > 20 }
    }
    static func open(_ p: pid_t) -> Set<CGWindowID> { Set(windows().filter { $0.pid == p && $0.isOnScreen && $0.frame.width > 60 && $0.frame.height > 40 }.map(\.windowID)) }
    /// Presses, and goes on once the app has answered or a new window of it is there: an app that opens an alert answers only when the alert is closed.
    private func press(_ n: AXNode, _ a: NSRunningApplication, _ turn: Turn, _ action: String = kAXPressAction) async -> Bool {
        let answered = Flag(), good = Flag(), t = now()
        Thread.detachNewThread { if n.press(action) { good.up() }; answered.up() }
        while !answered.isUp {
            try? await Task.sleep(nanoseconds: 2_000_000)
            if now() - t > 0.06 { let all = MacApps.open(a.processIdentifier); if !all.isSubset(of: turn.there) { turn.there = all; return true } }
        }
        return good.isUp
    }
    private static let repaintAll = ProcessInfo.processInfo.environment["BCU_REPAINT_ALL"] != nil      // for the tests
    private static func late(_ a: NSRunningApplication) -> Bool { !a.isActive && (repaintAll || a.bundleIdentifier?.lowercased() == "com.roblox.robloxstudio") }
    /// Roblox Studio leaves old panels standing while it is behind others: Properties names the part that was selected before. Tried: mouse, wheel and focus do nothing; one point narrower and back makes it draw everything.
    /// False when the window could not be made to.
    @discardableResult
    private func repaint(_ a: NSRunningApplication, _ e: Eye) async -> Bool {
        let w = root(a, e); guard !menuOpen(a.processIdentifier), w.windowID == e.windowID, let was = w.frame, was.width > 300 else { return false }
        func set(_ s: CGSize) { var s = s; if let v = AXValueCreate(.cgSize, &s) { _ = w.set(kAXSizeAttribute, v) } }
        set(CGSize(width: was.width - 1, height: was.height)); try? await Task.sleep(nanoseconds: 60_000_000)
        let took = w.frame.map { $0.width != was.width } ?? false
        for _ in 0..<5 { set(was.size); try? await Task.sleep(nanoseconds: 30_000_000); if w.frame?.size == was.size { break } }
        await e.settle(after: now(), quiet: 0.1, limit: 0.8)
        return took
    }
    private let acting: Set<String> = ["click", "double_click", "right_click", "fill", "type", "key", "scroll", "drag", "menu"]
    private struct Words: Error { let at: CGPoint }
    /// The Privacy & Security pages give programs their rights, so only the person changes them. Their content is drawn by a program of its own, which tells them apart in every language. Scrolling and leaving by the menu stay possible.
    private func rights(_ a: NSRunningApplication, _ kind: String) throws {
        guard a.bundleIdentifier == "com.apple.systempreferences", acting.contains(kind), kind != "scroll", kind != "menu" else { return }
        var line = (AXNode.app(a.processIdentifier).raw(kAXWindowsAttribute) as? [AXUIElement] ?? []).map { (AXNode($0), 0) }, seen = 0
        while !line.isEmpty, seen < 300 {
            let (n, depth) = line.removeFirst(); seen += 1; var p: pid_t = 0
            if AXUIElementGetPid(n.el, &p) == .success, p != a.processIdentifier {
                var b = [CChar](repeating: 0, count: 4096); proc_pidpath(p, &b, 4096)
                if String(cString: b).contains("SecurityPrivacyExtension") { throw BCUError("System Settings shows Privacy & Security, where programs get their permissions. Only the person may change these. To go on elsewhere in System Settings, choose another page in the View menu.") }
                continue
            }
            if depth < 7 { line += n.kids.map { ($0, depth + 1) } }
        }
    }
    private func step(_ s: [String: Any], _ a: NSRunningApplication, _ e: Eye, _ w: Win, _ turn: Turn) async throws -> String {
        let kind = s["do"] as? String ?? "", target = s["target"] as? String, text = s["text"] as? String, w0 = w
        try rights(a, kind)
        func num(_ k: String) -> Double? { (s[k] as? NSNumber)?.doubleValue }
        var input: Input { Input(pid: a.processIdentifier, window: w.windowID, frame: e.points) }
        func place() async throws {
            guard turn.unsure else { return }
            turn.unsure = false
            if e.inPlace(w.windowID) { return }
            let was = e.pixels
            await e.settle(after: turn.began, quiet: 0.1, limit: 1); try await e.refresh()
            if e.pixels != was, num("x") != nil || s["area"] != nil { throw BCUError("the window changed size after the step before, so this position no longer fits") }
        }
        let kindOnly = s["do"] as? String ?? ""
        if kindOnly != "click" || num("x") == nil, kindOnly != "menu" { try await place() }
        // real mouse and key events need the app to think it is in use; pressing through Accessibility does not
        func wake() async throws { while now() - turn.menuShut < 0.25 { try await Task.sleep(nanoseconds: 10_000_000) }; turn.events = true; defer { turn.hit = now() }; if awake[a.processIdentifier]?.input.window != w.windowID, !a.isActive { input.inUse(true); try await Task.sleep(nanoseconds: 120_000_000); awake[a.processIdentifier] = (input, now()) } }
        /// Opens a drop-down and waits until its list is there.
        func drop(_ n: AXNode) async throws {
            Thread.detachNewThread { AXUIElementSetMessagingTimeout(n.el, 1); _ = n.act(kAXPressAction) }
            let t = now(); while now() - t < 1, !n.kids.contains(where: { $0.role == kAXMenuRole && !$0.kids.isEmpty }) { try await Task.sleep(nanoseconds: 10_000_000) }
        }
        // the list opened by the step before; macOS shuts it when any other app opens a menu at that moment, so it may have to be opened again
        let list = turn.list; if acting.contains(kindOnly) { turn.list = nil }
        /// Something that can only be clicked with the mouse must lie in the window: Studio keeps rows of hidden panels far outside it.
        func reachable(_ n: AXNode) -> Bool {
            guard kindOnly == "double_click" || kindOnly == "right_click" || kindOnly == "click" && !n.actions.contains(kAXPressAction), !AXNode.pressable.contains(n.role), let f = n.frame else { return true }
            return e.points.contains(CGPoint(x: f.midX, y: f.midY)) || !e.inPlace(w.windowID)
        }
        func locate(_ q: String, wait: Double = 2.5) async throws -> (AXNode, Int) {
            var t = now(), again = 0; var paged = false, read = false
            if menus[a.processIdentifier] == nil, let r = righted[a.processIdentifier], now() - r.at < 60, let m = AXNode.menu(at: CGPoint(x: r.p.x + 10, y: r.p.y + 12), pid: a.processIdentifier) { menus[a.processIdentifier] = m }
            while true {
                if let m = menus[a.processIdentifier] { if m.frame == nil { menus[a.processIdentifier] = nil } else if let f = m.find(q, nth: num("nth").map(Int.init)) { turn.hit = now(); return f } }
                if let f = root(a, e).find(q, nth: num("nth").map(Int.init), enough: kindOnly.hasPrefix("right") || kindOnly.hasPrefix("double") ? 70 : 100), list == nil || f.0.role != kAXMenuItemRole || f.0.frame != nil, reachable(f.0) { turn.hit = now(); return f }
                if kindOnly == "click", let list, again < 3, now() - t > 0.05, !list.kids.contains(where: { !$0.kids.isEmpty }), MacApps.menuWindow(a.processIdentifier) == nil { again += 1; try await Task.sleep(nanoseconds: UInt64.random(in: 40...160) * 1_000_000); try await drop(list); t = now(); continue }
                if !paged, ["click", "double_click", "right_click", "fill"].contains(kind), now() - t > min(0.3, wait) { paged = true; if let f = await page(q, a, e) { turn.hit = now(); return f } }
                // lists that tell macOS nothing about their rows: the words themselves, if they stand there just once
                if !read, now() - t > min(0.7, wait), ["click", "double_click", "right_click"].contains(kind), num("nth") == nil, let l = e.history.latest, let c = Images.decode(l.jpeg) {
                    read = true
                    let k = AXNode.norm(q), hits = await Seen.read(c).filter { let x = AXNode.norm($0.text); return x == k || x.hasSuffix(" " + k) && x.count - k.count <= 3 }      // an icon before a row is read as a letter or two
                    if hits.count == 1 { let b = hits[0].part(q) ?? hits[0].box; throw Words(at: CGPoint(x: b.midX, y: b.midY)) }
                }
                if now() - t > wait { throw BCUError(MacApps.locked ? "the screen is locked, and macOS hides the names of controls until it is unlocked. Use x and y from the picture." : "no control is called \"\(q)\". If it is visible in the picture, use x and y.") }
                try await Task.sleep(nanoseconds: 100_000_000)
            }
        }
        switch kind {
        case "click", "double_click", "right_click":
            if let target {
                let n: AXNode, c: Int
                do { (n, c) = try await locate(target) }
                catch let w as Words {
                    var s = s; s["target"] = nil; s["x"] = NSNumber(value: Double(w.at.x)); s["y"] = NSNumber(value: Double(w.at.y))
                    return try await step(s, a, e, w0, turn) + " \"\(target)\" (found by its words in the picture)"
                }
                let name = "\"\(n.label.isEmpty ? target : n.label)\"" + (c > 1 ? " (one of \(c) matches; use nth to choose)" : "")
                if !n.enabled { throw BCUError("\(name) is disabled") }
                if kind == "right_click", n.actions.contains(kAXShowMenuAction), await press(n, a, turn, kAXShowMenuAction) { if let f = n.frame { await noteMenu(CGPoint(x: f.midX, y: f.midY), a) }; return "right_click \(name)" }
                if kind == "click", [kAXPopUpButtonRole, kAXMenuButtonRole].contains(n.role) {
                    // the press answers only when the list is closed again, so do not wait for the answer but for the list
                    try await drop(n); turn.list = n
                    try await Task.sleep(nanoseconds: 50_000_000); return "click \(name)"
                }
                if kind == "click", n.role == kAXMenuItemRole, let list = n.parent?.parent, list.role == kAXPopUpButtonRole {
                    let want = AXNode.norm(n.str(kAXTitleAttribute) ?? ""), marked = n.parent!.kids.contains { !($0.str("AXMenuItemMarkChar") ?? "").isEmpty }
                    guard n.press() else { throw BCUError("\(name) could not be chosen") }
                    func reads() -> String { AXNode.norm(list.str(kAXValueAttribute) ?? list.str(kAXTitleAttribute) ?? "") }
                    let t = now(); while now() - t < 1.2, reads() != want { try await Task.sleep(nanoseconds: 15_000_000) }
                    turn.menuShut = now()
                    if marked, !want.isEmpty, reads() != want { throw BCUError("\(name) did not take: the list still reads \"\(reads())\"") }
                    return "click \(name)" + (marked ? ", the list now reads \"\(list.str(kAXValueAttribute) ?? reads())\"" : "")
                }
                if kind == "click", n.isOpenMenuItem { try await choose(n, a, turn); return "click \(name)" }
                let own = n.role == kAXButtonRole ? n.frame : nil
                // measured before the press: afterwards the control may be gone or somewhere else
                if kind == "click", !e.inPlace(w.windowID) { try? await e.refresh() }
                let out = kind == "click" && (n.frame.map { !e.points.contains(CGPoint(x: $0.midX, y: $0.midY)) } ?? false)
                if kind == "click", n.actions.contains(kAXPressAction), await press(n, a, turn) {
                    turn.control = own
                    return "click \(name)" + (out ? " - NOTE it lies outside the window or scrolled away; a person could not click it there" : "")
                }
                guard let f = n.frame else { throw BCUError("\(name) has no position") }
                try await wake(); input.click(CGPoint(x: f.midX, y: f.midY), right: kind == "right_click", count: kind == "double_click" ? 2 : 1)
                // the same words may stand in several panels (a row in a list, and its name among the properties): say where this one was
                let at = toPicture(CGPoint(x: f.midX, y: f.midY), e); return "\(kind) \(name)" + (AXNode.pressable.contains(n.role) ? "" : " at \(Int(at.x)),\(Int(at.y))")
            }
            guard let x = num("x"), let y = num("y") else { throw BCUError("give target, or x and y") }
            let p = try toScreen(x, y, e)
            if kind == "click", let t = num("times"), t > 1 {      // fast clicking, 20 a second at most
                if let r = pressable(at: p, a, e).flatMap({ Guard.risk($0.name) }) { throw BCUError("\"\(r)\" is clicked once only") }
                let n = Int(min(200, t)), gap = max(50, min(2000, num("ms") ?? 80)) / 1000; try await place(); let q = try toScreen(x, y, e); try await wake()
                for _ in 0..<n { let b = now(); input.click(q); let left = gap - (now() - b); if left > 0 { try await Task.sleep(nanoseconds: UInt64(left * 1e9)) } }
                return "click \(Int(x)),\(Int(y)) x \(n)" + (t > 200 ? " - NOTE 200 is the most in one step" : "")
            }
            if kind == "click", let n = AXNode.at(p, pid: a.processIdentifier), n.isOpenMenuItem { let t = n.str(kAXTitleAttribute) ?? ""; if !n.enabled { throw BCUError("\"\(t)\" is greyed out") }; turn.hit = now(); try await choose(n, a, turn); return "click \(Int(x)),\(Int(y)) \"\(t)\"" }
            // a real button under the point can be pressed directly: at once, and without waking the window
            if kind == "click", let b = pressable(at: p, a, e), await { turn.hit = now(); return await press(b.node, a, turn) }() { turn.control = b.glows; return "click \(Int(x)),\(Int(y))" + (b.name.isEmpty ? "" : " \"\(b.name)\"") }
            try await place(); let q = try toScreen(x, y, e)      // the window may have moved
            turn.control = CGRect(x: p.x - 14, y: p.y - 14, width: 28, height: 28)
            try await wake(); input.click(q, right: kind == "right_click", count: kind == "double_click" ? 2 : 1)
            if kind == "right_click" { await noteMenu(q, a) }
            return "\(kind) \(Int(x)),\(Int(y))"
        case "fill":
            guard let target, let text else { throw BCUError("fill needs target and text") }
            let (n, _) = try await locate(target)
            if n.secret { throw BCUError("\"\(target)\" is a password field. The person must type it.") }
            n.set(kAXFocusedAttribute, kCFBooleanTrue)
            if n.role == kAXSliderRole {
                guard let to = Double(text.replacingOccurrences(of: "%", with: "").trimmingCharacters(in: .whitespaces)) else { throw BCUError("a slider wants a number") }
                func value() -> Double { (n.raw(kAXValueAttribute) as? NSNumber)?.doubleValue ?? .nan }
                n.set(kAXValueAttribute, NSNumber(value: to)); try await Task.sleep(nanoseconds: 60_000_000)
                // some sliders only go step by step
                if abs(value() - to) > 0.51 { var was = value(), i = 0; while i < 200, (to - was) * (to > was ? 1 : -1) > 0 { let up = to > was; guard n.act(up ? kAXIncrementAction : kAXDecrementAction) else { break }; let v = value(); i += 1; if v == was || abs(v - to) >= abs(was - to) { if v != was { n.act(up ? kAXDecrementAction : kAXIncrementAction) }; break }; was = v } }
                let v = value(), low = (n.raw(kAXMinValueAttribute) as? NSNumber)?.doubleValue ?? 0, high = (n.raw(kAXMaxValueAttribute) as? NSNumber)?.doubleValue ?? 0
                return String(format: "fill \"%@\" = %g", target, v) + (abs(v - to) > 0.51 ? String(format: " - NOTE not %g; it goes from %g to %g. Drag it for a finer place", to, low, high) : "")
            }
            guard n.can(kAXValueAttribute), n.set(kAXValueAttribute, text as CFString) else { throw BCUError("\"\(target)\" does not accept text this way; click it and use type") }
            try await Task.sleep(nanoseconds: 60_000_000)
            let v = n.str(kAXValueAttribute) ?? ""
            return "fill \"\(target)\"" + (v.precomposedStringWithCanonicalMapping == text.precomposedStringWithCanonicalMapping ? " = \"\(v.prefix(80))\"" : " - NOTE the field now holds \"\(v.prefix(80))\"")
        case "type":
            guard let text else { throw BCUError("type needs text") }
            if let target { let (n, _) = try await locate(target); n.set(kAXFocusedAttribute, kCFBooleanTrue) }
            var f = AXNode.app(a.processIdentifier).focused
            // the app may still have its keyboard in another of its windows: the words would land there
            if let g = f, !MacApps.inside(g, w.windowID) { try await wake(); f = AXNode.app(a.processIdentifier).focused; if let g = f, g.str(kAXValueAttribute) != nil, !MacApps.inside(g, w.windowID), (g.raw(kAXWindowAttribute).flatMap { AXNode($0 as! AXUIElement).windowID }).map({ $0 != w.windowID }) ?? false { throw BCUError("the keyboard is in another window of this app; nothing was typed. Click the field in this window first, in the same call") } }
            if f?.secret == true { throw BCUError("The cursor is in a password field. The person must type it.") }
            if let f, f.can(kAXSelectedTextAttribute), let before = f.str(kAXValueAttribute) ?? Optional(""), f.set(kAXSelectedTextAttribute, text as CFString) {
                try await Task.sleep(nanoseconds: 50_000_000)
                if (f.str(kAXValueAttribute) ?? "") != before { return "type \(text.count) characters" }
            }
            let was = f?.str(kAXValueAttribute)
            try await wake(); let shot = e.history.latest; input.type(text)
            // some apps (Roblox Studio) tell macOS nothing or the wrong thing about their fields; what counts then is whether the picture shows something new
            let need = max(45, min(120, text.count * 20)), whole = CGRect(origin: .zero, size: e.pixels)
            func shows(_ r: CGRect) -> Bool { guard let shot, let l = e.history.latest, l.t > shot.t else { return false }; return Images.differs(shot.jpeg, l.jpeg, in: r, soft: e.soft) > need }
            let t = now(), field = [kAXTextFieldRole, kAXTextAreaRole, kAXComboBoxRole].contains(f?.role ?? "") ? f : nil
            let box = field?.frame.map { r in let p = toPicture(r.origin, e), q = toPicture(CGPoint(x: r.maxX, y: r.maxY), e); return CGRect(x: p.x, y: p.y, width: q.x - p.x, height: q.y - p.y).intersection(whole) } ?? whole
            while now() - t < 0.3 { if let field, field.str(kAXValueAttribute) != was { return "type \(text.count) characters (as keys)" }; if !box.isNull, shows(box) { break }; try await Task.sleep(nanoseconds: 15_000_000) }
            if !box.isNull, shows(box) { return "type \(text.count) characters (as keys)" + (field == nil ? "; the app does not say which field has the keyboard, the picture shows where they went" : "") }
            return "type \(text.count) characters (as keys) - NOTE " + (field == nil ? "nothing in the window has changed yet; no field may have the keyboard" : "the field does not show them yet")
        case "key":
            guard let k = text else { throw BCUError("key needs text, such as Return or cmd+s") }
            try await wake()
            if let ms = num("ms"), ms > 0 {      // held down, as for walking in a game
                let ks = k.split(separator: "+").map { $0.trimmingCharacters(in: .whitespaces) }, cs = ks.compactMap(Input.code), t = now(), stay = min(20, ms / 1000); guard !cs.isEmpty, cs.count == ks.count else { throw BCUError("\"\(k)\" cannot be held; only plain keys, shift, ctrl and alt") }
                cs.forEach { input.half($0, down: true) }; defer { cs.reversed().forEach { input.half($0, down: false) } }
                while now() - t < stay { try await Task.sleep(nanoseconds: UInt64(min(0.04, max(0.001, stay - (now() - t))) * 1e9)); if now() - t > 0.4, let c = cs.last, !["shift", "ctrl", "control", "alt", "option"].contains(ks.last!.lowercased()) { input.half(c, down: true, again: true) } }
                return "key \(k) held \(Int(stay * 1000)) ms" + (ms > 20_000 ? " - NOTE 20000 is the most in one step" : "")
            }
            let asked = Int(num("times") ?? 1), n = max(1, min(200, asked))
            for _ in 0..<n { guard input.key(k) else { throw BCUError("unknown key \"\(k)\"") } }
            return "key \(k)" + (n > 1 ? " x \(n)" : "") + (asked > n ? " - NOTE not \(asked); 200 is the most in one step" : "")
        case "scroll":
            let p = num("x") != nil ? try toScreen(num("x")!, num("y") ?? 0, e) : CGPoint(x: e.points.midX, y: e.points.midY)
            let dx = Int(num("dx") ?? 0), dy = Int(num("dy") ?? (num("dx") == nil ? 400 : 0))
            // Set the scroll bar itself when the app has one: most windows ignore wheel events while they are behind others.
            if let done = scrollBar(at: p, dx: dx, dy: dy, a, e) { let how = await root(a, e).ending(p, done, dy); return "scroll \(dx),\(dy)\(how)\(how.contains("NOTE") ? "" : AXNode.passed(dy, AXNode.pane(p, pid: a.processIdentifier, window: e.points.height)))" }
            try await wake()
            // only what lies around the mouse counts: a title that changes colour or a clock elsewhere is not a scroll
            let c = toPicture(p, e)
            let pane = CGRect(x: c.x - 110, y: c.y - 90, width: 220, height: 180).intersection(CGRect(origin: .zero, size: e.pixels)), was = e.history.latest
            let sent = now(); input.scroll(p, dx: dx, dy: dy)
            // the mouse may lie on an empty part, such as beside the short lines of a script: then a change over much of the window counts too
            let top = 40 * e.pixels.width / max(1, e.points.width), whole = CGRect(x: 0, y: top, width: e.pixels.width, height: e.pixels.height - top)
            func moved() -> Bool {
                guard let was, let l = e.history.latest, l.t > was.t else { return false }
                // measured in a script: 7,000 to 11,000 dots in about 80 cells for one page, none of them at the mouse
                return Images.differs(was.jpeg, l.jpeg, in: pane, soft: e.soft) > (e.soft ? 80 : 20) || l.grey.changed(from: was.grey).count > 40 && Images.differs(was.jpeg, l.jpeg, in: whole, soft: e.soft) > 3000
            }
            while !moved(), now() - sent < 0.3 { try await Task.sleep(nanoseconds: 15_000_000) }
            return "scroll \(dx),\(dy)" + (!moved() ? " - NOTE nothing moved: either this is the end, or the app ignores scrolling here (key PageDown may work)" : "")
        case "drag":
            guard let x = num("x"), let y = num("y"), let tx = num("to_x"), let ty = num("to_y") else { throw BCUError("drag needs x, y, to_x and to_y") }
            let right = s["button"] as? String == "right"
            try await wake(); input.drag(try toScreen(x, y, e), try toScreen(tx, ty, e), right: right); return "drag \(Int(x)),\(Int(y)) to \(Int(tx)),\(Int(ty))" + (right ? " with the right button" : "")
        case "check" where turn.lateSince, "wait" where turn.lateSince && s["ms"] == nil:
            turn.lateSince = false; await repaint(a, e); return try await step(s, a, e, w, turn)
        case "check" where s["seen"] != nil || s["area"] != nil, "wait" where s["seen"] != nil || s["area"] != nil:
            // the last picture may show the window in use, with its coloured buttons; compare like with like
            if kind == "check", s["area"] != nil, turn.acted == nil, turn.seen?.inUse == true { try await wake(); await e.settle(after: now(), quiet: 0.08, limit: 0.5) }
            return try await seen(s, kind, e, turn)
        case "check":
            guard let text else { throw BCUError("check needs text: words that should be in the window") }
            // what the step before is about to replace must not count as its result
            if let c = turn.acted { let p = Turn(); p.began = turn.mark; p.hit = turn.mark; p.sent = turn.mark; p.control = c; p.moving = turn.moving; p.restless = turn.restless; p.windows = turn.windows; await finish(e, p) }
            let t = now(), k = AXNode.norm(text)
            while true {
                // a window that has just opened may still be on its way to its place
                if !e.inPlace(w.windowID) { try? await e.refresh() }
                let all = words(a, e)
                func there(_ s: String, _ note: String = "") -> String { "check: \"\(MacApps.around(s, text))\" is there, after \(Int((now() - t) * 1000)) ms\(note)" }
                if let hit = all.first(where: { MacApps.whole($0, k) }) { return there(hit) }
                // "Auto" is also a part of "Automatically": give the real one a moment, and say so if it does not come
                if now() - t > min(1, (num("ms") ?? 3000) / 1000), let hit = all.first(where: { AXNode.norm($0).contains(k) }) { return there(hit, " - NOTE only as a part of a longer word") }
                if now() - t > (num("ms") ?? 3000) / 1000 { throw BCUError("\"\(text)\" is not in the window. It says: " + all.filter { $0.count > 1 }.prefix(25).map { String($0.prefix(60)) }.joined(separator: " | ")) }
                try await Task.sleep(nanoseconds: 80_000_000)
            }
        case "menu": return try await menu(a, text ?? "", e, wake: wake)
        case "wait":
            if let target { _ = try await locate(target, wait: min(30, (num("ms") ?? 10_000) / 1000)); return "wait: \"\(target)\" is there" }
            let ms = min(20_000, num("ms") ?? 500), t = now()
            // text "rest": over as soon as the step before has shown something and the window has rested for a while
            let rest = min(1.5, max(0.4, ms * 0.0003)), whole = text != "rest" || turn.acted == nil      // only when asked: a first small answer may come long before the real one
            var before = e.history.at(turn.mark), still = turn.sent      // small things, such as a blinking caret or a clock, do not count as unrest
            while now() - t < ms / 1000 {
                for x in e.history.since(max(turn.mark, before?.t ?? 0)) where x.t > (before?.t ?? 0) { if let b = before, x.grey.changed(from: b.grey).count > 3 { still = max(still, x.t) }; before = x }
                try await Task.sleep(nanoseconds: UInt64(min(0.02, max(0.001, ms / 1000 - (now() - t))) * 1e9))
                if a.isTerminated { return "wait: the app has quit" }
                if !whole, let l = e.history.latest, l.t > turn.mark, now() - still >= rest, now() - e.lastFrame < 0.2, now() - t < ms / 1000 - 0.03, turn.shown(e) { return "wait: at rest after \(Int((now() - t) * 1000)) of \(Int(ms)) ms" }
            }
            return "wait \(Int(ms)) ms" + ((num("ms") ?? 0) > ms ? " (the most for one step; \(Int(num("ms")!)) was asked)" : "")
        default: throw BCUError("unknown step \"\(kind)\"")
        }
    }

    /// wait: until the words are seen, or until the area has changed and come to rest. check: the words are there now, or the area still looks as in the last picture.
    private func seen(_ s: [String: Any], _ kind: String, _ e: Eye, _ turn: Turn) async throws -> String {
        let t = now(), limit = min(60, ((s["ms"] as? NSNumber)?.doubleValue ?? 10_000) / 1000), all = CGRect(origin: .zero, size: e.pixels)
        var area: CGRect?
        if let v = s["area"] {
            guard let n = (v as? [Any])?.compactMap({ ($0 as? NSNumber)?.doubleValue }), n.count == 4, n[2] >= 4, n[3] >= 4 else { throw BCUError("area is [x, y, width, height] in the last picture") }
            let r = CGRect(x: n[0], y: n[1], width: n[2], height: n[3]).intersection(all)
            guard !r.isNull, r.width >= 4, r.height >= 4 else { throw BCUError("that area is outside the picture") }
            area = r
        }
        if kind == "check", let c = turn.acted { let p = Turn(); p.began = turn.mark; p.hit = turn.mark; p.sent = turn.mark; p.control = c; p.moving = turn.moving; p.restless = turn.restless; await finish(e, p) }
        func after() -> String { "after \(Int((now() - t) * 1000)) ms" }
        if let want = s["seen"] as? String, !want.isEmpty {
            let part = area ?? all
            var words: [Seen.Word] = [], read: Data?, fresh = now(), closeAt = -1.0, closeOf = -1.0
            func good(_ w: Seen.Word) -> String { "\(kind): \"\(w.text.prefix(100))\" is seen at \(Int(part.minX + w.box.midX)),\(Int(part.minY + w.box.midY)), \(after())" }
            while true {
                if let l = e.history.latest, read == nil || l.jpeg != read && Images.differs(read!, l.jpeg, in: part) > 8 {
                    read = l.jpeg; fresh = now(); closeOf = -1
                    if let c = Images.decode(l.jpeg)?.cropping(to: part.integral) { words = await Seen.read(c); if let w = Seen.find(want, in: words) { return good(w) } }
                    if kind == "wait", now() - t < limit { continue }      // the picture may have changed while it was read
                }
                if kind == "check" || now() - t >= limit { break }
                // small letters are lost in the scaled picture: read each calm picture once at full size as well, not only at the end
                if let l = e.history.latest, l.t != closeOf, now() - fresh > 0.12, closeOf < 0 || now() - closeAt > 1 { closeOf = l.t; if let w = await close() { return good(w) }; closeAt = now(); continue }
                try await Task.sleep(nanoseconds: 15_000_000)
            }
            func close() async -> Seen.Word? {
              if let full = try? await e.still(), Double(full.width) > e.pixels.width * 1.2 {
                let k = Double(full.width) / e.pixels.width
                if let c = full.cropping(to: CGRect(x: part.minX * k, y: part.minY * k, width: part.width * k, height: part.height * k).integral) {
                    let w = await Seen.read(c)
                    if let hit = Seen.find(want, in: w) { return Seen.Word(text: hit.text, sure: hit.sure, box: CGRect(x: hit.box.minX / k, y: hit.box.minY / k, width: hit.box.width / k, height: hit.box.height / k)) }
                    if w.count > words.count { words = w }
                }
              }
              return nil
            }
            if let w = await close() { return good(w) }
            throw BCUError("\"\(want)\" is not seen" + (kind == "wait" ? " \(after())" : "") + ". Words read there: " + (words.isEmpty ? "none" : words.prefix(20).map { String($0.text.prefix(50)) }.joined(separator: " | ")))
        }
        guard let area else { throw BCUError("\(kind) needs seen (words) or area") }
        let some = max(4, min(30, Int(area.width * area.height * 0.05)))      // one changed digit is about 30 pixels
        if kind == "check" {
            guard let g = turn.seen, let l = e.history.latest else { throw BCUError("there is no earlier picture to compare with; look first") }
            let d = Images.differs(g.jpeg, l.jpeg, in: area, soft: e.soft)
            if d > (e.soft ? some * 2 : some) { throw BCUError("the area no longer looks as in the last picture") }
            return "check: the area looks as in the last picture"
        }
        // counted from the step before, so a change that came at once is not missed
        guard let base = e.history.at(turn.mark) ?? e.history.latest else { throw BCUError("macOS gives no picture of this window") }
        var known = base, still = now(), changed = false
        while now() - t < limit {
            if let l = e.history.latest, l.t != known.t {
                if Images.differs(known.jpeg, l.jpeg, in: area) > some / 2 { still = l.t }
                known = l; changed = Images.differs(base.jpeg, l.jpeg, in: area) > some
            }
            if changed, now() - still >= 0.2 { return "wait: the area changed and came to rest, \(after())" }
            try await Task.sleep(nanoseconds: 10_000_000)
        }
        throw BCUError(changed ? "the area was still changing \(after()); it never came to rest" : "the area did not change \(after())")
    }
    /// Wait until the answer to the last step is on the screen.
    private func finish(_ e: Eye, _ turn: Turn) async {
        let first = e.history.at(turn.hit), entered = now()
        var asked = now()
        var seen = first, change = 0.0, looked = 0.0, glow = false
        while now() - entered < 0.9 {
            let l = e.history.latest, frame = e.lastFrame       // time is counted in pictures that arrived, not by the clock: one may still be on its way
            if turn.moving { if frame - turn.sent >= 0.25 { return } }         // a game never rests; waiting for that is wasted
            else {
                if let l, l.t > turn.hit, l.t != seen?.t {
                    if turn.restless.isEmpty || seen.map({ !l.grey.changed(from: $0.grey).isSubset(of: turn.restless) }) ?? true { change = l.t }
                    seen = l
                }
                if change == 0 { if frame - turn.sent >= 0.3 { return } }
                else if frame - change >= 0.1, frame > turn.sent {
                    if looked != change {
                        looked = change; glow = false
                        if let c = turn.control, let first, let l {
                            let own = CGRect(x: (c.minX - e.points.minX) / e.points.width, y: (c.minY - e.points.minY) / e.points.height, width: c.width / e.points.width, height: c.height / e.points.height).insetBy(dx: -0.02, dy: -0.02)
                            let box = l.grey.box(l.grey.changed(from: first.grey).subtracting(turn.restless))
                            glow = box == .zero || own.contains(box)
                        }
                    }
                    if !glow || frame - turn.sent >= 0.3 { return }
                }
            }
            if let w = turn.windows, now() - asked > 0.03, !MacApps.open(w.pid).isSubset(of: w.there) { return }
            // a window that was closed sends no more pictures; do not wait for one
            if now() - e.lastFrame > 0.1, now() - asked > 0.03 { asked = now(); if !MacApps.windows().contains(where: { $0.windowID == e.windowID && $0.isOnScreen }), e.shownBefore { return } }
            try? await Task.sleep(nanoseconds: 4_000_000)
        }
    }
    /// Between two steps: long enough for the app to have taken in the first one, not for its animation to end.
    private func between(_ a: NSRunningApplication, _ e: Eye, _ turn: Turn, next: [String: Any]) async {
        let app = AXNode.app(a.processIdentifier), t = turn.sent
        if !turn.events, turn.control != nil {
            // the press was answered, so its work is done; one more question and a frame let the window redraw itself
            _ = app.raw(kAXRoleAttribute); try? await Task.sleep(nanoseconds: 16_000_000); return
        }
        while now() - t < 0.12 {
            if turn.events, now() - t < 0.06 { try? await Task.sleep(nanoseconds: 4_000_000); continue }
            let c = e.history.since(turn.hit).first { $0.t > turn.hit }?.t
            if let c, now() - c >= 0.03 { break }
            if c == nil, now() - t >= 0.08 { break }
            try? await Task.sleep(nanoseconds: 4_000_000)
        }
        // events wait in line inside the app; a direct press would overtake them, so ask twice and be sure they were handled
        if turn.events { _ = app.raw(kAXRoleAttribute); _ = app.raw(kAXRoleAttribute) }
    }
    public func act(app q: String, title: String?, steps: [[String: Any]], picture want: String = "changed", saveTo: String?, session: String = "", show: Bool = false) async throws -> Reply {
        var r = try await run(app: q, title: title, steps: steps, picture: want, saveTo: saveTo, session: session, show: show)
        if let a = try? pick(q), !a.isTerminated, !MacApps.gone(a.processIdentifier) { others(a, session, &r, all: false) }
        return r
    }
    /// The other windows of the app. One that has opened since the last answer is always told, with what it says: an error may stand there while the picture looks fine.
    private func others(_ a: NSRunningApplication, _ session: String, _ r: inout Reply, all: Bool) {
        // after a while without a call, other windows are part of the scene (opened by the person or for another job), not an answer to our last step
        let key = "\(session)/\(a.processIdentifier)", id = shown[key], old = known[key], had = told[key].map { now() - $0 < 30 } ?? false ? old : nil; defer { told[key] = now() }
        let real = Dictionary((AXNode.app(a.processIdentifier).raw(kAXWindowsAttribute) as? [AXUIElement] ?? []).map(AXNode.init).compactMap { n in n.windowID.map { ($0, n) } }, uniquingKeysWith: { x, _ in x })
        let open = MacApps.windows().filter { $0.pid == a.processIdentifier && $0.isOnScreen && $0.frame.width > 60 && $0.frame.height > 40 && real[$0.windowID] != nil }
        known[key] = Set(open.map(\.windowID)); if known.count > 200 { known = [key: known[key]!] }
        let rest = open.filter { $0.windowID != id }; guard !rest.isEmpty else { return }
        func says(_ w: Win, _ n: Int) -> String { let t = NSOrderedSet(array: words(from: real[w.windowID]!, in: w.frame, seconds: 0.2).filter { $0.count > 1 && $0 != w.title }).map { "\($0)" }.joined(separator: " | ").replacingOccurrences(of: "\n", with: " "); return t.isEmpty ? "" : ", it says: \"\(t.prefix(n))\"" }
        for w in rest where had != nil && !had!.contains(w.windowID) { r.text("NOTE another window of this app has opened and is not in the picture: \"\(w.title ?? "")\" (#\(w.windowID))\(says(w, 240)). Deal with it before you call this done; give window as #\(w.windowID) to see it.") }
        guard all || had == nil else { return }
        let mine = open.first { $0.windowID == id }?.title
        r.text("Also open in this app: " + rest.prefix(8).map { w in "\"\(w.title ?? "")\" (#\(w.windowID))" + (w.title == mine || rest.filter { $0.title == w.title }.count > 1 ? " - the same title" + says(w, 90) : old != nil && !old!.contains(w.windowID) ? " - new since your last call" + says(w, 90) : "") }.joined(separator: "; ") + (rest.count > 8 ? " and \(rest.count - 8) more" : ""))
    }
    private func run(app q: String, title: String?, steps: [[String: Any]], picture want: String = "changed", saveTo: String?, session: String = "", from first: Int = 0, show: Bool = false) async throws -> Reply {
        guard AXIsProcessTrusted() else { throw BCUError("Accessibility permission is missing for this program. In System Settings > Privacy & Security, open System & App Protection Override (macOS 27.0 to 27.2: Device Control and Data Access), add the program with + and choose Override System Protections.") }
        guard !steps.isEmpty else { throw BCUError("steps is empty") }
        try MacApps.awakeOrThrow()
        let a = try await app(q), w = try await opened(a, title: title); if show { await front(a, w) }
        let e = try await eye(w, steady: show), t0 = now()
        hold(w.windowID, 1); e.hurry(true)
        defer { hold(w.windowID, -1); if busy[w.windowID] == nil { e.hurry(false) } }
        let turn = Turn(), guardian = show ? nil : Front(a.processIdentifier, opens: a.bundleIdentifier == "com.apple.finder" && steps.contains { ["double_click", "menu", "key"].contains($0["do"] as? String ?? "") }); defer { _ = guardian?.stop() }
        turn.seen = given["\(session)/\(w.windowID)"]
        func own() -> Bool { (AXNode.app(a.processIdentifier).raw(kAXWindowsAttribute) as? [AXUIElement])?.contains { AXNode($0).windowID == w.windowID } ?? false }
        let known = own()
        // the app answers, and this window is no longer one of its own; macOS may go on listing it
        func shut() -> Bool { known && (AXNode.app(a.processIdentifier).raw(kAXWindowsAttribute) as? [AXUIElement]).map { !$0.contains { AXNode($0).windowID == w.windowID } } ?? false }
        let other = title == nil && shown["\(session)/\(a.processIdentifier)"].map { $0 != w.windowID } ?? false
        let past = e.history.since(t0 - 0.7); e.shownBefore = w.isOnScreen; turn.there = MacApps.open(a.processIdentifier); if title == nil { turn.windows = (a.processIdentifier, turn.there) }
        // never at rest, right up to this call; an animation left over from the call before has ended by now
        if past.count >= 7, t0 - past[past.count - 1].t < 0.1, zip(past, past.dropFirst()).allSatisfy({ $1.t - $0.t < 0.15 }) {
            let g = past[0].grey, cols = g.w / Grey.cell, rows = g.h / Grey.cell
            var c = Set<Int>(); for (x, y) in zip(past, past.dropFirst()) { c.formUnion(y.grey.changed(from: x.grey)) }
            if c.count * 5 > cols * rows * 2 { turn.moving = true }
            // what moves will go on into the cells next to where it was, about as far as it came
            if let x0 = c.map({ $0 % cols }).min(), let x1 = c.map({ $0 % cols }).max(), let y0 = c.map({ $0 / cols }).min(), let y1 = c.map({ $0 / cols }).max() {
                let dx = max(2, x1 - x0), dy = max(2, (y1 - y0) / 2)
                let small = (x1 - x0 + 1) * (y1 - y0 + 1) * 5 < cols * rows * 2
                if small { for y in max(0, y0 - dy)...min(rows - 1, y1 + dy) { for x in max(0, x0 - dx)...min(cols - 1, x1 + dx) { turn.restless.insert(y * cols + x) } } } else { turn.restless = c }
            }
        }
        var r = Reply(), lines: [String] = [], acted: [Double] = []
        func mark(_ n: String) { if MacApps.timing { lines.append(String(format: "  @%.0f ms %@", (now() - t0) * 1000, n)) } }
        // positions belong to the picture they were read from
        if steps.contains(where: { $0["x"] != nil || $0["area"] != nil }), other || turn.seen.map({ $0.size != e.area.size }) ?? false, let s = e.history.latest {
            await e.settle(after: now(), quiet: 0.1, limit: 1)
            let s = e.history.latest ?? s; give(session, a, w.windowID, e, s.jpeg); eyes[w.windowID]?.lastReturn = now()
            r.failed = true
            r.text("Nothing was done: " + (other ? "the app now shows another window, \"\(w.title ?? "")\"" : "the window changed size") + " since your last picture, so its positions no longer fit. Use this picture (\(Int(e.pixels.width))x\(Int(e.pixels.height))):"); r.image(s.jpeg); return r
        }
        let atStart = MacApps.open(a.processIdentifier)
        /// A window that one of these steps opened and that the app now calls its own: nobody named a window, so the person means the new one.
        /// asked: a step just asked for one. Some apps (Finder) then still call the old window their main one while they are behind others.
        func born(asked: Bool = false) -> Win? {
            guard title == nil || first > 0, !a.isTerminated else { return nil }
            if let n = try? window(a, title: nil), n.windowID != w.windowID, n.layer == 0, !atStart.contains(n.windowID) { return n }
            guard asked else { return nil }
            let real = Set((AXNode.app(a.processIdentifier).raw(kAXWindowsAttribute) as? [AXUIElement] ?? []).map(AXNode.init).filter { $0.str(kAXSubroleAttribute) == kAXStandardWindowSubrole }.compactMap(\.windowID))
            return MacApps.windows().first { $0.pid == a.processIdentifier && $0.layer == 0 && $0.isOnScreen && $0.frame.width > 200 && $0.frame.height > 120 && !atStart.contains($0.windowID) && real.contains($0.windowID) }
        }
        var wanted = false      // one of the steps so far asked for a new window
        func follow(_ n: Win, _ i: Int) async throws -> Reply {
            awake.removeValue(forKey: a.processIdentifier)?.input.inUse(false)
            var rest = try await run(app: q, title: "#\(n.windowID)", steps: Array(steps[i...]), picture: want, saveTo: saveTo, session: session, from: first + i, show: show)
            rest.content.insert(["type": "text", "text": lines.joined(separator: "\n") + "\nA new window opened, \"\(n.title ?? "")\"; the next steps were done in it (give window to choose another):"], at: 0)
            return rest
        }
        var cued: Cue?
        for (i, s) in steps.enumerated() {
            let what = s["do"] as? String ?? "", loose = s["target"] == nil && s["x"] == nil && s["area"] == nil
            if i > 0, loose, ["menu", "key", "type"].contains(what) {
                // what was just asked for a new window may need a moment to show it
                func asksNew(_ x: [String: Any]) -> Bool { let k = AXNode.norm(x["text"] as? String ?? ""); return x["do"] as? String == "menu" ? k.range(of: "> ?(new|open)( |$)|ใหม่|เปิด", options: .regularExpression) != nil : x["do"] as? String == "key" && ["cmd+n", "cmd+o"].contains(k) }
                let asks = (title == nil || first > 0) && asksNew(steps[i - 1]), t = now()
                wanted = wanted || steps[..<i].contains(where: asksNew)
                while asks, born(asked: true) == nil, now() - t < 0.4 { try? await Task.sleep(nanoseconds: 25_000_000) }
                if let n = born(asked: wanted) { return try await follow(n, i) }
            }
            turn.began = now(); turn.hit = turn.began; turn.control = nil; turn.events = false
            defer { r.times.append(Int((now() - turn.began) * 1000)) }
            let acts = !["wait", "check"].contains(s["do"] as? String ?? "")
            if show, acts { cued = await cue(s, a, e, w); turn.began = now(); turn.hit = turn.began }
            if acts { turn.base = e.history.latest; acted.append(turn.began) }
            do {
                lines.append("\(first + i + 1). \(try await step(s, a, e, w, turn))"); if MacApps.timing { lines[lines.count - 1] += String(format: " [%.0f ms]", (now() - turn.began) * 1000) }
                turn.sent = acts ? now() : turn.began; if acts { turn.mark = turn.hit }
                if acts { turn.acted = .some(turn.control); turn.lateSince = MacApps.late(a) }
                if i < steps.count - 1 {
                    await between(a, e, turn, next: steps[i + 1])
                    if acts, let c = cued { let k = e; Task { await self.reply(c, k) }; cued = nil }
                    turn.unsure = true
                }
            }
            catch {
                if i > 0, s["x"] == nil, s["area"] == nil, let n = born(asked: wanted) { return try await follow(n, i) }
                r.failed = true; lines.append("\(first + i + 1). FAILED: \(error)"); if show { await Stage.shared.wrong(in: e.points, words: Says.wrong(s, words: true)); cued = nil }
                if i < steps.count - 1 { lines.append("Stopped here; \(steps.count - i - 1) later step(s) were not run.") }
                break
            }
        }
        // brief things are looked for while the window still looks "in use", so its own change of colour is not one of them
        let last = eyes[w.windowID]?.lastReturn ?? 0
        let ended = now(); mark("steps done"); if show, !r.failed { await Stage.shared.done() }; let lifts = cued.map { c in Task { await self.reply(c, e) } }; if want == "none" { await between(a, e, turn, next: [:]) } else { await finish(e, turn) }; var drawn = true; if turn.lateSince, want != "none", !a.isTerminated { drawn = await repaint(a, e) }; r.times.append(Int((now() - ended) * 1000)); mark("window at rest")
        await lifts?.value
        if !e.inPlace(w.windowID), (try? await e.refresh()) != nil { await e.settle(after: now(), quiet: 0.1, limit: 1) }
        let woke = awake.removeValue(forKey: a.processIdentifier)
        let since = woke.flatMap { $0.at >= t0 ? $0.at : nil } ?? (last > 0 && t0 - last < 10 ? last : t0)
        let brief = steps.contains { $0["do"] as? String == "scroll" } ? [] : e.history.brief(from: since, own: acted).filter { !(show && $0.step) }
        // the answer is the picture from before the window is told it is no longer in use
        let final = e.history.latest, calm = now() - (final?.t ?? 0) >= 0.09, stale = e.lastFrame <= turn.sent
        if let k = woke, menus[a.processIdentifier]?.frame != nil || MacApps.menuWindow(a.processIdentifier) != nil || MacApps.writing(a.processIdentifier) {
            // telling the app it is out of use would close the menu, or the field that is being written in; do that when it is done with, or after a while
            let id = a.processIdentifier, at = now(); awake[id] = (k.input, at)
            Task { [weak self] in
                while now() - at < 60, await self?.menuOpen(id) == true || MacApps.writing(id) { try? await Task.sleep(nanoseconds: 400_000_000) }
                await self?.rest(id, at)
            }
        } else { woke?.input.inUse(false) }
        // an app that is crashing stops answering a moment before macOS says it is gone
        var answers = false
        let now2 = try? window(a, title: nil, answers: &answers), t1 = now()
        while !answers, !a.isTerminated, !MacApps.gone(a.processIdentifier), AXNode.app(a.processIdentifier).raw(kAXRoleAttribute) == nil, now() - t1 < 6 { try? await Task.sleep(nanoseconds: 100_000_000) }
        mark("app answers")
        if a.isTerminated || MacApps.gone(a.processIdentifier) {
            if MacApps.quits(steps) {
                let bad = lines.firstIndex { $0.contains("FAILED:") }; if let bad, lines[bad].contains("window is gone") { lines.removeSubrange(bad...); r.failed = false }
                r.text(lines.joined(separator: "\n") + "\n\(a.localizedName ?? q) has quit, as asked."); await e.stop(); eyes[w.windowID] = nil; return r
            }
            r.failed = true; r.text(lines.joined(separator: "\n") + "\nTHE APP QUIT during this. " + (await crash(a.executableURL?.lastPathComponent ?? q, pid: a.processIdentifier)))
            await e.stop(); eyes[w.windowID] = nil; return r
        }
        if let was = guardian?.stop() { lines.append("\(was) came forward; the person's window was put back in front.") }
        if !drawn { lines.append("NOTE Studio redraws Properties and the script editor late while it is behind: they may still show the selection or place from before, though the Explorer is right. Do not trust a value there until its panel names the part you selected.") }
        if stale { lines.append("NOTE macOS sent no new picture after the last step, so this one may be from before it. Look again.") } else if !calm { lines.append("The window was still moving when the picture was taken.") }
        r.text(lines.joined(separator: "\n") + "\n\(MacApps.about(a)), \(String(format: "%.1f", now() - t0)) s" + twin(a, w, title))
        Brief.tell(brief, want == "none", &r) { "visible about \(Int(($0.to - $0.from) * 1000)) ms" }
        // asked to close, but nothing has happened yet: an app may save first
        func shuts(_ x: [String: Any]) -> Bool { let k = AXNode.norm(x["text"] as? String ?? ""); return x["do"] as? String == "key" ? k == "cmd+w" : x["do"] as? String == "menu" && k.range(of: "> ?(close|ปิด)", options: .regularExpression) != nil }
        // only a tab was closed: much of the window looks different
        func turned() -> Bool { guard let x = turn.base, let l = e.history.latest else { return false }; return l.grey.changed(from: x.grey).count * 12 > (l.grey.w / Grey.cell) * (l.grey.h / Grey.cell) }
        if known, w.isOnScreen, !r.failed, let z = steps.last, shuts(z) { let t = now(), n = MacApps.open(a.processIdentifier), odd = MacApps.bubbles(a.processIdentifier); while now() - t < 1.2, own(), MacApps.open(a.processIdentifier).isSubset(of: n), odd || !turned() { try? await Task.sleep(nanoseconds: 20_000_000) } }
        // a window that was closed fades out for a moment and is still in the list; the app itself knows better
        if known, w.isOnScreen, steps.contains(where: { ["menu", "key", "click"].contains($0["do"] as? String ?? "") }), !own() { let t = now(); while now() - t < 0.5, MacApps.windows().contains(where: { $0.windowID == w.windowID && $0.isOnScreen }) { try? await Task.sleep(nanoseconds: 20_000_000) } }
        // a sheet or dialog may have opened as another window
        let closed = w.isOnScreen && (shut() || !MacApps.windows().contains { $0.windowID == w.windowID && $0.isOnScreen })
        // a hidden window, such as an open panel an app keeps for later, gives no picture: do not wait for it
        if closed, now2 == nil || now2?.windowID == w.windowID || now2?.isOnScreen == false { r.text("The window \"\(w.title ?? "")\" is closed or hidden now, and the app shows no other one."); return r }
        if let now2, now2.windowID != w.windowID, title == nil || closed {
            if want == "none" { r.text((closed ? "The window \"\(w.title ?? "")\" is closed. " : "") + "The app now shows another window, \"\(now2.title ?? "")\"; look at it before using positions."); return r }
            let t2 = now(), e2 = try await eye(await grown(now2), steady: show), t3 = now()
            await e2.settle(after: now(), quiet: 0.1, limit: 0.8)
            if MacApps.timing { r.text(String(format: "  other window: stream %.0f ms, at rest %.0f ms", (t3 - t2) * 1000, (now() - t3) * 1000)) }
            if let s = e2.history.latest { r.text((closed ? "The window \"\(w.title ?? "")\" is closed. " : "") + "The app now shows another window, \"\(now2.title ?? "")\" (\(Int(e2.pixels.width))x\(Int(e2.pixels.height))). Positions now refer to this one:"); r.image(s.jpeg); try save(s.jpeg, saveTo); give(session, a, now2.windowID, e2, s.jpeg); return r }
        }
        if let s = final, want != "full", let areas = want == "none" ? [] : turn.seen.flatMap({ $0.window == w.windowID ? Images.areas($0.jpeg, s.jpeg) : nil }) {
            if want != "none", areas.isEmpty { r.text("Nothing visible changed since the last picture." + (turn.acted != nil && !lines.contains { $0.contains("FAILED") } ? " If something should have, do not repeat the step yet: some apps (such as Roblox Studio) redraw their panels late while they are behind. Prove it with check, or switch the panel or tab to and fro." : "")) }
            for b in areas { if let c = Images.cut(s.jpeg, b) { r.text("Changed: x \(Int(b.minX))-\(Int(b.maxX)), y \(Int(b.minY))-\(Int(b.maxY)) of the \(Int(e.pixels.width))x\(Int(e.pixels.height)) picture; the rest looks the same:"); r.image(c) } }
            try save(s.jpeg, saveTo); eyes[w.windowID]?.lastReturn = now(); if want != "none" { give(session, a, w.windowID, e, s.jpeg, inUse: woke != nil) }
            return r
        }
        if let s = final { give(session, a, w.windowID, e, s.jpeg, inUse: woke != nil); r.text("Now (\(Int(e.pixels.width))x\(Int(e.pixels.height))):"); r.image(s.jpeg); try save(s.jpeg, saveTo) }
        eyes[w.windowID]?.lastReturn = now()
        return r
    }
}

extension MacApps {
    /// Development check: for every open app the quick window list must give the same windows as ScreenCaptureKit.
    public static func compareLists() async throws -> String {
        var out: [String] = [], t = now(); let slow = try await Eye.content().windows.filter { [0, 3, 8].contains(level($0.windowLayer)) && $0.frame.width > 60 && $0.frame.height > 40 }; let a = now() - t
        t = now(); let quick = windows().filter { $0.frame.width > 60 && $0.frame.height > 40 }; let b = now() - t
        let q = Dictionary(uniqueKeysWithValues: quick.map { ($0.windowID, $0) }), pids = Set(slow.compactMap { $0.owningApplication?.processID })
        for w in slow { guard let x = q[w.windowID] else { out.append("only slow: \(w.owningApplication?.applicationName ?? "?") \(w.frame) onscreen \(w.isOnScreen)"); continue }
            if x.frame != w.frame || x.isOnScreen != w.isOnScreen || (x.title ?? "") != (w.title ?? "") { out.append("differs: \(w.owningApplication?.applicationName ?? "?") title same \((x.title ?? "") == (w.title ?? "")) \(x.frame) \(w.frame) \(x.isOnScreen) \(w.isOnScreen)") } }
        for x in quick where pids.contains(x.pid) && !slow.contains(where: { $0.windowID == x.windowID }) { out.append("only quick: pid \(x.pid) \(x.frame) onscreen \(x.isOnScreen)") }
        return out.joined(separator: "\n") + "\nslow \(slow.count) windows \(Int(a * 1000)) ms, quick \(quick.count) windows \(Int(b * 1000)) ms"
    }
}
