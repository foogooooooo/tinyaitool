// 生成 App 图标：Metal 光线步进渲染一滴玻璃水珠（真折射 + 菲涅耳 + 高光 + 焦散）。
// 用法：swift scripts/make-icon.swift [预览.png]   → Resources/AppIcon.icns
import AppKit
import Metal

let source = """
#include <metal_stdlib>
using namespace metal;

static float smin(float a, float b, float k) { float h = max(k - abs(a - b), 0.0) / k; return min(a, b) - h * h * k * 0.25; }

static float roundCone(float3 p, float r1, float r2, float h) {
    float b = (r1 - r2) / h, a = sqrt(1.0 - b * b);
    float2 q = float2(length(p.xz), p.y);
    float k = dot(q, float2(-b, a));
    if (k < 0.0) return length(q) - r1;
    if (k > a * h) return length(q - float2(0, h)) - r2;
    return dot(q, float2(a, b)) - r1;
}
// 从图标上沿垂下来、快要掉落的一滴：天花板 + 细颈 + 圆肚，全部平滑融合
static float drop(float3 p) {
    float belly = length((p - float3(0, -0.20, 0)) * float3(1, 0.96, 1)) - 0.475;
    float neck = roundCone(p - float3(0, 0.02, 0), 0.26, 0.05, 0.78);
    float d = smin(belly, neck, 0.34);
    float ceiling = 1.045 - p.y;
    return smin(d, ceiling, 0.42);
}
static float3 nrm(float3 p) {
    float2 e = float2(0.0008, 0);
    return normalize(float3(drop(p + e.xyy) - drop(p - e.xyy), drop(p + e.yxy) - drop(p - e.yxy), drop(p + e.yyx) - drop(p - e.yyx)));
}
// 四角星
static float star(float2 p, float s) {
    p = abs(p) / s;
    float d = pow(pow(p.x, 0.58) + pow(p.y, 0.58), 1.0 / 0.58);
    return d;
}
static float3 sky(float2 uv) {
    float3 top = float3(0.88, 0.95, 0.96), mid = float3(0.56, 0.76, 0.97), low = float3(0.17, 0.39, 0.86);
    float y = uv.y * 0.92 - uv.x * 0.22;
    float3 col = mix(mid, top, smoothstep(0.05, 1.05, y));
    col = mix(col, low, smoothstep(0.25, -1.15, y));
    col += float3(0.10, 0.09, 0.02) * exp(-dot(uv - float2(-0.7, 0.75), uv - float2(-0.7, 0.75)) * 2.2);
    return col;
}
static float3 env(float3 d) {
    float3 col = mix(float3(0.22, 0.42, 0.82), float3(0.94, 0.98, 1.0), smoothstep(-0.5, 0.9, d.y));
    float key = smoothstep(0.80, 0.97, dot(d, normalize(float3(-0.55, 0.62, 0.62))));
    float rim = smoothstep(0.86, 0.985, dot(d, normalize(float3(0.75, -0.35, 0.35))));
    return col + key * 2.6 + rim * float3(0.7, 0.9, 1.0) * 0.9;
}
kernel void render(texture2d<float, access::write> out [[texture(0)]], uint2 id [[thread_position_in_grid]]) {
    float2 size = float2(out.get_width(), out.get_height());
    float3 sum = 0;
    const int N = 4;
    for (int i = 0; i < N * N; i++) {
        float2 j = (float2(i % N, i / N) + 0.5) / N;
        float2 uv = ((float2(id) + j) / size * 2 - 1) * float2(1, -1);
        float3 col = sky(uv);
        // 水珠落在背景上的影子和透过来的光斑
        float2 q = (uv - float2(0.10, -0.34)) * float2(1.0, 1.12);
        col *= 1 - 0.30 * smoothstep(0.78, 0.15, length(q));
        float2 c = (uv - float2(0.17, -0.46)) * float2(1.0, 1.5);
        col += float3(0.45, 0.72, 1.0) * 0.55 * smoothstep(0.36, 0.0, length(c));

        float3 ro = float3(uv, 2.0), rd = float3(0, 0, -1);
        float t = 0; bool hit = false;
        for (int s = 0; s < 220; s++) {
            float d = drop(ro + rd * t);
            if (d < 0.0006) { hit = true; break; }
            t += d * 0.7;
            if (t > 4) break;
        }
        if (hit) {
            float3 p = ro + rd * t, n = nrm(p);
            float cosi = max(dot(-rd, n), 0.0);
            float F = 0.03 + 0.97 * pow(1 - cosi, 4.2);
            // 三个波长稍微不同的折射率，边缘带一点点色散
            float3 through = 0;
            for (int k = 0; k < 3; k++) {
                float ior = 1.31 + 0.012 * k;
                float3 r1 = refract(rd, n, 1 / ior);
                float u = 0.02;
                for (int s = 0; s < 90; s++) { float d = -drop(p + r1 * u); if (d < 0.0008 || u > 1.05) break; u += d * 0.85; }
                float3 p2 = p + r1 * u;
                float3 n2 = u > 1.05 ? -r1 : -nrm(p2); // 顶端连着天花板，当作直接透过去
                float3 r2 = refract(r1, n2, ior);
                if (dot(r2, r2) < 0.01) r2 = reflect(r1, n2);
                float2 hitBg = p2.xy + r2.xy / max(0.25, -r2.z) * 0.75;
                float3 bg = sky(clamp(hitBg, -1.5, 1.5)) * 1.02 + 0.02;
                // 厚的地方更蓝
                float3 absorb = exp(-u * float3(0.62, 0.26, 0.03));
                through[k] = bg[k] * absorb[k];
            }
            // 水珠里的星光（悬在中间，跟着表面轻微放大）
            float2 sp = p.xy * 0.95;
            float g1 = star(sp - float2(-0.03, -0.215), 0.285);
            float g2 = star(sp - float2(0.20, 0.035), 0.11);
            float inkA = smoothstep(1.03, 0.95, g1), inkB = smoothstep(1.06, 0.92, g2);
            float glow = exp(-length(sp - float2(-0.03, -0.215)) * 5.0) * 0.30;
            through += glow;
            through = mix(through, float3(1.0), max(inkA, inkB) * 0.97);
            float3 refl = env(reflect(rd, n));
            float3 glass = mix(through, refl, clamp(F, 0.0, 0.9));
            float spec = pow(max(dot(reflect(rd, n), normalize(float3(-0.50, 0.66, 0.60))), 0.0), 160.0);
            glass += spec * 1.3;
            glass += smoothstep(0.55, 1.0, 1 - cosi) * 0.10;
            col = glass;
        }
        sum += clamp(col, 0.0, 1.0);
    }
    out.write(float4(sum / float(N * N), 1), id);
}
"""

let S = 1024, inset = 100.0 // macOS 图标网格：1024 里主体 824
let device = MTLCreateSystemDefaultDevice()!
let lib = try! device.makeLibrary(source: source, options: nil)
let pipe = try! device.makeComputePipelineState(function: lib.makeFunction(name: "render")!)
let td = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba8Unorm, width: S, height: S, mipmapped: false)
td.usage = [.shaderWrite]; td.storageMode = .shared
let tex = device.makeTexture(descriptor: td)!
let cb = device.makeCommandQueue()!.makeCommandBuffer()!, enc = cb.makeComputeCommandEncoder()!
enc.setComputePipelineState(pipe); enc.setTexture(tex, index: 0)
enc.dispatchThreads(MTLSize(width: S, height: S, depth: 1), threadsPerThreadgroup: MTLSize(width: 16, height: 16, depth: 1))
enc.endEncoding(); cb.commit(); cb.waitUntilCompleted()
if let e = cb.error { print(e); exit(1) }

var bytes = [UInt8](repeating: 0, count: S * S * 4)
tex.getBytes(&bytes, bytesPerRow: S * 4, from: MTLRegionMake2D(0, 0, S, S), mipmapLevel: 0)
let srgb = CGColorSpace(name: CGColorSpace.sRGB)!
let art = CGImage(width: S, height: S, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: S * 4, space: srgb,
                  bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue),
                  provider: CGDataProvider(data: Data(bytes) as CFData)!, decode: nil, shouldInterpolate: true, intent: .defaultIntent)!

func icon(_ px: Int) -> CGImage {
    let ctx = CGContext(data: nil, width: px, height: px, bitsPerComponent: 8, bytesPerRow: 0, space: srgb,
                        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    let k = Double(px) / Double(S)
    ctx.scaleBy(x: k, y: k)
    ctx.interpolationQuality = .high
    let body = CGRect(x: 0, y: 0, width: Double(S), height: Double(S)).insetBy(dx: inset, dy: inset)
    let shape = CGPath(roundedRect: body, cornerWidth: 185, cornerHeight: 185, transform: nil)
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -10 * k), blur: 22 * k, color: CGColor(gray: 0, alpha: 0.3))
    ctx.addPath(shape); ctx.setFillColor(CGColor(red: 0.2, green: 0.4, blue: 0.9, alpha: 1)); ctx.fillPath()
    ctx.restoreGState()
    ctx.saveGState()
    ctx.addPath(shape); ctx.clip()
    ctx.draw(art, in: body)
    // 上沿一道高光
    ctx.addPath(CGPath(roundedRect: body.insetBy(dx: 1.5, dy: 1.5), cornerWidth: 184, cornerHeight: 184, transform: nil))
    ctx.setLineWidth(3); ctx.replacePathWithStrokedPath(); ctx.clip()
    let g = CGGradient(colorsSpace: srgb, colors: [CGColor(gray: 1, alpha: 0.6), CGColor(gray: 1, alpha: 0.05)] as CFArray, locations: [0, 1])!
    ctx.drawLinearGradient(g, start: CGPoint(x: 0, y: body.maxY), end: CGPoint(x: 0, y: body.midY), options: [.drawsAfterEndLocation])
    ctx.restoreGState()
    return ctx.makeImage()!
}
func write(_ image: CGImage, _ url: URL) {
    try! NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])!.write(to: url)
}
if CommandLine.arguments.count > 1 { write(icon(1024), URL(fileURLWithPath: CommandLine.arguments[1])) }
let set = FileManager.default.temporaryDirectory.appendingPathComponent("AppIcon.iconset")
try? FileManager.default.removeItem(at: set)
try! FileManager.default.createDirectory(at: set, withIntermediateDirectories: true)
for s in [16, 32, 128, 256, 512] {
    write(icon(s), set.appendingPathComponent("icon_\(s)x\(s).png"))
    write(icon(s * 2), set.appendingPathComponent("icon_\(s)x\(s)@2x.png"))
}
let p = Process()
p.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
p.arguments = ["-c", "icns", set.path, "-o", "Resources/AppIcon.icns"]
try! p.run(); p.waitUntilExit()
print("iconutil", p.terminationStatus)
