import AppKit
import simd
typealias V = SIMD3<Float>
typealias F = (V) -> Float
struct Part { let d: F; let c: (V) -> V }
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

func ev(_ k: String, _ d: Float) -> Float { ProcessInfo.processInfo.environment[k].flatMap(Float.init) ?? d }
let acc = ProcessInfo.processInfo.environment["ACC"] ?? ""
var parts: [Part] = [], yaw: Float = 0, pitch: Float = 0, roll: Float = 0
func add(_ d: @escaping F, _ c: V) { parts.append(Part(d: d, c: s(c))) }
let A = CommandLine.arguments, name = A[1], flat = A[3] == "flat"
switch name {
case "cup":
    pitch = 30; yaw = -20
    add(cyl(V(0,-0.50,0), 0.66, 0.90, 0.085, 0.08), sky)
    add(u(0.10, sub(cyl(V(0,0.02,0), 0.50, 0.66, 0.47, 0.13), cyl(V(0,0.32,0), 0.44, 0.52, 0.32, 0.06)), rot(tor(V(0.70,0.04,0), 0.20, 0.105), V(0.70,0.04,0), z: -10)), blue)
    parts.append(Part(d: cyl(V(0,0.24,0), 0.5, 0.55, 0.06, 0.02), c: { p in
        let q = SIMD2(p.x, -p.z + 0.05) * 2.9, a = q.x * q.x + q.y * q.y - 0.72
        return a * a * a - q.x * q.x * q.y * q.y * q.y < 0 ? white : pale }))
case "umbrella":
    pitch = -12; yaw = 10; roll = 16
    let c = V(0,-0.16,0)
    parts.append(Part(d: { p in let q = p - c, an = atan2(q.z, q.x), sc = 0.13 * abs(sin(an * 3)); let sh = abs(simd_length(q * V(1,1.02,1)) - 0.94) - 0.055, ct = -(q.y - 0.05 - sc); return (smax(sh, ct, 0.07)) * 0.7 }, c: { p in Int(floor((atan2(p.z, p.x) + .pi) / (.pi / 3))) % 2 == 0 ? blue : ice }))
    add(ell(V(0,0.84,0), V(0.09,0.09,0.09)), sky); add(cap(V(0,0.7,0), V(0,-0.72,0), 0.055), sky)
    add(path(arc(V(0.17,-0.72,0), 0.17, 180, 360), 0.075, 0.075), sky)
case "light":
    pitch = 8; yaw = -30
    add(box(V(0,0.30,0), V(0.37,0.70,0.28), 0.20), blue); add(cap(V(0,-0.4,0), V(0,-0.92,0), 0.10), deep); add(cyl(V(0,-0.96,0), 0.34, 0.26, 0.08, 0.07), deep)
    for (i, y) in [Float(0.72), 0.30, -0.12].enumerated() {
        add(ell(V(0,y,0.26), V(0.165,0.165,0.09)), i == 2 ? V(0.45,0.92,1.0) : ice)
        add({ p in let q = p - V(0,y,0.36), d = abs(simd_length(SIMD2(q.x, q.y)) - 0.205) - 0.035; return smax(smax(d, abs(q.z) - 0.15, 0.04), -(q.y - 0.05) , 0.04) }, sky) }
case "taxi":
    pitch = 12; yaw = -32
    add(u(0.10, box(V(0,-0.16,0), V(0.94,0.29,0.46), 0.22), box(V(-0.06,0.20,0), V(0.54,0.36,0.40), 0.22)), blue)
    add(box(V(-0.06,0.27,0), V(0.43,0.165,0.425), 0.09), ice); add(box(V(-0.06,0.27,0), V(0.565,0.165,0.31), 0.09), ice)
    add(box(V(-0.04,0.24,0), V(0.05,0.24,0.445), 0.03), blue)
    add(box(V(-0.06,0.64,0), V(0.19,0.10,0.12), 0.07), sky)
    for z in [Float(-1), 1] {
        for x in [Float(-0.52), 0.54] { let w = V(x,-0.42,0.37 * z); add(rot(cyl(w, 0.235, 0.235, 0.12, 0.08), w, x: 90), deep); let h = w + V(0,0,0.11 * z); add(rot(cyl(h, 0.105, 0.105, 0.035, 0.03), h, x: 90), ice) }
        add(ell(V(0.915,-0.10,0.27 * z), V(0.06,0.095,0.095)), white) }
    add(box(V(0.93,-0.31,0), V(0.05,0.06,0.36), 0.05), sky)
    for i in 0..<7 { add(box(V(-0.60 + 0.2 * Float(i), -0.09 + (i % 2 == 0 ? 0.035 : -0.035), 0.452), V(0.10,0.036,0.018), 0.012), sky) }
case "steps":
    pitch = 26; yaw = -36
    for i in 0..<3 { let h = 0.24 * Float(i + 1); add(box(V(0, -0.66 + h, 0.46 - 0.44 * Float(i)), V(0.62, h, 0.235), 0.10), [ice, sky, blue][i]) }
case "flower":
    pitch = 4; yaw = -14; roll = -8
    let k = V(0,0.36,0)
    var petals: [F] = []; for i in 0..<6 { let t = Float(i) / 6 * 2 * .pi + 0.26, c = k + V(cos(t), sin(t), 0) * 0.35; petals.append(rot(ell(c, V(0.27,0.225,0.15)), c, z: t * 180 / .pi)) }
    add({ p in var d: Float = 9; for g in petals { d = d == 9 ? g(p) : smin(d, g(p), 0.05) }; return d }, blue)
    add(ell(k + V(0,0,0.09), V(0.24,0.24,0.15)), ice)
    add(path([V(0,0.2,-0.08), V(0.03,-0.2,-0.08), V(0.0,-0.5,-0.06), V(-0.04,-0.92,0)], 0.075, 0.075), sky)
    add(rot(ell(V(0.24,-0.52,0), V(0.27,0.135,0.08)), V(0.24,-0.52,0), z: 36), sky); add(rot(ell(V(-0.25,-0.66,0), V(0.25,0.13,0.08)), V(-0.25,-0.66,0), z: 145), sky)
case "boat":
    pitch = 10; yaw = -24; roll = 5
    add({ p in let b = ell(V(0,-0.34,0), V(0.88,0.56,0.42))(p); return smax(b, p.y + 0.34, 0.10) }, blue)
    add({ p in let b = ell(V(0,-0.34,0), V(0.93,0.60,0.46))(p); return smax(b, abs(p.y + 0.38) - 0.085, 0.07) }, ice)
    add(cap(V(0,-0.4,0), V(0,0.92,0), 0.06), deep)
    add(prism([SIMD2(0.11,-0.16), SIMD2(0.11,0.90), SIMD2(0.80,-0.16)], 0.12, 0.11), pale); add(prism([SIMD2(-0.11,-0.16), SIMD2(-0.66,-0.16), SIMD2(-0.11,0.66)], 0.12, 0.11), sky)
case "camera":
    pitch = 10; yaw = -26
    add(u(0.06, box(V(0,-0.08,0), V(0.86,0.56,0.32), 0.20), box(V(0,0.44,0), V(0.30,0.16,0.22), 0.10)), blue)
    add(box(V(-0.56,0.50,0), V(0.13,0.08,0.13), 0.06), sky)
    add(rot(cyl(V(0,-0.08,0.36), 0.42, 0.42, 0.13, 0.08), V(0,-0.08,0.36), x: 90), ice); add(ell(V(0,-0.08,0.48), V(0.29,0.29,0.10)), deep); add(ell(V(-0.09,0.02,0.565), V(0.07,0.07,0.03)), white)
    add(ell(V(0.60,0.24,0.31), V(0.085,0.085,0.05)), ice)
case "pigeon", "pose", "peck", "back", "nap":
    pitch = ev("PITCH", 7); yaw = ev("YAW", -40)
    let pk = name == "peck", po = name == "pose", bk = name == "back", np = name == "nap"
    let bc = V(-0.06,-0.20,0), tilt: Float = pk ? -14 : po ? 26 : 12
    let hd = pk ? V(0.52,-0.28,0) : po ? V(0.20,0.50,0) : np ? V(0.22,0.24,0) : V(0.22,0.44,0)
    let hy: Float = bk ? 118 : 0, hz: Float = pk ? -50 : po ? 14 : np ? -10 : 0
    let q = simd_quatf(angle: hz * .pi / 180, axis: V(0,0,1)) * simd_quatf(angle: -hy * .pi / 180, axis: V(0,1,0))
    func H(_ v: V) -> V { hd + q.act(v) }
    let nk = simd_normalize(hd - bc), nd = simd_length(hd - bc)
    parts.append(Part(d: u(0.26, rot(ell(bc, V(0.60,0.50,0.49)), bc, z: tilt), ell(hd, V(0.37,0.36,0.36))), c: { p in
        let t = simd_dot(p - bc, nk) / nd; return t > 0.70 ? blue : t > 0.40 ? sky : pale }))
    let ta = (tilt + 180) * Float.pi / 180, tc = bc + V(cos(ta), sin(ta), 0) * 0.66; add(rot(ell(tc, V(0.27,0.10,0.19)), tc, z: tilt), blue)
    for z in [Float(-1), 1] {
        let an: Float = po ? (z > 0 ? 128 : 104) : 190 + tilt, pv = po ? V(-0.02,0.0,0.40 * z) : bc + V(pk ? 0.14 : 0.20,0.09,0.42 * z), dv = V(cos(an * .pi / 180), sin(an * .pi / 180), 0), w = pv + dv * 0.32
        parts.append(Part(d: rot(ell(w, V(0.40,0.255,0.14)), w, z: an - 180), c: { p in let t = simd_dot(p - pv, dv); return t > 0.40 && t < 0.51 ? deep : blue }))
        if ev("BOTH", 0) == 0 && z != (bk ? -1 : 1) { } else if po || np { let sg: Float = po ? 1 : -1; add(path((0...10).map { let t = (20 + 14 * Float($0)) * .pi / 180; return H(simd_normalize(V(0.245 + 0.075 * cos(t), 0.05 + 0.075 * sin(t) * sg, 0.235 * z * (1 - 0.0 * t))) * 0.366) }, 0.026, 0.026), ink) }
        else if acc == "lens" || acc == "shades" { }
        else { add(ell(H(V(0.245,0.06,0.235 * z)), V(0.070,0.082,0.070)), ink); add(ell(H(V(0.290,0.095,0.258 * z)), V(0.026,0.026,0.026)), white) }
        let lift = po && z > 0, fx: Float = 0.02, top = V(fx,-0.58,0.17 * z), f = np ? V(0.06,-0.70,0.17 * z) : lift ? V(0.44,-0.66,0.20) : V(fx + 0.02,-0.88,0.17 * z)
        if lift { add(path([V(0.08,-0.50,0.17), V(0.28,-0.58,0.19), f], 0.062, 0.062), sky) } else if !np { add(cap(top, f, 0.062), sky) }
        let fc = f + V(0.07, 0, 0); add(rot(ell(fc, V(0.17,0.065,0.12)), fc, z: lift ? 38 : 0), sky) }
    add(cap(H(V(0.33,-0.05,0)), H(V(0.45,-0.09,0)), 0.075, 0.035), deep)
    func disc(_ a: Float, _ y: Float, _ R: Float, _ r: V) -> F { let t = a * .pi / 180, n = V(cos(t), 0, sin(t)), k = V(-sin(t), 0, cos(t)), c = n * R + V(0, y, 0), e = ell(V(0,0,0), r); return { p in let v = q.inverse.act(p - hd) - c; return e(V(simd_dot(v, n), v.y, simd_dot(v, k))) } }
    if acc == "lens" { for (R, w, d, c) in [(Float(0.335), Float(0.175), Float(0.07), white), (0.365, 0.138, 0.06, deep), (0.392, 0.092, 0.045, sky), (0.412, 0.050, 0.035, ink)] { add(disc(50, 0.07, R, V(d, w, w)), c) }
        add(disc(43, 0.125, 0.435, V(0.022, 0.030, 0.030)), white) }
    if acc == "shades" {
        for g in [Float(-1), 1] { add(disc(40 * g, 0.07, 0.355, V(0.055, 0.125, 0.165)), ink); add(disc(33 * g, 0.115, 0.405, V(0.014, 0.022, 0.050)), white) }
        add(cap(H(V(0.36,0.09,-0.09)), H(V(0.36,0.09,0.09)), 0.030), ink)
        for g in [Float(-1), 1] { add(path((0...6).map { let t = (62 + 11 * Float($0)) * .pi / 180; return H(V(0.372 * cos(t), 0.10, 0.372 * sin(t) * g)) }, 0.028, 0.028), ink) } }
    if acc == "tourist" { let c = bc + V(0.60,0.02,0)
        add(u(0.04, box(c, V(0.13,0.17,0.25), 0.075), box(c + V(0,0.17,0), V(0.09,0.06,0.10), 0.04)), ice)
        let l = c + V(0.14,-0.01,0); add(rot(cyl(l, 0.125, 0.125, 0.06, 0.03), l, z: 90), deep); add(ell(l + V(0.055,0,0), V(0.035,0.085,0.085)), sky); add(ell(l + V(0.085,0.03,0.03), V(0.015,0.022,0.022)), white)
        for g in [Float(-1), 1] { add(path([c + V(-0.02,0.12,0.22 * g), bc + V(0.50,0.24,0.30 * g), bc + V(0.30,0.36,0.37 * g), bc + V(0.10,0.44,0.36 * g)], 0.030, 0.030), deep) } }
default: fatalError()
}
func map(_ p: V) -> (Float, Int) { var d: Float = 9, k = 0; for (i, q) in parts.enumerated() { let e = q.d(p); if e < d { d = e; k = i } }; return (d, k) }
let R = simd_float3x3(simd_quatf(angle: -yaw * .pi / 180, axis: V(0,1,0)) * simd_quatf(angle: -pitch * .pi / 180, axis: V(1,0,0)) * simd_quatf(angle: -roll * .pi / 180, axis: V(0,0,1)))
let N = Int(ev("N", 1200)), ext = ev("EXT", 1.42), cx = ev("CX", 0), cy = ev("CY", 0)
var buf = [UInt8](repeating: 0, count: N * N * 4)
let light = simd_normalize(V(-0.5, 0.8, 0.75))
buf.withUnsafeMutableBufferPointer { b in let o = b.baseAddress!
    DispatchQueue.concurrentPerform(iterations: N) { y in for x in 0..<N {
        let ox = (Float(x) / Float(N) * 2 - 1) * ext + cx, oy = (1 - Float(y) / Float(N) * 2) * ext + cy
        var z: Float = 2, k = -1
        for _ in 0..<130 { let (d, i) = map(R * V(ox, oy, z)); if d < 0.0012 { k = i; break }; z -= d * 0.85; if z < -2 { break } }
        guard k >= 0 else { continue }
        let q = R * V(ox, oy, z), e: Float = 0.003
        let g = V(map(q + V(e,0,0)).0 - map(q - V(e,0,0)).0, map(q + V(0,e,0)).0 - map(q - V(0,e,0)).0, map(q + V(0,0,e)).0 - map(q - V(0,0,e)).0)
        let n = R.transpose * simd_normalize(g), c = parts[k].c(q); var col: V
        if flat { col = simd_dot(n, light) < 0.05 ? c * V(0.80,0.82,0.90) : c }
        else {
            let w0 = max(0, min(1, (simd_dot(n, light) + 0.35) / 1.05)), w = w0 * w0 * (3 - 2 * w0), h = simd_normalize(light + V(0,0,1))
            let ao = max(0.0, min(1, map(q + R * n * 0.12).0 / 0.12)), sh = c * V(0.70,0.70,0.86) + V(0.015,0.02,0.05)
            col = (sh + (c * 1.03 - sh) * w) * (0.84 + 0.16 * ao)
            let g0 = max(0, min(1, (simd_dot(n, h) - 0.90) / 0.10)); col += (V(repeating: 1) - col) * (g0 * g0 * 0.20)
            let rim = pow(1 - max(0, n.z), 3) * max(0, -simd_dot(n, V(light.x, light.y, 0))); col += (V(0.55,0.78,1.0) - col) * min(0.35, rim * 0.6)
        }
        let i = (y * N + x) * 4; for j in 0..<3 { o[i + j] = UInt8(max(0, min(1, col[j])) * 255) }; o[i + 3] = 255
    } } }
let ctx = CGContext(data: &buf, width: N, height: N, bitsPerComponent: 8, bytesPerRow: N * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
try NSBitmapImageRep(cgImage: ctx.makeImage()!).representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: A[2]))
