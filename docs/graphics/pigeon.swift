// Draws the pigeon: the moving clips for the app, the still pictures that stand in for them, and the app icon.
// swiftc -Ounchecked docs/graphics/pigeon.swift -o /tmp/pigeon
// /tmp/pigeon clips Poser/Pigeon && /tmp/pigeon stills docs/graphics && /tmp/pigeon icon docs/app-icon
// The ones for sharing go straight to Assets.xcassets as pigeon-check, pigeon-blank, pigeon-down and pigeon-chick:
// /tmp/pigeon stills /tmp/art check blank down chick
import AppKit
import CoreImage
import simd
import UniformTypeIdentifiers
typealias V = SIMD3<Float>
typealias F = (V) -> Float
var pale = V(0.52,0.66,1.0), blue = V(0.20,0.32,1.0)
let deep = V(0.09,0.13,0.50), sky = V(0.10,0.68,1.0), ice = V(0.80,0.87,1.0), ink = V(0.05,0.07,0.17), white = V(0.97,0.98,1.0)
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
let mode = A[1], out = URL(fileURLWithPath: A[2], isDirectory: true)
let N = mode == "icon" ? 2400 : 1300, fps: Float = 60, unit = CGFloat(mode == "icon" ? 640 : mode == "stills" ? 330 : 236)
let canvas = mode == "icon" ? CGSize(width: 1024, height: 1024) : CGSize(width: 3.4 * unit, height: 3.2 * unit)
let foot = mode == "icon" ? CGPoint(x: 514, y: -190) : CGPoint(x: 1.7 * unit, y: 0.4 * unit)
func track(_ k: [(Float, Float)], _ t: Float) -> Float {
    if t <= k[0].0 { return k[0].1 }
    for i in 1..<k.count where t <= k[i].0 {
        let u = (t - k[i-1].0) / max(k[i].0 - k[i-1].0, 1e-5), e = u * u * (3 - 2 * u)
        return k[i-1].1 + (k[i].1 - k[i-1].1) * e
    }
    return k.last!.1
}
let stand: [String: Float] = ["tilt": 12, "hx": 0.12, "hy": 0.35, "yaw": 0, "nod": 0, "w1": 202, "w2": 202, "px": 0.12, "py": -0.12, "pz": 0.45, "flap": 0,
    "eye": 1, "arc": 0, "lift": 0, "sit": 0, "tuck": 0, "bare": 0, "down": 0, "raise": 0, "flash": 0, "view": -52, "dx": 0, "dy": 0, "sx": 1, "sy": 1, "roll": 0, "noleg": 0, "glass": 0, "print": 0, "chick": 0, "peer": 0]
let pose = stand.merging(["tilt": 26, "hx": 0.10, "hy": 0.40, "nod": 14, "w1": 128, "w2": 104, "px": -0.04, "py": -0.04, "pz": 0.44, "arc": 1, "lift": 1]) { $1 }
let nap = stand.merging(["hx": 0.12, "hy": 0.24, "nod": -10, "arc": -1, "sit": 1]) { $1 }
let pecking = stand.merging(["down": 1]) { $1 }
func blink(_ s: Float...) -> [(Float, Float)] {
    var k: [(Float, Float)] = []
    for b in s { k.append((b, 1)); k.append((b + 0.07, 0.08)); k.append((b + 0.10, 0.08)); k.append((b + 0.20, 1)) }
    return k
}
/// The two in a duo pose for the photo, so neither has a camera. The one on the right is pink.
func dress(_ name: String) { if name.hasPrefix("pink") { (pale, blue) = (V(1.0,0.72,0.84), V(1.0,0.36,0.61)) } else { (pale, blue) = (V(0.52,0.66,1.0), V(0.20,0.32,1.0)) } }
/// For the pages where sharing says no.
let sharing: [String: [String: Float]] = [
    "check": stand.merging(["bare": 1, "glass": 1, "tilt": 18, "hx": 0.16, "hy": 0.33, "nod": -4, "w1": 346, "px": 0.20, "py": -0.16, "pz": 0.50]) { $1 },
    "blank": stand.merging(["bare": 1, "print": 1, "tilt": 6, "hx": 0.12, "hy": 0.30, "nod": -24]) { $1 },
    "down": stand.merging(["down": 1, "tilt": 8, "hx": 0.14, "hy": 0.27, "nod": -20, "w1": 208, "w2": 208]) { $1 },
    "chick": stand.merging(["chick": 1, "tilt": 10, "hx": 0.05, "hy": 0.0, "px": 0.04, "py": -0.36, "pz": 0.34]) { $1 }]
struct Clip { let base: [String: Float]; let length: Float; let keys: [String: [(Float, Float)]] }
let solo: [String: Clip] = [
    "land": Clip(base: stand, length: 1.6, keys: [
        "dy": [(0, 1.9), (0.22, 1.25), (0.45, 0.62), (0.62, 0.22), (0.72, 0), (3, 0)], "dx": [(0, -1.1), (0.40, -0.35), (0.72, 0)], "roll": [(0, 16), (0.45, 7), (0.72, 0), (0.86, -3), (1.02, 1), (1.15, 0)],
        "w1": [(0, 120), (0.10, 225), (0.20, 100), (0.30, 225), (0.40, 100), (0.50, 220), (0.60, 100), (0.72, 135), (0.92, 210), (1.05, 202)],
        "w2": [(0, 120), (0.10, 225), (0.20, 100), (0.30, 225), (0.40, 100), (0.50, 220), (0.60, 100), (0.72, 135), (0.92, 210), (1.05, 202)],
        "flap": [(0, 38), (0.64, 34), (0.92, 0)], "tuck": [(0, 1), (0.40, 1), (0.62, 0)],
        "sy": [(0.70, 1), (0.77, 0.80), (0.90, 1.08), (1.02, 0.97), (1.14, 1)], "sx": [(0.70, 1), (0.77, 1.13), (0.90, 0.95), (1.02, 1.02), (1.14, 1)],
        "nod": [(0, 8), (0.60, 4), (0.78, -12), (0.94, 5), (1.10, 0)], "eye": [(0.70, 1), (0.77, 0.08), (0.84, 0.08), (0.94, 1)]]),
    "idle": Clip(base: stand, length: 3.6, keys: [
        "eye": blink(0.5, 0.78, 2.7), "nod": [(1.0, 0), (1.22, 13), (2.0, 13), (2.25, -2), (2.4, 0)], "yaw": [(1.0, 0), (1.22, 14), (2.0, 14), (2.25, 0)],
        "sy": [(0, 1), (0.9, 1.018), (1.8, 1), (2.7, 1.018), (3.6, 1)], "w1": [(2.85, 202), (2.95, 188), (3.05, 206), (3.15, 192), (3.3, 202)]]),
    "snap": Clip(base: stand, length: 2.0, keys: [
        "raise": [(0.15, 0), (0.42, 1.06), (0.52, 1), (1.30, 1), (1.62, -0.04), (1.74, 0)], "w1": [(0.12, 202), (0.42, 348), (1.30, 348), (1.62, 198), (1.74, 202)],
        "py": [(0.12, -0.12), (0.42, 0.0), (1.30, 0.0), (1.62, -0.12)], "px": [(0.12, 0.12), (0.42, 0.28), (1.30, 0.28), (1.62, 0.12)],
        "tilt": [(0.1, 12), (0.42, 18), (1.30, 18), (1.62, 12)], "flash": [(0.86, 0), (0.90, 1), (0.98, 1), (1.12, 0)], "nod": [(0.86, 0), (0.93, -5), (1.10, 0)],
        "sy": [(0.05, 1), (0.16, 0.95), (0.36, 1.05), (0.50, 1), (0.86, 1), (0.93, 0.95), (1.08, 1.02), (1.18, 1), (1.62, 0.97), (1.76, 1)],
        "sx": [(0.05, 1), (0.16, 1.04), (0.36, 0.97), (0.50, 1), (0.86, 1), (0.93, 1.03), (1.08, 1), (1.62, 1.02), (1.76, 1)]]),
    "look": Clip(base: stand, length: 2.8, keys: [
        "yaw": [(0.35, 0), (0.62, 124), (0.72, 118), (1.70, 118), (1.97, -6), (2.08, 0)], "eye": [(0.40, 1), (0.47, 0.08), (0.52, 0.08), (0.60, 1), (1.15, 1), (1.22, 0.08), (1.25, 0.08), (1.35, 1), (1.76, 1), (1.83, 0.08), (1.88, 0.08), (1.96, 1)],
        "nod": [(0.35, 0), (0.62, 0), (0.9, 0), (1.05, 10), (1.45, 10), (1.6, 0), (2.2, 0), (2.35, 8), (2.6, 8), (2.8, 0)],
        "sy": [(0.35, 1), (0.45, 0.965), (0.62, 1.03), (0.74, 1), (1.70, 1), (1.80, 0.965), (1.97, 1.03), (2.08, 1)]]),
    "peck": Clip(base: pecking, length: 2.4, keys: [
        "tilt": [(0.20, 12), (0.52, -14), (1.50, -14), (1.84, 14), (1.96, 12)], "hx": [(0.20, 0.12), (0.52, 0.50), (1.50, 0.50), (1.84, 0.12)],
        "hy": [(0.20, 0.35), (0.52, -0.22), (0.66, -0.22), (0.74, -0.34), (0.84, -0.20), (0.92, -0.34), (1.02, -0.22), (1.50, -0.22), (1.84, 0.37), (1.96, 0.35)],
        "nod": [(0.20, 0), (0.52, -50), (0.66, -50), (0.74, -58), (0.84, -48), (0.92, -58), (1.02, -50), (1.50, -50), (1.84, 4), (1.96, 0)],
        "w1": [(0.20, 202), (0.52, 176), (1.50, 176), (1.84, 202)], "w2": [(0.20, 202), (0.52, 176), (1.50, 176), (1.84, 202)], "px": [(0.20, 0.12), (0.52, 0.06), (1.50, 0.06), (1.84, 0.12)], "eye": blink(1.18, 2.05)]),
    "wave": Clip(base: pose, length: 1.6, keys: [
        "w1": [(0, 128), (0.20, 98), (0.40, 142), (0.60, 98), (0.80, 142), (1.0, 98), (1.25, 132), (1.6, 128)], "nod": [(0, 14), (0.4, 19), (0.8, 10), (1.2, 18), (1.6, 14)],
        "roll": [(0, 0), (0.4, 3), (0.8, -3), (1.2, 2), (1.6, 0)], "sy": [(0, 1), (0.2, 1.02), (0.4, 0.985), (0.6, 1.02), (0.8, 0.985), (1.0, 1.02), (1.3, 1)]]),
    "nap": Clip(base: nap, length: 2.4, keys: [
        "sy": [(0, 1), (1.2, 1.035), (2.4, 1)], "hy": [(0, 0.24), (1.2, 0.262), (2.4, 0.24)], "nod": [(0, -10), (1.2, -7), (2.4, -10)]]),
    "wake": Clip(base: nap, length: 1.4, keys: [
        "sy": [(0, 1), (0.10, 0.90), (0.26, 1.07), (0.4, 1)], "sx": [(0, 1), (0.10, 1.07), (0.26, 0.96), (0.4, 1)],
        "hy": [(0, 0.24), (0.26, 0.38), (0.4, 0.35)], "nod": [(0, -10), (0.26, 6), (0.4, 0)],
        "arc": [(0.06, -1), (0.07, 0)], "eye": [(0.06, 0.08), (0.22, 1.12), (0.4, 1), (0.7, 1), (0.77, 0.08), (0.8, 0.08), (0.9, 1)],
        "sit": [(0.02, 1), (0.26, 0)], "w1": [(0, 202), (0.20, 172), (0.40, 206), (0.55, 202)], "w2": [(0, 202), (0.20, 172), (0.40, 206), (0.55, 202)]]),
    "check": Clip(base: sharing["check"]!, length: 3.4, keys: [
        "peer": [(0.35, 0), (0.55, 0.07), (1.20, 0.07), (1.45, -0.07), (2.10, -0.07), (2.35, 0)], "eye": blink(0.36, 2.70),
        "tilt": [(0.35, 18), (0.65, 22), (2.05, 22), (2.40, 18)], "hx": [(0.35, 0.16), (0.65, 0.20), (2.05, 0.20), (2.40, 0.16)], "nod": [(0.35, -4), (0.65, -8), (2.05, -8), (2.40, -4)],
        "sy": [(0, 1), (0.40, 0.98), (0.65, 1), (2.05, 1), (2.22, 1.02), (2.45, 1)]]),
    "blank": Clip(base: sharing["blank"]!, length: 3.4, keys: [
        "nod": [(1.00, -24), (1.25, 8), (2.10, 8), (2.40, -26), (2.55, -24)], "hy": [(1.00, 0.30), (1.25, 0.35), (2.10, 0.35), (2.40, 0.30)], "eye": blink(0.45, 1.02, 1.60, 2.12),
        "tilt": [(1.00, 6), (1.25, 10), (2.10, 10), (2.40, 6)], "sy": [(0.90, 1), (1.03, 0.975), (1.25, 1.02), (1.40, 1), (2.10, 1), (2.40, 0.985), (2.55, 1)]]),
    "down": Clip(base: sharing["down"]!, length: 3.6, keys: [
        "sy": [(0.60, 1), (1.30, 1.03), (1.90, 0.97), (2.50, 1)], "hy": [(0.60, 0.27), (1.30, 0.30), (1.90, 0.24), (2.60, 0.27)], "nod": [(0.60, -20), (1.30, -14), (1.90, -27), (2.60, -20)],
        "w1": [(0.60, 208), (1.30, 200), (1.90, 213), (2.60, 208)], "w2": [(0.60, 208), (1.30, 200), (1.90, 213), (2.60, 208)], "eye": blink(0.30, 1.85, 3.00)]),
    "chick": Clip(base: sharing["chick"]!, length: 3.0, keys: [
        "dy": [(0.40, 0), (0.53, 0.13), (0.66, 0), (0.79, 0.08), (0.92, 0)], "eye": blink(1.50, 1.78),
        "w1": [(0.36, 202), (0.46, 150), (0.56, 215), (0.66, 150), (0.76, 215), (0.92, 202)], "w2": [(0.36, 202), (0.46, 150), (0.56, 215), (0.66, 150), (0.76, 215), (0.92, 202)],
        "sy": [(0.28, 1), (0.38, 0.93), (0.50, 1.05), (0.66, 0.94), (0.79, 1.03), (0.92, 0.96), (1.06, 1)], "nod": [(1.30, 0), (1.50, 12), (2.20, 12), (2.45, 0)]])
]
let proud: [String: Float] = ["bare": 1, "tilt": 20, "hx": 0.16, "hy": 0.37, "nod": 10, "arc": 1, "w1": 118, "w2": 104, "px": -0.02, "py": -0.03]
let duo: [String: Clip] = [
    "peck": Clip(base: pecking.merging(["bare": 1]) { $1 }, length: 3.2, keys: solo["peck"]!.keys),
    "land": Clip(base: stand.merging(["bare": 1]) { $1 }, length: 1.5, keys: solo["land"]!.keys),
    // From standing to the start of the cheer.
    "raise": Clip(base: stand.merging(["bare": 1]) { $1 }, length: 0.6, keys: [
        "w1": [(0, 202), (0.12, 216), (0.36, 104), (0.48, 122), (0.6, 118)], "w2": [(0, 202), (0.12, 216), (0.36, 92), (0.48, 108), (0.6, 104)],
        "tilt": [(0.10, 12), (0.38, 21), (0.6, 20)], "hx": [(0.10, 0.12), (0.38, 0.16)], "hy": [(0, 0.35), (0.12, 0.33), (0.36, 0.385), (0.6, 0.37)],
        "px": [(0.12, 0.12), (0.36, -0.02)], "py": [(0.12, -0.12), (0.36, -0.03)], "nod": [(0, 0), (0.12, -6), (0.38, 14), (0.6, 10)],
        "eye": [(0.08, 1), (0.16, 0.08)], "arc": [(0.20, 0), (0.22, 1)],
        "sy": [(0, 1), (0.12, 0.92), (0.34, 1.07), (0.47, 0.975), (0.6, 1)], "sx": [(0, 1), (0.12, 1.06), (0.34, 0.96), (0.47, 1.015), (0.6, 1)]]),
    "cheer": Clip(base: stand.merging(proud) { $1 }, length: 2.0, keys: [
        "w1": [(0, 118), (0.16, 94), (0.34, 140), (0.52, 94), (0.70, 140), (0.92, 114), (1.1, 118)], "w2": [(0, 104), (0.16, 82), (0.34, 124), (0.52, 82), (0.70, 124), (0.92, 100), (1.1, 104)],
        "roll": [(0, 0), (0.25, 3), (0.60, -3), (0.90, 1), (1.1, 0)], "nod": [(0, 10), (0.25, 16), (0.60, 6), (0.95, 12), (1.1, 10)],
        "sy": [(0, 1), (0.10, 0.965), (0.25, 1.035), (0.43, 0.965), (0.60, 1.035), (0.80, 0.985), (1.0, 1), (1.5, 1.018), (2.0, 1)],
        "sx": [(0, 1), (0.10, 1.025), (0.25, 0.98), (0.43, 1.025), (0.60, 0.98), (0.80, 1.01), (1.0, 1)]])
]
let clips = ["blue", "pink"].reduce(into: solo) { all, color in
    for (name, clip) in duo {
        // They loop side by side, so pink pecks a beat later or they look like a mirror.
        let late: Float = color == "pink" && name == "peck" ? 0.8 : 0
        all["\(color)-\(name)"] = Clip(base: clip.base, length: clip.length, keys: clip.keys.mapValues { $0.map { ($0.0 + late, $0.1) } })
    }
}

func build(_ g: (String) -> Float) -> [Part] {
    var parts: [Part] = []
    func add(_ d: @escaping F, _ c: V) { parts.append(Part(d: d, c: s(c))) }
    let small = g("chick") > 0.5
    let bc = small ? V(-0.02,-0.42,0) : V(-0.04,-0.22,0), size = small ? V(0.40,0.36,0.38) : V(0.56,0.52,0.52), tilt = g("tilt"), hd = V(g("hx"), g("hy"), 0), rad = Float.pi / 180
    let q = simd_quatf(angle: g("nod") * rad, axis: V(0,0,1)) * simd_quatf(angle: -g("yaw") * rad, axis: V(0,1,0))
    let nk = simd_normalize(hd - bc), nd = simd_length(hd - bc)
    let whole = u(0.32, rot(ell(bc, size), bc, z: tilt), ell(hd, V(0.42,0.41,0.41)))
    parts.append(Part(d: whole, c: { simd_dot($0 - bc, nk) / nd > 0.57 ? blue : pale }))
    func skin(_ way: V) -> V { let d = simd_normalize(q.act(way)); var t: Float = 1.2; for _ in 0..<60 { t -= whole(hd + d * t) * 0.8 }; return hd + d * t }
    let ta = (tilt + 180) * rad, tc = bc + V(cos(ta), sin(ta), 0) * (small ? 0.42 : 0.60)
    add(rot(ell(tc, V(0.15,0.06,0.10)), tc, z: tilt), blue)
    for z in [Float(-1), 1] {
        let an = g(z > 0 ? "w1" : "w2"), pv = V(g("px"), g("py"), g("pz") * z), dv = V(cos(an * rad), sin(an * rad), 0), w = pv + dv * (small ? 0.16 : 0.28)
        let fl = simd_quatf(angle: -g("flap") * z * rad, axis: dv.y >= 0 ? V(-1,0,0) : V(1,0,0)), fi = fl.inverse, wing = rot(ell(w, small ? V(0.21,0.15,0.09) : V(0.33,0.22,0.12)), w, z: an - 180)
        add({ wing(fi.act($0 - pv) + pv) }, blue)
        let yaw = g("yaw"), show = z > 0 ? 1 - max(0, min(1, (yaw - 92) / 18)) : max(0, min(1, (yaw - 12) / 18))
        if show > 0.02 {
            if abs(g("arc")) > 0.5 || g("eye") < 0.22 { let sg: Float = g("arc") > 0.5 ? 1 : -1; add(path((0...10).map { let t = (20 + 14 * Float($0)) * rad; return skin(V(0.245 + 0.085 * cos(t), 0.05 + 0.085 * sin(t) * sg, 0.235 * z)) }, 0.028, 0.028), ink) }
            else {
                let e = max(0.3, g("eye")), r = 0.095 * show, at = skin(V(0.245,0.07,0.235 * z)), n = simd_normalize(at - hd), side = simd_normalize(simd_cross(V(0,1,0), n)), up = simd_cross(n, side), m = at - n * r * 0.45
                func on(_ c: V, _ r: V) -> F { let b = ell(V(0,0,0), r); return { let v = $0 - c; return b(V(simd_dot(v, side), simd_dot(v, up), simd_dot(v, n))) } }
                add(on(m, V(1,1.18 * e,0.75) * r), ink)
                if e > 0.6 { add(on(m + n * r * 0.62 + up * r * 0.45 * e + q.act(V(r * 0.2,0,0)), V(0.34,0.34,0.25) * r), white) }
            }
        }
        let k = z > 0 ? g("lift") : 0, sit = g("sit"), tuck = g("tuck"), fx: Float = 0.04
        let down = V(fx,-0.84,0.18 * z), up = V(0.44,-0.66,0.20), flat = V(0.08,-0.72,0.18 * z), tucked = V(-0.12,-0.76,0.18 * z)
        var f = down + (up - down) * k; f += (flat - f) * sit; f += (tucked - f) * tuck
        if k > 0.5 { add(path([V(0.08,-0.52,0.17), V(0.28,-0.60,0.19), f], 0.062, 0.062), sky) } else if sit < 0.9 { add(cap(V(fx,-0.55,0.18 * z), f, 0.062), sky) }
        let fc = f + V(0.06,0,0); add(rot(ell(fc, V(0.16,0.065,0.12)), fc, z: 38 * k - 34 * tuck), sky)
    }
    let beak = skin(V(0.40,-0.05,0)); add(cap(beak - q.act(V(0.03,0,0)), beak + q.act(V(0.09,-0.03,0)), 0.075, 0.035), sky)
    if small { for (x, y) in [(Float(-0.10), Float(0.14)), (0.02, 0.17), (0.13, 0.12)] { let top = skin(V(x * 0.6, 0.41, 0)); add(cap(top - V(0,0.03,0), top + q.act(V(x, y, 0)), 0.045, 0.022), blue) } }
    // Straight at whoever is looking, so a lens or a print is never seen from its side.
    let out = V(0.788, 0.10, 0.616), right = simd_normalize(simd_cross(V(0,1,0), out)), high = simd_cross(out, right)
    func facing(_ c: V, _ f: @escaping F) -> F { { let v = $0 - c; return f(V(simd_dot(v, right), simd_dot(v, high), simd_dot(v, out))) } }
    if g("glass") > 0.5 {
        let o = V(0,0,0), c = hd + q.act(V(0.27,0.06,0.25)) + out * 0.20
        add(facing(c, ell(o, V(0.235,0.235,0.03))), ice)
        add(facing(c, tor(o, 0.235, 0.036)), deep)
        add(facing(c, ell(V(g("peer"),-0.01,0.03), V(0.125,0.15 * max(0.12, g("eye")),0.04))), ink)
        if g("eye") > 0.6 { add(facing(c, ell(V(g("peer") + 0.045,0.055,0.065), V(0.04,0.04,0.02))), white) }
        add(facing(c, cap(V(0.05,-0.26,0), V(0.10,-0.66,-0.12), 0.045, 0.055)), deep)
    }
    if g("print") > 0.5 {
        let c = V(0.80,-0.53,0.03)
        func leaning(_ f: @escaping F) -> F { facing(c, rot(f, V(0,0,0), z: -9)) }
        add(leaning(box(V(0,0,0), V(0.26,0.32,0.03), 0.025)), white)
        add(leaning(box(V(0,0.045,0.03), V(0.21,0.21,0.012), 0.01)), ice)
    }
    guard g("bare") < 0.5 else { return parts.map(bounded) }
    let a = g("raise"), onGround = g("down") > 0.5
    var x: Float = 1.2; while whole(V(x, bc.y + 0.05, 0)) > 0.002 { x -= whole(V(x, bc.y + 0.05, 0)) * 0.8 }
    let low = V(x + 0.09, bc.y + 0.05 - 0.20 * g("sit"), 0), lifted = hd + q.act(V(0.52,0.05,0.19)), c = onGround ? V(-0.62,-0.72,0.62) : low + (lifted - low) * a + V(0.16,0,0) * (4 * a * (1 - a))
    let turn: Float = onGround ? -34 : 0
    func body(_ v: V) -> V { c + simd_quatf(angle: turn * rad, axis: V(0,1,0)).act(v) }
    func hold(_ f: @escaping F) -> F { rot(f, c, y: turn) }
    add(hold(u(0.04, box(c, V(0.13,0.18,0.27), 0.08), box(c + V(0,0.18,0), V(0.09,0.06,0.10), 0.04))), ice)
    let l = c + V(0.14,-0.01,0), fz = max(0, g("flash"))
    add(hold(rot(cyl(l, 0.135, 0.135, 0.06, 0.03), l, z: 90)), deep); add(hold(ell(l + V(0.055,0,0), V(0.035,0.09,0.09))), sky + (white - sky) * fz); add(hold(ell(l + V(0.085,0.03,0.03), V(0.015,0.022,0.022))), white)
    if onGround { add(path([body(V(-0.02,0.10,0.26)), body(V(-0.01,0.03,0.34)), body(V(0.02,-0.07,0.39)), body(V(0.07,-0.14,0.42)), body(V(0.15,-0.165,0.42)), body(V(0.24,-0.165,0.37)), body(V(0.31,-0.165,0.28)), body(V(0.35,-0.165,0.16))], 0.026, 0.026), deep) }
    else { for g in [Float(-1), 1] {
        let from = c + V(-0.03,0.12,0.24 * g), to = V(-0.18, bc.y + 0.46, 0.34 * g)
        add(path((0...8).map { i in
            let t = Float(i) / 8; var p = from + (to - from) * t; p.z += g * 0.10 * sin(t * .pi)
            guard t > 0.12 else { return p }
            for _ in 0..<20 {
                let d = whole(p) - 0.012, h: Float = 0.004
                if abs(d) < 0.002 || (d > 0 && a > 0.05 && t < 0.6) { break }
                p -= simd_normalize(V(whole(p + V(h,0,0)) - whole(p - V(h,0,0)), whole(p + V(0,h,0)) - whole(p - V(0,h,0)), whole(p + V(0,0,h)) - whole(p - V(0,0,h)))) * d
            }
            return p
        }, 0.026, 0.026), deep)
    } }
    return parts.map(bounded)
}
func bounded(_ part: Part) -> Part {
    let n = 30, h: Float = 3.2 / Float(n)
    var lo = V(9,9,9), hi = V(-9,-9,-9)
    for i in 0...n { for j in 0...n { for k in 0...n { let p = V(Float(i), Float(j), Float(k)) * h - 1.6; if part.d(p) < h { lo = simd_min(lo, p); hi = simd_max(hi, p) } } } }
    var b = part; if lo.x <= hi.x { b.o = (lo + hi) / 2; b.r = simd_length(hi - lo) / 2 + h * 0.5 }; return b
}
let ext: Float = 1.42, light = simd_normalize(V(-0.5, 0.8, 0.75))
func draw(_ parts: [Part], _ yaw: Float, flat: Bool = false) -> CGImage {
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
            if flat { col = simd_dot(n, light) < 0.05 ? c * 0.8 : c }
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
    return ctx.makeImage()!
}

let ci = CIContext(options: [.workingColorSpace: CGColorSpace(name: CGColorSpace.sRGB)!])
func sticker(_ image: CGImage, edged: Bool = true, _ g: (String) -> Float) -> [UInt8] {
    let px = CGFloat(N) / CGFloat(2 * ext), k = unit / px, ground = CGFloat(N) / 2 - 0.86 * px + 0.12 * px * CGFloat(g("sit"))
    let move = CGAffineTransform(translationX: -CGFloat(N) / 2, y: -ground)
        .concatenating(CGAffineTransform(scaleX: k * CGFloat(g("sx")), y: k * CGFloat(g("sy"))))
        .concatenating(CGAffineTransform(rotationAngle: CGFloat(g("roll")) * .pi / 180))
        .concatenating(CGAffineTransform(translationX: foot.x, y: foot.y))
    let box = CGRect(origin: .zero, size: canvas)
    let bird = CIImage(cgImage: image).transformed(by: move, highQualityDownsample: true)
    let edge = bird.applyingGaussianBlur(sigma: 0.0465 * unit).applyingFilter("CIColorMatrix", parameters: [
        "inputRVector": CIVector(x: 0, y: 0, z: 0, w: 0), "inputGVector": CIVector(x: 0, y: 0, z: 0, w: 0), "inputBVector": CIVector(x: 0, y: 0, z: 0, w: 0),
        "inputAVector": CIVector(x: 0, y: 0, z: 0, w: mode == "icon" ? 85 : 21.25), "inputBiasVector": CIVector(x: 1, y: 1, z: 1, w: mode == "icon" ? -4.17 : -0.667)]).applyingFilter("CIColorClamp")
    let w = Int(canvas.width), h = Int(canvas.height)
    var bytes = [UInt8](repeating: 0, count: w * h * 4)
    ci.render(edged ? bird.composited(over: edge) : bird, toBitmap: &bytes, rowBytes: w * 4, bounds: box, format: .RGBA8, colorSpace: CGColorSpace(name: CGColorSpace.sRGB)!)
    return bytes
}
func bounds(_ frames: [[UInt8]]) -> CGRect {
    let w = Int(canvas.width), h = Int(canvas.height)
    var x0 = w, x1 = 0, y0 = h, y1 = 0
    for f in frames { for y in 0..<h { for x in 0..<w where f[(y * w + x) * 4 + 3] > 8 { x0 = min(x0, x); x1 = max(x1, x + 1); y0 = min(y0, y); y1 = max(y1, y + 1) } } }
    return CGRect(x: x0, y: y0, width: x1 - x0, height: y1 - y0)
}

func picture(_ bytes: [UInt8]) -> CGImage {
    var bytes = bytes
    return CGContext(data: &bytes, width: Int(canvas.width), height: Int(canvas.height), bitsPerComponent: 8, bytesPerRow: Int(canvas.width) * 4,
                     space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!.makeImage()!
}
func save(_ image: CGImage, _ name: String) { try! NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])!.write(to: out.appending(path: name + ".png")) }

// The moment in each clip that matches the still picture the app shows in its place.
let rest: [String: Float] = ["land": 1.59, "peck": 0.6]
func value(_ c: Clip, _ k: String, _ t: Float) -> Float { c.keys[k].map { track($0, t) } ?? c.base[k]! }

if mode == "stills" {
    // Name some of the sharing ones to draw only those.
    for (name, g) in sharing where A.count < 4 || A.dropFirst(3).contains(name) {
        dress("blue")
        let f = sticker(draw(build { g[$0]! }, g["view"]!)) { g[$0]! }
        save(picture(f).cropping(to: bounds([f]))!, name)
    }
    if A.count > 3 { exit(0) }
    for (name, clip) in ["tourist": "idle", "back": "look", "peck": "peck", "pose": "wave", "nap": "nap"] {
        let c = clips[clip]!, t = name == "back" ? 1 : rest[clip] ?? 0, f = sticker(draw(build { value(c, $0, t) }, value(c, "view", t))) { value(c, $0, t) }
        save(picture(f).cropping(to: bounds([f]))!, name)
    }
    let looks = ["": stand.merging(["bare": 1, "tilt": 16, "hx": 0.17, "nod": 6]) { $1 }, "-wing": stand.merging(proud) { $1 }, "-wave": pose.merging(["bare": 1]) { $1 },
                 "-peck": pecking.merging(["bare": 1, "tilt": -14, "hx": 0.50, "hy": -0.26, "nod": -52, "w1": 176, "w2": 176, "px": 0.06]) { $1 }]
    for color in ["blue", "pink"] { for (name, g) in looks {
        dress(color)
        let f = sticker(draw(build { g[$0]! }, g["view"]!)) { g[$0]! }
        save(picture(f).cropping(to: bounds([f]))!, color + name)
    } }
    exit(0)
}
if mode == "icon" {
    let get: (String) -> Float = { stand[$0]! }, parts = build(get), all = CGRect(origin: .zero, size: canvas)
    let art = picture(sticker(draw(parts, stand["view"]!), get))
    let flat = CIImage(cgImage: picture(sticker(draw(parts, stand["view"]!, flat: true), edged: false, get))).applyingFilter("CIPhotoEffectMono")
    func icon(_ name: String, _ top: V?, _ bottom: V?, _ image: CGImage, shadow: Bool) {
        let space = CGColorSpace(name: CGColorSpace.sRGB)!
        let ctx = CGContext(data: nil, width: 1024, height: 1024, bitsPerComponent: 8, bytesPerRow: 0, space: space, bitmapInfo: top == nil ? CGImageAlphaInfo.premultipliedLast.rawValue : CGImageAlphaInfo.noneSkipLast.rawValue)!
        if let top, let bottom {
            let colors = [top, bottom].map { CGColor(srgbRed: CGFloat($0.x), green: CGFloat($0.y), blue: CGFloat($0.z), alpha: 1) } as CFArray
            ctx.drawLinearGradient(CGGradient(colorsSpace: space, colors: colors, locations: nil)!, start: CGPoint(x: 0, y: 1024), end: .zero, options: [])
        }
        if shadow { ctx.setShadow(offset: CGSize(width: 0, height: -8), blur: 24, color: CGColor(srgbRed: 0.05, green: 0.07, blue: 0.17, alpha: 0.28)) }
        ctx.draw(image, in: all); save(ctx.makeImage()!, name)
    }
    icon("icon-foreground", nil, nil, art, shadow: false)
    icon("icon-light", V(0.122,0.714,1.000), V(0.122,0.714,1.000), art, shadow: true)
    icon("icon-dark", V(0.114,0.145,0.302), V(0.063,0.078,0.169), art, shadow: true)
    icon("icon-tinted", V(0.000,0.000,0.000), V(0.000,0.000,0.000), ci.createCGImage(flat, from: all)!, shadow: false)
    exit(0)
}

struct Entry: Codable { let box: [Double]; let frames: [Int]; let moves: [[Double]]? }
var book: [String: Entry] = [:]
// Draws only the clips named after the folder, if any are, and keeps the others in pigeon.json.
let wanted = A.dropFirst(3)
if !wanted.isEmpty, let old = try? Data(contentsOf: out.appending(path: "pigeon.json")) { book = try! JSONDecoder().decode([String: Entry].self, from: old) }
for (name, c) in clips.sorted(by: { $0.key < $1.key }) where wanted.isEmpty || wanted.contains(name) {
    dress(name)
    func value(_ k: String, _ t: Float) -> Float { c.keys[k].map { track($0, t) } ?? c.base[k]! }
    func frame(_ t: Float) -> [UInt8] { sticker(draw(build { value($0, t) }, value("view", t))) { value($0, t) } }
    let times = (0..<Int((c.length * fps).rounded())).map { Float($0) / fps }
    // The duo's clips follow each other, so all of them are measured by the same standing bird.
    let stand = duo.keys.contains { name.hasSuffix("-" + $0) } ? bounds([{ let g = duo["land"]!.base; return sticker(draw(build { g[$0]! }, g["view"]!)) { g[$0]! } }()]) : bounds([frame(rest[name] ?? 0)])
    var kept: [[UInt8]] = [], order: [Int] = []
    for t in times { autoreleasepool {
        let f = frame(t)
        if let same = kept.firstIndex(of: f) { order.append(same) } else { order.append(kept.count); kept.append(f) }
    } }
    let box = bounds(kept), folder = out.appending(path: name)
    try! FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    for (i, f) in kept.enumerated() {
        let data = NSMutableData()
        let to = CGImageDestinationCreateWithData(data, UTType.heic.identifier as CFString, 1, nil)!
        CGImageDestinationAddImage(to, picture(f).cropping(to: box)!, [kCGImageDestinationLossyCompressionQuality: 0.72] as CFDictionary)
        guard CGImageDestinationFinalize(to), data.length > 0 else { fatalError("Could not save \(name) frame \(i)") }
        try! data.write(to: folder.appending(path: "\(i).heic"))
    }
    let h = stand.height, moves = c.keys["dy"] == nil ? nil : times.map { [Double(value("dx", $0)) * unit / h, -Double(value("dy", $0)) * unit / h] }
    book[name] = Entry(box: [(box.minX - stand.minX) / h, (box.minY - stand.minY) / h, box.width / h, box.height / h, stand.width / h].map { Double($0) }, frames: order, moves: moves)
    print(name, "\(kept.count) of \(times.count) frames", box.size, "stand", stand.size)
}
let json = JSONEncoder(); json.outputFormatting = .sortedKeys
try! json.encode(book).write(to: out.appending(path: "pigeon.json"))
