import SwiftUI

/// Top bar: close, undo / redo, duplicate, delete, saved layouts and "apply".
struct MockupToolbar: View {
    @ObservedObject var store: MockupStudioStore
    let onCancel: () -> Void
    let onDone: () -> Void
    @State private var askName = false
    @State private var layoutName = ""
    @State private var confirmClose = false

    var body: some View {
        HStack(spacing: 4) {
            Button("Hủy") {
                if store.hasChanges { confirmClose = true } else { onCancel() }
            }
            .padding(.horizontal, 10)

            Spacer(minLength: 4)

            icon("arrow.uturn.backward", "Hoàn tác", disabled: !store.canUndo) { store.undo() }
            icon("arrow.uturn.forward", "Làm lại", disabled: !store.canRedo) { store.redo() }
            icon("plus.square.on.square", "Nhân bản lớp", disabled: store.selectedLayer == nil) {
                if let id = store.selectedID { store.duplicate(id) }
            }
            icon("trash", "Xóa lớp", disabled: store.selectedLayer == nil) {
                if let id = store.selectedID { store.delete(id) }
            }

            Menu {
                Button { layoutName = ""; askName = true } label: { Label("Lưu bố cục hiện tại…", systemImage: "square.and.arrow.down") }
                    .disabled(store.layers.isEmpty)
                if !store.layouts.isEmpty {
                    Menu("Bố cục đã lưu") {
                        ForEach(store.layouts) { layout in
                            Button { store.applyLayout(layout) } label: { Label("\(layout.name) (\(layout.layers.count))", systemImage: "square.stack.3d.up") }
                        }
                    }
                    Menu("Xóa bố cục đã lưu") {
                        ForEach(store.layouts) { layout in
                            Button(role: .destructive) { store.deleteLayout(layout) } label: { Label(layout.name, systemImage: "trash") }
                        }
                    }
                }
                Divider()
                Button(role: .destructive) { store.removeAll() } label: { Label("Xóa tất cả lớp", systemImage: "xmark.bin") }
                    .disabled(store.layers.isEmpty)
            } label: {
                Image(systemName: "ellipsis.circle").font(.title3).frame(width: 40, height: 40)
            }
            .accessibilityLabel("Bố cục và thao tác khác")

            Button(action: onDone) {
                Text("Áp dụng").fontWeight(.semibold)
                    .padding(.horizontal, 14).padding(.vertical, 8)
                    .background(MockupTheme.accent, in: Capsule()).foregroundStyle(.black)
            }
            .padding(.leading, 6)
        }
        .tint(.white)
        .padding(.horizontal, 10).padding(.vertical, 6)
        .alert("Lưu bố cục", isPresented: $askName) {
            TextField("Tên bố cục", text: $layoutName)
            Button("Lưu") { store.saveLayout(named: layoutName) }
            Button("Hủy", role: .cancel) {}
        } message: { Text("Lưu các lớp hiện tại để dùng lại cho ảnh khác.") }
        .confirmationDialog("Bỏ các thay đổi mockup chưa áp dụng?", isPresented: $confirmClose, titleVisibility: .visible) {
            Button("Bỏ thay đổi", role: .destructive, action: onCancel)
            Button("Tiếp tục chỉnh", role: .cancel) {}
        }
    }

    private func icon(_ symbol: String, _ label: String, disabled: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).font(.body).frame(width: 38, height: 40)
        }
        .disabled(disabled)
        .opacity(disabled ? 0.35 : 1)
        .accessibilityLabel(label)
    }
}

/// Mockup Studio: library, canvas and properties for one photo. Wide screens get
/// three columns; a phone gets the canvas on top and tabs below.
struct MockupStudioView: View {
    @StateObject private var store: MockupStudioStore
    let onDone: ([MockupLayer]) -> Void
    let onCancel: () -> Void

    private enum CompactTab: String, CaseIterable, Identifiable {
        case library = "Thư viện", layers = "Lớp", adjust = "Chỉnh sửa"
        var id: String { rawValue }
    }
    @State private var compactTab = CompactTab.library

    init(base: UIImage, layers: [MockupLayer], onDone: @escaping ([MockupLayer]) -> Void, onCancel: @escaping () -> Void) {
        _store = StateObject(wrappedValue: MockupStudioStore(baseImage: base, layers: layers))
        self.onDone = onDone
        self.onCancel = onCancel
    }

    var body: some View {
        VStack(spacing: 0) {
            MockupToolbar(store: store, onCancel: onCancel) { onDone(store.layers) }
            Divider().overlay(MockupTheme.stroke)
            GeometryReader { proxy in
                if proxy.size.width >= 820 { wide } else { compact(height: proxy.size.height) }
            }
        }
        .background(MockupTheme.background.ignoresSafeArea())
        .preferredColorScheme(.dark)
        .overlay(alignment: .bottom) { toast }
        .onChange(of: store.selectedID) { _, newValue in
            // Selecting a layer on the canvas jumps to its settings on a phone.
            if newValue != nil, compactTab == .layers { compactTab = .adjust }
        }
    }

    // MARK: Layouts

    private var wide: some View {
        HStack(spacing: 0) {
            VStack(spacing: 0) {
                HStack(spacing: 0) {
                    MockupSidebar(store: store, vertical: true).frame(width: 168)
                    Divider().overlay(MockupTheme.stroke)
                    MockupLibrary(store: store).padding(.top, 10)
                }
            }
            .frame(width: 430)
            Divider().overlay(MockupTheme.stroke)
            MockupCanvas(store: store).padding(14)
            Divider().overlay(MockupTheme.stroke)
            VStack(spacing: 0) {
                MockupLayerList(store: store).frame(maxHeight: 250)
                Divider().overlay(MockupTheme.stroke)
                MockupProperties(store: store)
            }
            .frame(width: 320)
        }
    }

    private func compact(height: CGFloat) -> some View {
        VStack(spacing: 0) {
            MockupCanvas(store: store)
                .frame(height: max(220, height * 0.46))
                .padding(8)
            Picker("Bảng điều khiển", selection: $compactTab) {
                ForEach(CompactTab.allCases) { Text($0.rawValue).tag($0) }
            }
            .pickerStyle(.segmented)
            .padding(.horizontal, 12).padding(.vertical, 8)
            Group {
                switch compactTab {
                case .library:
                    VStack(spacing: 8) {
                        MockupSidebar(store: store, vertical: false)
                        MockupLibrary(store: store)
                    }
                case .layers: MockupLayerList(store: store)
                case .adjust: MockupProperties(store: store)
                }
            }
            .frame(maxHeight: .infinity)
        }
    }

    @ViewBuilder
    private var toast: some View {
        if let text = store.message {
            Text(text)
                .font(.footnote)
                .padding(12)
                .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 12))
                .padding(.bottom, 24).padding(.horizontal, 16)
                .transition(.move(edge: .bottom).combined(with: .opacity))
                .task(id: text) {
                    try? await Task.sleep(nanoseconds: 2_600_000_000)
                    if store.message == text { store.message = nil }
                }
        }
    }
}
