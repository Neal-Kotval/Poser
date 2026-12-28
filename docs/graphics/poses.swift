// Draws the pigeon acting out each pose for Browse by pose, using the bird in pigeon.swift.
// (sed '/^let ci = /,$d' docs/graphics/pigeon.swift; cat docs/graphics/poses.swift) > /tmp/poses.swift
// swiftc -Ounchecked /tmp/poses.swift -o /tmp/poses && /tmp/poses Poser/Assets.xcassets
func part(_ d: @escaping F, _ c: V) -> Part { Part(d: d, c: s(c), o: V(0,0,0), r: 0) }
func leg(_ q: [V], _ toe: Float = 0) -> [Part] {
    let f = q.last! + V(0.07,0,0)
    return [part(path(q, 0.062, 0.062), sky), part(rot(ell(f, V(0.17,0.065,0.12)), f, z: toe), sky)]
}
func fit(_ p: Part) -> Part {
    let n = 34, h: Float = 3.2 / Float(n); var lo = V(9,9,9), hi = V(-9,-9,-9)
    for i in 0...n { for j in 0...n { for k in 0...n { let q = V(Float(i), Float(j), Float(k)) * h - 1.6; if p.d(q) < h { lo = simd_min(lo, q); hi = simd_max(hi, q) } } } }
    var b = p; b.o = (lo + hi) / 2; b.r = simd_length(hi - lo) / 2 + h * 0.6; return b
}
func turn(_ parts: [Part], _ c: V, x: Float = 0, z: Float = 0) -> [Part] {
    let m = simd_float3x3(simd_quatf(angle: -z * .pi / 180, axis: V(0,0,1)) * simd_quatf(angle: -x * .pi / 180, axis: V(1,0,0)))
    return parts.map { p in Part(d: { p.d(m * ($0 - c) + c) }, c: { p.c(m * ($0 - c) + c) }) }
}
func bird(_ o: [String: Float]) -> [Part] { let v = stand.merging(o) { $1 }; return build { v[$0]! } }
let paper = V(0.93,0.95,1.0)
func cup(_ c: V, _ k: Float) -> [Part] {
    [part(cyl(c, 0.115 * k, 0.155 * k, 0.20 * k, 0.03), paper), part(cyl(c + V(0,-0.01,0) * k, 0.137 * k, 0.153 * k, 0.085 * k, 0.015), sky),
     part(cyl(c + V(0,0.215,0) * k, 0.172 * k, 0.155 * k, 0.035 * k, 0.02), deep)]
}
let ground = V(0,-0.94,0)
func worn(_ o: [String: Float], _ parts: [Part]) -> [Part] {
    let v = stand.merging(o) { $1 }, rad = Float.pi / 180, hd = V(v["hx"]!, v["hy"]!, 0)
    let q = (simd_quatf(angle: v["nod"]! * rad, axis: V(0,0,1)) * simd_quatf(angle: -v["yaw"]! * rad, axis: V(0,1,0))).inverse
    return bird(o) + parts.map { p in Part(d: { p.d(q.act($0 - hd)) }, c: { p.c(q.act($0 - hd)) }) }
}
func lean(_ parts: [Part], _ c: V, z: Float = 0, x: Float = 0) -> [Part] { turn(parts, c, x: x, z: z) }
let bucket = lean([part(u(0.05, cyl(V(0,0.33,0), 0.31, 0.25, 0.13, 0.06), cyl(V(0,0.22,0), 0.47, 0.33, 0.055, 0.03)), paper), part(cyl(V(0,0.285,0), 0.332, 0.318, 0.035, 0.01), sky)], V(0,0.2,0), z: 10)
let beret = lean([part(ell(V(-0.03,0.33,0.04), V(0.37,0.12,0.37)), sky), part(cyl(V(-0.02,0.245,0), 0.30, 0.31, 0.04, 0.02), sky), part(cap(V(-0.03,0.42,0.04), V(-0.05,0.51,0.05), 0.026), sky)], V(0,0.2,0), z: 8, x: 12)
let phones: [Part] = [part(path((0...16).map { let a = Float($0) / 16 * Float.pi; return V(-0.02, 0.02 + 0.41 * sin(a), 0.40 * cos(a)) }, 0.036, 0.036), paper)]
    + [Float(-1), 1].flatMap { z in [part(ell(V(-0.02,0,0.38 * z), V(0.16,0.18,0.085)), paper), part(ell(V(-0.02,0,0.435 * z), V(0.105,0.12,0.055)), sky)] }
let shades: [Part] = [Float(-1), 1].flatMap { z in
    [part(rot(box(V(0.285,0.07,0.215 * z), V(0.030,0.105,0.150), 0.030), V(0.285,0.07,0.215 * z), y: -40 * z), ink),
     part(cap(V(0.20,0.10,0.31 * z), V(-0.08,0.09,0.365 * z), 0.02), ink)] } + [part(cap(V(0.36,0.09,-0.10), V(0.36,0.09,0.10), 0.02), ink)]
let cheeks: [Part] = [Float(-1), 1].map { z in part(ell(V(0.255,-0.075,0.235 * z), V(0.05,0.034,0.05)), sky) }
let mouth: [Part] = [part(cap(V(0.32,-0.12,0), V(0.41,-0.20,0), 0.055, 0.03), deep)]
let bagAt = V(-0.60,0.06,0)
let bag = lean([part(box(bagAt, V(0.17,0.32,0.33), 0.13), sky), part(box(bagAt + V(-0.15,-0.10,0), V(0.07,0.15,0.22), 0.06), paper),
    part(cap(bagAt + V(-0.225,0.0,-0.12), bagAt + V(-0.225,0.0,0.12), 0.016), deep), part(path(arc(bagAt + V(0,0.31,0), 0.08, 0, 180), 0.026, 0.026), ice)], bagAt, z: -12)
    + [Float(-1), 1].map { z in part(path((0...12).map { let a = (165 - 170 * Float($0) / 12) * Float.pi / 180; return V(-0.12 + 0.36 * cos(a), 0.02 + 0.30 * sin(a), (0.36 + 0.10 * Float($0) / 12) * z) }, 0.045, 0.045), ice) }
let bits: [Part] = [(V(0.1,0.93,0.62), sky, 20), (V(0.1,1.12,0.35), deep, 65), (V(0.1,1.16,-0.22), pale, 30), (V(0.1,0.90,-0.60), blue, 70)].map { c, k, a in part(rot(box(c, V(0.025,0.032,0.07), 0.02), c, x: a), k) }
let door: [Part] = [part(box(V(-0.36,0.13,0.90), V(0.32,1.07,0.085), 0.05), paper), part(box(V(-0.40,0.13,-0.66), V(0.32,1.07,0.085), 0.05), paper),
    part(box(V(-0.40,1.22,0.12), V(0.37,0.085,0.90), 0.05), sky), part(box(V(-0.66,0.13,0.12), V(0.05,1.06,0.74), 0.03), ice),
    part(box(V(-0.60,0.84,0.12), V(0.03,0.20,0.48), 0.025), paper), part(ell(V(-0.54,-0.02,-0.42), V(0.07,0.07,0.07)), deep)]
let sit: [String: Float] = ["noleg": 1, "tilt": 32, "hx": 0.08, "hy": 0.48, "nod": 16, "yaw": 26, "w1": 236, "w2": 236, "px": 0.0, "arc": 1]
let tour: [String: Float] = ["noleg": 1, "tilt": 30, "hx": 0.12, "hy": 0.52, "nod": 8, "yaw": 11, "w1": 236, "w2": 236, "px": 0.02, "cam": 1]
let cool: [String: Float] = ["noleg": 1, "tilt": 28, "hx": 0.12, "hy": 0.50, "nod": 8, "yaw": 13, "w1": 240, "w2": 240, "px": 0.04]
let away: [String: Float] = ["tilt": 26, "hx": 0.14, "hy": 0.52, "nod": 6, "yaw": 58, "w1": 236, "w2": 236, "px": 0.12]
let cafe: [String: Float] = ["tilt": 24, "hx": 0.16, "hy": 0.50, "nod": -4, "yaw": 11, "w1": 326, "w2": 205, "px": 0.20, "py": -0.14, "arc": 1]
let jump: [String: Float] = ["noleg": 1, "tilt": 30, "hx": 0.12, "hy": 0.48, "nod": 16, "yaw": 22, "w1": 84, "w2": 84, "px": 0.0, "py": 0.02, "flap": 38, "arc": 1]
let straw = V(0.66,-0.12,0.10)
let scenes: [(String, Float, () -> [Part])] = [
    ("sitting", -52, { worn(sit, phones + cheeks)
        + leg([V(0.16,-0.58,0.17), V(0.46,-0.58,0.17), V(0.50,-0.92,0.17)], 6) + leg([V(0.16,-0.58,-0.17), V(0.48,-0.56,-0.17), V(0.70,-0.76,-0.17)], 42)
        + [part(box(V(-0.12,-0.98,0), V(0.42,0.24,0.46), 0.09), paper), part(box(V(-0.12,-0.72,0), V(0.47,0.065,0.52), 0.055), sky)] }),
    ("standing", -56, { worn(tour, bucket) + leg([V(0.02,-0.56,0.18), V(0.16,-0.88,0.24)]) + leg([V(0.02,-0.56,-0.16), V(-0.02,-0.88,-0.16)]) }),
    ("leaning", -74, { turn(worn(cool, shades), ground, x: 17) + leg([V(0.02,-0.55,-0.02), V(0.02,-0.88,-0.28)]) + leg([V(0.10,-0.55,0.24), V(0.22,-0.74,0.06), V(0.24,-0.88,-0.02)], 0) + door }),
    ("facing-away", 58, { worn(away, cheeks) + bag }),
    ("with-a-drink", -54, { worn(cafe, beret + cheeks) + lean(cup(V(0.70,-0.34,0.22), 1.15) + [part(cap(V(0.70,-0.20,0.22), V(0.66,0.36,0.10), 0.022), sky)], V(0.70,-0.34,0.22), z: 0) }),
    ("arms-up", -66, { turn(worn(jump, cheeks + mouth) + leg([V(0.04,-0.55,0.16), V(0.10,-0.74,0.36)], 30) + leg([V(0.04,-0.55,-0.16), V(-0.10,-0.72,-0.30), V(-0.24,-0.66,-0.40)], -40), V(0,-0.2,0), x: -8) + bits })
]
let tile = CGSize(width: 436, height: 600), srgb = CGColorSpace(name: CGColorSpace.sRGB)!
for (name, view, make) in scenes {
    let whole = draw(make().map(fit), view), data = whole.dataProvider!.data! as Data
    var x0 = N, x1 = 0, y0 = N, y1 = 0
    for y in 0..<N { for x in 0..<N where data[(y * N + x) * 4 + 3] > 0 { x0 = min(x0, x); x1 = max(x1, x + 1); y0 = min(y0, y); y1 = max(y1, y + 1) } }
    let bird = whole.cropping(to: CGRect(x: x0, y: y0, width: x1 - x0, height: y1 - y0))!
    let w = CGFloat(x1 - x0), h = CGFloat(y1 - y0), scale = min(520 / CGFloat(N), (name == "leaning" ? 286 : 336) / w, 440 / h)
    let jumping = name == "arms-up", size = CGSize(width: w * scale, height: h * scale), floor: CGFloat = 94
    let context = CGContext(data: nil, width: Int(tile.width), height: Int(tile.height), bitsPerComponent: 8, bytesPerRow: 0, space: srgb, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    context.interpolationQuality = .high
    let spread = size.width * (jumping ? 0.52 : 0.76), above = tile.height * 2
    context.saveGState()
    context.setShadow(offset: CGSize(width: 0, height: -above), blur: 34, color: CGColor(colorSpace: srgb, components: [0.10, 0.13, 0.30, 0.34])!)
    context.fillEllipse(in: CGRect(x: (tile.width - spread) / 2, y: floor - 14 + above, width: spread, height: 32))
    context.restoreGState()
    context.draw(bird, in: CGRect(x: (tile.width - size.width) / 2, y: floor + (jumping ? 24 : 0), width: size.width, height: size.height))
    let folder = out.appending(path: "pose-\(name).imageset")
    try! FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    let to = CGImageDestinationCreateWithURL(folder.appending(path: "pose-\(name).png") as CFURL, UTType.png.identifier as CFString, 1, nil)!
    CGImageDestinationAddImage(to, context.makeImage()!, nil)
    guard CGImageDestinationFinalize(to) else { fatalError("Could not save \(name)") }
    try! Data("{ \"images\": [{ \"filename\": \"pose-\(name).png\", \"idiom\": \"universal\" }], \"info\": { \"author\": \"xcode\", \"version\": 1 } }\n".utf8).write(to: folder.appending(path: "Contents.json"))
}
