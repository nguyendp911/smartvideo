import SwiftUI

/// Layer stack: select, show/hide, lock, reorder, duplicate, delete.
struct MockupLayerList: View {
    @ObservedObject var store: MockupStudioStore

    var body: some View {
        if store.layers.isEmpty {
            VStack(spacing: 8) {
                Image(systemName: "square.3.layers.3d").font(.largeTitle).foregroundStyle(.secondary)
                Text("Chưa có lớp nào.\nChọn một mockup trong thư viện để thêm vào ảnh.")
                    .font(.footnote).foregroundStyle(.secondary).multilineTextAlignment(.center)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity).padding()
        } else {
            ScrollView {
                VStack(spacing: 6) {
                    // Top of the stack first, like every layer panel.
                    ForEach(store.layers.reversed()) { layer in row(layer) }
                }
                .padding(12)
            }
        }
    }

    private func row(_ layer: MockupLayer) -> some View {
        let asset = store.asset(for: layer)
        let selected = store.selectedID == layer.id
        return HStack(spacing: 8) {
            Button { store.select(layer.id) } label: {
                HStack(spacing: 10) {
                    Group {
                        if let asset, let image = MockupAssetLoader.thumbnail(for: asset) {
                            Image(uiImage: image).resizable().scaledToFill()
                        } else { Color.gray }
                    }
                    .frame(width: 40, height: 40).clipShape(RoundedRectangle(cornerRadius: 7))
                    VStack(alignment: .leading, spacing: 2) {
                        Text(asset?.name ?? layer.assetID).font(.footnote.weight(.semibold)).lineLimit(1)
                        Text(asset.map { $0.kind == .overlay ? "\(layer.blend.title) · \(Int(layer.opacity * 100))%" : $0.kind.title } ?? "")
                            .font(.caption2).foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 0)
                }
            }
            .buttonStyle(.plain)

            iconButton(layer.visible ? "eye" : "eye.slash", label: layer.visible ? "Ẩn lớp" : "Hiện lớp") { store.toggleVisible(layer.id) }
            iconButton(layer.locked ? "lock.fill" : "lock.open", label: layer.locked ? "Mở khóa lớp" : "Khóa lớp", tint: layer.locked ? MockupTheme.accent : nil) { store.toggleLocked(layer.id) }
            Menu {
                Button { store.move(layer.id, by: 1) } label: { Label("Đưa lên trên", systemImage: "arrow.up") }
                Button { store.move(layer.id, by: -1) } label: { Label("Đưa xuống dưới", systemImage: "arrow.down") }
                Button { store.duplicate(layer.id) } label: { Label("Nhân bản", systemImage: "plus.square.on.square") }
                Button(role: .destructive) { store.delete(layer.id) } label: { Label("Xóa lớp", systemImage: "trash") }
            } label: {
                Image(systemName: "ellipsis.circle").font(.body).frame(width: 30, height: 34)
            }
            .accessibilityLabel("Thao tác lớp")
        }
        .padding(8)
        .background(selected ? MockupTheme.accent.opacity(0.14) : MockupTheme.panel, in: RoundedRectangle(cornerRadius: 11))
        .overlay(RoundedRectangle(cornerRadius: 11).stroke(selected ? MockupTheme.accent.opacity(0.7) : MockupTheme.stroke, lineWidth: 1))
        .opacity(layer.visible ? 1 : 0.55)
    }

    private func iconButton(_ symbol: String, label: String, tint: Color? = nil, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).font(.subheadline).foregroundStyle(tint ?? .white).frame(width: 30, height: 34)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }
}

/// All adjustments of the selected layer. Controls that make no sense for the
/// layer's kind are hidden instead of being shown disabled.
struct MockupProperties: View {
    @ObservedObject var store: MockupStudioStore

    var body: some View {
        if let layer = store.selectedLayer, let asset = store.selectedAsset {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    header(layer, asset)
                    if layer.locked {
                        Label("Lớp đang khóa. Mở khóa trong tab Lớp để chỉnh sửa.", systemImage: "lock.fill")
                            .font(.caption).foregroundStyle(MockupTheme.accent)
                    }
                    Group {
                        if asset.kind != .background {
                            slider("Độ mờ đục (Opacity)", layer.opacity, 0...1, id: layer.id, format: percent) { $0.opacity = $1 }
                        }
                        if asset.kind == .overlay { blendPicker(layer) }
                        transformSection(layer, asset)
                        slider("Làm mờ (Blur)", layer.blur, 0...40, id: layer.id, format: { String(format: "%.0f", $0) }) { $0.blur = $1 }
                        slider("Độ sáng", layer.brightness, -1...1, id: layer.id, format: signed) { $0.brightness = $1 }
                        slider("Tương phản", layer.contrast, 0.5...2, id: layer.id, format: { String(format: "%.2f×", $0) }) { $0.contrast = $1 }
                        slider("Bão hòa", layer.saturation, 0...2, id: layer.id, format: { String(format: "%.2f×", $0) }) { $0.saturation = $1 }
                        if asset.kind == .overlay { maskSection(layer) }
                    }
                    .disabled(layer.locked)

                    Button {
                        store.reset(layer.id)
                    } label: {
                        Label("Đặt lại thiết lập", systemImage: "arrow.counterclockwise").frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.bordered).tint(MockupTheme.accent).disabled(layer.locked)
                }
                .padding(14)
            }
        } else {
            VStack(spacing: 8) {
                Image(systemName: "slider.horizontal.3").font(.largeTitle).foregroundStyle(.secondary)
                Text("Chọn một lớp trên khung ảnh hoặc trong tab Lớp để chỉnh.")
                    .font(.footnote).foregroundStyle(.secondary).multilineTextAlignment(.center)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity).padding()
        }
    }

    // MARK: Sections

    private func header(_ layer: MockupLayer, _ asset: MockupAsset) -> some View {
        HStack(spacing: 10) {
            if let image = MockupAssetLoader.thumbnail(for: asset) {
                Image(uiImage: image).resizable().scaledToFill().frame(width: 46, height: 46).clipShape(RoundedRectangle(cornerRadius: 8))
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(asset.name).font(.headline)
                Text(asset.category.title).font(.caption).foregroundStyle(MockupTheme.accent)
            }
            Spacer()
        }
    }

    @ViewBuilder
    private func transformSection(_ layer: MockupLayer, _ asset: MockupAsset) -> some View {
        switch asset.kind {
        case .overlay:
            slider("Kích thước (Scale)", layer.scale, MockupLayer.scaleRange, id: layer.id, format: { String(format: "%.2f×", $0) }) { $0.scale = $1 }
            slider("Xoay (Rotation)", layer.rotation, -180...180, id: layer.id, format: { String(format: "%.0f°", $0) }) { $0.rotation = $1 }
            slider("Vị trí X", layer.x, -0.2...1.2, id: layer.id, format: percent) { $0.x = $1 }
            slider("Vị trí Y", layer.y, -0.2...1.2, id: layer.id, format: percent) { $0.y = $1 }
            HStack {
                toggle("Lật ngang", layer.flipHorizontal, id: layer.id) { $0.flipHorizontal = $1 }
                toggle("Lật dọc", layer.flipVertical, id: layer.id) { $0.flipVertical = $1 }
            }
        case .background:
            slider("Kích thước ảnh trên nền", layer.scale, MockupLayer.backgroundInsetRange, id: layer.id, format: percent) { $0.scale = $1 }
            slider("Vị trí ảnh X", layer.x, 0...1, id: layer.id, format: percent) { $0.x = $1 }
            slider("Vị trí ảnh Y", layer.y, 0...1, id: layer.id, format: percent) { $0.y = $1 }
        case .scene:
            slider("Thu phóng ảnh trong khung", layer.scale, MockupLayer.sceneZoomRange, id: layer.id, format: { String(format: "%.2f×", $0) }) { $0.scale = $1 }
            slider("Dịch ảnh ngang", layer.x, 0...1, id: layer.id, format: percent) { $0.x = $1 }
            slider("Dịch ảnh dọc", layer.y, 0...1, id: layer.id, format: percent) { $0.y = $1 }
        }
    }

    private func blendPicker(_ layer: MockupLayer) -> some View {
        HStack {
            Text("Chế độ hòa trộn").font(.footnote)
            Spacer()
            Picker("Chế độ hòa trộn", selection: Binding(
                get: { layer.blend },
                set: { value in store.beginEdit(); store.update(layer.id) { $0.blend = value } }
            )) {
                ForEach(MockupBlend.allCases) { Text($0.title).tag($0) }
            }
            .pickerStyle(.menu).tint(MockupTheme.accent)
        }
    }

    @ViewBuilder
    private func maskSection(_ layer: MockupLayer) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Mask").font(.footnote)
                Spacer()
                Picker("Loại mask", selection: Binding(
                    get: { layer.mask.kind },
                    set: { value in store.beginEdit(); store.update(layer.id) { $0.mask.kind = value } }
                )) {
                    ForEach(MockupMaskKind.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.menu).tint(MockupTheme.accent)
            }
            if layer.mask.isActive {
                slider("Vùng mask", layer.mask.size, 0...1, id: layer.id, format: percent) { $0.mask.size = $1 }
                slider("Độ mềm viền mask", layer.mask.feather, 0...1, id: layer.id, format: percent) { $0.mask.feather = $1 }
                toggle("Đảo mask", layer.mask.invert, id: layer.id) { $0.mask.invert = $1 }
            }
        }
    }

    // MARK: Controls

    private var percent: (Double) -> String { { String(format: "%.0f%%", $0 * 100) } }
    private var signed: (Double) -> String { { String(format: "%+.2f", $0) } }

    private func slider(
        _ title: String, _ value: Double, _ range: ClosedRange<Double>, id: UUID,
        format: (Double) -> String, apply: @escaping (inout MockupLayer, Double) -> Void
    ) -> some View {
        VStack(spacing: 3) {
            HStack {
                Text(title).font(.footnote)
                Spacer()
                Text(format(value)).font(.caption.monospacedDigit()).foregroundStyle(MockupTheme.accent)
            }
            Slider(
                value: Binding(get: { value }, set: { v in store.update(id) { apply(&$0, v) } }),
                in: range,
                onEditingChanged: { editing in if editing { store.beginEdit() } }
            )
            .tint(MockupTheme.accent)
        }
    }

    private func toggle(_ title: String, _ value: Bool, id: UUID, apply: @escaping (inout MockupLayer, Bool) -> Void) -> some View {
        Toggle(title, isOn: Binding(
            get: { value },
            set: { v in store.beginEdit(); store.update(id) { apply(&$0, v) } }
        ))
        .font(.footnote).tint(MockupTheme.accent)
    }
}
