import AppKit
import Metal
import QuartzCore
import SwiftUI

/// The light in the glass. It says what is going on, so little else has to: working - it wells up from below and rises with every press; done - it crosses the glass once; failed - it rests, coral.
/// Round a control it is a thin band; `halo` is the same light falling on whatever is behind, with a soft shadow.
struct Glow: NSViewRepresentable {
    enum Kind: Float { case main = 0, ring = 3 }
    static let spill: CGFloat = 40, line: CGFloat = 1.7
    let feel: Feel, kind: Kind, radius: CGFloat; var halo = false
    func makeNSView(context: Context) -> GlowView { GlowView(feel, kind, halo) }
    func updateNSView(_ v: GlowView, context: Context) { v.radius = radius }
}

/// Where the light of one piece of glass is right now.
@MainActor final class Feel {
    var face = Scene.Face.working { didSet { if face == .done, oldValue != .done { sweep = -0.12 } } }
    fileprivate(set) var work = 0.0, listen = 0.0, done = 0.0, fail = 0.0, level = 0.0, come = 0.0, gone = 0.0, lean = 1.0, time = 0.0, sweep = 9.0
    private var last = now()
    private var push = 0.0
    /// The way to the place before, while it comes; to the next one, once it goes. Nothing: from all sides alike.
    private(set) var toward = CGVector.zero, left = 0.0
    let born = now()
    static let arrives = 0.20, leaves = 0.38
    init(from: CGVector = .zero) { toward = from }
    func leave(to: CGVector = .zero) { if left == 0 { left = now(); toward = to } }
    var over: Bool { left > 0 && now() - left > Feel.leaves }
    /// Each press lifts the light, as a word does.
    func press() { push = 1 }
    func step(motion: Bool) {
        let t = now(), dt = min(0.05, t - last); guard dt > 0.002 else { return }; last = t
        func go(_ v: inout Double, _ to: Double, _ s: Double) { v += (to - v) * (1 - exp(-dt * s)) }
        go(&work, face == .working ? 1 : 0, 9); go(&done, face == .done ? 1 : 0, 9); go(&fail, face == .failed ? 1 : 0, 9); go(&push, 0, 5); go(&level, face == .working ? 0.16 + 0.08 * sin(time * 4.1) * sin(time * 2.3) + 0.5 * push : push, 24); go(&listen, face == .working ? 1 : 0, 9)
        let i = min(1, (t - born) / Feel.arrives), o = left > 0 ? min(1, (t - left) / Feel.leaves) : 0      // quick to come, easy to go; no hard start or stop
        come = 1 - pow(1 - i, 2.6); gone = motion ? o * o * (3 - 2 * o) : o; lean = left > 0 ? min(1, lean + dt * 9) : max(0, 1 - i * 0.9 - max(0, t - born - Feel.arrives) * 2); time += motion ? dt : 0; sweep += dt
    }
}

final class GlowView: NSView {
    struct Values { var size = SIMD2<Float>(), radius: Float = 0, scale: Float = 1, pad: Float = 0, kind: Float = 0, time: Float = 0, level: Float = 0, listen: Float = 0, work: Float = 0, ask: Float = 0, done: Float = 0, fail: Float = 0, calm: Float = 0, sweep: Float = 0, solid: Float = 0, band: Float = 0, gap: Float = 0, come: Float = 0, gone: Float = 0, lean: Float = 0, dx: Float = 0, dy: Float = 0 }
    static let device = MTLCreateSystemDefaultDevice(), queue = device?.makeCommandQueue()
    /// Compiled once, away from the thread that draws; needs no Metal tools on this Mac.
    nonisolated static let pipe = make("light"), letters = make("ink")
    nonisolated private static func make(_ name: String) -> MTLRenderPipelineState? {
        guard let device = MTLCreateSystemDefaultDevice() else { return nil }
        do {
            let l = try device.makeLibrary(source: source, options: nil), d = MTLRenderPipelineDescriptor()
            d.vertexFunction = l.makeFunction(name: "corner"); d.fragmentFunction = l.makeFunction(name: name); d.colorAttachments[0].pixelFormat = .bgra8Unorm
            return try device.makeRenderPipelineState(descriptor: d)
        } catch { FileHandle.standardError.write(Data("light: \(error)\n".utf8)); return nil }
    }
    static var all: [GlowView] = [], ready = false
    static func warm() { if !ready { Task.detached(priority: .userInitiated) { _ = GlowView.pipe; _ = GlowView.letters; await MainActor.run { GlowView.ready = true } } } }
    let feel: Feel, kind: Glow.Kind, halo: Bool
    var radius: CGFloat = 24
    private var drawn = 0.0
    private let metal = CAMetalLayer()

    init(_ f: Feel, _ k: Glow.Kind, _ halo: Bool) {
        feel = f; kind = k; self.halo = halo; super.init(frame: .zero); wantsLayer = true
        metal.device = GlowView.device; metal.pixelFormat = .bgra8Unorm; metal.isOpaque = false; metal.framebufferOnly = true
        metal.actions = ["bounds": NSNull(), "position": NSNull(), "contents": NSNull(), "contentsScale": NSNull()]; metal.anchorPoint = .zero
        layer?.addSublayer(metal); layer?.masksToBounds = true
    }
    required init?(coder: NSCoder) { nil }
    override var isFlipped: Bool { true }
    override func viewDidMoveToWindow() { super.viewDidMoveToWindow(); GlowView.all.removeAll { $0 === self }; if window != nil { GlowView.all.append(self) } }
    /// Same moment as the glass changes size, so the light never lags behind it.
    override func layout() {
        super.layout(); if halo, now() - drawn < 0.006 { return }
        guard let b = GlowView.queue?.makeCommandBuffer(), let d = draw(into: b, together: true) else { return }
        b.commit(); b.waitUntilScheduled(); d.present()
    }
    /// Every piece is drawn in the same moment and handed over together.
    static func tick(motion: Bool) {
        var seen: [ObjectIdentifier] = []; for v in all where !seen.contains(ObjectIdentifier(v.feel)) { seen.append(ObjectIdentifier(v.feel)); v.feel.step(motion: motion) }
        let t = now(), due = all.filter { t - $0.drawn > 0.006 }; guard !due.isEmpty, let b = queue?.makeCommandBuffer() else { return }
        for v in due { if let d = v.draw(into: b, together: false) { b.present(d) } }; b.commit()
    }
    private func draw(into b: MTLCommandBuffer, together: Bool) -> CAMetalDrawable? {
        guard let w = window, w.isVisible, bounds.width > 2, bounds.height > 2, GlowView.ready, let pipe = GlowView.pipe else { return nil }
        let s = w.backingScaleFactor * (halo ? 0.5 : 1), pad = halo || kind == .ring ? Glow.spill : 0, g = CGSize(width: bounds.width - 2 * pad, height: bounds.height - 2 * pad)
        guard g.width > 1, g.height > 1 else { return nil }
        let need = CGSize(width: ceil(bounds.width * s), height: ceil(bounds.height * s)), step = 128.0      // a little larger than the glass, and kept while the glass changes size
        var have = metal.drawableSize
        if metal.contentsScale != s || need.width > have.width || need.height > have.height || have.width * have.height > 3 * (need.width + step) * (need.height + step) {      // the line gets its full length at once: a surface that grows shows its last picture stretched for a moment
            have = CGSize(width: ceil((kind == .main ? max(need.width, (Line.wide + 2 * pad) * s) : need.width) / step) * step, height: ceil(need.height / step) * step)
            metal.contentsScale = s; metal.drawableSize = have; metal.bounds = CGRect(x: 0, y: 0, width: have.width / s, height: have.height / s); metal.position = .zero
        }
        if metal.presentsWithTransaction != together { metal.presentsWithTransaction = together }
        guard let d = metal.nextDrawable() else { return nil }; drawn = now()
        let p = MTLRenderPassDescriptor(); p.colorAttachments[0].texture = d.texture; p.colorAttachments[0].loadAction = .clear; p.colorAttachments[0].clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 0); p.colorAttachments[0].storeAction = .store
        var v = Values(size: SIMD2(Float(g.width), Float(g.height)), radius: Float(min(radius, g.height / 2, g.width / 2)), scale: Float(s), pad: Float(pad), kind: kind.rawValue, time: Float(feel.time), level: Float(feel.level), listen: Float(feel.listen), work: Float(kind == .main ? feel.work * 0.6 : feel.work), done: Float(feel.done), fail: Float(feel.fail), sweep: Float(feel.sweep), solid: NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency ? 1 : 0, band: Float(Glow.line), gap: 0.7, come: Float(feel.come), gone: Float(feel.gone), lean: Float(feel.lean), dx: Float(feel.toward.dx), dy: Float(feel.toward.dy))
        guard let e = b.makeRenderCommandEncoder(descriptor: p) else { return nil }
        e.setScissorRect(MTLScissorRect(x: 0, y: 0, width: min(Int(need.width), d.texture.width), height: min(Int(need.height), d.texture.height)))
        e.setRenderPipelineState(pipe); e.setFragmentBytes(&v, length: MemoryLayout<Values>.stride, index: 0); e.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3); e.endEncoding()
        return d
    }

    nonisolated static let source = """
    #include <metal_stdlib>
    using namespace metal;
    struct V { float2 size; float radius, scale, pad, kind, time, level, listen, work, ask, done, fail, calm, sweep, solid, band, gap, come, gone, lean, dx, dy; };
    vertex float4 corner(uint i [[vertex_id]]) { return float4(i == 1 ? 3 : -1, i == 2 ? 3 : -1, 0, 1); }
    static float box(float2 p, float2 h, float r) { float2 q = abs(p) - h + r; return length(max(q, 0.0)) + min(max(q.x, q.y), 0.0) - r; }

    // how far round the edge, 0 to 1, clockwise from the top left
    static float around(float2 c, float2 h, float r) {
        float a = h.x - r, b = h.y - r, k = M_PI_F * 0.5 * r, all = 4 * a + 4 * b + 4 * k, s;
        if (c.x > a && c.y < -b) s = 2 * a + atan2(c.x - a, -(c.y + b)) * r;
        else if (c.x > a && c.y > b) s = 2 * a + k + 2 * b + atan2(c.y - b, c.x - a) * r;
        else if (c.x < -a && c.y > b) s = 4 * a + 2 * k + 2 * b + atan2(-(c.x + a), c.y - b) * r;
        else if (c.x < -a && c.y < -b) s = 4 * a + 3 * k + 4 * b + atan2(-(c.y + b), -(c.x + a)) * r;
        else {
            float4 d = float4(c.y + h.y, h.x - c.x, h.y - c.y, c.x + h.x);
            float n = min(min(d.x, d.y), min(d.z, d.w));
            if (n == d.x) s = c.x + a; else if (n == d.z) s = 2 * a + 2 * k + 2 * b + a - c.x;
            else if (n == d.y) s = 2 * a + k + c.y + b; else s = 4 * a + 3 * k + 2 * b + b - c.y;
        }
        return fract(s / all);
    }
    // the colours of first light: peach, rose, violet, ice
    static float3 dawn(float u) {
        const float3 k[4] = { float3(1.00, 0.62, 0.40), float3(1.00, 0.38, 0.60), float3(0.58, 0.46, 1.00), float3(0.36, 0.80, 1.00) };
        u = fract(u) * 4; int i = int(u); return mix(k[i & 3], k[(i + 1) & 3], smoothstep(0.0, 1.0, u - float(i)));
    }
    // the same colours there and back, so a closed line has no pale place where the last meets the first
    static float3 loop(float u) { u = fract(u); return dawn((u < 0.5 ? u * 2.0 : 2.0 - u * 2.0) * 0.75); }
    // the light at this place on the edge
    static float3 edge(float2 c, constant V& v) {
        float2 h = v.size * 0.5; float x = c.x / h.x, y = c.y / h.y, t = v.time, u = around(c, h, v.radius);
        float3 l = 0;
        if (v.kind == 3) {                                   // round a control: all colours at once, slowly turning
            l = loop(u + t * 0.16);
            return mix(l, float3(1.00, 0.40, 0.34), v.fail);
        }
        l += loop(u + t * 0.16) * v.listen * 0.34;            // the line of the controls, here too
        float below = smoothstep(-0.35, 1.0, y), breath = 0.5 + 0.5 * sin(t * 1.7);
        l += dawn(0.42 + x * 0.30 + t * 0.045) * below * exp(-x * x * (2.2 - 1.3 * v.level)) * v.listen * (0.42 + 0.10 * breath + 1.25 * v.level);
        l += dawn(0.42 + x * 0.26 + t * 0.03) * below * exp(-x * x * 1.7) * v.calm * 0.36;
        for (int i = 0; i < 2; i++) {
            float d = fract(t * 0.24 + float(i) * 0.5 - u), near = min(d, 1 - d);
            l += dawn(u * 0.75 + t * 0.06 + float(i) * 0.35) * (exp(-d * 6.5) * smoothstep(0.0, 0.05, d) * 1.5 + 0.55 * exp(-near * near * 900.0)) * v.work * (i == 0 ? 1.0 : 0.45);
        }
        l += float3(1.00, 0.66, 0.30) * v.ask * (0.40 + 0.14 * sin(t * 1.9)) * (0.55 + 0.45 * below);
        l += float3(0.44, 1.00, 0.74) * v.done * (0.16 + 0.75 * exp(-max(v.sweep, 0.0) * 2.2));
        l += float3(1.00, 0.40, 0.34) * v.fail * 0.5 * (0.5 + 0.5 * below);
        return l * (v.kind == 1 ? 0.55 : 1.0);
    }
    static float grain(float2 p) { return fract(sin(dot(p, float2(12.9898, 78.233))) * 43758.5453) - 0.5; }

    fragment float4 light(float4 at [[position]], constant V& v [[buffer(0)]]) {
        float2 p = at.xy / v.scale - v.pad, h = v.size * 0.5, c = p - h;
        float in = -box(c, h, v.radius), x = c.x / h.x, y = c.y / h.y, t = v.time;
        float3 l = edge(c, v);

        if (v.kind == 3) {                                   // round a control: a thin line that closes on it and melts into the page
            float out = -in, wide = 1.0 - v.come, q = out - v.gap - v.band * 0.5 - 5.0 * wide - 3.5 * v.gone, power = max(l.r, max(l.g, l.b)), u = around(c, h, v.radius), fade = smoothstep(v.pad, v.pad * 0.3, out);
            float3 tint = min(l / max(power, 0.001), 1.0); float near = exp(-max(out - 5.0 * wide, 0.0) / 1.5) * (1.0 - v.gone);      // deepest where it touches the control, lighter on the way out
            tint = mix(tint, tint * tint, 0.08 + 0.42 * near);
            float toward = 0.5 + 0.5 * dot(normalize(c / h + 0.0001), float2(v.dx, v.dy)), flow = mix(0.5 + 0.5 * sin((u - t * 0.55) * 2.0 * M_PI_F), toward, v.lean), much = mix(0.30, 0.76, smoothstep(0.0, 1.0, flow)); much = mix(much, 0.62, v.fail);      // full on one side, almost gone on the other, and wandering
            float thin = v.band * mix(0.34, 0.52, flow), side = (q > 0.0 ? thin * 1.5 : 3.2) * (1.0 + 2.2 * wide + 2.6 * v.gone);      // full up to the control, melting into the page
            float line = min(exp(-q * q / (2.0 * side * side)) * much * (0.82 + 0.25 * v.level) * (1.0 + 0.55 * near), 0.95);
            float soft = (exp(-max(q, 0.0) / 3.5) * 0.13 + exp(-max(q, 0.0) / 10.0) * 0.07) * (0.4 + 0.6 * much) * (0.8 + 0.5 * v.level) * fade * smoothstep(-1.0, 1.0, q);
            float a = min(line + soft * (1.0 - line), 1.0) * smoothstep(-0.5, 0.5, out);
            // it comes in on the side of the last place and closes round to the far one; it lets go the same way, the side of the next place last
            a *= smoothstep(0.0, 1.0, v.come * 1.7 - 0.7 * (1.0 - toward)) * (1.0 - smoothstep(0.0, 1.0, v.gone * 1.6 - 0.6 * toward));
            return float4(tint * a, a);
        }

        // the voice lifts the light off the edge
        float lift = v.listen * v.level * 6.0 * exp(-x * x * 2.5) * smoothstep(0.0, 0.8, y) * (0.65 + 0.35 * sin(x * 7.0 + t * 6.0) * cos(x * 3.0 - t * 3.7));
        float e = in - lift;
        float3 wire;
        for (int i = 0; i < 3; i++) { float q = e - 1.3 - (float(i) - 1.0) * (0.35 + 0.5 * v.level); wire[i] = exp(-q * q / (0.7 + 1.6 * v.level * v.listen)); }
        float deep = exp(-max(e, 0.0) / (5.0 + 9.0 * v.level * v.listen)) * 0.42;
        float power = max(l.r, max(l.g, l.b));
        float3 glow = l * deep + mix(l, float3(power), 0.30) * wire * 0.85;

        // still glass: a highlight where light from above left enters, and a weaker one where it leaves
        float corner = smoothstep(0.2, 1.0, -(x * 0.55 + y)) + 0.55 * smoothstep(0.5, 1.3, x * 0.55 + y);
        float3 rim;
        for (int i = 0; i < 3; i++) { float q = in - 0.8 - (float(i) - 1.0) * 0.3; rim[i] = exp(-q * q / 0.42); }
        rim *= 0.10 + 0.40 * corner;

        // when finished, one band of light crosses
        float3 band; float k = x * 0.5 + 0.5 + y * 0.10, at2 = v.sweep * 1.55 - 0.1;
        for (int i = 0; i < 3; i++) { float q = (k - at2 - (float(i) - 1.0) * 0.018) / 0.085; band[i] = exp(-q * q); }
        band *= 0.26 * v.done;

        // ink for the words to rest on, thinning out towards the edge where the glass bends what is behind it
        float solid = mix(mix(0.30, 1.0, smoothstep(1.5, 8.0, in)), 1.0, v.solid);
        float body = (v.kind == 2 ? 0.87 : 0.81) * solid; body = mix(body, 0.96, v.solid);
        float3 ink = mix(float3(0.075, 0.075, 0.105), float3(0.030, 0.030, 0.050), y * 0.5 + 0.5);
        ink += dawn(0.42 + x * 0.22 + t * 0.03) * 0.035 * smoothstep(-0.6, 1.0, y);
        float3 rgb = min(glow + rim + band, 1.0);
        float cover = max(body, max(rgb.r, max(rgb.g, rgb.b)));
        rgb = min(rgb + ink * body, cover) + grain(at.xy) / 255.0;
        return float4(rgb, cover) * smoothstep(-0.5, 0.5, in);
    }

    // new words: each letter comes into focus as light in the colours of the glass and cools to its own colour
    struct I { float2 size; float scale, edge, soft, time, down, top, bar, spare; float4 paper; };
    fragment float4 ink(float4 at [[position]], constant I& v [[buffer(0)]], texture2d<float> was [[texture(0)]], texture2d<float> now [[texture(1)]]) {
        constexpr sampler s(filter::linear, address::clamp_to_edge);
        float2 p = at.xy / v.scale; float k = clamp((v.edge - p.x - max(p.y - v.top, 0.0) * v.down) / v.soft, 0.0, 1.0);
        float2 rim = min(p, v.size - p); if (v.size.y <= 60.0 && min(rim.x, rim.y) < 3.0) return 0;       // the frame of the field is the app's own
        float3 a = was.sample(s, p / v.size).rgb, b = now.sample(s, p / v.size).rgb;
        float blur = (1.0 - smoothstep(0.0, 0.55, k)) * 3.2, wide = 0.0; float3 far = 0, sum = 0; float cover = 0, turned = 0;
        for (int i = 0; i < 16; i++) {
            float n = sqrt((float(i) + 0.5) / 16.0), g = float(i) * 2.39996; float2 d = float2(cos(g), sin(g)) * n;
            float3 x = now.sample(s, (p + d * blur) / v.size).rgb, y = was.sample(s, (p + d * blur) / v.size).rgb; sum += x; float3 e = abs(x - y), f = abs(x - v.paper.rgb); float m = smoothstep(0.03, 0.12, max(e.r, max(e.g, e.b))); turned = max(turned, m); cover += max(f.r, max(f.g, f.b)) * m;
            float3 e2 = abs(now.sample(s, (p + d * 5.0) / v.size).rgb - was.sample(s, (p + d * 5.0) / v.size).rgb); wide += max(e2.r, max(e2.g, e2.b));
        }
        sum /= 16; cover = min(cover / 16 * 1.25, 1.0); wide /= 16;
        a = mix(a, v.paper.rgb, turned * smoothstep(0.0, 0.16, k));      // what stood here before goes first
        float here = smoothstep(0.10, 0.44, k), lit = p.x > v.bar ? 0.0 : here * (1.0 - smoothstep(0.50, 1.0, k));
        float3 c = loop(p.x / 260.0 + p.y * v.down / 1400.0 - v.time * 0.35); if (dot(a, float3(0.3, 0.6, 0.1)) > 0.5) c = mix(c, c * c, 0.55);      // deeper on white
        float3 rgb = mix(a, k >= 1.0 ? b : sum, here); rgb = mix(rgb, mix(a, c, cover), lit); rgb = mix(rgb, c, wide * 0.22 * lit);
        return float4(rgb, 1) * (1.0 - smoothstep(0.80, 1.0, k));       // settled letters are the real ones again
    }
    """
}

/// New words in a field, from a picture of it before and one after.
final class Ink: CAMetalLayer {
    struct Values { var size: SIMD2<Float>, scale: Float, edge: Float, soft: Float, time: Float, down: Float = 0, top: Float = 0, bar: Float = 0, spare: Float = 0, paper = SIMD4<Float>(1, 1, 1, 1) }
    private let was: MTLTexture, new: MTLTexture, place: CGSize, from: Double, to: Double, began = now(), soft: Double, down: Double, top: Double, lasts: Double, paper: SIMD4<Float>, bar: Double
    init?(_ a: CGImage, _ b: CGImage, _ frame: CGRect, ink: CGRect, scale: Double) {
        guard GlowView.ready, let d = GlowView.device, GlowView.letters != nil, let x = Ink.texture(a, d), let y = Ink.texture(b, d) else { return nil }
        was = x; new = y; place = frame.size; paper = Ink.paper(a); bar = frame.height > 60 ? Ink.bar(b, frame.size, paper) : frame.width; from = ink.minX * frame.width - 3
        // several lines are written from the top down: each line sets off a little after the one above it
        let tall = ink.height * frame.height, wide = ink.width * frame.width, many = tall > 40; top = ink.minY * frame.height; down = many ? max(1.5, wide * 1.3 / tall) : 0
        to = ink.maxX * frame.width + 4 + down * tall; soft = max(44, (to - from) * (many ? 0.36 : 0.55)); lasts = many ? 0.42 + min(0.38, tall / 900) : 0.42
        super.init(); device = d; pixelFormat = .bgra8Unorm; isOpaque = false; framebufferOnly = true; self.frame = frame; contentsScale = scale; drawableSize = CGSize(width: ceil(frame.width * scale), height: ceil(frame.height * scale)); actions = ["contents": NSNull()]
    }
    override init(layer: Any) { let l = layer as! Ink; was = l.was; new = l.new; place = l.place; from = l.from; to = l.to; soft = l.soft; down = l.down; top = l.top; lasts = l.lasts; paper = l.paper; bar = l.bar; super.init(layer: layer) }
    required init?(coder: NSCoder) { nil }
    /// The colour the words stand on: the commonest one in the field.
    private static func paper(_ i: CGImage) -> SIMD4<Float> {
        guard let p = Stage.raw(i, i.width, i.height) else { return SIMD4(1, 1, 1, 1) }
        var n: [Int: (Int, SIMD3<Int>)] = [:]
        for k in stride(from: 0, to: p.count - 4, by: 4 * 7) { let c = SIMD3(Int(p[k]), Int(p[k + 1]), Int(p[k + 2])), q = (c.x >> 3) << 10 | (c.y >> 3) << 5 | c.z >> 3; let o = n[q] ?? (0, .zero); n[q] = (o.0 + 1, o.1 &+ c) }
        guard let m = n.values.max(by: { $0.0 < $1.0 }) else { return SIMD4(1, 1, 1, 1) }
        let d = Float(m.0) * 255; return SIMD4(Float(m.1.x) / d, Float(m.1.y) / d, Float(m.1.z) / d, 1)
    }
    /// Where a scroll bar begins at the right edge: it is no writing and gets no light. Letters are never this tall.
    private static func bar(_ i: CGImage, _ size: CGSize, _ paper: SIMD4<Float>) -> Double {
        let w = i.width, h = i.height, k = Double(w) / size.width; guard k > 0, let p = Stage.raw(i, w, h) else { return size.width }
        let c = [Int(paper.x * 255), Int(paper.y * 255), Int(paper.z * 255)], first = max(0, w - Int(22 * k)), last = w - Int(3 * k); guard first < last else { return size.width }
        for x in first..<last {
            var run = 0
            for y in 0..<h { let o = (y * w + x) * 4; run = max(abs(Int(p[o]) - c[0]), abs(Int(p[o + 1]) - c[1]), abs(Int(p[o + 2]) - c[2])) > 30 ? run + 1 : 0; if Double(run) > 28 * k { return Double(x) / k - 1.5 } }
        }
        return size.width
    }
    private static func texture(_ i: CGImage, _ d: MTLDevice) -> MTLTexture? {
        guard let p = Stage.raw(i, i.width, i.height) else { return nil }
        let t = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba8Unorm, width: i.width, height: i.height, mipmapped: false), x = d.makeTexture(descriptor: t)
        x?.replace(region: MTLRegionMake2D(0, 0, i.width, i.height), mipmapLevel: 0, withBytes: p, bytesPerRow: i.width * 4); return x
    }
    /// False once every letter has its own colour.
    func draw() -> Bool {
        let t = (now() - began) / lasts; guard t < 1 else { return false }
        guard let pipe = GlowView.letters, let b = GlowView.queue?.makeCommandBuffer(), let d = nextDrawable() else { return true }
        let e = t < 1 ? 1 - pow(1 - t, 1.7) : 1
        var v = Values(size: SIMD2(Float(place.width), Float(place.height)), scale: Float(contentsScale), edge: Float(from + (to + soft - from) * e), soft: Float(soft), time: Float(now() - began), down: Float(down), top: Float(top), bar: Float(bar), paper: paper)
        let p = MTLRenderPassDescriptor(); p.colorAttachments[0].texture = d.texture; p.colorAttachments[0].loadAction = .clear; p.colorAttachments[0].clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 0); p.colorAttachments[0].storeAction = .store
        guard let c = b.makeRenderCommandEncoder(descriptor: p) else { return true }
        c.setRenderPipelineState(pipe); c.setFragmentBytes(&v, length: MemoryLayout<Values>.stride, index: 0); c.setFragmentTexture(was, index: 0); c.setFragmentTexture(new, index: 1); c.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3); c.endEncoding()
        b.present(d); b.commit(); return true
    }
}

/// Any animation, moved on 120 times a second. On a 240 Hz screen SwiftUI otherwise works out every shape twice as often as the light is drawn.
struct Paced: CustomAnimation {
    let base: Animation
    private func beat(_ t: TimeInterval) -> TimeInterval { (t * 120 + 0.25).rounded(.down) / 120 }
    func animate<V: VectorArithmetic>(value: V, time: TimeInterval, context: inout AnimationContext<V>) -> V? { base.animate(value: value, time: beat(time), context: &context) }
    func velocity<V: VectorArithmetic>(value: V, time: TimeInterval, context: AnimationContext<V>) -> V? { base.velocity(value: value, time: beat(time), context: context) }
    func shouldMerge<V: VectorArithmetic>(previous: Animation, value: V, time: TimeInterval, context: inout AnimationContext<V>) -> Bool { base.shouldMerge(previous: (previous.base as? Paced)?.base ?? previous, value: value, time: time, context: &context) }
}
extension Animation { var paced: Animation { Animation(Paced(base: self)) } }

// MARK: the glass

/// What is to be seen now. Places are points in the clear window.
@MainActor @Observable final class Scene {
    enum Face { case working, done, failed }
    struct Ring: Identifiable, Equatable { let id: Int; var rect: CGRect, radius: Double; let feel: Feel; static func == (a: Ring, b: Ring) -> Bool { a.id == b.id && a.rect == b.rect && a.radius == b.radius } }
    var words = ""
    var face = Face.working
    var rings: [Ring] = []      // the last one is where the work is; the others are on their way out
    var middle = CGPoint.zero
    @ObservationIgnored let feel = Feel()
}

struct Surface: View {
    let m: Scene
    @Environment(\.accessibilityReduceMotion) private var still
    private var pill: RoundedRectangle { RoundedRectangle(cornerRadius: 24, style: .circular) }
    var body: some View {
        ZStack(alignment: .topLeading) {
            Color.clear
            ZStack { ForEach(m.rings) { r in
                Glow(feel: r.feel, kind: .ring, radius: min(r.radius, r.rect.height / 2, r.rect.width / 2))
                    .frame(width: r.rect.width + 2 * Glow.spill, height: r.rect.height + 2 * Glow.spill).position(x: r.rect.midX, y: r.rect.midY)
                    .animation(.easeOut(duration: 0.1), value: r.rect)
            } }
            ZStack { if !m.words.isEmpty {
                Line(words: m.words, face: m.face)
                    .background { Glow(feel: m.feel, kind: .main, radius: 24) }.clipShape(pill)
                    .glassEffect(.clear, in: pill).glassEffectTransition(.materialize)
                    .background { Glow(feel: m.feel, kind: .main, radius: 24, halo: true).padding(-Glow.spill) }
                    .transition(still ? .opacity : .scale(scale: 0.6, anchor: .top).combined(with: .opacity))
            } }.position(m.middle)
        }
        .environment(\.controlActiveState, .key)
        .animation((still ? Animation.easeOut(duration: 0.18) : .spring(duration: 0.36, bounce: 0.2)).paced, value: m.words).animation((still ? Animation.easeOut(duration: 0.18) : .spring(duration: 0.36, bounce: 0.2)).paced, value: m.face)
    }
}
/// What is being done; once it has worked a tick draws itself.
struct Line: View {
    let words: String, face: Scene.Face
    var body: some View {
        HStack(spacing: 9) {
            switch face {
            case .working: EmptyView()
            case .done: Tick().transition(.blurReplace)
            case .failed: Image(systemName: "exclamationmark.circle.fill").font(.system(size: 14, weight: .semibold)).foregroundStyle(Color(red: 1, green: 0.52, blue: 0.46)).transition(.blurReplace)
            }
            Text(words).font(.system(size: 15, weight: .medium)).lineLimit(1).id(words).transition(.blurReplace)
        }.padding(.horizontal, 24).frame(minWidth: 92, maxWidth: Line.wide, minHeight: Line.tall).fixedSize()
    }
    static let tall = 48.0, wide = 480.0
}
struct Tick: View {
    @State private var shown = false
    var body: some View { Image(systemName: "checkmark").font(.system(size: 14, weight: .bold)).foregroundStyle(Color(red: 0.50, green: 0.98, blue: 0.74)).symbolEffect(.drawOn, isActive: !shown).task { try? await Task.sleep(for: .milliseconds(60)); shown = true } }
}
