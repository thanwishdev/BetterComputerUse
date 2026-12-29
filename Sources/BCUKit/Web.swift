import CoreGraphics
import Foundation

/// A hidden Chrome that belongs to one Claude session. It never shows a window and never touches the mouse.
public final class Web {
    private var proc: Process?
    var cdp: CDP!
    var tab = ""            // DevTools session id of the current tab
    private var target = ""
    private var tempDir: URL?
    let history = History()
    private let lock = NSLock()
    private var inflight = Set<String>()
    private var loaders: [String: String] = [:]
    private var lastBusy = 0.0
    private var problems: [String] = []
    private var notices: [String] = []
    private var newTabs: [String] = []
    private var urls: [String: String] = [:]
    private var dialogAccept = false
    private var promptText: String?
    var size = (w: 1280, h: 800)
    private var mobile = false
    private var lastPicture: Data?   // the last picture Claude was given (or would have been), to say what changed since
    private var newCode: [String] = []   // scripts, styles and pages loaded since the last reply
    private var sockets = 0          // open web sockets: a dev server that updates the page by itself
    private var profile: String?
    var dark = false
    private var acted = 0.0          // when the last step of this call that does something began
    private var firstAct = false
    private var lastReturn = 0.0     // when Claude last got a picture; anything brief since then is reported

    // "do it where I can see it": a real window instead of a hidden one
    var show = false, page: CGRect?, pressed: (CGRect, String?)?, saying = "", landed = 0.0, bar: (Double, Double)?, dpr = 1.0
    var current: String { target }
    var browser: pid_t? { proc?.processIdentifier }

    public init() {}
    deinit { close() }
    public var isOpen: Bool { proc?.isRunning == true && cdp != nil && !cdp.isClosed }

    public static var installed: Bool { chromePath != nil }
    static var chromePath: String? {
        ["/Applications/Google Chrome.app/Contents/MacOS/Google Chrome", "/Applications/Chromium.app/Contents/MacOS/Chromium",
         "/Applications/Microsoft Edge.app/Contents/MacOS/Microsoft Edge", "/Applications/Brave Browser.app/Contents/MacOS/Brave Browser"]
            .first { FileManager.default.isExecutableFile(atPath: $0) }
    }

    // MARK: start and stop

    func launch(profile: String?) async throws {
        guard let bin = Web.chromePath else { throw BCUError("Google Chrome is not installed.") }
        let dir: URL
        if let profile {
            let safe = profile.filter { $0.isLetter || $0.isNumber || $0 == "-" || $0 == "_" }
            guard !safe.isEmpty else { throw BCUError("The profile name needs letters or numbers.") }
            dir = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/BetterComputerUse/profiles/\(safe)")
        } else {
            dir = FileManager.default.temporaryDirectory.appendingPathComponent("bcu-\(UUID().uuidString)")
            tempDir = dir
        }
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let portFile = dir.appendingPathComponent("DevToolsActivePort")
        try? FileManager.default.removeItem(at: portFile)
        let p = Process()
        p.executableURL = URL(fileURLWithPath: bin)
        p.arguments = (show && !MacApps.unseen ? ["--no-startup-window"] : ["--headless=new"]) + ["--remote-debugging-port=0", "--user-data-dir=\(dir.path)", "--no-first-run", "--no-default-browser-check",
                       "--disable-background-networking", "--disable-sync", "--mute-audio", "--hide-scrollbars", "--window-size=1280,800"] + (show && !MacApps.unseen ? [] : ["about:blank"])
        p.standardOutput = FileHandle.nullDevice; p.standardError = FileHandle.nullDevice; p.standardInput = FileHandle.nullDevice
        try p.run()
        proc = p
        // If this program is ever killed outright, this small watcher closes the hidden browser and removes its temporary folder.
        let w = Process()
        w.executableURL = URL(fileURLWithPath: "/bin/sh")
        w.arguments = ["-c", "while kill -0 $1 2>/dev/null && kill -0 $2 2>/dev/null; do sleep 2; done; kill -0 $1 2>/dev/null || { kill $2 2>/dev/null; sleep 1; [ -n \"$3\" ] && rm -rf \"$3\"; }",
                       "bcu-watch", "\(getpid())", "\(p.processIdentifier)", profile == nil ? dir.path : ""]
        w.standardOutput = FileHandle.nullDevice; w.standardError = FileHandle.nullDevice; w.standardInput = FileHandle.nullDevice
        try? w.run()
        let t0 = now()
        var url: URL?
        while now() - t0 < 15 {
            if let s = try? String(contentsOf: portFile, encoding: .utf8) {
                let l = s.split(separator: "\n")
                if l.count >= 2 { url = URL(string: "ws://127.0.0.1:\(l[0])\(l[1])"); break }
            }
            if !p.isRunning { throw BCUError(profile == nil ? "Chrome closed while starting." : "Chrome could not start with profile \"\(profile!)\". Another session may be using it.") }
            try await Task.sleep(nanoseconds: 20_000_000)
        }
        guard let url else { close(); throw BCUError("Chrome did not start within 15 s.") }
        cdp = CDP()
        cdp.onEvent = { [weak self] m, p, s in self?.event(m, p, s) }
        cdp.connect(url)
        try await cdp.send("Target.setDiscoverTargets", ["discover": true])
        try await cdp.send("Browser.setDownloadBehavior", ["behavior": "deny"])
        let list = try await cdp.send("Target.getTargets")["targetInfos"] as? [[String: Any]] ?? []
        var first = list.first { $0["type"] as? String == "page" }?["targetId"] as? String
        if first == nil, show {      // the window is born in its place and size, so nobody sees it jump
            let f = Web.place(Double(size.w), Double(size.h) + 87)
            first = try await cdp.send("Target.createTarget", ["url": "about:blank", "newWindow": true, "left": Int(f.minX), "top": Int(f.minY), "width": Int(f.width), "height": Int(f.height)])["targetId"] as? String
        }
        guard let page = first else { throw BCUError("Chrome opened without a page.") }
        try await attach(page)
    }

    private func attach(_ id: String) async throws {
        if !tab.isEmpty { _ = try? await cdp.send("Page.stopScreencast", session: tab) }
        target = id
        tab = try await cdp.send("Target.attachToTarget", ["targetId": id, "flatten": true])["sessionId"] as? String ?? ""
        lock.withLock { inflight = [] }
        for d in ["Page.enable", "Runtime.enable", "Network.enable", "Log.enable"] { try await cdp.send(d, session: tab) }
        try await cdp.send("Page.addScriptToEvaluateOnNewDocument", ["source": pageScript], session: tab)
        _ = try? await eval(pageScript)
        try await resize(size.w, size.h, mobile: mobile)
        if dark { try await scheme() }
    }

    func resize(_ w: Int, _ h: Int, mobile m: Bool) async throws {
        guard (200...3840).contains(w), (200...3000).contains(h) else { throw BCUError("Size must be 200-3840 wide and 200-3000 high.") }
        size = (w, h); mobile = m
        _ = try? await cdp.send("Page.stopScreencast", session: tab)
        try await raise()
        try await cdp.send("Emulation.setDeviceMetricsOverride", ["width": w, "height": h, "deviceScaleFactor": !show ? 1 : MacApps.unseen ? 2 : 0, "mobile": m], session: tab)
        try await cdp.send("Emulation.setTouchEmulationEnabled", ["enabled": m], session: tab)
        history.clear()
        try await cdp.send("Page.startScreencast", ["format": "jpeg", "quality": 75, "maxWidth": w, "maxHeight": h, "everyNthFrame": 1], session: tab)
    }

    public func close() {
        cdp?.close(); cdp = nil
        if let p = proc, p.isRunning {
            p.terminate()
            let t = now(); while p.isRunning, now() - t < 3 { usleep(20_000) }
            if p.isRunning { kill(p.processIdentifier, SIGKILL) }
        }
        proc = nil; tab = ""; page = nil; pressed = nil; bar = nil; dpr = 1; history.clear(); lastPicture = nil; profile = nil
        lock.withLock { problems = []; notices = []; newTabs = []; newCode = []; inflight = []; sockets = 0 }
        if let d = tempDir { try? FileManager.default.removeItem(at: d); tempDir = nil }
    }

    // MARK: events from Chrome

    private func note(_ s: String) {
        lock.lock(); defer { lock.unlock() }
        if problems.count < 40, !problems.contains(s) { problems.append(String(s.prefix(400))) }
    }
    private func event(_ m: String, _ p: [String: Any], _ s: String?) {
        if m == "Target.targetCreated", let i = p["targetInfo"] as? [String: Any], i["type"] as? String == "page", i["openerId"] != nil, let id = i["targetId"] as? String {
            lock.lock(); newTabs.append(id); lock.unlock(); return
        }
        guard s == tab else { return }
        switch m {
        case "Page.screencastFrame":
            if let n = p["sessionId"] as? Int { Task { _ = try? await cdp?.send("Page.screencastFrameAck", ["sessionId": n], session: tab) } }
            if let b = p["data"] as? String, let d = Data(base64Encoded: b), let shot = Shot(jpeg: d) {
                if let l = history.latest, l.grey.px == shot.grey.px, l.jpeg.count == shot.jpeg.count { return }
                history.add(shot)
            }
        case "Page.javascriptDialogOpening":
            let kind = p["type"] as? String ?? "alert", accept = kind == "alert" || kind == "beforeunload" || dialogAccept
            lock.lock(); notices.append("The page showed a \(kind) box: \"\(p["message"] ?? "")\" - \(accept ? "accepted" : "cancelled (use do=dialog with text=accept before the click to accept)")"); lock.unlock()
            let t = promptText
            Task { _ = try? await cdp?.send("Page.handleJavaScriptDialog", t == nil ? ["accept": accept] : ["accept": accept, "promptText": t!], session: tab) }
            dialogAccept = false; promptText = nil
        case "Runtime.exceptionThrown":
            let d = p["exceptionDetails"] as? [String: Any], e = d?["exception"] as? [String: Any]
            note("JavaScript error: \(e?["description"] as? String ?? d?["text"] as? String ?? "unknown")")
        case "Runtime.consoleAPICalled":
            if let t = p["type"] as? String, t == "error" || t == "assert" {
                let a = (p["args"] as? [[String: Any]] ?? []).map { "\($0["value"] ?? $0["description"] ?? "")" }.joined(separator: " ")
                note("console.\(t): \(a)")
            }
        case "Log.entryAdded":
            if let e = p["entry"] as? [String: Any], e["level"] as? String == "error", e["source"] as? String != "network" { note("browser: \(e["text"] ?? "") \(e["url"] ?? "")") }
        case "Network.requestWillBeSent":
            if let id = p["requestId"] as? String, let r = p["request"] as? [String: Any] {
                let kind = p["type"] as? String ?? ""
                lock.lock(); urls[id] = "\(r["method"] ?? "") \(r["url"] ?? "")"; if ["Script", "Stylesheet", "Document"].contains(kind), newCode.count < 200 { newCode.append("\(r["url"] ?? "")") }; if !["WebSocket", "EventSource", "Ping"].contains(kind) { inflight.insert(id); loaders[id] = p["loaderId"] as? String; lastBusy = now() }; lock.unlock()
            }
        case "Page.frameNavigated":      // a new page: nobody tells how the requests of the old one ended
            if let f = p["frame"] as? [String: Any], f["parentId"] == nil, let l = f["loaderId"] as? String { lock.withLock { inflight = inflight.filter { loaders[$0] == nil || loaders[$0] == l }; loaders = loaders.filter { inflight.contains($0.key) } } }
        case "Network.webSocketCreated": lock.withLock { sockets += 1 }
        case "Network.webSocketClosed": lock.withLock { sockets = max(0, sockets - 1) }
        case "Network.responseReceived":
            if let r = p["response"] as? [String: Any], let c = r["status"] as? Int, c >= 400, let id = p["requestId"] as? String {
                lock.lock(); let u = urls[id] ?? "\(r["url"] ?? "")"; lock.unlock()
                if !u.hasSuffix("/favicon.ico") { note("HTTP \(c): \(u)") }
            }
        case "Network.loadingFinished", "Network.loadingFailed":
            guard let id = p["requestId"] as? String else { return }
            lock.lock(); if inflight.remove(id) != nil { lastBusy = now() }; loaders[id] = nil; let u = urls.removeValue(forKey: id) ?? "?"; lock.unlock()
            if m == "Network.loadingFailed", p["canceled"] as? Bool != true, !u.hasSuffix("/favicon.ico") { note("request failed: \(u) (\(p["errorText"] ?? ""))") }
        default: break
        }
    }

    // MARK: helpers

    @discardableResult
    func eval(_ js: String) async throws -> Any? {
        let r = try await cdp.send("Runtime.evaluate", ["expression": js, "returnByValue": true, "awaitPromise": true, "userGesture": true], session: tab)
        if let e = r["exceptionDetails"] as? [String: Any] { throw BCUError("page script: \((e["exception"] as? [String: Any])?["description"] ?? e["text"] ?? "error")") }
        return (r["result"] as? [String: Any])?["value"]
    }
    func js(_ s: String) -> String { String(data: try! JSONSerialization.data(withJSONObject: s, options: .fragmentsAllowed), encoding: .utf8)! }

    /// Wait until the page stops loading and moving. Returns false when it was still busy at the limit.
    @discardableResult
    func settle(quiet: Double = 0.2, limit: Double = 3, moving: Double = 1.2) async -> Bool {
        let t0 = now()
        while now() - t0 < limit {
            try? await Task.sleep(nanoseconds: 25_000_000)
            let (busy, lb) = lock.withLock { (!inflight.isEmpty, lastBusy) }
            let last = max(history.latest?.t ?? 0, lb, t0)
            if !busy, now() - last >= quiet { return true }
            // something that never stops moving is not worth waiting for
            if !busy, now() - max(lb, t0) >= moving { return false }
        }
        return false
    }

    private func locate(_ q: String, nth: Int?, wait: Double = 3, field: Bool = false) async throws -> [String: Any] {
        let t0 = now()
        while true {
            _ = try? await eval(pageScript)
            if let r = try? await eval("__bcu.find(\(js(q)),\(nth ?? 0),\(field))") as? [String: Any], r["none"] == nil {
                let blocked = r["covered"] is String || r["disabled"] as? Bool == true
                if !blocked || now() - t0 > min(1.2, wait) { return r }
            } else if now() - t0 > wait { 
                let near = (try? await eval("__bcu.near(\(js(q)))")) as? [String] ?? []
                throw BCUError("nothing visible is called \"\(q)\"" + (near.isEmpty ? "" : ". On screen: " + near.joined(separator: " | ")) + ((try? await eval("__bcu.scrolls()")) as? Bool == true ? ". A long list may make its rows only when they come near: scroll there first. If you can see it in the picture, use x and y" : ". If you can see it in the picture, use x and y"))
            }
            try await Task.sleep(nanoseconds: 80_000_000)
        }
    }

    func mouse(_ type: String, _ x: Double, _ y: Double, button: String = "none", count: Int = 0, buttons: Int = 0) async throws {
        if show, type == "mousePressed", count < 2 { await sink(x, y) }
        if show, type == "mouseReleased", let r = pressed?.0, !r.insetBy(dx: -12, dy: -12).contains(CGPoint(x: x, y: y)) { await tell("move", CGRect(x: x, y: y, width: 0, height: 0)) }
        try await cdp.send("Input.dispatchMouseEvent", ["type": type, "x": x, "y": y, "button": button, "clickCount": count, "buttons": buttons], session: tab)
    }

    static let keys: [String: (String, Int, String?)] = [
        "enter": ("Enter", 13, "\r"), "return": ("Enter", 13, "\r"), "tab": ("Tab", 9, nil), "escape": ("Escape", 27, nil), "esc": ("Escape", 27, nil),
        "backspace": ("Backspace", 8, nil), "delete": ("Delete", 46, nil), "space": (" ", 32, " "), "up": ("ArrowUp", 38, nil), "down": ("ArrowDown", 40, nil),
        "left": ("ArrowLeft", 37, nil), "right": ("ArrowRight", 39, nil), "home": ("Home", 36, nil), "end": ("End", 35, nil), "pageup": ("PageUp", 33, nil), "pagedown": ("PageDown", 34, nil),
    ]
    func press(_ combo: String) async throws {
        let parts = combo.lowercased().split(separator: "+", omittingEmptySubsequences: true).map(String.init)
        guard let k = parts.last else { throw BCUError("no key given") }
        var mod = 0
        for m in parts.dropLast() {
            switch m { case "alt", "option": mod |= 1; case "ctrl", "control": mod |= 2; case "cmd", "command", "meta": mod |= 4; case "shift": mod |= 8
            default: throw BCUError("unknown modifier \"\(m)\"") }
        }
        var p: [String: Any] = ["modifiers": mod]
        if let (key, code, text) = Web.keys[k] {
            p["key"] = key; p["code"] = key == " " ? "Space" : key; p["windowsVirtualKeyCode"] = code
            if let text, mod & 7 == 0 { p["text"] = text }
        } else if k.count == 1 {
            let u = k.uppercased()
            p["key"] = mod & 8 != 0 ? u : k; p["windowsVirtualKeyCode"] = Int(u.unicodeScalars.first!.value)
            if u.first!.isASCII, u.first!.isLetter { p["code"] = "Key\(u)" }
            if mod & 7 == 0 { p["text"] = mod & 8 != 0 ? u : k }
            if mod == 4, let c = ["a": "selectAll", "c": "copy", "v": "paste", "x": "cut", "z": "undo"][k] { p["commands"] = [c] }
        } else { throw BCUError("unknown key \"\(k)\"") }
        p["type"] = p["text"] == nil ? "rawKeyDown" : "keyDown"
        try await cdp.send("Input.dispatchKeyEvent", p, session: tab)
        p["type"] = "keyUp"; p["text"] = nil; p["commands"] = nil
        try await cdp.send("Input.dispatchKeyEvent", p, session: tab)
    }

    func go(_ url: String) async throws {
        var u = url
        if u.hasPrefix("/") { u = "file://" + (u.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? u) }
        else if !u.contains("://"), !u.hasPrefix("about:"), !u.hasPrefix("data:") { u = (u.hasPrefix("localhost") || u.hasPrefix("127.") ? "http://" : "https://") + u }
        var r = try await cdp.send("Page.navigate", ["url": u], session: tab, timeout: 30)
        // a dev server that was just started may need a moment
        let host = URL(string: u)?.host ?? "", began = now()
        while (r["errorText"] as? String)?.contains("CONNECTION_REFUSED") == true, ["localhost", "127.0.0.1", "::1", "[::1]"].contains(host), now() - began < 15 {
            try await Task.sleep(nanoseconds: 250_000_000)
            r = try await cdp.send("Page.navigate", ["url": u], session: tab, timeout: 30)
            if (r["errorText"] as? String ?? "").isEmpty { lock.withLock { problems.removeAll { $0.contains("CONNECTION_REFUSED") }; notices.append("The server answered after \(String(format: "%.1f", now() - began)) s.") } }
        }
        if let e = r["errorText"] as? String, !e.isEmpty { throw BCUError("could not open \(u): \(e)") }
        let t0 = now()
        while now() - t0 < 15 { if (try? await eval("document.readyState")) as? String == "complete" { break }; try await Task.sleep(nanoseconds: 40_000_000) }
    }

    // MARK: one step

    private func step(_ s: [String: Any]) async throws -> String {
        let kind = s["do"] as? String ?? ""
        let target = s["target"] as? String, text = s["text"] as? String
        func num(_ k: String) -> Double? { (s[k] as? NSNumber)?.doubleValue }
        func point() async throws -> (Double, Double, String, [String: Any]) {
            if let target {
                let r = try await locate(target, nth: num("nth").map(Int.init))
                let name = r["label"] as? String ?? target
                if r["disabled"] as? Bool == true { throw BCUError("\"\(name)\" is disabled") }
                if let c = r["covered"] as? String { throw BCUError("\"\(name)\" is covered by \(c), so a person could not click it") }
                if ["click", "double_click"].contains(kind) {
                    if let c = r["choices"] as? [String] { throw BCUError("nothing was clicked: \(c.count) things are called \"\(name)\", and the wrong one would do harm. Choose with nth:\n   " + c.joined(separator: "\n   ")) }
                    if let l = r["lies"] as? String { throw BCUError("nothing was clicked: the only thing named \"\(target)\" reads \"\(l)\" on the screen (the name is only in its code). If that is the one you want, use the words on it") }
                }
                let n = r["count"] as? Int ?? 1
                return ((r["x"] as? NSNumber)?.doubleValue ?? 0, (r["y"] as? NSNumber)?.doubleValue ?? 0, "\"\(name)\"" + (n > 1 ? " (one of \(n) matches; use nth to choose)" : ""), r)
            }
            guard let x = num("x"), let y = num("y") else { throw BCUError("give target, or x and y") }
            guard x >= 0, y >= 0, x < Double(size.w), y < Double(size.h) else { throw BCUError("\(Int(x)),\(Int(y)) is outside the \(size.w)x\(size.h) picture") }
            _ = try? await eval(pageScript)
            // places belong to the last picture; a live list may have moved on since
            if firstAct, let m = (try? await eval("__bcu.moved(\(x),\(y))")) as? [String: Any] {
                let to = (m["to"] as? [NSNumber]).map { ", which is at \($0[0].intValue),\($0[1].intValue) now" } ?? ", which is no longer there"
                throw BCUError("nothing was done: the page has moved since your last picture. At \(Int(x)),\(Int(y)) there was \(m["was"] ?? "")\(to); now there is \(m["now"] ?? ""). On a page that keeps moving, use target with nth, or script, instead of places")
            }
            return (x, y, "\(Int(x)),\(Int(y)) [\(try await eval("__bcu.at(\(x),\(y))") as? String ?? "")]", [:])
        }
        /// Point at it as a hand does, then look again: pages move and rename things when the pointer arrives.
        func aim(_ x: Double, _ y: Double, _ name: String) async throws -> (Double, Double) {
            var x = x, y = y
            try await mouse("mouseMoved", x, y)
            guard let target else { return (x, y) }
            let t0 = now(); var tries = 0
            while let a = try? await eval("__bcu.aim(\(x),\(y),\(js(target)))") as? [String: Any] {
                if a["ok"] as? Bool == true { return (x, y) }
                if a["gone"] as? Bool == true { throw BCUError("nothing was clicked: \(name) went away when the pointer reached it") }
                if a["same"] as? Bool == false { throw BCUError("nothing was clicked: \(name) turned into \"\(a["label"] ?? "")\" when the pointer reached it. If that is right, click \"\(a["label"] ?? "")\" with x \(Int(x)), y \(Int(y))") }
                tries += 1
                if tries > 12 || now() - t0 > 1.2 { throw BCUError("nothing was clicked: \(name) moves away from the pointer; \"\(a["over"] ?? "")\" is there now") }
                x = (a["x"] as? NSNumber)?.doubleValue ?? x; y = (a["y"] as? NSNumber)?.doubleValue ?? y
                try await mouse("mouseMoved", x, y)
            }
            return (x, y)
        }
        /// A press can be lost when the page puts a new thing in the place of the old one.
        func arrived() async -> String {
            guard target != nil, let g = (try? await eval("__bcu.reached()")) as? [String: Any], g["click"] as? Bool == false else { return "" }
            return g["down"] as? Bool == true ? " - NOTE it was pressed, but no click reached it: the page replaced or removed it during the press. Check whether anything happened before you press again" : g["any"] as? Bool == true ? " - NOTE the press landed on something else; check what happened" : " - NOTE the page did not receive this click; check whether anything happened"
        }
        switch kind {
        case "click", "double_click", "right_click":
            var (x, y, name, _) = try await point()
            let b = kind == "right_click" ? "right" : "left", bits = b == "right" ? 2 : 1
            (x, y) = try await aim(x, y, name)
            for n in 1...(kind == "double_click" ? 2 : 1) {
                try await mouse("mousePressed", x, y, button: b, count: n, buttons: bits)
                try await mouse("mouseReleased", x, y, button: b, count: n)
            }
            return "\(kind) \(name)" + (await arrived())
        case "hover":
            let (x, y, name, _) = try await point()
            try await mouse("mouseMoved", x, y); return "hover \(name)"
        case "drag":
            let (x, y, name, _) = try await point()
            var tx = num("to_x") ?? 0, ty = num("to_y") ?? 0, aim = ""
            if let to = s["to"] as? String {
                let r = try await locate(to, nth: nil); tx = (r["x"] as? NSNumber)?.doubleValue ?? 0; ty = (r["y"] as? NSNumber)?.doubleValue ?? 0; aim = " \"\(r["label"] as? String ?? to)\""
                let again = try await point(); guard abs(again.0 - x) < 2, abs(again.1 - y) < 2 else { throw BCUError("the two do not fit in the view at the same time; make the window larger with resize") }
            } else if num("to_x") == nil || num("to_y") == nil { throw BCUError("drag needs to (a name), or to_x and to_y") }
            try await mouse("mouseMoved", x, y); try await mouse("mousePressed", x, y, button: "left", count: 1, buttons: 1)
            for i in 1...12 { let k = Double(i) / 12; try await mouse("mouseMoved", x + (tx - x) * k, y + (ty - y) * k, button: "left", buttons: 1); try await Task.sleep(nanoseconds: 12_000_000) }
            try await mouse("mouseReleased", tx, ty, button: "left", count: 1); return "drag \(name) to\(aim) \(Int(tx)),\(Int(ty))"
        case "fill":
            guard let target, let text else { throw BCUError("fill needs target and text") }
            let r = try await locate(target, nth: num("nth").map(Int.init), field: true)
            if r["disabled"] as? Bool == true { throw BCUError("\"\(target)\" is disabled") }
            if show { await sink((r["x"] as? NSNumber)?.doubleValue ?? 0, (r["y"] as? NSNumber)?.doubleValue ?? 0, writes: true) }
            if let r = try await eval("__bcu.set(\(js(text)))") as? [String: Any] {      // sliders, dates and the like take a value, not typing
                let v = r["value"] as? String ?? "", kind = r["type"] as? String ?? ""
                if v == text { return "fill \"\(target)\" = \"\(v)\"" }
                let hint = ["date": "a date like 2027-03-17", "time": "a time like 09:30", "datetime-local": "2027-03-17T09:30", "month": "2027-03", "week": "2027-W11", "color": "a colour like #ff8800", "range": "a number from \(r["min"] as? String ?? "0") to \(r["max"] as? String ?? "100")"][kind] ?? ""
                return "fill \"\(target)\" - NOTE the field now holds \"\(v)\", not \"\(text)\"; it wants \(hint)"
            }
            guard try await eval("__bcu.focus(true)") as? Bool == true else { throw BCUError("\"\(target)\" is not a text field") }
            if text.isEmpty { try await press("backspace") } else { try await cdp.send("Input.insertText", ["text": text], session: tab) }
            let v = try await eval("__bcu.value()") as? String ?? ""
            let shown = r["secret"] as? Bool == true ? "(hidden)" : "\"\(v.prefix(80))\""
            _ = try? await eval("__bcu.keep()")
            let same = v.precomposedStringWithCanonicalMapping == text.precomposedStringWithCanonicalMapping
            return "fill \"\(target)\"" + (same ? " = \(shown)" : " - NOTE the field now holds \(shown), not what was typed")
        case "type":
            guard let text else { throw BCUError("type needs text") }
            if target != nil { var (x, y, name, _) = try await point(); (x, y) = try await aim(x, y, name); try await mouse("mousePressed", x, y, button: "left", count: 1, buttons: 1); try await mouse("mouseReleased", x, y, button: "left", count: 1) }
            _ = try? await eval(pageScript)
            let watched = (try? await eval("__bcu.begin()")) as? Bool == true
            for (i, c) in text.enumerated() {
                try await cdp.send("Input.insertText", ["text": String(c)], session: tab)
                if watched, i < text.count - 1, let s = (try? await eval("__bcu.strayed()")) as? [String: Any] {
                    throw BCUError("typing stopped after \(i + 1) of \(text.count) characters: the page moved the cursor from \"\(s["from"] ?? "")\" to \"\(s["to"] ?? "")\". \"\(s["from"] ?? "")\" holds \"\("\(s["holds"] ?? "")".prefix(80))\"; nothing was typed in the other one")
                }
            }
            if let v = (try? await eval("__bcu.typed()")) as? [String: Any], let has = v["value"] as? String, text.count > 1 {
                func plain(_ s: String) -> String { String(s.precomposedStringWithCanonicalMapping.lowercased().unicodeScalars.filter { CharacterSet.alphanumerics.union(.nonBaseCharacters).contains($0) }) }
                if !plain(has).contains(plain(text)), !(has.count == 1 && text.hasSuffix(has)) { return "type \(text.count) characters - NOTE \"\(v["name"] ?? "the field")\" now holds \"\(has.prefix(80))\"" }
            }
            return "type \(text.count) characters"
        case "key":
            guard let k = text ?? s["key"] as? String else { throw BCUError("key needs text, such as Enter or cmd+a") }
            for _ in 0..<max(1, min(200, Int(num("times") ?? 1))) { try await press(k) }
            return "key \(k)"
        case "select":
            guard let target, let text else { throw BCUError("select needs target and text") }
            let f = try await locate(target, nth: num("nth").map(Int.init), field: true)
            if f["disabled"] as? Bool == true { throw BCUError("\"\(target)\" is disabled") }
            if show { await sink((f["x"] as? NSNumber)?.doubleValue ?? 0, (f["y"] as? NSNumber)?.doubleValue ?? 0) }
            let r = try await eval("__bcu.pick(\(js(text)))") as? [String: Any]
            if r?["error"] as? String == "not a drop-down" {      // a list the site made itself: open it and choose, as a person does
                let (x, y, name, _) = try await point()
                func hit(_ x: Double, _ y: Double) async throws { try await mouse("mouseMoved", x, y); try await mouse("mousePressed", x, y, button: "left", count: 1, buttons: 1); try await mouse("mouseReleased", x, y, button: "left", count: 1) }
                try await hit(x, y)
                let o: [String: Any]
                do { o = try await locate(text, nth: nil) } catch { try? await press("Escape"); throw BCUError("select \"\(target)\": it is not a standard drop-down; it was clicked, but no \"\(text)\" came up. Look, and click it yourself") }
                if let c = o["covered"] as? String { throw BCUError("\"\(text)\" is covered by \(c)") }
                try await hit((o["x"] as? NSNumber)?.doubleValue ?? 0, (o["y"] as? NSNumber)?.doubleValue ?? 0)
                return "select \"\(o["label"] as? String ?? text)\" in \(name) (a home-made list: opened and clicked; check that it took)"
            }
            if let e = r?["error"] { throw BCUError("select \"\(target)\": \(e)") }
            return "select \"\(r?["ok"] ?? text)\" in \"\(target)\""
        case "upload":
            guard let target, let path = text else { throw BCUError("upload needs target and text (file path)") }
            guard FileManager.default.fileExists(atPath: path) else { throw BCUError("no file at \(path)") }
            _ = try await eval(pageScript)
            let o = try await cdp.send("Runtime.evaluate", ["expression": target.hasPrefix("css=") ? "document.querySelector(\(js(String(target.dropFirst(4)))))" : "document.querySelector('input[type=file]')"], session: tab)
            guard let oid = (o["result"] as? [String: Any])?["objectId"] as? String else { throw BCUError("no file field found") }
            try await cdp.send("DOM.setFileInputFiles", ["files": [path], "objectId": oid], session: tab); return "upload \(path)"
        case "scroll":
            let dy = num("dy") ?? (num("dx") == nil ? 500 : 0), dx = num("dx") ?? 0
            var x = Double(size.w) / 2, y = Double(size.h) / 2
            if target != nil || num("x") != nil { let p = try await point(); x = p.0; y = p.1; if target != nil, num("dy") == nil { return "scroll to \(p.2)" } }
            try await cdp.send("Input.dispatchMouseEvent", ["type": "mouseWheel", "x": x, "y": y, "deltaX": dx, "deltaY": dy], session: tab)
            _ = try? await eval(pageScript)
            func below() async -> (Double, Double)? { ((try? await eval("__bcu.below(\(x),\(y))")) as? [String: Any]).flatMap { r in guard let l = (r["left"] as? NSNumber)?.doubleValue, let h = (r["high"] as? NSNumber)?.doubleValue else { return nil }; return (l, h) } }
            var note = "", high = Double(size.h)
            if dy > 0 {
                try await Task.sleep(nanoseconds: 60_000_000)
                if let b = await below() {
                    high = b.1
                    if b.0 < 3 { let t = now(); note = " (reached the end)"; while now() - t < 0.7 { if let n = await below(), n.0 > 20 { note = " - NOTE more loaded at the bottom; this is not the end, scroll on"; break }; try await Task.sleep(nanoseconds: 40_000_000) } }
                }
            }
            return "scroll \(Int(dx)),\(Int(dy))" + (note.isEmpty || !note.contains("NOTE") ? AXNode.passed(Int(dy), CGFloat(high)) : "") + note
        case "wait":
            if let target, text == "gone" {
                let t0 = now(), limit = min(30, (num("ms") ?? 10_000) / 1000)
                while true {
                    _ = try? await eval(pageScript)
                    if let r = try? await eval("__bcu.find(\(js(target)),0)") as? [String: Any], r["none"] != nil { return "wait: \"\(target)\" is gone after \(ms(now() - t0))" }
                    if now() - t0 > limit { throw BCUError("\"\(target)\" is still there") }
                    try await Task.sleep(nanoseconds: 80_000_000)
                }
            }
            if let target {
                let t0 = now(), limit = min(30, (num("ms") ?? 10_000) / 1000)
                while true {
                    let r = try await locate(target, nth: nil, wait: max(0.05, limit - (now() - t0)))
                    var seen = (try? await eval("__bcu.seen()")) as? String ?? "yes"
                    // its colour is that of what lies behind it: only the picture can tell
                    if seen == "look", let b = (r["box"] as? [NSNumber])?.map(\.doubleValue), b.count == 4, b[2] >= 2, b[3] >= 2,
                       let o = (try? await eval("[scrollX,scrollY]")) as? [NSNumber], let d = try? await picture(clip: CGRect(x: b[0] + o[0].doubleValue, y: b[1] + o[1].doubleValue, width: b[2], height: b[3])), let g = Grey(jpeg: d), let lo = g.px.min(), let hi = g.px.max() { seen = hi - lo < 14 ? "no" : "yes" }
                    if seen != "no" { return "wait: \"\(target)\" is visible" }
                    if now() - t0 > limit { throw BCUError("\"\(target)\" is in the page, but a person cannot see it: it is transparent or has the colour of its background") }
                    try await Task.sleep(nanoseconds: 80_000_000)
                }
            }
            let ms = min(20_000, num("ms") ?? 500), t = now(), rest = min(1.5, max(0.4, ms * 0.0003))
            // text "rest": over as soon as the step before has shown something, nothing is loading any more and the page has rested for a while; nothing new yet: the whole time
            var before = history.at(acted), still = t, new = false
            while now() - t < ms / 1000 {
                try await Task.sleep(nanoseconds: UInt64(min(0.02, max(0.001, ms / 1000 - (now() - t))) * 1e9))
                guard text == "rest", acted > 0 else { continue }      // only when asked: a first small answer may come long before the real one
                for x in history.since(max(acted, before?.t ?? 0)) where x.t > (before?.t ?? 0) { if before.map({ x.grey.changed(from: $0.grey).count > 3 }) ?? true { still = max(still, x.t); new = true }; before = x }
                let (busy, lb) = lock.withLock { (!inflight.isEmpty, lastBusy) }
                if new, !busy, now() - max(still, lb) >= rest, now() - t < ms / 1000 - 0.03 { return "wait: at rest after \(Int((now() - t) * 1000)) of \(Int(ms)) ms" }
            }
            return "wait \(Int(ms)) ms" + ((num("ms") ?? 0) > ms ? " (the most for one step; \(Int(num("ms")!)) was asked)" : "")
        case "goto": guard let u = text ?? s["url"] as? String else { throw BCUError("goto needs text (the address)") }; try await go(u); return "goto \(u)"
        case "back": try await eval("history.back()"); return "back"
        case "reload": try await cdp.send("Page.reload", session: tab); try await Task.sleep(nanoseconds: 100_000_000); return "reload"
        case "resize":
            guard let w = num("width"), let h = num("height") else { throw BCUError("resize needs width and height") }
            try await resize(Int(w), Int(h), mobile: s["mobile"] as? Bool ?? (w < 600)); return "resize \(Int(w))x\(Int(h))"
        case "dialog": dialogAccept = text != "cancel"; promptText = s["answer"] as? String; return "the next confirm box will be \(dialogAccept ? "accepted" : "cancelled")"
        case "new_tab":
            let id = lock.withLock { () -> String? in defer { newTabs = [] }; return newTabs.last }
            guard let id else { throw BCUError("no new tab was opened") }
            try await attach(id); return "moved to the new tab"
        case "script": guard let text else { throw BCUError("script needs text") }
            let shown = Web.json(try await run(text))
            return "script -> \(shown.prefix(4000))" + (shown.count > 4000 ? " ... (cut; \(shown.count) characters in all)" : "")
        case "check": guard let text else { throw BCUError("check needs text (JavaScript)") }
            let want = s["equals"], t0 = now(), limit = (num("ms") ?? 3000) / 1000
            while true {
                var got = "", good = false
                do { let v = try await run(text); got = Web.json(v); good = want.map { Web.json($0) == got } ?? !["undefined", "null", "false", "0", "\"\""].contains(got) } catch { got = "\(error)" }
                if good { return "check \(text.prefix(80)) is \(got.prefix(200)), after \(ms(now() - t0))" }
                if now() - t0 > limit { throw BCUError("check \(text.prefix(120)) is \(got.prefix(400))" + (want.map { ", expected \(Web.json($0))" } ?? ", expected something true")) }
                try await Task.sleep(nanoseconds: 50_000_000)
            }
        case "picture": guard let text else { throw BCUError("picture needs text (the file to save to)") }
            await settle(); try save(try await picture(), text); return "picture saved to \(text)"
        case "emulate":
            switch text ?? "" {
            case "dark", "light": dark = text == "dark"; try await scheme()
            case "offline", "slow", "online":
                let slow = text == "slow"
                try await cdp.send("Network.emulateNetworkConditions", ["offline": text == "offline", "latency": slow ? 400 : 0, "downloadThroughput": slow ? 50_000 : -1, "uploadThroughput": slow ? 50_000 : -1], session: tab)
            default: throw BCUError("emulate takes dark, light, slow, offline or online")
            }
            return "emulate \(text!)"
        default: throw BCUError("unknown step \"\(kind)\"")
        }
    }

    // MARK: tools

    public func open(url: String, width: Int?, height: Int?, mobile m: Bool?, profile: String?, show seen: Bool = false) async throws -> Reply {
        // a named profile stays open between calls; without one every web_open starts clean
        if !isOpen || profile == nil || profile != self.profile || seen != show {
            close(); show = seen; size = (width ?? 1280, height ?? 800); mobile = m ?? (size.w < 600); dark = false
            guard (200...3840).contains(size.w), (200...3000).contains(size.h) else { size = (1280, 800); throw BCUError("Size must be 200-3840 wide and 200-3000 high.") }
            try await launch(profile: profile); self.profile = profile
        }
        let w = width ?? size.w, h = height ?? size.h
        if w != size.w || h != size.h || (m ?? mobile) != mobile { try await resize(w, h, mobile: m ?? (w < 600)) }
        return try await act([["do": "goto", "text": url]], picture: "full")
    }

    /// Wait for the code that was just edited. A dev server sends it by itself; any other page is loaded again without the cache.
    private func freshen() async throws -> String {
        let live = lock.withLock { sockets > 0 }, t0 = now()
        while live, lock.withLock({ newCode.isEmpty }), now() - t0 < 6 { try await Task.sleep(nanoseconds: 50_000_000) }
        if lock.withLock({ newCode.isEmpty }) {
            try await cdp.send("Page.reload", ["ignoreCache": true], session: tab)
            try await Task.sleep(nanoseconds: 100_000_000)
            while now() - t0 < 20 { if (try? await eval("document.readyState")) as? String == "complete" { break }; try await Task.sleep(nanoseconds: 40_000_000) }
            await settle()
            return (live ? "The dev server sent no new code in 6 s, so the page was loaded again" : "The page was loaded again") + " without the cache (typed text and open boxes are gone)."
        }
        await settle()
        let names = lock.withLock { newCode }.map { URL(string: $0)?.lastPathComponent ?? $0 }
        return "New code loaded: " + Array(NSOrderedSet(array: names)).prefix(6).map { "\($0)" }.joined(separator: ", ") + (names.count > 6 ? " and more" : "")
    }

    func scheme() async throws { try await cdp.send("Emulation.setEmulatedMedia", ["features": [["name": "prefers-color-scheme", "value": dark ? "dark" : "light"]]], session: tab) }

    /// Page errors, boxes and failed requests since the last reply. Reading them clears them.
    private func news() -> String {
        let (probs, notes, tabs) = lock.withLock { () -> ([String], [String], Int) in defer { problems = []; notices = [] }; return (problems, notices, newTabs.count) }
        var out = notes.map { "\n\($0)" }.joined()
        if tabs > 0 { out += "\nA new tab was opened. Use do=new_tab to go there." }
        if !probs.isEmpty { out += "\nProblems since the last reply:\n- " + probs.prefix(12).joined(separator: "\n- ") + (probs.count > 12 ? "\n- and \(probs.count - 12) more" : "") }
        return out
    }

    /// Run JavaScript the way people write it: an expression, a function, statements with await, or a body with return.
    private func run(_ text: String) async throws -> Any? {
        func go(_ e: String) async throws -> [String: Any] {
            func result(_ r: [String: Any]) throws -> [String: Any] {
                if let e = r["exceptionDetails"] as? [String: Any] { throw BCUError("page script: \((e["exception"] as? [String: Any])?["description"] ?? e["text"] ?? "error")") }
                return r["result"] as? [String: Any] ?? [:]
            }
            var o = try result(try await cdp.send("Runtime.evaluate", ["expression": e, "awaitPromise": true, "userGesture": true, "replMode": true], session: tab))
            if o["subtype"] as? String == "promise", let id = o["objectId"] { o = try result(try await cdp.send("Runtime.awaitPromise", ["promiseObjectId": id], session: tab, timeout: 30)) }
            guard let id = o["objectId"], o["type"] as? String != "function" else { return o }
            return (try? result(try await cdp.send("Runtime.callFunctionOn", ["objectId": id, "functionDeclaration": "function(){return this}", "returnByValue": true], session: tab))) ?? ["value": o["description"] ?? "?"]
        }
        do {
            let r = try await go(text)
            return r["type"] as? String == "function" ? try await go("(\(text.trimmingCharacters(in: CharacterSet(charactersIn: "; \n\t"))))()")["value"] : r["value"]
        } catch let e as BCUError where e.description.contains("Illegal return") { return try await go("(async () => { \(text)\n})()")["value"] }
    }
    static func json(_ v: Any?) -> String {
        guard let v else { return "undefined" }
        return (try? JSONSerialization.data(withJSONObject: v, options: [.fragmentsAllowed, .sortedKeys, .withoutEscapingSlashes])).flatMap { String(data: $0, encoding: .utf8) } ?? "\(v)"
    }

    public func act(_ steps: [[String: Any]], picture want: String = "changed", fresh: Bool = false, saveTo: String? = nil) async throws -> Reply {
        guard isOpen else { throw BCUError("No page is open. Call web_open first.") }
        guard !steps.isEmpty || fresh else { throw BCUError("steps is empty") }
        guard ["changed", "full", "none"].contains(want) else { throw BCUError("picture is changed, full or none") }
        let t0 = now()
        var lines: [String] = [], failed = false
        if fresh { lines.append(try await freshen()) }
        acted = 0; var times: [Int] = [], own: [Double] = []
        _ = try? await eval("__bcu.kept = []")
        for (i, s) in steps.enumerated() {
            if !["wait", "check", "picture"].contains(s["do"] as? String ?? "") { acted = now(); firstAct = own.isEmpty; own.append(acted) }
            let kind = s["do"] as? String ?? "", quiet = ["wait", "check", "picture", "resize", "hover", "reload", "script", "dialog", "emulate", "upload"].contains(kind)
            if show { saying = Says.now(s); if ["key", "scroll", "goto", "back", "new_tab"].contains(kind) || kind == "type" && s["target"] == nil { await tell("start", words: saying); landed = now() } }
            let began = now(); defer { times.append(Int((now() - began) * 1000)) }
            do {
                lines.append("\(i + 1). \(try await step(s))"); if show, landed > acted { own.append(landed) }
                if ["type", "key", "script", "select", "drag"].contains(s["do"] as? String ?? "") { _ = try? await eval("__bcu.rebase()") }
                if i < steps.count - 1 { await settle(quiet: 0.08, limit: 1.5, moving: 0.5) }
                if show, !quiet { await reply(writes: kind == "fill" || kind == "type") }
            } catch {
                pressed = nil; await tell("wrong", words: Says.wrong(s, words: false))
                failed = true
                lines.append("\(i + 1). FAILED: \(error)")
                if i < steps.count - 1 { lines.append("Stopped here; \(steps.count - i - 1) later step(s) were not run.") }
                break
            }
        }
        if show, !failed { await tell("done") }
        let ended = now()
        await fullSize()
        let calm = await settle()
        var r = Reply(); r.failed = failed; r.times = times + [Int((now() - ended) * 1000)]
        let info = (try? await eval("[location.href, document.title]")) as? [String] ?? ["?", ""]
        var out = lines.joined(separator: "\n") + "\nPage: \(info[1]) - \(info[0]) (\(size.w)x\(size.h)), \(String(format: "%.1f", now() - t0)) s"
        for d in (try? await eval("__bcu.drift()")) as? [[String]] ?? [] where d.count == 3 { out += "\nNOTE \"\(d[0])\" was filled with \"\(d[1].prefix(80))\", but the page has changed it: it now holds \"\(d[2].prefix(80))\"." }
        if !calm { out += "\nThe page was still loading or moving when the picture was taken." }
        out += news()
        r.text(out)
        // a page change or resize is not a "brief" event
        let moved = fresh || steps.contains { ["goto", "back", "reload", "resize", "new_tab", "scroll"].contains($0["do"] as? String ?? "") }
        if !moved {
            let end = now(), since = lastReturn > 0 && t0 - lastReturn < 10 ? lastReturn : t0
            let brief = history.brief(from: since, own: own).filter { (calm || $0.to - $0.from < 0.8 * (end - since)) && !(show && $0.step) }      // shown slowly, every focus ring stands long enough to be noticed
            Brief.tell(brief, want == "none", &r) { "\($0.from < t0 ? "before this call" : "\(self.ms($0.from - t0)) after the start"), visible about \(self.ms($0.to - $0.from))" }
        }
        let d = try await picture()
        let at = saveTo.map { " (saved to \($0))" } ?? ""
        if let saveTo { try save(d, saveTo) }
        let areas = want == "changed" ? lastPicture.flatMap { Images.areas($0, d) } : nil
        if want == "none" { if saveTo != nil { r.text("Picture\(at).") } }
        else if let areas {
            if areas.isEmpty { r.text("Nothing visible changed since the last picture\(at).") }
            for a in areas { if let c = Images.cut(d, a) { r.text("Changed: x \(Int(a.minX))-\(Int(a.maxX)), y \(Int(a.minY))-\(Int(a.maxY)) of the \(size.w)x\(size.h) view\(at); the rest looks the same:"); r.image(c) } }
        } else { r.text("Now\(at):"); r.image(d) }
        if want != "none" { lastPicture = d }
        lock.withLock { newCode = [] }
        if want != "none" { _ = try? await eval("__bcu.snap()") }
        lastReturn = now()
        return r
    }
    private func ms(_ t: Double) -> String { "\(Int(max(0, t) * 1000)) ms" }
    private func save(_ d: Data, _ path: String) throws {
        let u = URL(fileURLWithPath: (path as NSString).expandingTildeInPath)
        try FileManager.default.createDirectory(at: u.deletingLastPathComponent(), withIntermediateDirectories: true)
        try d.write(to: u)
    }

    /// A too-wide page makes Chrome zoom the phone view out. Phones keep it at full size, and so do our click positions.
    func fullSize() async { if mobile { _ = try? await cdp.send("Emulation.setPageScaleFactor", ["pageScaleFactor": 1], session: tab) } }

    func picture(clip: CGRect? = nil, scale: Double = 1, beyond: Bool = false) async throws -> Data {
        var p: [String: Any] = ["format": "jpeg", "quality": 82, "captureBeyondViewport": beyond]
        var clip = clip, scale = scale
        if show, !beyond, let i = await view("jpeg") {
            let o = clip == nil ? nil : (try? await eval("[scrollX,scrollY]")) as? [NSNumber], all = CGRect(x: 0, y: 0, width: size.w, height: size.h)
            let c = clip?.offsetBy(dx: -(o?[0].doubleValue ?? 0), dy: -(o?[1].doubleValue ?? 0)) ?? all
            if all.insetBy(dx: -1, dy: -1).contains(c), let d = Web.part(i, c.intersection(all), of: all, scale: scale).flatMap({ Images.jpeg($0, quality: 0.82) }) { return d }
        }
        if show {      // the window on the screen is twice as sharp as the pictures Claude gets
            scale /= dpr
            if clip == nil, let o = (try? await eval("[scrollX,scrollY]")) as? [NSNumber] { clip = CGRect(x: o[0].doubleValue, y: o[1].doubleValue, width: Double(size.w), height: Double(size.h)) }
        }
        if let c = clip { p["clip"] = ["x": c.minX, "y": c.minY, "width": c.width, "height": c.height, "scale": scale] }
        guard let b = try await cdp.send("Page.captureScreenshot", p, session: tab)["data"] as? String, let d = Data(base64Encoded: b) else { throw BCUError("Chrome gave no picture") }
        return d
    }

    /// Look without acting: other sizes, the full page, close-ups, the last seconds, or the list of controls.
    public func look(full: Bool, sizes: [String], target t: String?, replay: Double?, elements: Bool, saveDir: String?, dark night: Bool? = nil) async throws -> Reply {
        guard isOpen else { throw BCUError("No page is open. Call web_open first.") }
        var r = Reply(), n = 0
        let before = dark
        if let night, night != dark { dark = night; try await scheme(); await settle(quiet: 0.15, limit: 1) }
        defer { lastPicture = nil }
        func add(_ name: String, _ d: Data) throws {
            var label = name
            if let saveDir {
                n += 1
                let f = "\(saveDir)/\(String(format: "%02d", n))-\(name.replacingOccurrences(of: "[^A-Za-z0-9]+", with: "-", options: .regularExpression)).jpg"
                try save(d, f); label += " (saved to \(f))"
            }
            r.text(label); r.image(d)
        }
        func pages(_ name: String) async throws {
            await fullSize(); await settle(quiet: 0.1, limit: 1)
            _ = try? await eval(pageScript)
            let l = try await eval("__bcu.layout()") as? [String: Any] ?? [:]
            if let o = (l["overflow"] as? NSNumber)?.intValue, o > 1 { r.text("\(name): content is \(o)px wider than the screen. \((l["wide"] as? [String] ?? []).joined(separator: "; "))") }
            if let b = l["broken"] as? [String], !b.isEmpty { r.text("\(name): pictures that did not load: \(b.joined(separator: ", "))") }
            guard full else { try add(name, try await picture()); return }
            // scroll through once so pictures and sections that load on scroll are really there
            let total = (l["height"] as? NSNumber)?.doubleValue ?? Double(size.h)
            var y = 0.0
            while y < min(total, 15_000) { try await eval("window.scrollTo({top:\(y),behavior:'instant'})"); try await Task.sleep(nanoseconds: 60_000_000); y += Double(size.h) * 0.8 }
            await settle(limit: 2)
            try await eval("window.scrollTo({top:0,behavior:'instant'})"); await settle(quiet: 0.12, limit: 1)
            let h = (try await eval("document.documentElement.scrollHeight") as? NSNumber)?.doubleValue ?? total
            let part = max(1000.0, Double(size.w) * 1.4), count = Int((h / part).rounded(.up))
            for i in 0..<min(8, count) {
                let top = Double(i) * part
                try add("\(name), full page part \(i + 1) of \(count)", try await picture(clip: CGRect(x: 0, y: top, width: Double(size.w), height: min(part, h - top)), beyond: true))
            }
            if count > 8 { r.text("The page is longer; only the first 8 parts are shown.") }
        }
        if let replay {
            let shots = history.since(now() - min(12, replay))
            if shots.isEmpty { r.text("Nothing changed on the page in the last \(Int(replay)) s.") }
            for (t, d) in Images.film(shots, ended: now()) { try add(t, d) }
        } else if let t {
            let f = try await locate(t, nth: nil)
            let b = (f["box"] as? [NSNumber] ?? []).map(\.doubleValue)
            guard b.count == 4 else { throw BCUError("could not measure \"\(t)\"") }
            let sc = try await eval("[scrollX,scrollY]") as? [NSNumber] ?? [0, 0]
            let c = CGRect(x: max(0, b[0] + sc[0].doubleValue - 12), y: max(0, b[1] + sc[1].doubleValue - 12), width: min(b[2] + 24, Double(size.w)), height: min(b[3] + 24, 2000))
            try add("Close-up of \"\(f["label"] ?? t)\" (2x)", try await picture(clip: c, scale: max(c.width, c.height) > 800 ? 1 : 2, beyond: true))
        } else if !sizes.isEmpty {
            let old = size, oldM = mobile
            for s in sizes.prefix(6) {
                let p = s.lowercased().split(separator: "x").compactMap { Int($0) }
                guard p.count == 2 else { throw BCUError("sizes look like 390x844, not \(s)") }
                try await resize(p[0], p[1], mobile: p[0] < 600); await settle(limit: 2)
                try await pages("\(p[0])x\(p[1])")
            }
            try await resize(old.w, old.h, mobile: oldM); await settle(limit: 1)
        } else { try await pages("\(size.w)x\(size.h)") }
        if elements { _ = try? await eval(pageScript); r.text("Controls on screen:\n" + ((try await eval("__bcu.list()") as? [String]) ?? []).joined(separator: "\n")) }
        if dark != before { dark = before; try await scheme() }
        if sizes.isEmpty, !full, t == nil { _ = try? await eval("window.__bcu && __bcu.snap()") }
        let more = news(); if !more.isEmpty { r.text(more.trimmingCharacters(in: .newlines)) }
        return r
    }
}
