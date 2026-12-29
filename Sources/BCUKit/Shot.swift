import Accelerate
import CoreGraphics
import CoreText
import CoreVideo
import Foundation
import ImageIO
import UniformTypeIdentifiers

public func now() -> Double { ProcessInfo.processInfo.systemUptime }

public struct BCUError: Error, CustomStringConvertible {
    public let description: String
    public init(_ d: String) { description = d }
}

/// One picture of a page, window or screen, plus a small grey copy used to find what changed.
public struct Shot {
    public let t: Double
    public let jpeg: Data
    public let grey: Grey
    public init?(jpeg: Data, t: Double = now()) {
        guard let g = Grey(jpeg: jpeg) else { return nil }
        self.jpeg = jpeg; self.t = t; self.grey = g
    }
    public init?(image: CGImage, grey: Grey? = nil, t: Double = now(), quality: Double = 0.75) {
        guard let d = Images.jpeg(image, quality: quality), let g = grey ?? Grey(image: image) else { return nil }
        self.jpeg = d; self.t = t; self.grey = g
    }
}

public struct Grey {
    public static let width = 480
    public let w: Int, h: Int
    public let px: [UInt8]

    init?(jpeg: Data) {
        guard let i = Images.decode(jpeg) else { return nil }
        self.init(image: i)
    }
    init?(image: CGImage) {
        let w = Grey.width, h = max(8, image.height * Grey.width / max(1, image.width))
        var buf = [UInt8](repeating: 0, count: w * h)
        let ok = buf.withUnsafeMutableBytes { p -> Bool in
            guard let c = CGContext(data: p.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w,
                                    space: CGColorSpaceCreateDeviceGray(), bitmapInfo: 0) else { return false }
            c.interpolationQuality = .low
            c.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
            return true
        }
        if !ok { return nil }
        self.w = w; self.h = h; px = buf
    }

    /// Straight from a screen picture (BGRA): made small first and grey after, which is far less work than the other way round.
    init?(pixels b: CVPixelBuffer) {
        guard CVPixelBufferGetPixelFormatType(b) == kCVPixelFormatType_32BGRA, CVPixelBufferLockBaseAddress(b, .readOnly) == kCVReturnSuccess else { return nil }
        defer { CVPixelBufferUnlockBaseAddress(b, .readOnly) }
        guard let base = CVPixelBufferGetBaseAddress(b) else { return nil }
        let W = CVPixelBufferGetWidth(b), H = CVPixelBufferGetHeight(b), w = Grey.width, h = max(8, H * Grey.width / max(1, W))
        var from = vImage_Buffer(data: base, height: vImagePixelCount(H), width: vImagePixelCount(W), rowBytes: CVPixelBufferGetBytesPerRow(b))
        var small = [UInt8](repeating: 0, count: w * h * 4), buf = [UInt8](repeating: 0, count: w * h)
        let ok = small.withUnsafeMutableBytes { s in buf.withUnsafeMutableBytes { d -> Bool in
            var mid = vImage_Buffer(data: s.baseAddress, height: vImagePixelCount(h), width: vImagePixelCount(w), rowBytes: w * 4), to = vImage_Buffer(data: d.baseAddress, height: vImagePixelCount(h), width: vImagePixelCount(w), rowBytes: w)
            var weights: [Int16] = [18, 183, 55, 0]      // blue, green, red, out of 256
            return vImageScale_ARGB8888(&from, &mid, nil, vImage_Flags(kvImageNoFlags)) == kvImageNoError && vImageMatrixMultiply_ARGB8888ToPlanar8(&mid, &to, &weights, 256, nil, 0, vImage_Flags(kvImageNoFlags)) == kvImageNoError
        } }
        if !ok { return nil }
        self.w = w; self.h = h; px = buf
    }

    static let cell = 8
    /// Cells (8x8 grey pixels) that look different in the two pictures.
    public func changed(from o: Grey) -> Set<Int> {
        guard o.w == w, o.h == h else { return Set(0..<((w / Grey.cell) * (h / Grey.cell))) }
        let cols = w / Grey.cell, rows = h / Grey.cell
        var out = Set<Int>()
        px.withUnsafeBufferPointer { p in o.px.withUnsafeBufferPointer { q in
            for r in 0..<rows { for c in 0..<cols {
                var strong = 0, y = r * Grey.cell; let x0 = c * Grey.cell, end = y + Grey.cell
                while y < end, strong < 3 {
                    let base = y * w + x0
                    if memcmp(p.baseAddress! + base, q.baseAddress! + base, Grey.cell) != 0 { for x in base..<(base + Grey.cell) where abs(Int(p[x]) - Int(q[x])) > 22 { strong += 1 } }
                    y += 1
                }
                if strong >= 3 { out.insert(r * cols + c) }
            } }
        } }
        return out
    }

    /// Bounding box of cells, in 0...1 picture coordinates (top-left origin).
    public func box(_ cells: Set<Int>) -> CGRect {
        let cols = w / Grey.cell
        var x0 = Int.max, y0 = Int.max, x1 = 0, y1 = 0
        for c in cells { let x = c % cols, y = c / cols; x0 = min(x0, x); y0 = min(y0, y); x1 = max(x1, x + 1); y1 = max(y1, y + 1) }
        if x0 == Int.max { return .zero }
        let sx = Double(Grey.cell) / Double(w), sy = Double(Grey.cell) / Double(h)
        return CGRect(x: Double(x0) * sx, y: Double(y0) * sy, width: Double(x1 - x0) * sx, height: Double(y1 - y0) * sy)
    }
}

public enum Images {
    public static func decode(_ d: Data) -> CGImage? {
        guard let s = CGImageSourceCreateWithData(d as CFData, nil) else { return nil }
        return CGImageSourceCreateImageAtIndex(s, 0, nil)
    }
    public static func jpeg(_ i: CGImage, quality: Double = 0.75) -> Data? { encode(i, UTType.jpeg, quality) }
    public static func png(_ i: CGImage) -> Data? { encode(i, UTType.png, 1) }
    static func encode(_ i: CGImage, _ t: UTType, _ q: Double) -> Data? {
        let d = NSMutableData()
        guard let dst = CGImageDestinationCreateWithData(d, t.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(dst, i, [kCGImageDestinationLossyCompressionQuality: q] as CFDictionary)
        return CGImageDestinationFinalize(dst) ? d as Data : nil
    }
    /// Cut a 0...1 box out of a picture, with some room around it.
    public static func crop(_ d: Data, _ box: CGRect, pad: Double = 0.03) -> Data? {
        guard let i = decode(d) else { return nil }
        let b = box.insetBy(dx: -pad, dy: -pad).intersection(CGRect(x: 0, y: 0, width: 1, height: 1))
        let r = CGRect(x: b.minX * Double(i.width), y: b.minY * Double(i.height), width: b.width * Double(i.width), height: b.height * Double(i.height)).integral
        guard r.width >= 8, r.height >= 8, let c = i.cropping(to: r) else { return nil }
        return jpeg(c, quality: 0.85)
    }
    /// Several small pictures under each other.
    static func stack(_ d: [Data]) -> Data? {
        let i = d.compactMap(decode); guard let w = i.map(\.width).max() else { return nil }
        let gap = 6, h = i.reduce(0) { $0 + $1.height + gap }
        guard let c = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipFirst.rawValue) else { return nil }
        c.setFillColor(CGColor(red: 1, green: 0, blue: 0.6, alpha: 1)); c.fill(CGRect(x: 0, y: 0, width: w, height: h))
        var y = h; for m in i { y -= m.height; c.draw(m, in: CGRect(x: 0, y: y, width: m.width, height: m.height)); y -= gap }
        return c.makeImage().map { fit($0, max: 1400) }.flatMap { jpeg($0, quality: 0.85) }
    }
    /// Cut an area given in pixels.
    /// The last seconds like a strip of film: up to 12 moments, evenly spread in time, six to a sheet with the time on each. Up to three are given whole.
    static func film(_ all: [Shot], ended: Double) -> [(String, Data)] {
        guard let first = all.first, let last = all.last else { return [] }
        func ago(_ s: Shot) -> String { String(format: "%.2f s ago", ended - s.t) }
        var some: [Shot] = []
        if all.count <= 12 { some = all } else {
            for i in 0..<12 { let t = first.t + (last.t - first.t) * Double(i) / 11; if let x = all.last(where: { $0.t <= t + 0.001 }), x.t != some.last?.t { some.append(x) } }
        }
        if some.count <= 3 { return some.map { (ago($0), $0.jpeg) } }
        return stride(from: 0, to: some.count, by: 6).compactMap { k -> (String, Data)? in
            let part = Array(some[k..<min(k + 6, some.count)]), w = 700, pics = part.map { decode($0.jpeg) }
            guard let one = pics.compactMap({ $0 }).first else { return nil }
            let h = max(1, w * one.height / one.width), tall = Double(h) > Double(w) * 1.2, across = tall ? 6 : 2, cw = tall ? 330 : w, ch = tall ? 330 * one.height / one.width : h, rows = (part.count + across - 1) / across, bar = 22, gap = 6
            guard let c = CGContext(data: nil, width: across * (cw + gap) - gap, height: rows * (ch + bar), bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
            c.setFillColor(CGColor(gray: 0.12, alpha: 1)); c.fill(CGRect(x: 0, y: 0, width: c.width, height: c.height)); c.interpolationQuality = .high
            for (i, m) in pics.enumerated() {
                let x = i % across * (cw + gap), y = c.height - (i / across + 1) * (ch + bar)
                if let m { c.draw(m, in: CGRect(x: x, y: y, width: cw, height: ch)) }
                c.textPosition = CGPoint(x: x + 6, y: y + ch + 6)
                CTLineDraw(CTLineCreateWithAttributedString(NSAttributedString(string: "\(k + i + 1).  \(ago(part[i]))", attributes: [NSAttributedString.Key(kCTFontAttributeName as String): CTFontCreateWithName("Helvetica-Bold" as CFString, 14, nil), NSAttributedString.Key(kCTForegroundColorAttributeName as String): CGColor(gray: 1, alpha: 1)])), c)
            }
            guard let d = c.makeImage().flatMap({ jpeg($0, quality: 0.8) }) else { return nil }
            return ("Moments \(k + 1)-\(k + part.count) of \(some.count), left to right, then down (\(ago(part[0])) to \(ago(part[part.count - 1]))):", d)
        }
    }
    static func cut(_ d: Data, _ r: CGRect) -> Data? { decode(d)?.cropping(to: r.integral).flatMap { jpeg($0, quality: 0.85) } }
    /// Where two pictures differ, colour included. nil: too much changed (or another size) to show in parts. Empty: nothing changed.
    static func areas(_ a: Data, _ b: Data) -> [CGRect]? {
        guard let i = decode(a), let j = decode(b), i.width == j.width, i.height == j.height else { return nil }
        let k = max(1, Double(i.width) / 640), w = Int(Double(i.width) / k), h = Int(Double(i.height) / k)
        func raw(_ m: CGImage) -> [UInt8]? {
            var p = [UInt8](repeating: 0, count: w * h * 4)
            return p.withUnsafeMutableBytes { q -> Bool in
                guard let c = CGContext(data: q.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return false }
                c.interpolationQuality = .medium; c.draw(m, in: CGRect(x: 0, y: 0, width: w, height: h)); return true
            } ? p : nil
        }
        guard let p = raw(i), let q = raw(j) else { return nil }
        let cell = 8, cols = (w + cell - 1) / cell, rows = (h + cell - 1) / cell
        var hits = [Int](repeating: 0, count: cols * rows)
        p.withUnsafeBufferPointer { p in q.withUnsafeBufferPointer { q in
            // outside the rounded corners a little of what is behind the window shows; that is not a change in the window
            let r = Int(27 / k)
            for y in 0..<h { for x in 0..<w {
                let cx = max(r - x, x - (w - 1 - r)), cy = max(r - y, y - (h - 1 - r))
                if cx > 0, cy > 0, cx * cx + cy * cy > (r - 4) * (r - 4) { continue }
                let o = (y * w + x) * 4
                if abs(Int(p[o]) - Int(q[o])) > 18 || abs(Int(p[o + 1]) - Int(q[o + 1])) > 18 || abs(Int(p[o + 2]) - Int(q[o + 2])) > 18 { hits[(y / cell) * cols + x / cell] += 1 }
            } }
        } }
        var left = Set(hits.indices.filter { hits[$0] >= 2 }), out: [CGRect] = []
        while let s = left.first {      // changes near each other are one area
            left.remove(s); var todo = [s], x0 = s % cols, x1 = x0, y0 = s / cols, y1 = y0
            while let c = todo.popLast() {
                let x = c % cols, y = c / cols; x0 = min(x0, x); x1 = max(x1, x); y0 = min(y0, y); y1 = max(y1, y)
                for dy in -3...3 { for dx in -4...4 where x + dx >= 0 && x + dx < cols && y + dy >= 0 { if let n = left.remove((y + dy) * cols + x + dx) { todo.append(n) } } }
            }
            let u = Double(cell) * k
            out.append(CGRect(x: Double(x0) * u - 40, y: Double(y0) * u - 28, width: Double(x1 - x0 + 1) * u + 80, height: Double(y1 - y0 + 1) * u + 56).intersection(CGRect(x: 0, y: 0, width: i.width, height: i.height)))
        }
        var n = 0
        while n < out.count {           // overlapping ones become one
            if let m = out.indices.first(where: { $0 > n && out[$0].intersects(out[n]) }) { out[n] = out[n].union(out[m]); out.remove(at: m); n = 0 } else { n += 1 }
        }
        if out.count > 3 || out.reduce(0, { $0 + $1.width * $1.height }) > 0.45 * Double(i.width * i.height) { return nil }
        return out.sorted { $0.minY < $1.minY }
    }
    /// How many pixels of an area look different in two pictures of the same size, colour included.
    /// soft: one of the two was scaled back to size and is a little blurred, so only what lies outside the range of the pixels around it counts.
    static func differs(_ a: Data, _ b: Data, in r: CGRect, soft: Bool = false) -> Int {
        guard let i = decode(a), let j = decode(b), i.width == j.width, i.height == j.height else { return .max }
        let r = r.integral.intersection(CGRect(x: 0, y: 0, width: i.width, height: i.height)), w = Int(r.width), h = Int(r.height)
        guard w > 0, h > 0, let x = i.cropping(to: r), let y = j.cropping(to: r) else { return .max }
        func raw(_ m: CGImage) -> [UInt8] {
            var p = [UInt8](repeating: 0, count: w * h * 4)
            p.withUnsafeMutableBytes { CGContext(data: $0.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)?.draw(m, in: CGRect(x: 0, y: 0, width: w, height: h)) }
            return p
        }
        let p = raw(x), q = raw(y); var n = 0
        if soft {
            guard w > 2, h > 2 else { return 0 }
            func outside(_ v: [UInt8], _ u: [UInt8], _ o: Int) -> Bool {
                for c in 0..<3 {
                    var lo = 255, hi = 0
                    for dy in -1...1 { for dx in -1...1 { let z = Int(u[o + c + (dy * w + dx) * 4]); lo = min(lo, z); hi = max(hi, z) } }
                    if Int(v[o + c]) < lo - 40 || Int(v[o + c]) > hi + 40 { return true }
                }
                return false
            }
            for yy in 1..<(h - 1) { for xx in 1..<(w - 1) { let o = (yy * w + xx) * 4; if p[o] != q[o] || p[o + 1] != q[o + 1] || p[o + 2] != q[o + 2], outside(p, q, o) || outside(q, p, o) { n += 1 } } }
            return n
        }
        for o in stride(from: 0, to: p.count, by: 4) where abs(Int(p[o]) - Int(q[o])) > 24 || abs(Int(p[o + 1]) - Int(q[o + 1])) > 24 || abs(Int(p[o + 2]) - Int(q[o + 2])) > 24 { n += 1 }
        return n
    }
    /// Scale down so the long side is at most `max` pixels.
    public static func fit(_ i: CGImage, max m: Int) -> CGImage {
        let long = Swift.max(i.width, i.height)
        if long <= m { return i }
        let k = Double(m) / Double(long), w = Int(Double(i.width) * k), h = Int(Double(i.height) * k)
        guard let c = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                                bitmapInfo: CGImageAlphaInfo.noneSkipFirst.rawValue) else { return i }
        c.interpolationQuality = .high
        c.draw(i, in: CGRect(x: 0, y: 0, width: w, height: h))
        return c.makeImage() ?? i
    }
}

/// Keeps the last few seconds of pictures so nothing brief is lost.
public final class History {
    private var shots: [Shot] = []
    private let lock = NSLock()
    private let keep: Double
    public init(seconds: Double = 12) { keep = seconds }
    public func add(_ s: Shot) {
        lock.lock(); defer { lock.unlock() }
        // at 60 pictures a second every second one is enough to keep; one that stayed on screen is never dropped
        if shots.count > 2, shots[shots.count - 1].t - shots[shots.count - 2].t < 0.028, s.t - shots[shots.count - 1].t < 0.028 { shots.removeLast() }
        shots.append(s)
        // always keep at least one, however old: a still screen sends no new pictures
        while shots.count > 1, shots[1].t < s.t - keep || shots.count > 400 { shots.removeFirst() }
    }
    public func clear() { lock.lock(); shots = []; lock.unlock() }
    public var latest: Shot? { lock.lock(); defer { lock.unlock() }; return shots.last }
    public func since(_ t: Double) -> [Shot] { lock.lock(); defer { lock.unlock() }; return shots.filter { $0.t >= t } }
    /// The picture that was on screen at time t.
    public func at(_ t: Double) -> Shot? { lock.lock(); defer { lock.unlock() }; return shots.last { $0.t <= t } ?? shots.first }

    /// Things that appeared and went away again between `start` and now: in neither the first nor the last picture.
    /// own: when our own steps acted. What one step made and the next one replaced comes last; what went by itself comes first.
    public func brief(from start: Double, own: [Double] = []) -> [Brief] {
        guard let first = at(start), let last = latest, last.t > first.t else { return [] }
        let all = since(start).filter { $0.t > first.t && $0.t < last.t }
        guard !all.isEmpty else { return [] }
        // hundreds of pictures mean something that never stops moving; every few of them is enough
        let every = max(1, all.count / 120), mid = all.enumerated().filter { $0.offset % every == 0 }.map(\.element)
        func end(_ i: Int) -> Double { i + 1 < mid.count ? mid[i + 1].t : last.t }
        // for each place: from which picture to which it showed something else
        var open: [Int: Int] = [:], spans: [(cell: Int, a: Int, b: Int)] = []
        var cells = [Set<Int>](repeating: [], count: mid.count)
        cells.withUnsafeMutableBufferPointer { b in
            nonisolated(unsafe) let b = b
            DispatchQueue.concurrentPerform(iterations: mid.count) { i in let c = mid[i].grey.changed(from: first.grey); b[i] = c.count < 3 ? [] : c.intersection(mid[i].grey.changed(from: last.grey)) }
        }
        for i in mid.indices {
            let c = cells[i]
            for (k, a) in open where !c.contains(k) { spans.append((k, a, i - 1)); open[k] = nil }
            for k in c where open[k] == nil { open[k] = i }
        }
        for (k, a) in open { spans.append((k, a, mid.count - 1)) }
        // places that came and went together are one thing
        var groups: [(cells: Set<Int>, a: Int, b: Int, long: Double)] = []
        for s in spans.sorted(by: { end($0.b) - mid[$0.a].t > end($1.b) - mid[$1.a].t }) {
            if let g = groups.firstIndex(where: { abs(mid[$0.a].t - mid[s.a].t) < 0.045 && abs(end($0.b) - end(s.b)) < 0.045 }) { groups[g].cells.insert(s.cell) }
            else { groups.append(([s.cell], s.a, s.b, end(s.b) - mid[s.a].t)) }
        }
        // a place that looks different afterwards and showed something else for a moment only was on its way there: a fade, a row sliding in. A message comes and goes, and leaves the place as it was
        let ends = first.grey.changed(from: last.grey)
        groups = groups.filter { g in g.cells.count >= 3 && !(g.long < 0.25 && g.cells.intersection(ends).count * 2 > g.cells.count) }.sorted { mid[$0.a].t < mid[$1.a].t }
        // one that hands over to the next without a gap, again and again, is one thing that moves
        let cols = first.grey.w / Grey.cell
        func near(_ x: Set<Int>, _ y: Set<Int>) -> Bool { x.contains { c in y.contains { abs($0 % cols - c % cols) <= 2 && abs($0 / cols - c / cols) <= 2 } } }
        var chains: [[(cells: Set<Int>, a: Int, b: Int, long: Double)]] = []
        for g in groups {
            if let i = chains.lastIndex(where: { let p = $0[$0.count - 1]; return mid[g.a].t <= end(p.b) + 0.03 && mid[g.a].t > mid[p.a].t && end(g.b) > end(p.b) && near(p.cells, g.cells) }) { chains[i].append(g) } else { chains.append([g]) }
        }
        var out: [Brief] = []
        for c in chains {
            if c.count > 2 { let g = c.max { $0.cells.count < $1.cells.count }!, s = mid[(g.a + g.b) / 2]; out.append(Brief(shot: s, box: s.grey.box(g.cells), from: mid[c[0].a].t, to: c.map { end($0.b) }.max()!, size: g.cells.count, step: false)) }
            else { for g in c { let s = mid[(g.a + g.b) / 2], a = mid[g.a].t, b = end(g.b); out.append(Brief(shot: s, box: s.grey.box(g.cells), from: a, to: b, size: g.cells.count, step: own.contains { $0 > a && b >= $0 && b - $0 < 0.3 })) } }
        }
        return out.sorted { $0.step != $1.step ? !$0.step : $0.size > $1.size }
    }
}

public struct Brief {
    public let shot: Shot, box: CGRect, from: Double, to: Double, size: Int, step: Bool
    /// Up to three are shown one by one, more of them together in one picture; how many there were is always said.
    static func tell(_ all: [Brief], _ quiet: Bool, _ r: inout Reply, _ when: (Brief) -> String) {
        guard !all.isEmpty else { return }
        let n = all.count, some = all.prefix(n > 3 ? 8 : 3).sorted { $0.from < $1.from }
        if quiet { r.text("\(n) thing\(n == 1 ? "" : "s") appeared briefly and \(n == 1 ? "is" : "are") gone again (not shown: picture is none): " + some.map(when).joined(separator: "; ") + "."); return }
        let cuts = some.compactMap { b in Images.crop(b.shot.jpeg, b.box).map { (b, $0) } }
        if n <= 3 { for (b, c) in cuts { r.text("Appeared briefly and is gone now (\(when(b))):"); r.image(c) }; return }
        r.text("\(n) things appeared briefly and are gone now" + (n > cuts.count ? "; \(cuts.count) of them are shown" : "") + ", from top to bottom: " + cuts.map { when($0.0) }.joined(separator: "; ") + ":")
        if let c = Images.stack(cuts.map(\.1)) { r.image(c) }
    }
}

/// Text and pictures returned to Claude.
public struct Reply {
    public var content: [[String: Any]] = []
    public var failed = false
    public var times: [Int] = []        // ms of each step, then ms from the last step to the answer; only for the log
    public init() {}
    public mutating func text(_ s: String) { content.append(["type": "text", "text": s]) }
    public mutating func image(_ d: Data) {
        let png = d.starts(with: [0x89, 0x50])
        content.append(["type": "image", "data": d.base64EncodedString(), "mimeType": png ? "image/png" : "image/jpeg"])
    }
}
