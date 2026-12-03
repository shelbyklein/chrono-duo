import MetalKit
import SwiftUI
import UIKit

/// Native Metal view for the game screen: nearest-neighbour pixel art, OLED orbit shift.
struct ScreenMetalView: UIViewRepresentable {
    let bridge: CTEngineBridge

    func makeCoordinator() -> Coordinator {
        Coordinator(bridge: bridge)
    }

    func makeUIView(context: Context) -> MTKView {
        let view = MTKView(frame: .zero, device: MTLCreateSystemDefaultDevice())
        view.backgroundColor = .black
        view.clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 1)
        view.colorPixelFormat = .bgra8Unorm
        view.framebufferOnly = true
        view.isPaused = false
        view.enableSetNeedsDisplay = false
        view.preferredFramesPerSecond = 60
        view.delegate = context.coordinator
        view.isUserInteractionEnabled = false
        context.coordinator.configure(device: view.device)
        return view
    }

    func updateUIView(_ uiView: MTKView, context: Context) {}

    struct ScreenUniforms {
        var srcSize: SIMD2<Int32>
        var shift: SIMD2<Int32>
        var origin: SIMD2<Int32>
        var scale: Int32
        var useMask: Int32
        var dimmed: Int32
        var pad: Int32 = 0
    }

    final class Coordinator: NSObject, MTKViewDelegate {
        private let bridge: CTEngineBridge

        private var device: MTLDevice?
        private var queue: MTLCommandQueue?
        private var pipeline: MTLRenderPipelineState?
        private var colorTexture: MTLTexture?
        private var maskTexture: MTLTexture?
        private var dummyMaskTexture: MTLTexture?

        private var texWidth = 0
        private var texHeight = 0
        private var lastUploadedGen: UInt64 = 0

        private var currentShift = SIMD2<Int32>(0, 0)
        private var currentOrigin = SIMD2<Int32>(0, 0)
        private var currentUseMask: Int32 = 0
        private var currentDimmed: Int32 = 0

        init(bridge: CTEngineBridge) {
            self.bridge = bridge
        }

        private static let shaderSource = """
        #include <metal_stdlib>
        using namespace metal;

        struct VertexOut {
            float4 position [[position]];
            float2 uv;
        };

        struct ScreenUniforms {
            int2 srcSize;
            int2 shift;
            int2 origin;
            int scale;
            int useMask;
            int dimmed;
            int _pad;
        };

        vertex VertexOut screenVertex(uint vid [[vertex_id]]) {
            float2 pos[3] = {
                float2(-1.0, -1.0),
                float2( 3.0, -1.0),
                float2(-1.0,  3.0)
            };
            float2 uv[3] = {
                float2(0.0, 1.0),
                float2(2.0, 1.0),
                float2(0.0, -1.0)
            };
            VertexOut out;
            out.position = float4(pos[vid], 0.0, 1.0);
            out.uv = uv[vid];
            return out;
        }

        fragment half4 screenFragment(VertexOut in [[stage_in]],
                                      texture2d<half> img [[texture(0)]],
                                      texture2d<uint> mask [[texture(1)]],
                                      constant ScreenUniforms &u [[buffer(0)]]) {
            int2 scaledSize = u.srcSize * u.scale;
            int2 op = int2(floor(in.uv * float2(scaledSize))) - u.origin;
            if (op.x < 0 || op.y < 0 || op.x >= scaledSize.x || op.y >= scaledSize.y) {
                return half4(0.0h, 0.0h, 0.0h, 1.0h);
            }

            int2 f = clamp(op / u.scale, int2(0), u.srcSize - 1);
            half3 c = img.read(uint2(f)).rgb;

            if (u.useMask != 0) {
                int2 s = clamp((op + u.shift + u.scale * 64) / u.scale - 64, int2(0), u.srcSize - 1);
                uint mf = mask.read(uint2(f)).r;
                uint ms = mask.read(uint2(s)).r;
                if (mf == 0u && ms == 0u) {
                    c = img.read(uint2(s)).rgb;
                }
            }

            if (u.dimmed != 0) {
                c *= 0.25h;
            }

            return half4(c, 1.0h);
        }
        """

        func configure(device: MTLDevice?) {
            guard let device else { return }
            self.device = device
            self.queue = device.makeCommandQueue()

            guard let lib = try? device.makeLibrary(source: Self.shaderSource, options: nil),
                  let vert = lib.makeFunction(name: "screenVertex"),
                  let frag = lib.makeFunction(name: "screenFragment") else {
                return
            }

            let desc = MTLRenderPipelineDescriptor()
            desc.vertexFunction = vert
            desc.fragmentFunction = frag
            desc.colorAttachments[0].pixelFormat = .bgra8Unorm
            pipeline = try? device.makeRenderPipelineState(descriptor: desc)

            let dummyDesc = MTLTextureDescriptor.texture2DDescriptor(
                pixelFormat: .r8Uint, width: 1, height: 1, mipmapped: false)
            dummyDesc.usage = .shaderRead
            dummyMaskTexture = device.makeTexture(descriptor: dummyDesc)
            var zero: UInt8 = 0
            dummyMaskTexture?.replace(region: MTLRegionMake2D(0, 0, 1, 1),
                                      mipmapLevel: 0,
                                      withBytes: &zero,
                                      bytesPerRow: 1)
        }

        private func ensureTextures(width: Int, height: Int, needsMask: Bool) {
            guard let device, width > 0, height > 0 else { return }
            if texWidth != width || texHeight != height || colorTexture == nil {
                let cDesc = MTLTextureDescriptor.texture2DDescriptor(
                    pixelFormat: .bgra8Unorm, width: width, height: height, mipmapped: false)
                cDesc.usage = .shaderRead
                colorTexture = device.makeTexture(descriptor: cDesc)
                texWidth = width
                texHeight = height
                maskTexture = nil
            }
            if needsMask && maskTexture == nil {
                let mDesc = MTLTextureDescriptor.texture2DDescriptor(
                    pixelFormat: .r8Uint, width: width, height: height, mipmapped: false)
                mDesc.usage = .shaderRead
                maskTexture = device.makeTexture(descriptor: mDesc)
            }
        }

        func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {}

        func draw(in view: MTKView) {
            guard let queue, let pipeline else { return }

            do {
                let gen = bridge.topGeneration
                if gen != lastUploadedGen {
                    bridge.withTopFrame { [weak self] px, mask, w, h, sx, sy, ox, oy, frameGen in
                        guard let self else { return }
                        let useMask = (mask != nil && (sx != 0 || sy != 0))
                        self.ensureTextures(width: w, height: h, needsMask: useMask)
                        self.colorTexture?.replace(region: MTLRegionMake2D(0, 0, w, h),
                                                   mipmapLevel: 0,
                                                   withBytes: px,
                                                   bytesPerRow: w * 4)
                        if useMask, let mask {
                            self.maskTexture?.replace(region: MTLRegionMake2D(0, 0, w, h),
                                                      mipmapLevel: 0,
                                                      withBytes: mask,
                                                      bytesPerRow: w)
                        }
                        self.currentShift = SIMD2<Int32>(Int32(sx), Int32(sy))
                        self.currentOrigin = SIMD2<Int32>(Int32(ox), Int32(oy))
                        self.currentUseMask = useMask ? 1 : 0
                        self.currentDimmed = 0
                        self.lastUploadedGen = frameGen
                    }
                }
            }

            guard let colorTexture,
                  let drawable = view.currentDrawable,
                  let passDesc = view.currentRenderPassDescriptor,
                  let cmd = queue.makeCommandBuffer(),
                  let enc = cmd.makeRenderCommandEncoder(descriptor: passDesc) else {
                return
            }

            var uniforms = ScreenUniforms(
                srcSize: SIMD2<Int32>(Int32(texWidth), Int32(texHeight)),
                shift: currentShift,
                origin: currentOrigin,
                scale: 4,
                useMask: currentUseMask,
                dimmed: currentDimmed
            )

            enc.setRenderPipelineState(pipeline)
            enc.setFragmentTexture(colorTexture, index: 0)
            enc.setFragmentTexture((currentUseMask != 0 ? maskTexture : dummyMaskTexture) ?? dummyMaskTexture, index: 1)
            enc.setFragmentBytes(&uniforms, length: MemoryLayout<ScreenUniforms>.stride, index: 0)
            enc.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
            enc.endEncoding()

            cmd.present(drawable)
            cmd.commit()
        }
    }
}
