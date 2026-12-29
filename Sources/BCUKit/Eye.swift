import Accelerate
import AppKit
import CoreMedia
import ScreenCaptureKit
import VideoToolbox

/// A live picture stream of one window or one screen. Restarts itself if macOS interrupts it.
public final class Eye: NSObject, SCStreamOutput, SCStreamDelegate {
    public enum Source { case window(CGWindowID), display(excluding: [String]) }
    public let history: History
    public private(set) var points = CGRect.zero   // what the picture covers, in screen points (top-left origin)
    public private(set) var pixels = CGSize.zero
    public private(set) var lastFrame = 0.0        // any frame, changed or not
    private let source: Source, maxSide: Int, fps: Int
    private var stream: SCStream?
    private var stopped = false
    private let queue = DispatchQueue(label: "bcu.eye", qos: .userInitiated)
    private var last: [UInt8] = []                 // the newest picture as it came, to pass over repeats before any work is done
    private var quick = false
    var windowID: CGWindowID? { if case .window(let id) = source { return id }; return nil }
    var shownBefore = false                        // the window was on the screen when the call began
    public var onChange: (() -> Void)?

    public init(_ s: Source, maxSide: Int = 1400, fps: Int = 15, seconds: Double = 12) { source = s; self.maxSide = maxSide; self.fps = fps; history = History(seconds: seconds) }

    static func content() async throws -> SCShareableContent {
        // macOS sometimes never answers when two programs ask at the same moment, so ask again instead of waiting forever
        for _ in 1...3 {
            let got = try await withCheckedThrowingContinuation { (c: CheckedContinuation<Box?, Error>) in
                let once = First(c)
                Task {
                    do { once.give(.success(Box(v: try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: false)))) }
                    catch { once.give(.failure(BCUError("Screen Recording permission is missing for this program (System Settings > Privacy & Security > Screen & System Audio Recording)."))) }
                }
                DispatchQueue.global().asyncAfter(deadline: .now() + 3) { once.give(.success(nil)) }
            }
            if let got { store.withLock { kept = got.v.windows }; return got.v }
        }
        throw BCUError("macOS did not answer when asked for the open windows. Try again.")
    }
    /// Asking macOS for all windows takes 100 to 300 ms, and a window keeps its number for life: one that was in an earlier answer need not be asked for again. Where it is now is asked separately, in a millisecond.
    private static let store = NSLock()
    nonisolated(unsafe) private static var kept: [SCWindow] = []
    private static func known(_ id: CGWindowID) -> SCWindow? { store.withLock { kept.first { $0.windowID == id } } }
    /// Asks for the list while nobody waits for it, when there are windows that are not in it yet.
    static func learn() {
        guard CGPreflightScreenCaptureAccess() else { return }
        let ids = Set(MacApps.windows().filter { $0.isOnScreen && $0.frame.width > 60 && $0.frame.height > 40 }.map(\.windowID))
        guard store.withLock({ if learning || ids.isSubset(of: Set(kept.map(\.windowID))) { return false }; learning = true; return true }) else { return }
        Task { _ = try? await content(); store.withLock { learning = false } }
    }
    nonisolated(unsafe) private static var learning = false
    static func place(_ id: CGWindowID) -> CGRect? {
        guard let l = CGWindowListCopyWindowInfo([.optionIncludingWindow], id) as? [[String: Any]], let b = l.first?[kCGWindowBounds as String] else { return nil }
        return CGRect(dictionaryRepresentation: b as! CFDictionary)
    }
    private struct Box: @unchecked Sendable { let v: SCShareableContent }
    private final class First: @unchecked Sendable {
        private var c: CheckedContinuation<Box?, Error>?; private let l = NSLock()
        init(_ c: CheckedContinuation<Box?, Error>) { self.c = c }
        func give(_ r: Result<Box?, Error>) { let x = l.withLock { () -> CheckedContinuation<Box?, Error>? in defer { c = nil }; return c }; x?.resume(with: r) }
    }

    private func filter() async throws -> (SCContentFilter, CGRect) {
        if case .window(let id) = source, let w = Eye.known(id), let r = Eye.place(id) { return (SCContentFilter(desktopIndependentWindow: w), r) }
        let c = try await Eye.content()
        switch source {
        case .window(let id):
            guard let w = c.windows.first(where: { $0.windowID == id }) else { throw BCUError("That window is gone.") }
            return (SCContentFilter(desktopIndependentWindow: w), w.frame)
        case .display(let hide):
            let main = CGMainDisplayID()
            guard let d = c.displays.first(where: { $0.displayID == main }) ?? c.displays.first else { throw BCUError("No screen found.") }
            let apps = c.applications.filter { hide.contains($0.bundleIdentifier) }
            return (SCContentFilter(display: d, excludingApplications: apps, exceptingWindows: []), d.frame)
        }
    }
    private func config(_ r: CGRect, side: Int) -> SCStreamConfiguration {
        let g = SCStreamConfiguration()
        let k = min(1.0, Double(side) / max(r.width, r.height))
        g.width = max(2, Int(r.width * k)); g.height = max(2, Int(r.height * k))
        g.minimumFrameInterval = CMTime(value: 1, timescale: CMTimeScale(fps))
        g.pixelFormat = kCVPixelFormatType_32BGRA; g.showsCursor = false; g.ignoreShadowsSingleWindow = true; g.queueDepth = 4
        return g
    }

    /// Look 60 times a second while something is being done, and at the normal pace in between.
    func hurry(_ on: Bool, fps: Int = 60) {
        guard !steady, on != quick, let s = stream else { return }
        quick = on; pace = fps
        if gate.withLock({ waiting.isEmpty }) { s.updateConfiguration(usual()) { _ in } }      // else the pace is set when the sharp picture has come
    }
    /// While the person watches: one sharp, quick stream to the end. Each change of a running stream makes macOS draw the mark in the window's title bar anew, and the window seems to flicker.
    private(set) var steady = false
    private var crisp: CVPixelBuffer?
    func hold() async {
        guard !steady else { return }
        steady = true
        if let s = stream { try? await s.updateConfiguration(usual()); let t = now(); while gate.withLock({ crisp == nil }), now() - t < 0.4 { try? await Task.sleep(nanoseconds: 5_000_000) } }
    }
    /// The size all pictures have for Claude, made from the sharp one.
    private func small(_ p: CVPixelBuffer) -> CVPixelBuffer? {
        var o: CVPixelBuffer?
        guard CVPixelBufferCreate(nil, Int(pixels.width), Int(pixels.height), kCVPixelFormatType_32BGRA, [kCVPixelBufferIOSurfacePropertiesKey: [:]] as CFDictionary, &o) == kCVReturnSuccess, let o,
              CVPixelBufferLockBaseAddress(p, .readOnly) == kCVReturnSuccess else { return nil }
        defer { CVPixelBufferUnlockBaseAddress(p, .readOnly) }
        guard CVPixelBufferLockBaseAddress(o, []) == kCVReturnSuccess else { return nil }
        defer { CVPixelBufferUnlockBaseAddress(o, []) }
        var a = vImage_Buffer(data: CVPixelBufferGetBaseAddress(p), height: vImagePixelCount(CVPixelBufferGetHeight(p)), width: vImagePixelCount(CVPixelBufferGetWidth(p)), rowBytes: CVPixelBufferGetBytesPerRow(p))
        var b = vImage_Buffer(data: CVPixelBufferGetBaseAddress(o), height: vImagePixelCount(CVPixelBufferGetHeight(o)), width: vImagePixelCount(CVPixelBufferGetWidth(o)), rowBytes: CVPixelBufferGetBytesPerRow(o))
        guard vImageScale_ARGB8888(&a, &b, nil, vImage_Flags(kvImageNoFlags)) == kvImageNoError else { return nil }
        if let c = CVBufferCopyAttachments(p, .shouldPropagate) { CVBufferSetAttachments(o, c, .shouldPropagate) }
        return o
    }
    private func usual() -> SCStreamConfiguration {
        let g = config(points, side: maxSide)
        if steady { let w = Int(points.width * scale), h = Int(points.height * scale); if w > g.width, max(w, h) <= 8000 { g.width = w; g.height = h }; g.minimumFrameInterval = CMTime(value: 1, timescale: 60); g.queueDepth = 8; return g }
        return paced(g)
    }
    private func paced(_ g: SCStreamConfiguration) -> SCStreamConfiguration { if quick { g.minimumFrameInterval = CMTime(value: 1, timescale: CMTimeScale(pace)) }; return g }
    private var pace = 60
    private var glance: ((Glance) -> Void)?
    /// Sees every picture before anything else is done with it; starts with the newest one there is.
    func onGlance(_ f: ((Glance) -> Void)?) {
        queue.async { [self] in glance = f; let w = Int(pixels.width), h = Int(pixels.height); if let f, last.count == w * h * 4 { last.withUnsafeBytes { f(Glance(base: $0.baseAddress!, w: w, h: h, row: w * 4, shown: now())) } } }
    }
    private var waiting: [CheckedContinuation<CGImage?, Never>] = [], scale = 1.0, ticket = 0
    /// The running stream shows one picture at full sharpness and goes back: about 30 ms, where asking macOS for a single picture takes one to three seconds.
    private func sharp() async -> CGImage? {
        guard let s = stream, now() - lastFrame < 0.5, !points.isEmpty else { return nil }
        if case .window(let id) = source, !inPlace(id) { return nil }
        if steady { guard let p = gate.withLock({ crisp }) else { return nil }; var i: CGImage?; VTCreateCGImageFromCVPixelBuffer(p, options: nil, imageOut: &i); return i }
        let g = config(points, side: maxSide); g.width = Int(points.width * scale); g.height = Int(points.height * scale)
        guard g.width > Int(pixels.width), max(g.width, g.height) <= 8000 else { return nil }
        let i = await withCheckedContinuation { (c: CheckedContinuation<CGImage?, Never>) in
            let mine = gate.withLock { () -> Int? in waiting.append(c); if waiting.count > 1 { return nil }; ticket += 1; return ticket }
            if let mine { s.updateConfiguration(g) { e in if e != nil { self.sharpened(nil, mine) } }; DispatchQueue.global().asyncAfter(deadline: .now() + 0.4) { self.sharpened(nil, mine) } }
        }
        return i
    }
    private func sharpened(_ i: CGImage?, _ only: Int? = nil) {
        let w = gate.withLock { () -> [CheckedContinuation<CGImage?, Never>] in if let only, only != ticket { return [] }; defer { waiting = [] }; return waiting }
        guard !w.isEmpty else { return }
        stream?.updateConfiguration(usual()) { _ in }
        w.forEach { $0.resume(returning: i) }
    }
    /// macOS can leave a capture request unanswered, so starting has a time limit and one retry.
    public func start() async throws {
        let t = gate.withLock { () -> Task<Void, Error> in if let t = starting { return t }; let t = Task { try await self.begin() }; starting = t; return t }
        defer { gate.withLock { if starting == t { starting = nil } } }
        try await t.value
    }
    private let gate = NSLock()
    private var starting: Task<Void, Error>?
    private func begin() async throws {
        if stream != nil { return }
        for attempt in 1...2 {
            let ok = try await withCheckedThrowingContinuation { (c: CheckedContinuation<Bool, Error>) in
                let once = Once(c)
                Task { do { try await self.open(); once.give(.success(true)) } catch { once.give(.failure(error)) } }
                DispatchQueue.global().asyncAfter(deadline: .now() + 6) { once.give(.success(false)) }
            }
            if ok { return }
            if attempt == 2 { throw BCUError("macOS did not start the picture stream. Another copy of this program may be capturing.") }
        }
    }
    private final class Once { private var c: CheckedContinuation<Bool, Error>?; private let l = NSLock(); init(_ c: CheckedContinuation<Bool, Error>) { self.c = c }
        func give(_ r: Result<Bool, Error>) { let x = l.withLock { () -> CheckedContinuation<Bool, Error>? in defer { c = nil }; return c }; x?.resume(with: r) } }

    private func open() async throws {
        stopped = false; quick = false; queue.sync { last = [] }; gate.withLock { crisp = nil }
        let t0 = now(), (f, r) = try await filter(), t1 = now(); defer { if MacApps.timing { FileHandle.standardError.write(Data(String(format: "eye: window list %.0f ms, then first picture %.0f ms\n", (t1 - t0) * 1000, (now() - t1) * 1000).utf8)) } }
        let g = config(r, side: maxSide)
        points = r; pixels = CGSize(width: g.width, height: g.height); scale = Double(f.pointPixelScale)
        let s = SCStream(filter: f, configuration: steady ? usual() : g, delegate: self)
        try s.addStreamOutput(self, type: .screen, sampleHandlerQueue: queue)
        try await s.startCapture()
        stream = s
        let t = now()
        while history.latest == nil || lastFrame < t - 0.001, now() - t < 2.5 { try await Task.sleep(nanoseconds: 10_000_000) }
    }
    /// Pictures always keep coming; when they have stopped, the last one may be old. Start over, but not again and again.
    func revive() async throws {
        guard stream != nil, now() - lastFrame > 0.5, now() - revived > 10 else { return }
        revived = now(); await stop(); try await start()
    }
    private var revived = 0.0
    public func stop() async { stopped = true; let s = stream; stream = nil; try? await s?.stopCapture() }
    public var running: Bool { stream != nil }

    /// Follow the window when it moves or is resized.
    public func refresh() async throws {
        guard case .window = source else { return }
        let (f, r) = try await filter()
        if r == points, stream != nil { return }
        if r.size == points.size, let s = stream { points = r; try await s.updateContentFilter(f); return }
        await stop(); history.clear(); try await start()
    }

    public func stream(_ s: SCStream, didStopWithError e: Error) {
        guard s === stream else { return }
        stream = nil
        if !stopped { Task { for d in [0, 300, 1000, 3000] where stream == nil && !stopped { try? await Task.sleep(nanoseconds: UInt64(d) * 1_000_000); try? await start() } } }
    }
    public func stream(_ s: SCStream, didOutputSampleBuffer b: CMSampleBuffer, of type: SCStreamOutputType) {
        guard type == .screen, let a = (CMSampleBufferGetSampleAttachmentsArray(b, createIfNecessary: false) as? [[SCStreamFrameInfo: Any]])?.first,
              let raw = a[.status] as? Int, let st = SCFrameStatus(rawValue: raw) else { return }
        if st == .idle { lastFrame = now(); return }
        guard st == .complete, let raw = b.imageBuffer else { return }
        guard var p = framed(raw, a) else { lastFrame = now(); return }
        if steady, CVPixelBufferGetWidth(p) >= Int(pixels.width) {
            gate.withLock { crisp = p }
            if CVPixelBufferGetWidth(p) != Int(pixels.width) { guard let q = small(p) else { return }; p = q }
        }
        if CVPixelBufferGetWidth(p) != Int(pixels.width) {      // the sharp picture that was asked for, not one for the history
            lastFrame = now(); if gate.withLock({ waiting.isEmpty }) { return }
            var i: CGImage?; VTCreateCGImageFromCVPixelBuffer(p, options: nil, imageOut: &i); sharpened(i); return
        }
        if let glance, CVPixelBufferLockBaseAddress(p, .readOnly) == kCVReturnSuccess {
            if let base = CVPixelBufferGetBaseAddress(p) { glance(Glance(base: base, w: CVPixelBufferGetWidth(p), h: CVPixelBufferGetHeight(p), row: CVPixelBufferGetBytesPerRow(p), shown: (a[.displayTime] as? UInt64).map { CMTimeGetSeconds(CMClockMakeHostTimeFromSystemUnits($0)) } ?? now())) }
            CVPixelBufferUnlockBaseAddress(p, .readOnly)
        }
        // macOS sends a still window again and again; comparing the raw pixels costs far less than encoding them
        if !fresh(p) { lastFrame = now(); return }
        // the picture is read where it lies in memory; no trip through the graphics chip
        var img: CGImage?; VTCreateCGImageFromCVPixelBuffer(p, options: nil, imageOut: &img)
        guard let cg = img, let shot = Shot(image: cg, grey: Grey(pixels: p)) else { last = []; return }
        lastFrame = now()
        if let l = history.latest, l.grey.px == shot.grey.px, l.jpeg == shot.jpeg { return }
        history.add(shot); onChange?()
    }

    /// The part of the screen the pictures show now. It is the window, unless something attached to it, such as a pop-up, reaches past its edge: macOS then shrinks everything to fit both in.
    var area: CGRect { gate.withLock { wider ?? points } }
    private var wider: CGRect?
    /// Small things past the edge, such as the Caps Lock sign beside the caret, are cut off, so the window keeps its size and place in the picture. For large ones the picture stays as it is and positions are counted from what it really shows.
    private func framed(_ p: CVPixelBuffer, _ a: [SCStreamFrameInfo: Any]) -> CVPixelBuffer? {
        guard case .window(let id) = source, !points.isEmpty, let d = a[.contentRect], let c = CGRect(dictionaryRepresentation: d as! CFDictionary), let s = (a[.contentScale] as? NSNumber)?.doubleValue, s > 0,
              c.width / s > points.width + 1.5 || c.height / s > points.height + 1.5 else { gate.withLock { wider = nil }; lost = 0; return p }
        guard let r = whole(id, CGSize(width: c.width / s, height: c.height / s)) else {
            // while the attached thing is still growing its size and the list do not agree; such a picture is out of place, so wait for the next one, but not for long
            if lost == 0 { lost = now() }
            if now() - lost < 0.4 { return nil }
            gate.withLock { wider = nil }; return p
        }
        lost = 0
        let most = max(points.minX - r.minX, points.minY - r.minY, r.maxX - points.maxX, r.maxY - points.maxY)
        if most > 40 { gate.withLock { wider = fit(r) }; return p }
        gate.withLock { wider = nil; softened = now() }
        let w = CVPixelBufferGetWidth(p), h = CVPixelBufferGetHeight(p), k = min(Double(w) / r.width, Double(h) / r.height)
        var i: CGImage?, o: CVPixelBuffer?; VTCreateCGImageFromCVPixelBuffer(p, options: nil, imageOut: &i)
        guard let cut = i?.cropping(to: CGRect(x: (points.minX - r.minX) * k, y: (points.minY - r.minY) * k, width: points.width * k, height: points.height * k)),
              CVPixelBufferCreate(nil, w, h, kCVPixelFormatType_32BGRA, [kCVPixelBufferIOSurfacePropertiesKey: [:]] as CFDictionary, &o) == kCVReturnSuccess, let o, CVPixelBufferLockBaseAddress(o, []) == kCVReturnSuccess else { return p }
        defer { CVPixelBufferUnlockBaseAddress(o, []) }
        guard let c = CGContext(data: CVPixelBufferGetBaseAddress(o), width: w, height: h, bitsPerComponent: 8, bytesPerRow: CVPixelBufferGetBytesPerRow(o), space: cut.colorSpace ?? CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue) else { return p }
        c.interpolationQuality = .high; c.draw(cut, in: CGRect(x: 0, y: 0, width: w, height: h)); return o
    }
    /// macOS tells how large the shown part is, not where it begins. That follows from the app's windows that reach past the edge.
    private func whole(_ id: CGWindowID, _ size: CGSize) -> CGRect? {
        if let k = reach, k.size == size, k.at == points, now() - k.t < 0.2 { return k.r }
        guard inPlace(id) else { return nil }
        let all = MacApps.list(), pid = all.first { ($0[kCGWindowNumber as String] as? NSNumber)?.uint32Value == id }?[kCGWindowOwnerPID as String] as? Int
        let near = all.filter { $0[kCGWindowOwnerPID as String] as? Int == pid && $0[kCGWindowIsOnscreen as String] as? Bool == true }.compactMap { CGRect(dictionaryRepresentation: $0[kCGWindowBounds as String] as! CFDictionary) }
            .filter { !points.contains($0) && points.union($0).width < size.width + 2 && points.union($0).height < size.height + 2 }
        func fits(_ r: CGRect) -> Bool { abs(r.width - size.width) < 2 && abs(r.height - size.height) < 2 }
        let r = near.map { points.union($0) }.first(where: fits) ?? { let u = near.reduce(points) { $0.union($1) }; return fits(u) ? u : nil }()
        if let r { reach = (size, points, r, now()) }
        return r
    }
    /// The window's picture was scaled back to size a moment ago.
    var soft: Bool { gate.withLock { softened > now() - 3 } }
    private var softened = 0.0, lost = 0.0
    private var reach: (size: CGSize, at: CGRect, r: CGRect, t: Double)?
    /// The picture keeps its own shape: what does not fit is empty at the right or at the bottom.
    private func fit(_ r: CGRect) -> CGRect { let k = max(r.width / pixels.width, r.height / pixels.height); return CGRect(x: r.minX, y: r.minY, width: pixels.width * k, height: pixels.height * k) }

    private func fresh(_ p: CVPixelBuffer) -> Bool {
        guard CVPixelBufferLockBaseAddress(p, .readOnly) == kCVReturnSuccess else { return true }
        defer { CVPixelBufferUnlockBaseAddress(p, .readOnly) }
        guard let b = CVPixelBufferGetBaseAddress(p) else { return true }
        let w = CVPixelBufferGetWidth(p) * 4, h = CVPixelBufferGetHeight(p), row = CVPixelBufferGetBytesPerRow(p)
        let known = last.count == w * h
        if !known { last = [UInt8](repeating: 0, count: w * h) }
        return last.withUnsafeMutableBytes { l in
            var y = 0
            if known { while y < h, memcmp(l.baseAddress! + y * w, b + y * row, w) == 0 { y += 1 }; if y == h { return false } }
            while y < h { memcpy(l.baseAddress! + y * w, b + y * row, w); y += 1 }
            return true
        }
    }

    /// One sharp picture at full resolution, taken by this same program so it does not disturb the stream.
    public func still(side: Int = 5000) async throws -> CGImage {
        if let i = await sharp() { return i }
        let (f, r) = try await filter()
        let g = config(r, side: side)
        let k = Double(f.pointPixelScale)
        g.width = Int(r.width * k); g.height = Int(r.height * k)
        return try await SCScreenshotManager.captureImage(contentFilter: f, configuration: g)
    }

    /// Ready to answer: a change came and has calmed down, or nothing came at all. Endless animation (a game) does not hold it up.
    func answered(since t0: Double, quiet: Double, nothing: Double, limit: Double) async -> Bool {
        while now() - t0 < limit {
            try? await Task.sleep(nanoseconds: 5_000_000)
            let t = history.latest?.t ?? 0
            if t > t0 ? now() - t >= quiet : now() - t0 >= nothing { return true }
        }
        return false
    }
    /// The window still has the place and size this eye knows. Takes about a millisecond, unlike asking for all windows.
    func inPlace(_ id: CGWindowID) -> Bool {
        guard let l = CGWindowListCopyWindowInfo([.optionIncludingWindow], id) as? [[String: Any]], let b = l.first?[kCGWindowBounds as String], let r = CGRect(dictionaryRepresentation: b as! CFDictionary) else { return false }
        return abs(r.minX - points.minX) < 1 && abs(r.minY - points.minY) < 1 && abs(r.width - points.width) < 1 && abs(r.height - points.height) < 1
    }
    /// The screen has reacted and come to rest. Something small that never rests, such as a blinking cursor, a spinner or a moving figure, is not waited for.
    func calm(after t0: Double, quiet: Double = 0.15, limit: Double = 2) async {
        var before: Shot?, mark = 0.0
        while now() - t0 < limit {
            try? await Task.sleep(nanoseconds: 10_000_000)
            guard let l = history.latest else { continue }
            if now() - max(t0, l.t) >= quiet { return }
            if now() - t0 > 0.3, before == nil { before = l; mark = now() }
            if let b = before, now() - mark > 0.3 {
                let moved = l.grey.changed(from: b.grey), all = moved.map { l.grey.box([$0]) }.reduce(CGRect.null) { $0.union($1) }
                if all.isNull || all.width * all.height < 0.05 { return }
                before = l; mark = now()
            }
        }
    }
    /// For a look: at rest for a moment, or moving in a way that never ends (a game, a spinner), which is not waited for.
    func rested(quiet: Double, limit: Double) async {
        let t = now()
        while now() - t < limit {
            try? await Task.sleep(nanoseconds: 8_000_000)
            if now() - (history.latest?.t ?? 0) >= quiet { return }
            let past = history.since(now() - 1.2)
            if past.count >= 10, let a = past.first, now() - a.t > 0.9, zip(past, past.dropFirst()).allSatisfy({ $1.t - $0.t < 0.15 }) { return }
        }
    }
    @discardableResult
    public func settle(after t0: Double, quiet: Double = 0.25, limit: Double = 2.5) async -> Bool {
        while now() - t0 < limit {
            try? await Task.sleep(nanoseconds: 25_000_000)
            if now() - max(t0, history.latest?.t ?? 0) >= quiet { return true }
        }
        return false
    }
}
