import SwiftUI

/// The editing surface. It shows the image produced by `MockupCompositor` and
/// edits layers directly: tap selects (tap again cycles through stacked layers),
/// one finger drags, pinch scales, two fingers rotate, and library cards can be
/// dropped at a position. Everything is written back through the store.
struct MockupCanvas: View {
    @ObservedObject var store: MockupStudioStore

    @State private var gestureStart: MockupLayer?
    @State private var guideVertical = false
    @State private var guideHorizontal = false

    var body: some View {
        GeometryReader { proxy in
            let size = (store.canvasImage?.size).flatMap { $0.width > 0 && $0.height > 0 ? $0 : nil } ?? store.baseSize
            let fitted = fittedSize(size, in: proxy.size)
            ZStack {
                Rectangle().fill(Color.black)
                if let image = store.canvasImage {
                    Image(uiImage: image).resizable().interpolation(.high)
                }
                selectionOverlay(fitted: fitted)
                guides(fitted: fitted)
                if store.isRendering {
                    ProgressView().controlSize(.small).tint(.white).padding(6)
                        .background(.black.opacity(0.55), in: Capsule())
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
                        .padding(8)
                        .allowsHitTesting(false)
                }
            }
            .frame(width: fitted.width, height: fitted.height)
            .clipped()
            .contentShape(Rectangle())
            // Gestures sit on the fitted canvas itself so every location is in canvas points.
            .gesture(
                SpatialTapGesture().onEnded { value in
                    store.selectLayer(at: value.location, canvas: fitted)
                }
            )
            .simultaneousGesture(dragGesture(fitted: fitted))
            .simultaneousGesture(magnifyGesture())
            .simultaneousGesture(rotateGesture())
            .dropDestination(for: String.self) { items, location in
                guard let id = items.first, let asset = MockupCatalog.asset(id) else { return false }
                store.add(asset, at: CGPoint(x: location.x / max(1, fitted.width), y: location.y / max(1, fitted.height)))
                return true
            }
            .overlay(Rectangle().stroke(MockupTheme.stroke, lineWidth: 1).allowsHitTesting(false))
            .position(x: proxy.size.width / 2, y: proxy.size.height / 2)
        }
        .accessibilityLabel("Khung ảnh. Chạm để chọn lớp, kéo để di chuyển, chụm hai ngón để phóng to, xoay hai ngón để xoay.")
    }

    // MARK: Overlays

    @ViewBuilder
    private func selectionOverlay(fitted: CGSize) -> some View {
        if let layer = store.selectedLayer, layer.visible, let asset = store.selectedAsset {
            if asset.kind == .overlay {
                let frame = MockupGeometry.overlayFrame(layer, asset: asset, canvas: fitted)
                Rectangle()
                    .stroke(MockupTheme.accent, style: StrokeStyle(lineWidth: 1.4, dash: [6, 4]))
                    .frame(width: frame.size.width, height: frame.size.height)
                    .rotationEffect(.degrees(layer.rotation))
                    .position(frame.center)
                    .allowsHitTesting(false)
            }
            Text(layer.locked ? "🔒 \(asset.name)" : asset.name)
                .font(.caption2.weight(.semibold))
                .padding(.horizontal, 8).padding(.vertical, 4)
                .background(.black.opacity(0.65), in: Capsule())
                .foregroundStyle(MockupTheme.accent)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .padding(8)
                .allowsHitTesting(false)
        }
    }

    private func guides(fitted: CGSize) -> some View {
        ZStack {
            if guideVertical {
                Rectangle().fill(MockupTheme.accent.opacity(0.9)).frame(width: 1, height: fitted.height)
            }
            if guideHorizontal {
                Rectangle().fill(MockupTheme.accent.opacity(0.9)).frame(width: fitted.width, height: 1)
            }
        }
        .allowsHitTesting(false)
    }

    // MARK: Gestures

    private func beginIfNeeded() -> MockupLayer? {
        if let gestureStart { return gestureStart }
        guard let layer = store.selectedLayer, layer.visible, !layer.locked else { return nil }
        store.beginEdit()
        gestureStart = layer
        return layer
    }

    private func finish() {
        gestureStart = nil
        guideVertical = false
        guideHorizontal = false
    }

    private func dragGesture(fitted: CGSize) -> some Gesture {
        DragGesture(minimumDistance: 4)
            .onChanged { value in
                guard let start = beginIfNeeded(), let asset = MockupCatalog.asset(start.assetID) else { return }
                let dx = Double(value.translation.width / max(1, fitted.width))
                let dy = Double(value.translation.height / max(1, fitted.height))
                var snapX = false, snapY = false
                store.update(start.id) { layer in
                    switch asset.kind {
                    case .overlay:
                        let x = MockupGeometry.snapped(start.x + dx), y = MockupGeometry.snapped(start.y + dy)
                        layer.x = x.value; layer.y = y.value
                        snapX = x.snapped; snapY = y.snapped
                    case .background:
                        layer.x = start.x + dx; layer.y = start.y + dy
                    case .scene:
                        // Dragging moves the photo inside the window.
                        layer.x = min(1, max(0, start.x - dx * 2))
                        layer.y = min(1, max(0, start.y - dy * 2))
                    }
                }
                guideVertical = snapX
                guideHorizontal = snapY
            }
            .onEnded { _ in finish() }
    }

    private func magnifyGesture() -> some Gesture {
        MagnifyGesture()
            .onChanged { value in
                guard let start = beginIfNeeded(), let asset = MockupCatalog.asset(start.assetID) else { return }
                let factor = Double(value.magnification)
                store.update(start.id) { layer in
                    switch asset.kind {
                    case .overlay:
                        layer.scale = min(MockupLayer.scaleRange.upperBound, max(MockupLayer.scaleRange.lowerBound, start.scale * factor))
                    case .background:
                        layer.scale = min(MockupLayer.backgroundInsetRange.upperBound,
                                          max(MockupLayer.backgroundInsetRange.lowerBound, start.scale * factor))
                    case .scene:
                        layer.scale = min(MockupLayer.sceneZoomRange.upperBound,
                                          max(MockupLayer.sceneZoomRange.lowerBound, start.scale * factor))
                    }
                }
            }
            .onEnded { _ in finish() }
    }

    private func rotateGesture() -> some Gesture {
        RotateGesture()
            .onChanged { value in
                guard let start = beginIfNeeded(), let asset = MockupCatalog.asset(start.assetID),
                      asset.kind == .overlay else { return }
                let snapped = MockupGeometry.snappedAngle(start.rotation + value.rotation.degrees)
                store.update(start.id) { $0.rotation = snapped.value }
            }
            .onEnded { _ in finish() }
    }

    private func fittedSize(_ content: CGSize, in container: CGSize) -> CGSize {
        guard content.width > 0, content.height > 0, container.width > 0, container.height > 0 else { return .zero }
        let scale = min(container.width / content.width, container.height / content.height)
        return CGSize(width: content.width * scale, height: content.height * scale)
    }
}
