import AppKit

/// The colours a person would name, told from hue, strength and brightness.
enum Hue {
    static let names: Set<String> = ["red", "orange", "yellow", "green", "blue", "purple", "pink", "white", "black", "grey", "gray"]
    static func of(_ r: Int, _ g: Int, _ b: Int) -> String {
        let hi = max(r, g, b), lo = min(r, g, b), d = hi - lo
        if hi < 45 { return "black" }
        if d * 100 < hi * 18 { return lo > 215 ? "white" : hi < 70 ? "black" : "grey" }
        let D = Double(d); var h = hi == r ? Double(g - b) / D : hi == g ? 2 + Double(b - r) / D : 4 + Double(r - g) / D
        h *= 60; if h < 0 { h += 360 }
        switch h { case ..<16, 344...: return "red"; case ..<42: return "orange"; case ..<70: return "yellow"; case ..<172: return "green"; case ..<262: return "blue"; case ..<305: return "purple"; default: return "pink" }
    }
}

/// Raw pixels of the newest picture, read where they lie.
struct Glance {
    let base: UnsafeRawPointer, w: Int, h: Int, row: Int, shown: Double      // blue, green, red, unused; when the screen showed it
    private func each(_ x: Int, _ y: Int, _ r: Int, _ f: (Int, Int, Int) -> Void) {
        for j in stride(from: max(0, y - r), through: min(h - 1, y + r), by: max(1, r / 6)) { for i in stride(from: max(0, x - r), through: min(w - 1, x + r), by: max(1, r / 6)) {
            let p = base.advanced(by: j * row + i * 4).assumingMemoryBound(to: UInt8.self); f(Int(p[2]), Int(p[1]), Int(p[0])) } }
    }
    /// Close around the place, or a little wider when words are written on it.
    func isColour(_ c: String, _ x: Int, _ y: Int) -> Bool {
        for r in [6, 24] { var n = 0, all = 0; each(x, y, r) { all += 1; if Hue.of($0, $1, $2) == c { n += 1 } }; if n * 10 >= all * 6 { return true } }
        return false
    }
    /// How much of a part of the picture has this colour, 0 to 1.
    func share(_ c: String, _ x: Int, _ y: Int, _ ww: Int, _ hh: Int) -> Double {
        var n = 0, all = 0; let sx = max(1, ww / 60), sy = max(1, hh / 60)
        for j in stride(from: max(0, y), to: min(h, y + hh), by: sy) { for i in stride(from: max(0, x), to: min(w, x + ww), by: sx) { let p = base.advanced(by: j * row + i * 4).assumingMemoryBound(to: UInt8.self); all += 1; if Hue.of(Int(p[2]), Int(p[1]), Int(p[0])) == c { n += 1 } } }
        return all == 0 ? 0 : Double(n) / Double(all)
    }
    func mean(_ x: Int, _ y: Int) -> (Int, Int, Int) { var s = (0, 0, 0), n = 0; each(x, y, 12) { s.0 += $0; s.1 += $1; s.2 += $2; n += 1 }; n = max(1, n); return (s.0 / n, s.1 / n, s.2 / n) }
}

/// Tells a light that goes on from everything else that changes: a few places become much brighter at once while what lies around them stays as it was. A camera that turns or cuts changes the surroundings too.
final class Lamp {
    private var seen: [(t: Double, inside: [UInt8], around: [(Int, Int, Int)])] = []
    let x: Int, y: Int, w: Int, h: Int, n = 26, only: Set<String>
    init(_ x: Int, _ y: Int, _ w: Int, _ h: Int, only: Set<String> = []) { self.only = only; if w > 0 { self.x = x; self.y = y; self.w = w; self.h = h } else { self.x = x - 20; self.y = y - 20; self.w = 40; self.h = 40 } }
    func lit(_ p: Glance, _ t: Double = now()) -> Bool {
        func at(_ i: Int, _ j: Int) -> (Int, Int, Int) { let q = p.base.advanced(by: min(p.h - 1, max(0, j)) * p.row + min(p.w - 1, max(0, i)) * 4).assumingMemoryBound(to: UInt8.self); return (Int(q[2]), Int(q[1]), Int(q[0])) }
        var a: [UInt8] = []; a.reserveCapacity(n * n)
        for j in 0..<n { for i in 0..<n { let c = at(x + w * i / n, y + h * j / n); a.append(UInt8(max(c.0, c.1, c.2))) } }
        var b: [(Int, Int, Int)] = []; let m = 45
        for k in 0..<10 { let u = x - m + (w + 2 * m) * k / 9, v = y - m + (h + 2 * m) * k / 9; b += [at(u, y - m), at(u, y + h + m), at(x - m, v), at(x + w + m, v)] }
        seen.removeAll { t - $0.t > 0.35 }; defer { seen.append((t, a, b)) }
        guard let old = seen.first(where: { t - $0.t < 0.3 }), t - old.t > 0.06 else { return false }
        let same = zip(b, old.around).filter { abs($0.0 - $1.0) + abs($0.1 - $1.1) + abs($0.2 - $1.2) < 45 }.count
        let on = a.indices.filter { Int(a[$0]) - Int(old.inside[$0]) > 50 }, up = on.count
        if !only.isEmpty, up > 0 {      // a flash of another colour is bait
            let right = on.filter { let c = at(x + w * ($0 % n) / n, y + h * ($0 / n) / n); return only.contains(Hue.of(c.0, c.1, c.2)) }.count; if right * 10 < up * 6 { return false }
        }
        return same * 10 >= b.count * 8 && up >= max(5, w * h > 1600 ? 7 : n * n / 6)
    }
}
