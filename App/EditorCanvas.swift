import SwiftUI
import CoreImage

/// Zoom and pan of the editor canvas. Shared by the Metal renderer, the
/// overlay marks and tap hit-testing so all three always agree.
struct CanvasTransform: Equatable {
    static let maximumZoom: CGFloat = 8
    var zoom: CGFloat = 1
    var pan: CGSize = .zero

    /// Where the image is drawn inside a view of `view` size (points, y down).
    func imageRect(_ image: CGSize, in view: CGSize) -> CGRect {
        guard image.width > 0, image.height > 0, view.width > 0, view.height > 0 else { return .zero }
        let fit = min(view.width / image.width, view.height / image.height) * zoom
        let w = image.width * fit, h = image.height * fit
        return CGRect(x: (view.width - w) / 2 + pan.width, y: (view.height - h) / 2 + pan.height, width: w, height: h)
    }

    /// Limits zoom to 1…max and keeps the image covering the view while zoomed.
    func clamped(_ image: CGSize, in view: CGSize) -> CanvasTransform {
        var t = self
        t.zoom = min(Self.maximumZoom, max(1, zoom))
        let r = CanvasTransform(zoom: t.zoom).imageRect(image, in: view)
        let mx = max(0, (r.width - view.width) / 2), my = max(0, (r.height - view.height) / 2)
        t.pan = CGSize(width: min(mx, max(-mx, pan.width)), height: min(my, max(-my, pan.height)))
        return t
    }

    /// Zoom by `factor` keeping the image point under `anchor` fixed.
    func zoomed(to zoom: CGFloat, around anchor: CGPoint, image: CGSize, in view: CGSize) -> CanvasTransform {
        let target = min(Self.maximumZoom, max(1, zoom))
        let ratio = target / self.zoom
        let center = CGPoint(x: view.width / 2 + pan.width, y: view.height / 2 + pan.height)
        let d = CGSize(width: anchor.x - center.x, height: anchor.y - center.y)
        let moved = CGSize(width: pan.width + d.width * (1 - ratio), height: pan.height + d.height * (1 - ratio))
        return CanvasTransform(zoom: target, pan: moved).clamped(image, in: view)
    }

    /// View point → engine coordinates (0…1, y up); nil outside the image.
    static func normalized(_ p: CGPoint, in rect: CGRect) -> CGPoint? {
        guard rect.width > 0, rect.height > 0,
              p.x >= rect.minX, p.x <= rect.maxX, p.y >= rect.minY, p.y <= rect.maxY else { return nil }
        return CGPoint(x: (p.x - rect.minX) / rect.width, y: 1 - (p.y - rect.minY) / rect.height)
    }

    /// Engine coordinates (0…1, y up) → view point.
    static func point(_ n: CGPoint, in rect: CGRect) -> CGPoint {
        CGPoint(x: rect.minX + n.x * rect.width, y: rect.minY + (1 - n.y) * rect.height)
    }
}

/// Edit positions drawn over the photo so the user sees what each tap did.
struct CanvasMarks {
    enum Style { case removal, glass, healSource, healTarget, pending, brush }
    struct Spot {
        let center: CGPoint   // engine coordinates, y up
        let radius: CGFloat   // fraction of the image's shorter side
        let style: Style
    }
    struct Link { let from: CGPoint; let to: CGPoint }
    var spots: [Spot] = []
    var links: [Link] = []
    var ellipses: [BodyShapeAnchor] = []
    static let empty = CanvasMarks()
}

struct CanvasMarksView: View {
    let marks: CanvasMarks
    let rect: CGRect

    var body: some View {
        Canvas { ctx, _ in
            let m = min(rect.width, rect.height)
            func stroke(_ path: Path, _ color: Color, width: CGFloat = 1.5, dash: [CGFloat] = []) {
                // Dark halo keeps marks visible on bright and dark photos alike.
                ctx.stroke(path, with: .color(.black.opacity(0.45)), style: StrokeStyle(lineWidth: width + 1.5, dash: dash))
                ctx.stroke(path, with: .color(color), style: StrokeStyle(lineWidth: width, dash: dash))
            }
            for link in marks.links {
                var p = Path()
                p.move(to: CanvasTransform.point(link.from, in: rect))
                p.addLine(to: CanvasTransform.point(link.to, in: rect))
                stroke(p, .white.opacity(0.8), width: 1, dash: [3, 3])
            }
            for spot in marks.spots {
                let c = CanvasTransform.point(spot.center, in: rect)
                let r = max(4, spot.radius * m)
                let circle = Path(ellipseIn: CGRect(x: c.x - r, y: c.y - r, width: 2 * r, height: 2 * r))
                switch spot.style {
                case .removal:
                    ctx.fill(circle, with: .color(Theme.accent.opacity(0.18)))
                    stroke(circle, Theme.accent)
                case .glass:
                    ctx.fill(circle, with: .color(.white.opacity(0.10)))
                    stroke(circle, .white, dash: [4, 3])
                case .healSource:
                    stroke(circle, .white.opacity(0.85), width: 1, dash: [3, 3])
                case .healTarget:
                    stroke(circle, Theme.accent)
                case .pending:
                    stroke(circle, .white, dash: [5, 4])
                    var cross = Path()
                    cross.move(to: CGPoint(x: c.x - 5, y: c.y)); cross.addLine(to: CGPoint(x: c.x + 5, y: c.y))
                    cross.move(to: CGPoint(x: c.x, y: c.y - 5)); cross.addLine(to: CGPoint(x: c.x, y: c.y + 5))
                    stroke(cross, .white, width: 1.2)
                case .brush:
                    ctx.fill(circle, with: .color(.white.opacity(0.08)))
                    stroke(circle, .white, width: 1.5)
                }
            }
            for anchor in marks.ellipses {
                let c = CanvasTransform.point(CGPoint(x: anchor.x, y: anchor.y), in: rect)
                let rx = CGFloat(anchor.rx) * m, ry = CGFloat(anchor.ry) * m
                let shape = Path(ellipseIn: CGRect(x: -rx, y: -ry, width: 2 * rx, height: 2 * ry))
                    .applying(CGAffineTransform(rotationAngle: CGFloat(-anchor.angle)).concatenating(CGAffineTransform(translationX: c.x, y: c.y)))
                stroke(shape, Theme.accent, width: 1.3, dash: [5, 4])
            }
        }
    }
}

/// The photo canvas: GPU preview, pinch to zoom, drag to pan, double-tap to
/// zoom, press-and-hold to see the original, and tap tools.
struct EditorCanvas: View {
    let edited: CIImage
    let original: CIImage
    let forceOriginal: Bool
    let marks: CanvasMarks
    let tapEnabled: Bool
    let onTap: (CGPoint) -> Void
    /// When set, the canvas shows a crop frame and its own gestures pause.
    let crop: Binding<CGRect?>?
    let cropAspect: CGFloat?
    let onCropBegin: () -> Void

    init(edited: CIImage, original: CIImage, forceOriginal: Bool = false, marks: CanvasMarks = .empty, tapEnabled: Bool = false, onTap: @escaping (CGPoint) -> Void = { _ in },
         crop: Binding<CGRect?>? = nil, cropAspect: CGFloat? = nil, onCropBegin: @escaping () -> Void = {}) {
        self.edited = edited
        self.original = original
        self.forceOriginal = forceOriginal
        self.marks = marks
        self.tapEnabled = tapEnabled
        self.onTap = onTap
        self.crop = crop
        self.cropAspect = cropAspect
        self.onCropBegin = onCropBegin
    }

    private var cropping: Bool { crop != nil }

    @State private var transform = CanvasTransform()
    @State private var pinchStart: CanvasTransform?
    @State private var panStart: CGSize?
    @GestureState private var holding = false

    private var showingOriginal: Bool { forceOriginal || holding }

    var body: some View {
        GeometryReader { geo in
            let image = showingOriginal ? original : edited
            let size = image.extent.size
            let rect = transform.imageRect(size, in: geo.size)
            ZStack(alignment: .topLeading) {
                LivePreviewView(image: image, rect: rect)
                if !showingOriginal {
                    CanvasMarksView(marks: marks, rect: rect).allowsHitTesting(false)
                }
                if let crop, !showingOriginal {
                    CropOverlay(image: rect, crop: crop, aspect: cropAspect, onBegin: onCropBegin)
                }
                if showingOriginal {
                    badge("Ảnh gốc").padding(10).frame(maxWidth: .infinity, alignment: .top)
                }
                if transform.zoom > 1.01 {
                    badge("\(Int((transform.zoom * 100).rounded()))%")
                        .padding(10)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
                }
            }
            .contentShape(Rectangle())
            // A disabled gesture uses `.subviews`, not `.none`: `.none` would also
            // switch off every gesture inside (tap tools, crop handles).
            .gesture(tap(rect), including: tapEnabled ? .all : .subviews)
            .simultaneousGesture(hold, including: tapEnabled || cropping ? .subviews : .all)
            .simultaneousGesture(doubleTap(image: size, view: geo.size), including: tapEnabled || cropping ? .subviews : .all)
            .simultaneousGesture(magnify(image: size, view: geo.size), including: cropping ? .subviews : .all)
            .simultaneousGesture(pan(image: size, view: geo.size), including: cropping ? .subviews : .all)
        }
        .clipped()
        .onChange(of: edited.extent.size) { _, _ in transform = CanvasTransform() }
        .onChange(of: cropping) { _, _ in transform = CanvasTransform() }
    }

    private func badge(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 11, weight: .semibold).monospacedDigit())
            .padding(.horizontal, 9).padding(.vertical, 5)
            .background(.black.opacity(0.6), in: Capsule())
            .allowsHitTesting(false)
    }

    private func tap(_ rect: CGRect) -> some Gesture {
        SpatialTapGesture().onEnded { value in
            if let p = CanvasTransform.normalized(value.location, in: rect) { onTap(p) }
        }
    }

    private var hold: some Gesture {
        LongPressGesture(minimumDuration: 0.3, maximumDistance: 10)
            .sequenced(before: DragGesture(minimumDistance: 0))
            .updating($holding) { value, state, _ in
                if case .second(true, _) = value { state = true }
            }
    }

    private func doubleTap(image: CGSize, view: CGSize) -> some Gesture {
        SpatialTapGesture(count: 2).onEnded { value in
            if transform.zoom > 1.01 {
                transform = CanvasTransform()
            } else {
                transform = transform.zoomed(to: 2.5, around: value.location, image: image, in: view)
            }
        }
    }

    private func magnify(image: CGSize, view: CGSize) -> some Gesture {
        MagnifyGesture()
            .onChanged { value in
                let start = pinchStart ?? transform
                if pinchStart == nil { pinchStart = start }
                transform = start.zoomed(to: start.zoom * value.magnification, around: value.startLocation, image: image, in: view)
            }
            .onEnded { _ in
                pinchStart = nil
                if transform.zoom < 1.02 { transform = CanvasTransform() }
            }
    }

    private func pan(image: CGSize, view: CGSize) -> some Gesture {
        DragGesture(minimumDistance: 10)
            .onChanged { value in
                guard transform.zoom > 1.01, pinchStart == nil else { return }
                let start = panStart ?? transform.pan
                if panStart == nil { panStart = start }
                var next = transform
                next.pan = CGSize(width: start.width + value.translation.width, height: start.height + value.translation.height)
                transform = next.clamped(image, in: view)
            }
            .onEnded { _ in panStart = nil }
    }
}
