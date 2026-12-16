import SwiftUI

// MARK: Histogram

struct HistogramView: View {
    let histogram: Histogram

    var body: some View {
        Canvas { ctx, size in
            let all = histogram.red + histogram.green + histogram.blue + histogram.luma
            // Square-root scale keeps mid-tones readable next to clipped spikes.
            let peak = sqrt(Double(all.max() ?? 0))
            guard peak > 0 else { return }
            func area(_ bins: [Float]) -> Path {
                var p = Path()
                let step = size.width / CGFloat(max(1, bins.count - 1))
                p.move(to: CGPoint(x: 0, y: size.height))
                for (i, v) in bins.enumerated() {
                    let h = CGFloat(sqrt(Double(max(0, v))) / peak) * size.height
                    p.addLine(to: CGPoint(x: CGFloat(i) * step, y: size.height - h))
                }
                p.addLine(to: CGPoint(x: size.width, y: size.height))
                p.closeSubpath()
                return p
            }
            ctx.fill(area(histogram.luma), with: .color(.white.opacity(0.22)))
            ctx.blendMode = .screen
            ctx.fill(area(histogram.red), with: .color(Color(red: 0.95, green: 0.25, blue: 0.25).opacity(0.55)))
            ctx.fill(area(histogram.green), with: .color(Color(red: 0.3, green: 0.9, blue: 0.4).opacity(0.5)))
            ctx.fill(area(histogram.blue), with: .color(Color(red: 0.3, green: 0.5, blue: 1).opacity(0.55)))
        }
        .frame(width: 128, height: 54)
        .padding(6)
        .background(.black.opacity(0.45), in: RoundedRectangle(cornerRadius: 8))
        .accessibilityLabel("Biểu đồ sáng tối")
    }
}

// MARK: Tone curve

struct CurveEditor: View {
    @Binding var curve: ToneCurve
    let onBegin: () -> Void
    @State private var active: Int?

    init(curve: Binding<ToneCurve>, onBegin: @escaping () -> Void = {}) {
        _curve = curve
        self.onBegin = onBegin
    }

    var body: some View {
        GeometryReader { geo in
            let size = geo.size
            let points = curve.points.enumerated().map { i, y in
                CGPoint(x: CGFloat(ToneCurve.inputs[i]) * size.width, y: (1 - CGFloat(y)) * size.height)
            }
            ZStack {
                Path { p in
                    for i in 1..<4 {
                        let f = CGFloat(i) / 4
                        p.move(to: CGPoint(x: f * size.width, y: 0)); p.addLine(to: CGPoint(x: f * size.width, y: size.height))
                        p.move(to: CGPoint(x: 0, y: f * size.height)); p.addLine(to: CGPoint(x: size.width, y: f * size.height))
                    }
                }.stroke(.white.opacity(0.08), lineWidth: 1)
                Path { p in p.move(to: CGPoint(x: 0, y: size.height)); p.addLine(to: CGPoint(x: size.width, y: 0)) }
                    .stroke(.white.opacity(0.18), style: StrokeStyle(lineWidth: 1, dash: [3, 3]))
                Self.smooth(points).stroke(Theme.accent, lineWidth: 2)
                ForEach(points.indices, id: \.self) { i in
                    Circle()
                        .fill(active == i ? Theme.accent : Color.white)
                        .frame(width: 12, height: 12)
                        .position(points[i])
                }
            }
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { value in
                        if active == nil {
                            active = Self.nearest(x: value.startLocation.x / max(1, size.width))
                            onBegin()
                        }
                        guard let i = active else { return }
                        var next = curve
                        next.points[i] = Double(min(1, max(0, 1 - value.location.y / max(1, size.height))))
                        curve = next
                    }
                    .onEnded { _ in active = nil }
            )
            .simultaneousGesture(TapGesture(count: 2).onEnded { onBegin(); curve = ToneCurve() })
        }
        .frame(height: 150)
        .background(Color.white.opacity(0.04), in: RoundedRectangle(cornerRadius: 8))
        .accessibilityElement()
        .accessibilityLabel("Đường cong")
        .accessibilityHint("Kéo các điểm lên xuống. Chạm đúp để đặt lại.")
    }

    static func nearest(x: CGFloat) -> Int {
        var best = 0
        for (i, input) in ToneCurve.inputs.enumerated() where abs(CGFloat(input) - x) < abs(CGFloat(ToneCurve.inputs[best]) - x) { best = i }
        return best
    }

    /// Catmull-Rom through the points, drawn as cubic Béziers.
    static func smooth(_ p: [CGPoint]) -> Path {
        var path = Path()
        guard let first = p.first else { return path }
        path.move(to: first)
        for i in 0..<(p.count - 1) {
            let p0 = p[max(0, i - 1)], p1 = p[i], p2 = p[i + 1], p3 = p[min(p.count - 1, i + 2)]
            let c1 = CGPoint(x: p1.x + (p2.x - p0.x) / 6, y: p1.y + (p2.y - p0.y) / 6)
            let c2 = CGPoint(x: p2.x - (p3.x - p1.x) / 6, y: p2.y - (p3.y - p1.y) / 6)
            path.addCurve(to: p2, control1: c1, control2: c2)
        }
        return path
    }
}

// MARK: Crop

enum CropHandle: CaseIterable {
    case move, topLeading, topTrailing, bottomLeading, bottomTrailing
}

enum CropGeometry {
    static let unit = CGRect(x: 0, y: 0, width: 1, height: 1)

    /// Normalized crop (y up) → rect in view points inside `image`.
    static func viewRect(_ crop: CGRect?, in image: CGRect) -> CGRect {
        let c = crop ?? unit
        return CGRect(x: image.minX + c.minX * image.width, y: image.minY + (1 - c.maxY) * image.height,
                      width: c.width * image.width, height: c.height * image.height)
    }

    /// Rect in view points → normalized crop (y up).
    static func normalized(_ v: CGRect, in image: CGRect) -> CGRect {
        guard image.width > 0, image.height > 0 else { return unit }
        let w = v.width / image.width, h = v.height / image.height
        let x = (v.minX - image.minX) / image.width
        let top = (v.minY - image.minY) / image.height
        return CGRect(x: x, y: 1 - top - h, width: w, height: h).intersection(unit)
    }

    /// Largest centered crop with `aspect` (width / height in pixels).
    static func fit(aspect: CGFloat, imageAspect: CGFloat) -> CGRect {
        guard aspect > 0, imageAspect > 0 else { return unit }
        if aspect > imageAspect {
            let h = imageAspect / aspect
            return CGRect(x: 0, y: (1 - h) / 2, width: 1, height: h)
        }
        let w = aspect / imageAspect
        return CGRect(x: (1 - w) / 2, y: 0, width: w, height: 1)
    }

    /// Drag result in view coordinates (y down). Corners resize from the
    /// opposite corner, keeping `aspect` when set; everything stays in `bounds`.
    static func adjust(_ start: CGRect, handle: CropHandle, translation t: CGSize, bounds: CGRect, aspect: CGFloat?, minSize: CGFloat = 44) -> CGRect {
        if handle == .move {
            let x = min(bounds.maxX - start.width, max(bounds.minX, start.minX + t.width))
            let y = min(bounds.maxY - start.height, max(bounds.minY, start.minY + t.height))
            return CGRect(x: x, y: y, width: start.width, height: start.height)
        }
        let leading = handle == .topLeading || handle == .bottomLeading
        let top = handle == .topLeading || handle == .topTrailing
        let sx: CGFloat = leading ? -1 : 1, sy: CGFloat = top ? -1 : 1
        let ax = leading ? start.maxX : start.minX, ay = top ? start.maxY : start.minY
        let px = (leading ? start.minX : start.maxX) + t.width, py = (top ? start.minY : start.maxY) + t.height
        let maxW = leading ? ax - bounds.minX : bounds.maxX - ax
        let maxH = top ? ay - bounds.minY : bounds.maxY - ay
        let floorW = min(minSize, maxW), floorH = min(minSize, maxH)
        var w = min(maxW, max(floorW, (px - ax) * sx))
        var h = min(maxH, max(floorH, (py - ay) * sy))
        if let a = aspect, a > 0 {
            if w / max(h, 0.0001) > a { w = h * a } else { h = w / a }
            if w > maxW { w = maxW; h = w / a }
            if h > maxH { h = maxH; w = h * a }
        }
        return CGRect(x: sx < 0 ? ax - w : ax, y: sy < 0 ? ay - h : ay, width: w, height: h)
    }
}

struct CropOverlay: View {
    /// Where the (uncropped) image is drawn, in view points.
    let image: CGRect
    @Binding var crop: CGRect?
    let aspect: CGFloat?
    let onBegin: () -> Void
    @State private var start: CGRect?

    init(image: CGRect, crop: Binding<CGRect?>, aspect: CGFloat?, onBegin: @escaping () -> Void = {}) {
        self.image = image
        _crop = crop
        self.aspect = aspect
        self.onBegin = onBegin
    }

    var body: some View {
        let frame = CropGeometry.viewRect(crop, in: image)
        ZStack(alignment: .topLeading) {
            Path { p in p.addRect(image); p.addRect(frame) }
                .fill(Color.black.opacity(0.55), style: FillStyle(eoFill: true))
            Path { p in
                for i in 1...2 {
                    let f = CGFloat(i) / 3
                    p.move(to: CGPoint(x: frame.minX + frame.width * f, y: frame.minY)); p.addLine(to: CGPoint(x: frame.minX + frame.width * f, y: frame.maxY))
                    p.move(to: CGPoint(x: frame.minX, y: frame.minY + frame.height * f)); p.addLine(to: CGPoint(x: frame.maxX, y: frame.minY + frame.height * f))
                }
            }.stroke(.white.opacity(0.35), lineWidth: 0.5)
            Path { p in p.addRect(frame) }.stroke(.white, lineWidth: 1.2)
            Color.white.opacity(0.001)
                .frame(width: max(1, frame.width - 44), height: max(1, frame.height - 44))
                .position(x: frame.midX, y: frame.midY)
                .gesture(drag(.move, frame))
            ForEach([CropHandle.topLeading, .topTrailing, .bottomLeading, .bottomTrailing], id: \.self) { handle in
                corner(handle)
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
                    .position(point(handle, frame))
                    .gesture(drag(handle, frame))
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func point(_ handle: CropHandle, _ r: CGRect) -> CGPoint {
        switch handle {
        case .topLeading: return CGPoint(x: r.minX, y: r.minY)
        case .topTrailing: return CGPoint(x: r.maxX, y: r.minY)
        case .bottomLeading: return CGPoint(x: r.minX, y: r.maxY)
        case .bottomTrailing, .move: return CGPoint(x: r.maxX, y: r.maxY)
        }
    }

    private func corner(_ handle: CropHandle) -> some View {
        let leading = handle == .topLeading || handle == .bottomLeading
        let top = handle == .topLeading || handle == .topTrailing
        return Path { p in
            let c = CGPoint(x: 22, y: 22), l: CGFloat = 16
            p.move(to: CGPoint(x: c.x + (leading ? l : -l), y: c.y))
            p.addLine(to: c)
            p.addLine(to: CGPoint(x: c.x, y: c.y + (top ? l : -l)))
        }
        .stroke(.white, style: StrokeStyle(lineWidth: 3, lineCap: .round, lineJoin: .round))
    }

    private func drag(_ handle: CropHandle, _ frame: CGRect) -> some Gesture {
        DragGesture(minimumDistance: 1)
            .onChanged { value in
                let origin = start ?? frame
                if start == nil { start = origin; onBegin() }
                let next = CropGeometry.adjust(origin, handle: handle, translation: value.translation, bounds: image, aspect: aspect)
                crop = CropGeometry.normalized(next, in: image)
            }
            .onEnded { _ in start = nil }
    }
}

// MARK: Color band picker

struct ColorBandPicker: View {
    @Binding var selection: ColorBand
    let edited: Set<ColorBand>

    var body: some View {
        HStack(spacing: 0) {
            ForEach(ColorBand.allCases) { band in
                Button { selection = band } label: {
                    VStack(spacing: 4) {
                        Circle()
                            .fill(Color(hue: band.center / 360, saturation: 0.8, brightness: 0.95))
                            .frame(width: 22, height: 22)
                            .overlay(Circle().stroke(selection == band ? Color.white : Color.clear, lineWidth: 2).padding(-3))
                        Circle().fill(edited.contains(band) ? Theme.accent : Color.clear).frame(width: 4, height: 4)
                    }
                    .frame(maxWidth: .infinity)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(band.title)
                .accessibilityAddTraits(selection == band ? .isSelected : [])
            }
        }
    }
}
