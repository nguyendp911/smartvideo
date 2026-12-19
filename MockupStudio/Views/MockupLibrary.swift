import SwiftUI

/// Categories. Vertical list on wide screens, horizontal chips on a phone.
struct MockupSidebar: View {
    @ObservedObject var store: MockupStudioStore
    var vertical: Bool

    var body: some View {
        if vertical {
            ScrollView {
                VStack(spacing: 2) {
                    ForEach(MockupSidebarItem.allItems) { item in row(item) }
                }
                .padding(8)
            }
        } else {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(MockupSidebarItem.allItems) { item in chip(item) }
                }
                .padding(.horizontal, 12)
            }
        }
    }

    private func row(_ item: MockupSidebarItem) -> some View {
        let selected = store.sidebar == item
        return Button { store.sidebar = item } label: {
            HStack(spacing: 10) {
                Image(systemName: item.symbol).frame(width: 20)
                Text(item.title).lineLimit(1)
                Spacer()
                Text("\(store.count(for: item))").font(.caption2).foregroundStyle(.secondary)
            }
            .font(.subheadline)
            .padding(.horizontal, 10).padding(.vertical, 9)
            .foregroundStyle(selected ? MockupTheme.accent : Color.white)
            .background(selected ? MockupTheme.accent.opacity(0.16) : Color.clear, in: RoundedRectangle(cornerRadius: 9))
        }
        .buttonStyle(.plain)
    }

    private func chip(_ item: MockupSidebarItem) -> some View {
        let selected = store.sidebar == item
        return Button { store.sidebar = item } label: {
            HStack(spacing: 6) {
                Image(systemName: item.symbol)
                Text(item.title)
                Text("\(store.count(for: item))").foregroundStyle(.secondary)
            }
            .font(.caption.weight(.medium))
            .padding(.horizontal, 11).padding(.vertical, 8)
            .foregroundStyle(selected ? MockupTheme.accent : Color.white)
            .background(selected ? MockupTheme.accent.opacity(0.18) : Color.white.opacity(0.07), in: Capsule())
        }
        .buttonStyle(.plain)
    }
}

/// Search, kind filter and the grid of cards.
struct MockupLibrary: View {
    @ObservedObject var store: MockupStudioStore
    private let columns = [GridItem(.adaptive(minimum: 92, maximum: 130), spacing: 10)]

    var body: some View {
        let assets = store.visibleAssets
        VStack(spacing: 10) {
            HStack(spacing: 8) {
                HStack(spacing: 6) {
                    Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                    TextField("Tìm mockup: nắng, lá, giấy, polaroid…", text: $store.query)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .submitLabel(.search)
                    if !store.query.isEmpty {
                        Button { store.query = "" } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary) }
                            .buttonStyle(.plain).accessibilityLabel("Xóa từ khóa")
                    }
                }
                .padding(.horizontal, 10).padding(.vertical, 8)
                .background(Color.white.opacity(0.07), in: RoundedRectangle(cornerRadius: 10))

                Menu {
                    Button { store.kindFilter = nil } label: { Label("Mọi loại", systemImage: store.kindFilter == nil ? "checkmark" : "square.grid.2x2") }
                    ForEach(MockupKind.allCases) { kind in
                        Button { store.kindFilter = kind } label: {
                            Label(kind.title, systemImage: store.kindFilter == kind ? "checkmark" : "line.3.horizontal.decrease")
                        }
                    }
                } label: {
                    Image(systemName: store.kindFilter == nil ? "line.3.horizontal.decrease.circle" : "line.3.horizontal.decrease.circle.fill")
                        .font(.title3)
                        .foregroundStyle(store.kindFilter == nil ? Color.white : MockupTheme.accent)
                        .frame(width: 38, height: 38)
                }
                .accessibilityLabel("Lọc theo loại")
            }
            .padding(.horizontal, 12)

            if assets.isEmpty {
                VStack(spacing: 8) {
                    Image(systemName: emptySymbol).font(.largeTitle).foregroundStyle(.secondary)
                    Text(emptyText).font(.footnote).foregroundStyle(.secondary).multilineTextAlignment(.center)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .padding()
            } else {
                ScrollView {
                    LazyVGrid(columns: columns, spacing: 12) {
                        ForEach(assets) { asset in MockupCard(store: store, asset: asset) }
                    }
                    .padding(.horizontal, 12).padding(.bottom, 12)
                }
            }
        }
    }

    private var emptySymbol: String {
        switch store.sidebar {
        case .favorites: return "star"
        case .recents: return "clock"
        default: return "magnifyingglass"
        }
    }

    private var emptyText: String {
        if !store.query.isEmpty || store.kindFilter != nil { return "Không có mockup khớp bộ lọc hiện tại." }
        switch store.sidebar {
        case .favorites: return "Chưa có mockup yêu thích.\nChạm ngôi sao trên thẻ để lưu."
        case .recents: return "Chưa dùng mockup nào.\nChọn một mẫu để bắt đầu."
        default: return "Không có mockup trong nhóm này."
        }
    }
}
