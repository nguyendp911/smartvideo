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
    /// Histogram of the displayed edit, refreshed shortly after it settles.
    @Published private(set) var histogram: Histogram?
    private(set) var base: PreviewBase?
    private var histogramTask: Task<Void, Never>?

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
        histogram = nil
        if let image = base?.image { scheduleHistogram(image) } else { histogramTask?.cancel() }
    }

    private func scheduleHistogram(_ image: CIImage) {
        histogramTask?.cancel()
        histogramTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(90))
            guard !Task.isCancelled else { return }
            let result = await Task.detached(priority: .utility) { HistogramEngine.compute(image) }.value
            guard !Task.isCancelled, let self, self.output === image else { return }
            self.histogram = result
        }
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
            scheduleHistogram(image)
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

    /// Draws `image` into `rect` (canvas pixels, origin top-left, as UIKit and
    /// Metal textures use) on black. Lanczos is used for downscaling so fine
    /// detail does not alias; only the visible part is rendered.
    static func placed(_ image: CIImage, in rect: CGRect, width: Int, height: Int) -> CIImage {
        let canvas = CGRect(x: 0, y: 0, width: width, height: height)
        let background = CIImage(color: .black).cropped(to: canvas)
        let e = image.extent
        guard e.width > 0, e.height > 0, rect.width > 0, rect.height > 0, width > 0, height > 0 else { return background }
        let scale = rect.width / e.width
        var out = image.transformed(by: CGAffineTransform(translationX: -e.minX, y: -e.minY))
        if scale < 1 {
            out = out.applyingFilter("CILanczosScaleTransform", parameters: [kCIInputScaleKey: scale, kCIInputAspectRatioKey: 1])
        } else if scale > 1 {
            out = out.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
        }
        // Core Image is y-up: flip the top-left based rect.
        let x = rect.minX.rounded(), y = (CGFloat(height) - rect.maxY).rounded()
        out = out.transformed(by: CGAffineTransform(translationX: x, y: y))
        return out.cropped(to: canvas).composited(over: background)
    }

    /// Aspect-fit `image` into a `width`×`height` canvas on black.
    static func fitted(_ image: CIImage, width: Int, height: Int) -> CIImage {
        let rect = CanvasTransform().imageRect(image.extent.size, in: CGSize(width: width, height: height))
        return placed(image, in: rect, width: width, height: height)
    }

    func encode(_ image: CIImage, to texture: MTLTexture, commandBuffer: MTLCommandBuffer) throws {
        try render(Self.fitted(image, width: texture.width, height: texture.height), to: texture, commandBuffer: commandBuffer)
    }

    func encode(_ image: CIImage, in rect: CGRect, to texture: MTLTexture, commandBuffer: MTLCommandBuffer) throws {
        try render(Self.placed(image, in: rect, width: texture.width, height: texture.height), to: texture, commandBuffer: commandBuffer)
    }

    private func render(_ composed: CIImage, to texture: MTLTexture, commandBuffer: MTLCommandBuffer) throws {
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
    /// Where the image goes, in this view's points (top-left origin).
    private var rect: CGRect = .zero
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
            fallback.contentMode = .scaleToFill
            addSubview(fallback)
        }
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    func show(_ newImage: CIImage?, rect newRect: CGRect) {
        let imageChanged = newImage !== image
        guard imageChanged || newRect != rect else { return }
        image = newImage
        rect = newRect
        if let metal {
            metal.setNeedsDisplay()
        } else {
            fallback.frame = newRect
            if imageChanged {
                fallback.image = newImage.flatMap { try? IntelligentPhotoEngine.cgImage($0) }.map { UIImage(cgImage: $0) }
            }
        }
    }

    func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) { view.setNeedsDisplay() }

    func draw(in view: MTKView) {
        guard let drawer = MetalPreviewDrawer.shared, let image else { return }
        if inFlight { dirty = true; return }
        guard view.bounds.width > 0, view.bounds.height > 0,
              let drawable = view.currentDrawable, let buffer = drawer.queue.makeCommandBuffer() else { return }
        let sx = view.drawableSize.width / view.bounds.width, sy = view.drawableSize.height / view.bounds.height
        let pixels = CGRect(x: rect.minX * sx, y: rect.minY * sy, width: rect.width * sx, height: rect.height * sy)
        do { try drawer.encode(image, in: pixels, to: drawable.texture, commandBuffer: buffer) } catch { return }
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
    /// Image placement in the view's coordinate space (see `CanvasTransform`).
    let rect: CGRect
    func makeUIView(context: Context) -> PreviewCanvas { PreviewCanvas(frame: .zero) }
    func updateUIView(_ view: PreviewCanvas, context: Context) { view.show(image, rect: rect) }
}
