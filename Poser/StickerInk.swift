import Metal
import simd
import UIKit

/// Draws a sticker being peeled, and the foil on its back. Built when first used, so nobody needs the Metal toolchain.
final class StickerInk {
    struct Look {
        var view = SIMD2<Float>(1, 1)
        var origin = SIMD2<Float>(0, 0)
        var size = SIMD2<Float>(1, 1)
        /// The part of the sticker that is inside the photo, as left, top, right and bottom in points.
        var clip = SIMD4<Float>(-1e5, -1e5, 1e5, 1e5)
        /// Which way the sticker is pulled, where it folds along that way, and how round the fold is.
        var pull = SIMD2<Float>(0, -1)
        var fold: Float = -1e5
        var radius: Float = 0
        var tilt = SIMD2<Float>(0, 0)
        var turn: Float = 0
        var lift: Float = 0
        /// How many times smaller than its picture the sticker is drawn, in powers of two.
        fileprivate(set) var detail: Float = 0
    }

    static let shared = StickerInk()
    let device: MTLDevice
    private let queue: MTLCommandQueue
    private let pipeline: MTLRenderPipelineState

    private init?() {
        guard let device = MTLCreateSystemDefaultDevice(), let queue = device.makeCommandQueue(),
              let library = try? device.makeLibrary(source: Self.source, options: nil) else { return nil }
        let plan = MTLRenderPipelineDescriptor()
        plan.vertexFunction = library.makeFunction(name: "corner")
        plan.fragmentFunction = library.makeFunction(name: "ink")
        plan.colorAttachments[0].pixelFormat = .bgra8Unorm
        guard let pipeline = try? device.makeRenderPipelineState(descriptor: plan) else { return nil }
        (self.device, self.queue, self.pipeline) = (device, queue, pipeline)
    }

    func texture(_ image: CGImage) -> MTLTexture? {
        let width = image.width, height = image.height
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4, space: space,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue) else { return nil }
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        let plan = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: width, height: height, mipmapped: true)
        guard let data = context.data, let texture = device.makeTexture(descriptor: plan) else { return nil }
        texture.replace(region: MTLRegionMake2D(0, 0, width, height), mipmapLevel: 0, withBytes: data, bytesPerRow: width * 4)
        if let commands = queue.makeCommandBuffer(), let blit = commands.makeBlitCommandEncoder() {
            blit.generateMipmaps(for: texture)
            blit.endEncoding()
            commands.commit()
        }
        return texture
    }

    @discardableResult
    func draw(_ look: Look, _ sticker: MTLTexture, into pass: MTLRenderPassDescriptor, showing drawable: MTLDrawable? = nil) -> MTLCommandBuffer? {
        guard let commands = queue.makeCommandBuffer(), let encoder = commands.makeRenderCommandEncoder(descriptor: pass) else { return nil }
        var look = look
        let pixels = Float((pass.colorAttachments[0].texture?.width ?? 1)) / max(look.view.x, 1)
        look.detail = max(0, log2(Float(sticker.width) / max(look.size.x * pixels, 1)))
        encoder.setRenderPipelineState(pipeline)
        encoder.setFragmentBytes(&look, length: MemoryLayout<Look>.stride, index: 0)
        encoder.setFragmentTexture(sticker, index: 0)
        encoder.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4)
        encoder.endEncoding()
        if let drawable { commands.present(drawable) }
        commands.commit()
        return commands
    }

    private static let source = """
    #include <metal_stdlib>
    using namespace metal;

    struct Look {
        float2 view, origin, size;
        float4 clip;
        float2 pull;
        float fold, radius;
        float2 tilt;
        float turn, lift, detail;
    };
    struct Spot { float4 position [[position]]; float2 uv; };

    vertex Spot corner(uint id [[vertex_id]]) {
        float2 uv = float2(id & 1, id >> 1);
        return { float4(uv.x * 2 - 1, 1 - uv.y * 2, 0, 1), uv };
    }

    constexpr sampler near(filter::linear, mip_filter::linear, address::clamp_to_zero);

    static float4 paper(float2 p, float blur, constant Look &look, texture2d<float> art) {
        if (p.x < look.clip.x || p.y < look.clip.y || p.x > look.clip.z || p.y > look.clip.w) return 0;
        float2 uv = p / look.size;
        if (blur < 2 && (any(uv < 0) || any(uv > 1))) return 0;
        return art.sample(near, uv, level(blur < 0 ? look.detail : blur));
    }

    /// How a strip of polished metal reflects a bright room: a dark floor, a soft wall and one hard light.
    static float room(float u) {
        float f = fract(u);
        float wall = smoothstep(0.08, 0.42, f) * (1 - smoothstep(0.72, 0.98, f));
        float light = exp(-pow((f - 0.46) * 11, 2)) + 0.45 * exp(-pow((f - 0.68) * 20, 2));
        return 0.40 + 0.44 * wall + 0.62 * light;
    }

    /// The underside: polished foil that throws the light around as it bends.
    static float4 foil(float2 p, float angle, float along, constant Look &look, texture2d<float> art) {
        float a = paper(p, -1, look, art).a;
        if (a <= 0) return 0;
        float2 q = p / 400;
        float bend = saturate((angle - M_PI_2_F) / M_PI_2_F);
        float u = dot(q, float2(-0.80, 0.95)) * 1.5 + dot(look.tilt, float2(1.25, 0.95)) + bend * 0.9
                + 0.05 * sin(q.y * 11 + q.x * 5) + 0.025 * sin(q.x * 23 - q.y * 9);
        float shine = room(u);
        float3 rainbow = 0.5 + 0.5 * cos(6.2832 * (u * 1.15 + float3(0.02, 0.30, 0.62)));
        float level = mix(0.40, 0.90, smoothstep(0.38, 1.25, shine)) + 0.12 * smoothstep(1.1, 1.4, shine);
        float3 metal = level * mix(float3(0.95, 0.975, 1.0), 0.62 + 0.62 * rainbow, 0.26);
        float rim = 1 - smoothstep(0.55, 0.98, paper(p, 2.6, look, art).a);
        metal = mix(metal, metal * 0.6 + 0.40, rim * 0.7) * mix(1.0, 0.88, saturate(along / 300));
        return float4(saturate(metal), 1) * a;
    }

    static float4 over(float4 top, float4 under) { return top + under * (1 - top.a); }

    fragment float4 ink(Spot in [[stage_in]], constant Look &look [[buffer(0)]], texture2d<float> art [[texture(0)]]) {
        float2 middle = look.size / 2, p = in.uv * look.view - look.origin - middle;
        float s = sin(-look.turn), k = cos(look.turn);
        p = float2(p.x * k - p.y * s, p.x * s + p.y * k) + middle;
        float m = look.fold, r = look.radius, x = dot(p, look.pull);
        float4 out = 0;
        if (look.lift > 0) {
            float2 far = p - float2(0, 20) * look.lift;
            float soft = paper(far, 5.2, look, art).a * 0.30 + paper(p - float2(0, 5) * look.lift, 3.6, look, art).a * 0.16;
            out = float4(0, 0, 0, soft * look.lift);
        }
        if (r < 0.05) return over(paper(p, -1, look, art), out);

        // What the lifted part shades: the photo it left, and the sticker still stuck beside the fold.
        float2 cast = p + look.pull * ((2 * m - M_PI_F * r - x) - x) + look.pull * r * 0.5 - float2(0, r * 0.35);
        float dark = paper(cast, 4.2, look, art).a * 0.34 * saturate(r / 14);
        if (x >= m) {
            float4 c = paper(p, -1, look, art);
            c.rgb *= 1 - 0.30 * exp(-(x - m) / max(r * 0.7, 1.0)) * saturate(r / 14);
            out = over(c, out);
            out = float4(out.rgb * (1 - dark), out.a + (1 - out.a) * dark);
            return over(foil(p + look.pull * ((2 * m - M_PI_F * r - x) - x), M_PI_F, x - m, look, art), out);
        }
        out = float4(out.rgb, max(out.a, dark * exp(-(m - x) / r) * smoothstep(0.2, 0.9, paper(p + look.pull * (m - x), 3, look, art).a)));
        if (x > m - r) {
            float angle = asin((m - x) / r);
            float4 up = paper(p + look.pull * ((m - r * angle) - x), -1, look, art);
            up.rgb *= mix(1.0, 0.55, pow(angle / M_PI_2_F, 2));
            out = over(up, out);
            float turned = M_PI_F - angle;
            out = over(foil(p + look.pull * ((m - r * turned) - x), turned, 0, look, art), out);
        }
        return out;
    }
    """
}
