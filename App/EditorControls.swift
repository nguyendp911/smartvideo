import SwiftUI
import UIKit

enum Theme {
    static let accent = Color(red: 0.89, green: 0.75, blue: 0.49)
    static let background = Color(red: 0.043, green: 0.047, blue: 0.055)
    static let panel = Color(red: 0.075, green: 0.08, blue: 0.09)
    static let bar = Color(red: 0.055, green: 0.06, blue: 0.068)
}

enum EditorTab: String, CaseIterable, Identifiable {
    case ai, light, color, detail, retouch, regions, body, crop, export
    var id: Self { self }
    var title: String {
        switch self {
        case .ai: return "AI"
        case .light: return "Ánh sáng"
        case .color: return "Màu"
        case .detail: return "Chi tiết"
        case .retouch: return "Sửa ảnh"
        case .regions: return "Vùng AI"
        case .body: return "Hình thể"
        case .crop: return "Bố cục"
        case .export: return "Xuất"
        }
    }
    var icon: String {
        switch self {
        case .ai: return "wand.and.stars"
        case .light: return "sun.max"
        case .color: return "paintpalette"
        case .detail: return "camera.aperture"
        case .retouch: return "bandage"
        case .regions: return "person.crop.rectangle"
        case .body: return "figure.stand"
        case .crop: return "crop.rotate"
        case .export: return "square.and.arrow.up"
        }
    }
}

/// Tap tools of the "Sửa ảnh" tab; only one is active at a time.
enum RetouchTool: String, CaseIterable, Identifiable {
    case none, remove, heal, glass
    var id: Self { self }
    var title: String {
        switch self {
        case .none: return "Tắt"
        case .remove: return "Xóa vật thể"
        case .heal: return "Sao chép"
        case .glass: return "Giảm lóa"
        }
    }
}

/// Maps an engine value range to a 0…1 track position. When the neutral value
/// lies inside the range it sits at the middle of the track, so asymmetric
/// ranges (contrast 0.65…1.5) still read as −100…+100 around zero.
struct SliderScale: Equatable {
    let lower: Double
    let upper: Double
    let neutral: Double?

    init(_ range: ClosedRange<Double>, neutral: Double?) {
        lower = range.lowerBound
        upper = range.upperBound
        self.neutral = neutral.map { min(range.upperBound, max(range.lowerBound, $0)) }
    }

    var isCentered: Bool {
        guard let n = neutral else { return false }
        return n > lower && n < upper
    }

    var neutralPosition: Double? { neutral.map { position($0) } }

    func position(_ value: Double) -> Double {
        guard upper > lower else { return 0 }
        let v = min(upper, max(lower, value))
        if isCentered, let n = neutral {
            return v < n ? 0.5 * (v - lower) / (n - lower) : 0.5 + 0.5 * (v - n) / (upper - n)
        }
        return (v - lower) / (upper - lower)
    }

    func value(_ position: Double) -> Double {
        let t = min(1, max(0, position))
        if isCentered, let n = neutral {
            return t < 0.5 ? lower + (n - lower) * t / 0.5 : n + (upper - n) * (t - 0.5) / 0.5
        }
        return lower + (upper - lower) * t
    }

    /// −100…+100 around a centered neutral, otherwise distance from the
    /// neutral end (0…100, or −100…0 when neutral is the upper bound).
    func amount(_ value: Double) -> Int {
        let t = position(value)
        guard let n = neutralPosition else { return Int((t * 100).rounded()) }
        return Int(((t - n) * (isCentered ? 200 : 100)).rounded())
    }
}

/// UISlider with a bipolar fill drawn from the neutral point, a neutral tick,
/// a detent with haptic feedback and double-tap to reset. Being a UIControl it
/// cooperates with the panel's vertical scroll view.
final class ProUISlider: UISlider {
    var neutralPosition: Float? { didSet { if neutralPosition != oldValue { setNeedsLayout() } } }
    var accentColor: UIColor = .white { didSet { fill.backgroundColor = accentColor.cgColor } }
    var onChange: ((Float) -> Void)?
    var onEditing: ((Bool) -> Void)?
    var onReset: (() -> Void)?

    private let track = CALayer()
    private let fill = CALayer()
    private let tick = CALayer()
    private let selection = UISelectionFeedbackGenerator()
    private var snapped = false
    static let detent: Float = 0.012

    private static let thumb: UIImage = {
        UIGraphicsImageRenderer(size: CGSize(width: 28, height: 28)).image { c in
            c.cgContext.setShadow(offset: CGSize(width: 0, height: 1), blur: 3, color: UIColor(white: 0, alpha: 0.55).cgColor)
            UIColor.white.setFill()
            c.cgContext.fillEllipse(in: CGRect(x: 5, y: 5, width: 18, height: 18))
        }
    }()

    override init(frame: CGRect) {
        super.init(frame: frame)
        minimumValue = 0
        maximumValue = 1
        setMinimumTrackImage(UIImage(), for: .normal)
        setMaximumTrackImage(UIImage(), for: .normal)
        setThumbImage(Self.thumb, for: .normal)
        setThumbImage(Self.thumb, for: .highlighted)
        track.backgroundColor = UIColor(white: 1, alpha: 0.16).cgColor
        tick.backgroundColor = UIColor(white: 1, alpha: 0.5).cgColor
        fill.backgroundColor = accentColor.cgColor
        // Inserted bottom-up: track, then fill, then tick; the thumb stays on top.
        for sublayer in [tick, fill, track] { layer.insertSublayer(sublayer, at: 0) }
        addTarget(self, action: #selector(changed), for: .valueChanged)
        addTarget(self, action: #selector(began), for: .touchDown)
        addTarget(self, action: #selector(ended), for: [.touchUpInside, .touchUpOutside, .touchCancel])
        let reset = UITapGestureRecognizer(target: self, action: #selector(resetTapped))
        reset.numberOfTapsRequired = 2
        reset.cancelsTouchesInView = false
        addGestureRecognizer(reset)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    override func setValue(_ value: Float, animated: Bool) {
        super.setValue(value, animated: animated)
        setNeedsLayout()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        let bar = trackRect(forBounds: bounds)
        let height: CGFloat = 3, y = bounds.midY - height / 2
        track.frame = CGRect(x: bar.minX, y: y, width: bar.width, height: height)
        track.cornerRadius = height / 2
        let x = thumbRect(forBounds: bounds, trackRect: bar, value: value).midX
        let origin = neutralPosition.map { thumbRect(forBounds: bounds, trackRect: bar, value: $0).midX } ?? bar.minX
        fill.frame = CGRect(x: min(x, origin), y: y, width: abs(x - origin), height: height)
        fill.cornerRadius = height / 2
        if let n = neutralPosition, n > 0.001, n < 0.999 {
            tick.isHidden = false
            tick.frame = CGRect(x: origin - 1, y: bounds.midY - 6, width: 2, height: 12)
            tick.cornerRadius = 1
        } else {
            tick.isHidden = true
        }
        CATransaction.commit()
    }

    @objc private func began() { selection.prepare(); snapped = false; onEditing?(true) }
    @objc private func ended() { onEditing?(false) }

    @objc private func changed() {
        if let n = neutralPosition, abs(value - n) < Self.detent {
            super.setValue(n, animated: false)
            if !snapped { selection.selectionChanged(); snapped = true }
        } else {
            snapped = false
        }
        setNeedsLayout()
        layoutIfNeeded()
        onChange?(value)
    }

    @objc private func resetTapped() {
        selection.selectionChanged()
        onReset?()
    }
}

struct TrackSlider: UIViewRepresentable {
    var position: Double
    var neutral: Double?
    var accent: UIColor
    var onChange: (Double) -> Void
    var onEditing: (Bool) -> Void
    var onReset: () -> Void

    func makeUIView(context: Context) -> ProUISlider {
        let slider = ProUISlider(frame: .zero)
        configure(slider)
        return slider
    }

    func updateUIView(_ slider: ProUISlider, context: Context) { configure(slider) }

    private func configure(_ slider: ProUISlider) {
        slider.neutralPosition = neutral.map { Float($0) }
        slider.accentColor = accent
        let change = onChange, editing = onEditing, reset = onReset
        slider.onChange = { change(Double($0)) }
        slider.onEditing = editing
        slider.onReset = reset
        if !slider.isTracking, abs(Double(slider.value) - position) > 0.0005 {
            slider.setValue(Float(position), animated: false)
        }
    }
}

/// Editor slider: label, signed value readout and a bipolar track.
struct ProSlider: View {
    enum Unit { case signed, percent, degrees }
    let title: String
    @Binding var value: Double
    let range: ClosedRange<Double>
    var neutral: Double? = nil
    /// Value restored by double-tap; defaults to the neutral value.
    var reset: Double? = nil
    var unit: Unit = .signed
    var onEditing: (Bool) -> Void = { _ in }

    private var scale: SliderScale { SliderScale(range, neutral: neutral) }
    private var resetValue: Double { reset ?? neutral ?? range.lowerBound }

    var label: String {
        switch unit {
        case .degrees:
            return String(format: "%.1f°", value)
        case .percent:
            return "\(Int((scale.position(value) * 100).rounded()))"
        case .signed:
            let a = scale.amount(value)
            if a < 0 { return "−\(-a)" }
            return scale.isCentered && a > 0 ? "+\(a)" : "\(a)"
        }
    }

    var body: some View {
        let changed = abs(value - resetValue) > 0.0005
        let scale = self.scale
        let binding = $value
        let resetTo = resetValue, editing = onEditing
        VStack(spacing: 0) {
            HStack {
                Text(title).font(.system(size: 13, weight: .medium)).foregroundStyle(.white.opacity(0.88))
                Spacer()
                Text(label).font(.system(size: 12, weight: .semibold).monospacedDigit())
                    .foregroundStyle(changed ? Theme.accent : Color.white.opacity(0.4))
            }
            TrackSlider(position: scale.position(value), neutral: scale.neutralPosition, accent: UIColor(Theme.accent),
                        onChange: { binding.wrappedValue = scale.value($0) },
                        onEditing: onEditing,
                        onReset: { editing(true); binding.wrappedValue = resetTo; editing(false) })
                .frame(height: 30)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(title)
        .accessibilityValue(label)
        .accessibilityAdjustableAction { direction in
            let t = scale.position(value)
            switch direction {
            case .increment: value = scale.value(t + 0.02)
            case .decrement: value = scale.value(t - 0.02)
            @unknown default: break
            }
        }
    }
}

struct BarIcon: View {
    let symbol: String
    let label: String
    var body: some View {
        Image(systemName: symbol)
            .font(.system(size: 17, weight: .regular))
            .frame(width: 40, height: 40)
            .contentShape(Rectangle())
            .accessibilityLabel(label)
    }
}

func sectionHeader(_ text: String) -> some View {
    Text(text.uppercased())
        .font(.system(size: 11, weight: .semibold))
        .tracking(1.2)
        .foregroundStyle(.white.opacity(0.5))
        .padding(.top, 4)
}
