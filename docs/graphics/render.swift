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
