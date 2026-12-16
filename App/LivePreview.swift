import SwiftUI
import UIKit
import Metal
import MetalKit
import CoreImage

/// Preview-sized copy of the source photo, decoded once per editing session.
/// Slider changes reuse this image (and, through `RenderCache`, every mask
/// derived from it) instead of decoding the original file again.
struct PreviewBase {
    static let limit = 1600
    let image: CIImage
    /// 8-bit rendering of the unedited photo, used for look thumbnails.
    let thumbnail: UIImage

    static func make(_ data: Data, limit: Int = PreviewBase.limit) throws -> PreviewBase {
        let resized = IntelligentPhotoEngine.resize(try IntelligentPhotoEngine.image(data), limit: limit)
        let base = CIImage(cgImage: try IntelligentPhotoEngine.cgImage16(resized))
        return PreviewBase(image: base, thumbnail: UIImage(cgImage: try IntelligentPhotoEngine.cgImage(base)))
    }
}

/// Builds the edit recipe off the main thread with "latest request wins"
/// coalescing: while one recipe is being built, newer requests replace the
/// pending one, so dragging a slider never queues up stale work.
@MainActor
final class PreviewRenderer: ObservableObject {
    /// Lazily evaluated edited image; the Metal canvas renders it on the GPU.
    @Published private(set) var output: CIImage?
    @Published private(set) var failure: String?
    /// True only when building a recipe takes long enough to notice
    /// (first-time model inference such as LaMa or segmentation).
    @Published private(set) var slow = false
    private(set) var base: PreviewBase?

    private struct Job { let base: PreviewBase; let settings: PhotoSettings; let faces: [FaceAdjustment]; let strength: Double }
    private var pending: Job?
    private var working = false
    private var slowTimer: Task<Void, Never>?
    private let queue = DispatchQueue(label: "ViePN.preview.recipe", qos: .userInitiated)

    var isIdle: Bool { !working && pending == nil }

    func reset(_ base: PreviewBase?) {
        self.base = base
        pending = nil
        output = base?.image
        failure = nil
        slowTimer?.cancel()
        slow = false
    }

    func request(settings: PhotoSettings, faces: [FaceAdjustment], strength: Double) {
        guard let base else { return }
        pending = Job(base: base, settings: settings, faces: faces, strength: strength)
        pump()
    }

    private func pump() {
        guard !working, let job = pending else { return }
        pending = nil
        working = true
        slowTimer?.cancel()
        slowTimer = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(180))
            guard !Task.isCancelled else { return }
            self?.slow = true
        }
        queue.async {
            let result = Result { try IntelligentPhotoEngine.processed(job.base.image, settings: job.settings, faces: job.faces, strength: job.strength) }
            Task { @MainActor [weak self] in self?.finish(job, result) }
        }
    }

    private func finish(_ job: Job, _ result: Result<CIImage, Error>) {
        working = false
        // A new photo was opened while this recipe was building.
        guard let base, base.image === job.base.image else { pump(); return }
        switch result {
        case .success(let image):
            output = image
            failure = nil
        case .failure(let error):
            // Don't flash an error for a value the user has already moved past.
            if pending == nil { failure = error.localizedDescription }
        }
        if pending == nil {
            slowTimer?.cancel()
            slow = false
        }
        pump()
    }
}

/// Renders Core Image recipes straight into Metal textures: no CGImage
/// read-back and no UIImage conversion per frame.
final class MetalPreviewDrawer {
    static let shared = MetalPreviewDrawer()
    let device: MTLDevice
    let queue: MTLCommandQueue
    let context: CIContext
    private let colorSpace = CGColorSpace(name: CGColorSpace.sRGB)!

    init?() {
        guard let device = MTLCreateSystemDefaultDevice(), let queue = device.makeCommandQueue() else { return nil }
        self.device = device
        self.queue = queue
        context = CIContext(mtlCommandQueue: queue, options: [.workingFormat: CIFormat.RGBAh, .cacheIntermediates: true])
    }

    /// Aspect-fit `image` into a `width`×`height` canvas on black, using
    /// Lanczos for downscaling so fine detail does not alias.
    static func fitted(_ image: CIImage, width: Int, height: Int) -> CIImage {
        let canvas = CGRect(x: 0, y: 0, width: width, height: height)
        let background = CIImage(color: .black).cropped(to: canvas)
        let e = image.extent
        guard e.width > 0, e.height > 0, width > 0, height > 0 else { return background }
        let scale = min(CGFloat(width) / e.width, CGFloat(height) / e.height)
        var out = image.transformed(by: CGAffineTransform(translationX: -e.minX, y: -e.minY))
        if scale < 1 {
            out = out.applyingFilter("CILanczosScaleTransform", parameters: [kCIInputScaleKey: scale, kCIInputAspectRatioKey: 1])
        } else if scale > 1 {
            out = out.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
        }
        let w = e.width * scale, h = e.height * scale
        out = out.transformed(by: CGAffineTransform(translationX: ((CGFloat(width) - w) / 2).rounded(), y: ((CGFloat(height) - h) / 2).rounded()))
        return out.cropped(to: canvas).composited(over: background)
    }

    func encode(_ image: CIImage, to texture: MTLTexture, commandBuffer: MTLCommandBuffer) throws {
        let composed = Self.fitted(image, width: texture.width, height: texture.height)
        let destination = CIRenderDestination(width: texture.width, height: texture.height, pixelFormat: texture.pixelFormat, commandBuffer: commandBuffer, mtlTextureProvider: { texture })
        destination.colorSpace = colorSpace
        _ = try context.startTask(toRender: composed, from: CGRect(x: 0, y: 0, width: texture.width, height: texture.height), to: destination, at: .zero)
    }
}

/// GPU canvas for the editor. Draws only when the image changes and never
/// queues more than one frame on the GPU, so slider drags stay responsive.
final class PreviewCanvas: UIView, MTKViewDelegate {
    private let metal: MTKView?
    private let fallback = UIImageView()
    private var image: CIImage?
    private var inFlight = false
    private var dirty = false

    override init(frame: CGRect) {
        if let drawer = MetalPreviewDrawer.shared {
            let view = MTKView(frame: frame, device: drawer.device)
            view.framebufferOnly = false
            view.isPaused = true
            view.enableSetNeedsDisplay = true
            view.autoResizeDrawable = true
            view.colorPixelFormat = .bgra8Unorm
            view.clearColor = MTLClearColorMake(0, 0, 0, 1)
            view.backgroundColor = .black
            view.isOpaque = true
            metal = view
        } else {
            metal = nil
        }
        super.init(frame: frame)
        backgroundColor = .black
        if let metal {
            metal.delegate = self
            metal.autoresizingMask = [.flexibleWidth, .flexibleHeight]
            metal.frame = bounds
            addSubview(metal)
        } else {
            fallback.contentMode = .scaleAspectFit
            fallback.autoresizingMask = [.flexibleWidth, .flexibleHeight]
            fallback.frame = bounds
            addSubview(fallback)
        }
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    func show(_ newImage: CIImage?) {
        guard newImage !== image else { return }
        image = newImage
        if let metal {
            metal.setNeedsDisplay()
        } else {
            fallback.image = newImage.flatMap { try? IntelligentPhotoEngine.cgImage($0) }.map { UIImage(cgImage: $0) }
        }
    }

    func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) { view.setNeedsDisplay() }

    func draw(in view: MTKView) {
        guard let drawer = MetalPreviewDrawer.shared, let image else { return }
        if inFlight { dirty = true; return }
        guard let drawable = view.currentDrawable, let buffer = drawer.queue.makeCommandBuffer() else { return }
        do { try drawer.encode(image, to: drawable.texture, commandBuffer: buffer) } catch { return }
        inFlight = true
        buffer.present(drawable)
        buffer.addCompletedHandler { [weak self] _ in
            DispatchQueue.main.async {
                guard let self else { return }
                self.inFlight = false
                if self.dirty { self.dirty = false; self.metal?.setNeedsDisplay() }
            }
        }
        buffer.commit()
    }
}

struct LivePreviewView: UIViewRepresentable {
    let image: CIImage?
    func makeUIView(context: Context) -> PreviewCanvas { PreviewCanvas(frame: .zero) }
    func updateUIView(_ view: PreviewCanvas, context: Context) { view.show(image) }
}
