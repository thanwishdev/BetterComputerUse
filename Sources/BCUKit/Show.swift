import AppKit

/// "Do it where I can see it": the window comes to the front and `Stage` shows each press and each answer. The work itself is done exactly as in the background.
struct Cue { var rect: CGRect?, radius = 8.0, sharp: CGImage?, whole = CGRect.zero, writes = false, landed = 0.0, end: CGPoint? }

extension MacApps {
    static let unseen = ProcessInfo.processInfo.environment["BCU_STAGE"] != nil      // tests: nothing may come to the front
    /// Bring the window to the front, as if the person had clicked it.
    func front(_ a: NSRunningApplication, _ w: Win) async {
        if MacApps.unseen { return }
        let app = AXNode.app(a.processIdentifier)
        if let n = (app.raw(kAXWindowsAttribute) as? [AXUIElement])?.map(AXNode.init).first(where: { $0.windowID == w.windowID }) { if n.raw(kAXMinimizedAttribute) as? Bool == true { n.set(kAXMinimizedAttribute, kCFBooleanFalse) }; n.act(kAXRaiseAction) }
        guard !a.isActive else { return }
        app.set(kAXFrontmostAttribute, kCFBooleanTrue)
        let t = now(); while !a.isActive, now() - t < 0.6 { try? await Task.sleep(nanoseconds: 15_000_000) }
    }
    /// Look where the next step will land, and take a sharp picture of it as it is now.
    func cue(_ s: [String: Any], _ a: NSRunningApplication, _ e: Eye, _ w: Win) async -> Cue? {
        let kind = s["do"] as? String ?? ""; guard !["wait", "check"].contains(kind) else { return nil }
        func num(_ k: String) -> Double? { (s[k] as? NSNumber)?.doubleValue }
        if !e.inPlace(w.windowID) { try? await e.refresh() }
        var c = Cue(); c.writes = kind == "fill" || kind == "type"; var n: AXNode?
        if let q = s["target"] as? String {
            let t = now(); repeat { n = root(a, e).find(q, nth: num("nth").map(Int.init))?.0; if n == nil { try? await Task.sleep(nanoseconds: 40_000_000) } } while n == nil && now() - t < 0.3
        } else if let x = num("x"), let y = num("y"), kind != "scroll" {
            let r = e.area, p = CGPoint(x: r.minX + x * r.width / e.pixels.width, y: r.minY + y * r.height / e.pixels.height)
            n = AXNode.at(p, pid: a.processIdentifier); c.rect = CGRect(x: p.x - 16, y: p.y - 16, width: 32, height: 32); c.radius = 16
        
            if kind == "drag", let u = num("to_x"), let v = num("to_y") { c.end = CGPoint(x: r.minX + u * r.width / e.pixels.width, y: r.minY + v * r.height / e.pixels.height); n = nil }
        } else if kind == "type" { n = AXNode.app(a.processIdentifier).focused }
        if let n, let f = n.frame, f.width > 3, f.height > 3, e.points.intersects(f), f.width * f.height < 0.3 * e.points.width * e.points.height || c.writes {
            c.rect = f.intersection(e.points); let r = n.role; c.radius = [kAXRadioButtonRole, "AXSwitch"].contains(r) || n.str(kAXSubroleAttribute) == "AXSwitch" ? f.height / 2 : min(7, f.height / 4)
        }
        // the last control is let go at once; the picture is taken meanwhile
        await Stage.shared.start(c.rect, in: e.points, words: Says.now(s), writes: c.writes); c.whole = e.area
        if let r = c.rect {
            if c.writes || n != nil { c.sharp = try? await e.still() }
            var r = r, look = c.sharp.flatMap { Stage.cut($0, r, of: c.whole) }
            if !c.writes, n != nil, let i = look { if let f = Stage.fit(i) { r = CGRect(x: r.minX + f.minX * r.width, y: r.minY + f.minY * r.height, width: f.width * r.width, height: f.height * r.height); look = c.sharp.flatMap { Stage.cut($0, r, of: c.whole) } }; if let d = look.flatMap({ Stage.round($0, points: r.width) }) { c.radius = d } }
            await Stage.shared.land(r, radius: c.radius, before: c.writes ? look : nil)
        }
        c.landed = now(); return c
    }
    /// The step is done: light runs over the new words. The next step does not wait for this.
    func reply(_ c: Cue, _ e: Eye) async {
        let began = now(), p = e.points; var typed = false
        // the field is covered until its words are shown, so they must really be there first
        while c.writes, !typed, now() - began < 0.5, let r = c.rect?.intersection(p), !r.isNull, e.area == c.whole, let b = c.sharp.flatMap({ Stage.cut($0, r, of: c.whole) }) {
            if let l = e.history.latest, l.t > c.landed, let n = (try? await e.still()).flatMap({ Stage.cut($0, r, of: c.whole) }) { typed = await Stage.shared.words(r, before: b, after: n) }
            if !typed { try? await Task.sleep(nanoseconds: 15_000_000) }
        }
        if c.writes, !typed, let r = c.rect { await Stage.shared.uncover(r) }
        if let q = c.end { await Stage.shared.move(q) }
    }
}

extension Engine {
    /// The browser belongs to the session, the clear window to the helper: pictures of the page come over, places are points on the screen.
    static func stage(_ a: [String: Any]) async {
        func rect(_ k: String) -> CGRect? { (a[k] as? [NSNumber]).flatMap { v in v.count == 4 ? CGRect(x: v[0].doubleValue, y: v[1].doubleValue, width: v[2].doubleValue, height: v[3].doubleValue) : nil } }
        func image(_ k: String) -> CGImage? { (a[k] as? String).flatMap { Data(base64Encoded: $0) }.flatMap(Images.decode) }
        guard let w = rect("window") else { return }
        let r = rect("rect"), b = image("before"), n = image("after"), says = a["words"] as? String ?? ""
        switch a["kind"] as? String ?? "" {
        case "start": await Stage.shared.start(r, in: w, words: says, writes: a["writes"] as? Bool ?? false)
        case "land": if let r { await Stage.shared.land(r, radius: (a["radius"] as? NSNumber)?.doubleValue ?? 6, before: b) }
        case "words": if let r, let b, let n { if await !Stage.shared.words(r, before: b, after: n) { await Stage.shared.uncover(r) } }
        case "wrong": await Stage.shared.wrong(in: w, words: says)
        case "move": if let r { await Stage.shared.move(CGPoint(x: r.midX, y: r.midY)) }
        default: await Stage.shared.done()
        }
    }
}

extension Web {
    func snap(_ r: CGRect) async -> String? {
        guard let i = await view("png") else { return nil }
        return Web.part(i, r, of: CGRect(x: 0, y: 0, width: size.w, height: size.h)).flatMap { Images.png($0) }?.base64EncodedString()
    }
    /// The whole view as it is on the screen. Asked for a part or another size, Chrome lays the visible page out anew for a moment and the window flashes; so parts are cut here.
    func view(_ kind: String) async -> CGImage? {
        guard let b = (try? await cdp.send("Page.captureScreenshot", ["format": kind, "quality": 95, "optimizeForSpeed": true, "captureBeyondViewport": false], session: tab))?["data"] as? String, let i = Data(base64Encoded: b).flatMap(Images.decode) else { return nil }
        return abs(Double(i.width) / Double(size.w) - Double(i.height) / Double(size.h)) < 0.02 ? i : nil
    }
    /// `scale`: pixels for each point of the page; without it as sharp as the screen.
    static func part(_ i: CGImage, _ r: CGRect, of all: CGRect, scale: Double? = nil) -> CGImage? {
        let k = Double(i.width) / all.width
        guard let c = r == all ? i : i.cropping(to: CGRect(x: r.minX * k, y: r.minY * k, width: r.width * k, height: r.height * k).integral) else { return nil }
        guard let scale, abs(scale - k) > 0.01 else { return c }
        let w = max(1, Int((r.width * scale).rounded())), h = max(1, Int((r.height * scale).rounded()))
        guard let g = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipFirst.rawValue) else { return nil }
        g.interpolationQuality = .high; g.draw(c, in: CGRect(x: 0, y: 0, width: w, height: h)); return g.makeImage()
    }
    /// The middle of the free part of the screen, in Chrome's coordinates (from the top left).
    static func place(_ w: Double, _ h: Double) -> CGRect {
        guard let s = NSScreen.screens.first else { return CGRect(x: 0, y: 0, width: w, height: h) }
        let v = s.visibleFrame, top = s.frame.maxY - v.maxY
        return CGRect(x: v.minX + max(0, (v.width - w) / 2), y: top + max(0, (v.height - h) / 2), width: w, height: h).integral
    }
    func tell(_ kind: String, _ r: CGRect? = nil, before: String? = nil, after: String? = nil, radius: Double = 8, writes: Bool = false, words: String = "") async {
        guard show, let p = page else { return }
        var a: [String: Any] = ["kind": kind, "window": [p.minX, p.minY, p.width, p.height], "radius": radius, "writes": writes, "words": words]
        if let r { a["rect"] = [r.minX + p.minX, r.minY + p.minY, r.width, r.height] }; if let before { a["before"] = before }; if let after { a["after"] = after }
        _ = try? await Engine.ask("stage", a)      // comes back when the light has closed round the control
    }
    /// Point at the thing under this place. Called just before the press.
    func sink(_ x: Double, _ y: Double, writes: Bool = false) async {
        guard show, page != nil, let v = (try? await eval("""
        (()=>{let e=document.elementFromPoint(\(x),\(y));while(e&&e.shadowRoot){const i=e.shadowRoot.elementFromPoint(\(x),\(y));if(!i||i===e)break;e=i}
        if(!e)return null;const c=e.closest('button,a,input,select,textarea,summary,label,[role=button],[role=switch],[role=tab],[role=menuitem],[role=option],[role=checkbox],[contenteditable],[onclick]')||e,r=c.getBoundingClientRect();
        if(r.width*r.height>innerWidth*innerHeight*.2||r.height>160)return [\(x)-18,\(y)-18,36,36,18];return [r.x,r.y,r.width,r.height,Math.min(parseFloat(getComputedStyle(c).borderTopLeftRadius)||3,r.height/2)]})()
        """)) as? [NSNumber], v.count == 5 else { return }
        let r = CGRect(x: v[0].doubleValue, y: v[1].doubleValue, width: v[2].doubleValue, height: v[3].doubleValue).intersection(CGRect(x: 0, y: 0, width: size.w, height: size.h)); guard r.width > 3, r.height > 3 else { return }
        await tell("start", r, writes: writes, words: saying); let b = writes ? await snap(r) : nil; pressed = (r, b)
        await tell("land", r, before: b, radius: v[4].doubleValue); landed = now()
    }
    /// After the page has reacted.
    func reply(writes: Bool) async {
        if let (r, b) = pressed, writes, let b, let n = await snap(r) { await tell("words", r, before: b, after: n) }
        pressed = nil
    }
    /// The browser window gets the size the page is meant to have, and comes to the front.
    func raise() async throws {
        guard show else { return }
        if MacApps.unseen { dpr = 2; page = CGRect(x: 300, y: 200, width: Double(size.w), height: Double(size.h)); return }      // tests: the same work without a window
        let id = try await cdp.send("Browser.getWindowForTarget", ["targetId": current])["windowId"] as? Int ?? 0
        let v = (try? await eval("[outerWidth-innerWidth,outerHeight-innerHeight,devicePixelRatio,screen.availWidth,screen.availHeight,screen.availLeft||0,screen.availTop||0]")) as? [NSNumber] ?? []
        guard v.count == 7 else { return }
        if bar == nil { bar = (v[0].doubleValue, v[1].doubleValue); dpr = max(1, v[2].doubleValue) }
        let w = Double(size.w) + bar!.0, h = Double(size.h) + bar!.1, x = v[5].doubleValue + max(0, (v[3].doubleValue - w) / 2), y = v[6].doubleValue + max(0, (v[4].doubleValue - h) / 2)
        let was = try await cdp.send("Browser.getWindowForTarget", ["targetId": current])["bounds"] as? [String: Any]
        func off(_ k: String, _ d: Double) -> Bool { abs(((was?[k] as? NSNumber)?.doubleValue ?? -9999) - d) > 1.5 }
        if off("left", x) || off("top", y) || off("width", w) || off("height", h) { try await cdp.send("Browser.setWindowBounds", ["windowId": id, "bounds": ["left": Int(x), "top": Int(y), "width": Int(w), "height": Int(h)]]) }
        let b = try await cdp.send("Browser.getWindowForTarget", ["targetId": current])["bounds"] as? [String: Any]
        func n(_ k: String, _ d: Double) -> Double { (b?[k] as? NSNumber)?.doubleValue ?? d }
        page = CGRect(x: n("left", x) + bar!.0 / 2, y: n("top", y) + bar!.1, width: Double(size.w), height: Double(size.h))
        if !MacApps.unseen { try await cdp.send("Page.bringToFront", session: tab); if let p = browser { NSRunningApplication(processIdentifier: p)?.activate() } }
    }
}
