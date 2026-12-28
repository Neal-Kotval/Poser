// Draws the moving pigeon for the app, with the same sticker edge as the still pictures.
// swiftc -Ounchecked docs/graphics/pigeon.swift -o /tmp/pigeon && /tmp/pigeon Poser/Pigeon
import AppKit
import CoreImage
import simd
import UniformTypeIdentifiers
typealias V = SIMD3<Float>
typealias F = (V) -> Float
let pale = V(0.52,0.66,1.0), blue = V(0.20,0.32,1.0), deep = V(0.09,0.13,0.50), sky = V(0.10,0.68,1.0), ice = V(0.80,0.87,1.0), ink = V(0.05,0.07,0.17), white = V(0.97,0.98,1.0)
func s(_ v: V) -> (V) -> V { { _ in v } }
func smin(_ a: Float, _ b: Float, _ k: Float) -> Float { let h = max(k - abs(a - b), 0) / k; return min(a, b) - h * h * k * 0.25 }
func ell(_ c: V, _ r: V) -> F { { p in let q = p - c, k0 = simd_length(q / r), k1 = simd_length(q / (r * r)); return k1 < 1e-6 ? -min(r.x, min(r.y, r.z)) : k0 * (k0 - 1) / k1 } }
func cap(_ a: V, _ b: V, _ r: Float, _ q: Float? = nil) -> F { { p in let pa = p - a, ba = b - a, h = max(0, min(1, simd_dot(pa, ba) / max(simd_dot(ba, ba), 1e-8))); return (simd_length(pa - ba * h) - (r + ((q ?? r) - r) * h)) * 0.9 } }
func box(_ c: V, _ b: V, _ r: Float) -> F { { p in let q = simd_abs(p - c) - b + r; return simd_length(simd_max(q, V(repeating: 0))) + min(max(q.x, max(q.y, q.z)), 0) - r } }
func cyl(_ c: V, _ r0: Float, _ r1: Float, _ h: Float, _ e: Float) -> F { { p in let q = p - c, t = max(0, min(1, (q.y + h) / (2 * h))), r = r0 + (r1 - r0) * t, d = SIMD2<Float>(simd_length(SIMD2(q.x, q.z)) - r + e, abs(q.y) - h + e); return (min(max(d.x, d.y), 0) + simd_length(simd_max(d, SIMD2(0, 0))) - e) * 0.85 } }
func tor(_ c: V, _ R: Float, _ r: Float) -> F { { p in let q = p - c; return simd_length(SIMD2(simd_length(SIMD2(q.x, q.y)) - R, q.z)) - r } }
func rot(_ f: @escaping F, _ c: V, z: Float = 0, x: Float = 0, y: Float = 0) -> F { let m = simd_float3x3(simd_quatf(angle: -z * .pi / 180, axis: V(0,0,1)) * simd_quatf(angle: -y * .pi / 180, axis: V(0,1,0)) * simd_quatf(angle: -x * .pi / 180, axis: V(1,0,0))); return { f(m * ($0 - c) + c) } }
func smax(_ a: Float, _ b: Float, _ k: Float) -> Float { -smin(-a, -b, k) }
func u(_ k: Float, _ f: F...) -> F { { p in var d: Float = 9; for g in f { d = d == 9 ? g(p) : smin(d, g(p), k) }; return d } }
func sub(_ a: @escaping F, _ b: @escaping F) -> F { { max(a($0), -b($0)) } }
func path(_ q: [V], _ r: Float, _ e: Float) -> F { { p in var d: Float = 9; let n = Float(q.count - 1); for i in 1..<q.count { d = min(d, cap(q[i-1], q[i], r + (e - r) * Float(i-1) / n, r + (e - r) * Float(i) / n)(p)) }; return d } }
func prism(_ t: [SIMD2<Float>], _ z: Float, _ r: Float) -> F { let wind: Float = ((t[1].x-t[0].x)*(t[2].y-t[0].y)-(t[1].y-t[0].y)*(t[2].x-t[0].x)) > 0 ? 1 : -1; return { p in var d: Float = -9; for i in 0..<t.count { let a = t[i], b = t[(i+1) % t.count], e = simd_normalize(b - a); d = max(d, simd_dot(SIMD2(p.x, p.y) - a, SIMD2(e.y, -e.x) * wind)) }; let w = SIMD2<Float>(d + r, abs(p.z) - z + r); return min(max(w.x, w.y), 0) + simd_length(simd_max(w, SIMD2(0,0))) - r } }
func arc(_ c: V, _ r: Float, _ a: Float, _ b: Float, _ n: Int = 14) -> [V] { (0...n).map { let t = (a + (b - a) * Float($0) / Float(n)) * .pi / 180; return c + V(cos(t), sin(t), 0) * r } }

struct Part { let d: F; let c: (V) -> V; var o = V(0,0,0); var r: Float = 9 }
let A = CommandLine.arguments
let out = URL(fileURLWithPath: A[1], isDirectory: true)
let N = 1300, fps: Float = 60, unit = CGFloat(236)
let canvas = CGSize(width: 3.4 * unit, height: 3.2 * unit), foot = CGPoint(x: 1.7 * unit, y: 0.4 * unit)
func track(_ k: [(Float, Float)], _ t: Float) -> Float {
    if t <= k[0].0 { return k[0].1 }
    for i in 1..<k.count where t <= k[i].0 {
        let u = (t - k[i-1].0) / max(k[i].0 - k[i-1].0, 1e-5), e = u * u * (3 - 2 * u)
        return k[i-1].1 + (k[i].1 - k[i-1].1) * e
    }
    return k.last!.1
}
let stand: [String: Float] = ["tilt": 12, "hx": 0.22, "hy": 0.44, "yaw": 0, "nod": 0, "w1": 202, "w2": 202, "px": 0.14, "py": -0.11, "pz": 0.42, "flap": 0,
    "eye": 1, "arc": 0, "lift": 0, "sit": 0, "tuck": 0, "cam": 0, "raise": 0, "flash": 0, "view": -40, "dx": 0, "dy": 0, "sx": 1, "sy": 1, "roll": 0, "noleg": 0]
let pose = stand.merging(["tilt": 26, "hx": 0.20, "hy": 0.50, "nod": 14, "w1": 128, "w2": 104, "px": -0.02, "py": 0, "pz": 0.40, "arc": 1, "lift": 1]) { $1 }
let nap = stand.merging(["hx": 0.22, "hy": 0.24, "nod": -10, "arc": -1, "sit": 1]) { $1 }
let tourist = stand.merging(["cam": 1, "view": -52]) { $1 }
func blink(_ s: Float...) -> [(Float, Float)] {
    var k: [(Float, Float)] = []
    for b in s { k.append((b, 1)); k.append((b + 0.07, 0.08)); k.append((b + 0.10, 0.08)); k.append((b + 0.20, 1)) }
    return k
}
struct Clip { let base: [String: Float]; let length: Float; let keys: [String: [(Float, Float)]] }
let clips: [String: Clip] = [
    "land": Clip(base: tourist, length: 1.6, keys: [
        "dy": [(0, 1.9), (0.22, 1.25), (0.45, 0.62), (0.62, 0.22), (0.72, 0), (3, 0)], "dx": [(0, -1.1), (0.40, -0.35), (0.72, 0)], "roll": [(0, 16), (0.45, 7), (0.72, 0), (0.86, -3), (1.02, 1), (1.15, 0)],
        "w1": [(0, 120), (0.10, 225), (0.20, 100), (0.30, 225), (0.40, 100), (0.50, 220), (0.60, 100), (0.72, 135), (0.92, 210), (1.05, 202)],
        "w2": [(0, 120), (0.10, 225), (0.20, 100), (0.30, 225), (0.40, 100), (0.50, 220), (0.60, 100), (0.72, 135), (0.92, 210), (1.05, 202)],
        "flap": [(0, 38), (0.64, 34), (0.92, 0)], "tuck": [(0, 1), (0.40, 1), (0.62, 0)],
        "sy": [(0.70, 1), (0.77, 0.80), (0.90, 1.08), (1.02, 0.97), (1.14, 1)], "sx": [(0.70, 1), (0.77, 1.13), (0.90, 0.95), (1.02, 1.02), (1.14, 1)],
        "nod": [(0, 8), (0.60, 4), (0.78, -12), (0.94, 5), (1.10, 0)], "eye": [(0.70, 1), (0.77, 0.08), (0.84, 0.08), (0.94, 1)]]),
    "idle": Clip(base: tourist, length: 3.6, keys: [
        "eye": blink(0.5, 0.78, 2.7), "nod": [(1.0, 0), (1.22, 13), (2.0, 13), (2.25, -2), (2.4, 0)], "yaw": [(1.0, 0), (1.22, 14), (2.0, 14), (2.25, 0)],
        "sy": [(0, 1), (0.9, 1.018), (1.8, 1), (2.7, 1.018), (3.6, 1)], "w1": [(2.85, 202), (2.95, 188), (3.05, 206), (3.15, 192), (3.3, 202)]]),
    "snap": Clip(base: tourist, length: 2.0, keys: [
        "raise": [(0.15, 0), (0.42, 1.06), (0.52, 1), (1.30, 1), (1.62, -0.04), (1.74, 0)], "w1": [(0.12, 202), (0.42, 348), (1.30, 348), (1.62, 198), (1.74, 202)],
        "py": [(0.12, -0.11), (0.42, 0.0), (1.30, 0.0), (1.62, -0.11)], "px": [(0.12, 0.14), (0.42, 0.30), (1.30, 0.30), (1.62, 0.14)],
        "tilt": [(0.1, 12), (0.42, 18), (1.30, 18), (1.62, 12)], "flash": [(0.86, 0), (0.90, 1), (0.98, 1), (1.12, 0)], "nod": [(0.86, 0), (0.93, -5), (1.10, 0)],
        "sy": [(0.05, 1), (0.16, 0.95), (0.36, 1.05), (0.50, 1), (0.86, 1), (0.93, 0.95), (1.08, 1.02), (1.18, 1), (1.62, 0.97), (1.76, 1)],
        "sx": [(0.05, 1), (0.16, 1.04), (0.36, 0.97), (0.50, 1), (0.86, 1), (0.93, 1.03), (1.08, 1), (1.62, 1.02), (1.76, 1)]]),
    "look": Clip(base: stand, length: 2.8, keys: [
        "yaw": [(0.35, 0), (0.62, 124), (0.72, 118), (1.70, 118), (1.97, -6), (2.08, 0)], "eye": [(0.40, 1), (0.47, 0.08), (0.52, 0.08), (0.60, 1), (1.15, 1), (1.22, 0.08), (1.25, 0.08), (1.35, 1), (1.76, 1), (1.83, 0.08), (1.88, 0.08), (1.96, 1)],
        "nod": [(0.35, 0), (0.62, 0), (0.9, 0), (1.05, 10), (1.45, 10), (1.6, 0), (2.2, 0), (2.35, 8), (2.6, 8), (2.8, 0)],
        "sy": [(0.35, 1), (0.45, 0.965), (0.62, 1.03), (0.74, 1), (1.70, 1), (1.80, 0.965), (1.97, 1.03), (2.08, 1)]]),
    "peck": Clip(base: stand, length: 2.4, keys: [
        "tilt": [(0.20, 12), (0.52, -14), (1.50, -14), (1.84, 14), (1.96, 12)], "hx": [(0.20, 0.22), (0.52, 0.52), (1.50, 0.52), (1.84, 0.22)],
        "hy": [(0.20, 0.44), (0.52, -0.28), (0.66, -0.28), (0.74, -0.40), (0.84, -0.26), (0.92, -0.40), (1.02, -0.28), (1.50, -0.28), (1.84, 0.46), (1.96, 0.44)],
        "nod": [(0.20, 0), (0.52, -50), (0.66, -50), (0.74, -58), (0.84, -48), (0.92, -58), (1.02, -50), (1.50, -50), (1.84, 4), (1.96, 0)],
        "w1": [(0.20, 202), (0.52, 176), (1.50, 176), (1.84, 202)], "w2": [(0.20, 202), (0.52, 176), (1.50, 176), (1.84, 202)], "px": [(0.20, 0.14), (0.52, 0.08), (1.50, 0.08), (1.84, 0.14)], "eye": blink(1.18, 2.05)]),
    "wave": Clip(base: pose, length: 1.6, keys: [
        "w1": [(0, 128), (0.20, 98), (0.40, 142), (0.60, 98), (0.80, 142), (1.0, 98), (1.25, 132), (1.6, 128)], "nod": [(0, 14), (0.4, 19), (0.8, 10), (1.2, 18), (1.6, 14)],
        "roll": [(0, 0), (0.4, 3), (0.8, -3), (1.2, 2), (1.6, 0)], "sy": [(0, 1), (0.2, 1.02), (0.4, 0.985), (0.6, 1.02), (0.8, 0.985), (1.0, 1.02), (1.3, 1)]]),
    "nap": Clip(base: nap, length: 2.4, keys: [
        "sy": [(0, 1), (1.2, 1.035), (2.4, 1)], "hy": [(0, 0.24), (1.2, 0.262), (2.4, 0.24)], "nod": [(0, -10), (1.2, -7), (2.4, -10)]]),
    "wake": Clip(base: nap, length: 1.4, keys: [
        "sy": [(0, 1), (0.10, 0.90), (0.26, 1.07), (0.4, 1)], "sx": [(0, 1), (0.10, 1.07), (0.26, 0.96), (0.4, 1)],
        "hy": [(0, 0.24), (0.26, 0.47), (0.4, 0.44)], "nod": [(0, -10), (0.26, 6), (0.4, 0)],
        "arc": [(0.06, -1), (0.07, 0)], "eye": [(0.06, 0.08), (0.22, 1.12), (0.4, 1), (0.7, 1), (0.77, 0.08), (0.8, 0.08), (0.9, 1)],
        "sit": [(0.02, 1), (0.26, 0)], "w1": [(0, 202), (0.20, 172), (0.40, 206), (0.55, 202)], "w2": [(0, 202), (0.20, 172), (0.40, 206), (0.55, 202)]])
]

func build(_ g: (String) -> Float) -> [Part] {
    var parts: [Part] = []
    func add(_ d: @escaping F, _ c: V) { parts.append(Part(d: d, c: s(c))) }
    let bc = V(-0.06,-0.20,0), tilt = g("tilt"), hd = V(g("hx"), g("hy"), 0), rad = Float.pi / 180
    let q = simd_quatf(angle: g("nod") * rad, axis: V(0,0,1)) * simd_quatf(angle: -g("yaw") * rad, axis: V(0,1,0))
    func H(_ v: V) -> V { hd + q.act(v) }
    let nk = simd_normalize(hd - bc), nd = simd_length(hd - bc)
    parts.append(Part(d: u(0.26, rot(ell(bc, V(0.60,0.50,0.49)), bc, z: tilt), ell(hd, V(0.37,0.36,0.36))), c: { p in
        let t = simd_dot(p - bc, nk) / nd; return t > 0.70 ? blue : t > 0.40 ? sky : pale }))
    let ta = (tilt + 180) * rad, tc = bc + V(cos(ta), sin(ta), 0) * 0.66
    add(rot(ell(tc, V(0.27,0.10,0.19)), tc, z: tilt), blue)
    for z in [Float(-1), 1] {
        let an = g(z > 0 ? "w1" : "w2"), pv = V(g("px"), g("py"), g("pz") * z), dv = V(cos(an * rad), sin(an * rad), 0), w = pv + dv * 0.32
        let fl = simd_quatf(angle: -g("flap") * z * rad, axis: dv.y >= 0 ? V(-1,0,0) : V(1,0,0)), fi = fl.inverse, wing = rot(ell(w, V(0.40,0.255,0.14)), w, z: an - 180)
        parts.append(Part(d: { wing(fi.act($0 - pv) + pv) }, c: { p in let t = simd_dot(fi.act(p - pv), dv); return t > 0.40 && t < 0.51 ? deep : blue }))
        let yaw = g("yaw"), show = z > 0 ? 1 - max(0, min(1, (yaw - 92) / 18)) : max(0, min(1, (yaw - 12) / 18))
        if show > 0.02 {
            if abs(g("arc")) > 0.5 || g("eye") < 0.22 { let sg: Float = g("arc") > 0.5 ? 1 : -1; add(path((0...10).map { let t = (20 + 14 * Float($0)) * rad; return H(simd_normalize(V(0.245 + 0.075 * cos(t), 0.05 + 0.075 * sin(t) * sg, 0.235 * z)) * 0.366) }, 0.026, 0.026), ink) }
            else {
                let e = max(0.3, g("eye")), c = V(0.245,0.06,0.235 * z), r = V(0.070, 0.082 * e, 0.070) * show, ball = ell(V(0,0,0), r), qi = q.inverse
                add({ ball(qi.act($0 - hd) - c) }, ink)
                if e > 0.6 { add(ell(H(V(0.290,0.06 + 0.035 * e,0.258 * z)), V(0.026,0.026,0.026) * show), white) }
            }
        }
        if g("noleg") > 0.5 { continue }
        let k = z > 0 ? g("lift") : 0, sit = g("sit"), tuck = g("tuck"), fx: Float = 0.02
        let down = V(fx + 0.02,-0.88,0.17 * z), up = V(0.44,-0.66,0.20), flat = V(0.06,-0.70,0.17 * z), tucked = V(-0.14,-0.76,0.17 * z)
        var f = down + (up - down) * k; f += (flat - f) * sit; f += (tucked - f) * tuck
        if k > 0.5 { add(path([V(0.08,-0.50,0.17), V(0.28,-0.58,0.19), f], 0.062, 0.062), sky) } else if sit < 0.9 { add(cap(V(fx,-0.58,0.17 * z), f, 0.062), sky) }
        let fc = f + V(0.07,0,0); add(rot(ell(fc, V(0.17,0.065,0.12)), fc, z: 38 * k - 34 * tuck), sky)
    }
    add(cap(H(V(0.33,-0.05,0)), H(V(0.45,-0.09,0)), 0.075, 0.035), deep)
    if g("cam") > 0.5 {
        let a = g("raise"), low = bc + V(0.60,0.02,0), high = H(V(0.47,0.07,0.17)), c = low + (high - low) * a + V(0.16,0,0) * (4 * a * (1 - a))
        add(u(0.04, box(c, V(0.13,0.17,0.25), 0.075), box(c + V(0,0.17,0), V(0.09,0.06,0.10), 0.04)), ice)
        let l = c + V(0.14,-0.01,0), fz = max(0, g("flash"))
        add(rot(cyl(l, 0.125, 0.125, 0.06, 0.03), l, z: 90), deep); add(ell(l + V(0.055,0,0), V(0.035,0.085,0.085)), sky + (white - sky) * fz); add(ell(l + V(0.085,0.03,0.03), V(0.015,0.022,0.022)), white)
        for g in [Float(-1), 1] { add(path([c + V(-0.02,0.12,0.22 * g), bc + V(0.50,0.24 + 0.06 * a,0.30 * g), bc + V(0.30,0.36,0.37 * g), bc + V(0.10,0.44,0.36 * g)], 0.030, 0.030), deep) }
    }
    let n = 30, h: Float = 3.2 / Float(n)
    return parts.map { part in
        var lo = V(9,9,9), hi = V(-9,-9,-9)
        for i in 0...n { for j in 0...n { for k in 0...n { let p = V(Float(i), Float(j), Float(k)) * h - 1.6; if part.d(p) < h { lo = simd_min(lo, p); hi = simd_max(hi, p) } } } }
        var b = part; if lo.x <= hi.x { b.o = (lo + hi) / 2; b.r = simd_length(hi - lo) / 2 + h * 0.5 }; return b
    }
}
let ext: Float = 1.42, light = simd_normalize(V(-0.5, 0.8, 0.75))
func draw(_ parts: [Part], _ yaw: Float) -> CGImage {
    func map(_ p: V) -> (Float, Int) { var d: Float = 9, k = 0; for i in 0..<parts.count { if simd_distance(p, parts[i].o) - parts[i].r > d { continue }; let e = parts[i].d(p); if e < d { d = e; k = i } }; return (d, k) }
    let R = simd_float3x3(simd_quatf(angle: -yaw * .pi / 180, axis: V(0,1,0)) * simd_quatf(angle: -7 * .pi / 180, axis: V(1,0,0)))
    var buf = [UInt8](repeating: 0, count: N * N * 4)
    buf.withUnsafeMutableBufferPointer { b in let o = b.baseAddress!
        DispatchQueue.concurrentPerform(iterations: N) { y in for x in 0..<N {
            let ox = (Float(x) / Float(N) * 2 - 1) * ext, oy = (1 - Float(y) / Float(N) * 2) * ext
            var z: Float = 2, k = -1
            for _ in 0..<130 { let (d, i) = map(R * V(ox, oy, z)); if d < 0.0012 { k = i; break }; z -= d * 0.85; if z < -2 { break } }
            guard k >= 0 else { continue }
            let q = R * V(ox, oy, z), e: Float = 0.003
            let g = V(map(q + V(e,0,0)).0 - map(q - V(e,0,0)).0, map(q + V(0,e,0)).0 - map(q - V(0,e,0)).0, map(q + V(0,0,e)).0 - map(q - V(0,0,e)).0)
            let n = R.transpose * simd_normalize(g), c = parts[k].c(q); var col: V
            do {
                let w0 = max(0, min(1, (simd_dot(n, light) + 0.35) / 1.05)), w = w0 * w0 * (3 - 2 * w0), h = simd_normalize(light + V(0,0,1))
                let ao = max(0.0, min(1, map(q + R * n * 0.12).0 / 0.12)), sh = c * V(0.70,0.70,0.86) + V(0.015,0.02,0.05)
                col = (sh + (c * 1.03 - sh) * w) * (0.84 + 0.16 * ao)
                let g0 = max(0, min(1, (simd_dot(n, h) - 0.90) / 0.10)); col += (V(repeating: 1) - col) * (g0 * g0 * 0.20)
                let rim = pow(1 - max(0, n.z), 3) * max(0, -simd_dot(n, V(light.x, light.y, 0))); col += (V(0.55,0.78,1.0) - col) * min(0.35, rim * 0.6)
            }
            let i = (y * N + x) * 4; for j in 0..<3 { o[i + j] = UInt8(max(0, min(1, col[j])) * 255) }; o[i + 3] = 255
        } } }
    let ctx = CGContext(data: &buf, width: N, height: N, bitsPerComponent: 8, bytesPerRow: N * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    return ctx.makeImage()!
}

let ci = CIContext(options: [.workingColorSpace: CGColorSpace(name: CGColorSpace.sRGB)!])
func sticker(_ image: CGImage, _ g: (String) -> Float) -> [UInt8] {
    let px = CGFloat(N) / CGFloat(2 * ext), k = unit / px, ground = CGFloat(N) / 2 - 0.90 * px + 0.18 * px * CGFloat(g("sit"))
    let move = CGAffineTransform(translationX: -CGFloat(N) / 2, y: -ground)
        .concatenating(CGAffineTransform(scaleX: k * CGFloat(g("sx")), y: k * CGFloat(g("sy"))))
        .concatenating(CGAffineTransform(rotationAngle: CGFloat(g("roll")) * .pi / 180))
        .concatenating(CGAffineTransform(translationX: foot.x, y: foot.y))
    let box = CGRect(origin: .zero, size: canvas)
    let bird = CIImage(cgImage: image).transformed(by: move, highQualityDownsample: true)
    let edge = bird.applyingGaussianBlur(sigma: 0.0465 * unit).applyingFilter("CIColorMatrix", parameters: [
        "inputRVector": CIVector(x: 0, y: 0, z: 0, w: 0), "inputGVector": CIVector(x: 0, y: 0, z: 0, w: 0), "inputBVector": CIVector(x: 0, y: 0, z: 0, w: 0),
        "inputAVector": CIVector(x: 0, y: 0, z: 0, w: 21.25), "inputBiasVector": CIVector(x: 1, y: 1, z: 1, w: -0.667)]).applyingFilter("CIColorClamp")
    let w = Int(canvas.width), h = Int(canvas.height)
    var bytes = [UInt8](repeating: 0, count: w * h * 4)
    ci.render(bird.composited(over: edge), toBitmap: &bytes, rowBytes: w * 4, bounds: box, format: .RGBA8, colorSpace: CGColorSpace(name: CGColorSpace.sRGB)!)
    return bytes
}
func bounds(_ frames: [[UInt8]]) -> CGRect {
    let w = Int(canvas.width), h = Int(canvas.height)
    var x0 = w, x1 = 0, y0 = h, y1 = 0
    for f in frames { for y in 0..<h { for x in 0..<w where f[(y * w + x) * 4 + 3] > 8 { x0 = min(x0, x); x1 = max(x1, x + 1); y0 = min(y0, y); y1 = max(y1, y + 1) } } }
    return CGRect(x: x0, y: y0, width: x1 - x0, height: y1 - y0)
}

struct Entry: Encodable { let box: [Double]; let frames: [Int]; let moves: [[Double]]? }
// The moment in each clip that matches the still picture the app shows in its place.
let rest: [String: Float] = ["land": 1.59, "peck": 0.6]
var book: [String: Entry] = [:]
for (name, c) in clips.sorted(by: { $0.key < $1.key }) where A.count < 3 || A[2] == name {
    func value(_ k: String, _ t: Float) -> Float { c.keys[k].map { track($0, t) } ?? c.base[k]! }
    func frame(_ t: Float) -> [UInt8] { sticker(draw(build { value($0, t) }, value("view", t))) { value($0, t) } }
    let times = (0..<Int((c.length * fps).rounded())).map { Float($0) / fps }
    let stand = bounds([frame(rest[name] ?? 0)])
    var kept: [[UInt8]] = [], order: [Int] = []
    for t in times { autoreleasepool {
        let f = frame(t)
        if let same = kept.firstIndex(of: f) { order.append(same) } else { order.append(kept.count); kept.append(f) }
    } }
    let box = bounds(kept), folder = out.appending(path: name)
    try! FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    for (i, var f) in kept.enumerated() {
        let whole = CGContext(data: &f, width: Int(canvas.width), height: Int(canvas.height), bitsPerComponent: 8, bytesPerRow: Int(canvas.width) * 4,
                              space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!.makeImage()!
        let data = NSMutableData()
        let to = CGImageDestinationCreateWithData(data, UTType.heic.identifier as CFString, 1, nil)!
        CGImageDestinationAddImage(to, whole.cropping(to: box)!, [kCGImageDestinationLossyCompressionQuality: 0.72] as CFDictionary)
        guard CGImageDestinationFinalize(to), data.length > 0 else { fatalError("Could not save \(name) frame \(i)") }
        try! data.write(to: folder.appending(path: "\(i).heic"))
    }
    let h = stand.height, moves = c.keys["dy"] == nil ? nil : times.map { [Double(value("dx", $0)) * unit / h, -Double(value("dy", $0)) * unit / h] }
    book[name] = Entry(box: [(box.minX - stand.minX) / h, (box.minY - stand.minY) / h, box.width / h, box.height / h, stand.width / h].map { Double($0) }, frames: order, moves: moves)
    print(name, "\(kept.count) of \(times.count) frames", box.size, "stand", stand.size)
}
let json = JSONEncoder(); json.outputFormatting = .sortedKeys
try! json.encode(book).write(to: out.appending(path: "pigeon.json"))
