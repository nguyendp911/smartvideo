import SwiftUI

enum MockupTheme {
    static let accent = Color(red: 0.89, green: 0.75, blue: 0.49)
    static let background = Color(red: 0.07, green: 0.08, blue: 0.09)
    static let panel = Color.white.opacity(0.05)
    static let stroke = Color.white.opacity(0.09)
}

/// One library entry. Tap adds it to the canvas, drag drops it at a position,
/// the eye previews it on the photo first, the star toggles favourites and a
/// long press opens a large preview with the actions.
struct MockupCard: View {
    @ObservedObject var store: MockupStudioStore
    let asset: MockupAsset

    private var isFavorite: Bool { store.usage.isFavorite(asset.id) }
    private var isGhost: Bool { store.ghostAssetID == asset.id }

    var body: some View {
        VStack(spacing: 5) {
            ZStack(alignment: .topTrailing) {
                Button {
                    store.add(asset)
                } label: {
                    thumbnail
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Thêm \(asset.name) vào ảnh")

                Button {
                    store.toggleFavorite(asset.id)
                } label: {
                    Image(systemName: isFavorite ? "star.fill" : "star")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(isFavorite ? MockupTheme.accent : .white)
                        .frame(width: 26, height: 26)
                        .background(.black.opacity(0.55), in: Circle())
                }
                .buttonStyle(.plain)
                .padding(4)
                .accessibilityLabel(isFavorite ? "Bỏ yêu thích \(asset.name)" : "Yêu thích \(asset.name)")
            }
            .overlay(alignment: .bottomTrailing) {
                Button {
                    store.toggleGhost(asset.id)
                } label: {
                    Image(systemName: isGhost ? "eye.fill" : "eye")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(isGhost ? Color.black : .white)
                        .frame(width: 26, height: 26)
                        .background(isGhost ? MockupTheme.accent : Color.black.opacity(0.55), in: Circle())
                }
                .buttonStyle(.plain)
                .padding(4)
                .accessibilityLabel(isGhost ? "Tắt xem thử \(asset.name)" : "Xem thử \(asset.name) trên ảnh")
            }
            .draggable(asset.id) {
                thumbnail.frame(width: 84, height: 84)
            }
            .contextMenu {
                Button { store.add(asset) } label: { Label("Thêm vào ảnh", systemImage: "plus") }
                Button { store.toggleFavorite(asset.id) } label: {
                    Label(isFavorite ? "Bỏ yêu thích" : "Yêu thích", systemImage: isFavorite ? "star.slash" : "star")
                }
                Button { store.toggleGhost(asset.id) } label: {
                    Label(isGhost ? "Tắt xem thử" : "Xem thử trên canvas", systemImage: "eye")
                }
            } preview: {
                MockupPreview(store: store, asset: asset)
            }
            .onHover { hovering in
                // Pointer hover (iPad / Mac keyboards); touch uses the eye button.
                if hovering { store.ghostAssetID = asset.id }
                else if store.ghostAssetID == asset.id { store.ghostAssetID = nil }
            }

            Text(asset.name)
                .font(.system(size: 10.5, weight: .medium))
                .lineLimit(1)
                .foregroundStyle(isGhost ? MockupTheme.accent : Color.white.opacity(0.88))
        }
    }

    private var thumbnail: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 10).fill(Color.white.opacity(0.06))
            if let image = MockupAssetLoader.thumbnail(for: asset) {
                Image(uiImage: image).resizable().scaledToFill()
            } else {
                Image(systemName: "exclamationmark.triangle").foregroundStyle(.orange)
            }
        }
        .aspectRatio(1, contentMode: .fit)
        .clipShape(RoundedRectangle(cornerRadius: 10))
        .overlay(
            RoundedRectangle(cornerRadius: 10)
                .stroke(isGhost ? MockupTheme.accent : MockupTheme.stroke, lineWidth: isGhost ? 2 : 1)
        )
        .overlay(alignment: .bottomLeading) {
            HStack(spacing: 4) {
                if asset.kind != .overlay {
                    Image(systemName: asset.kind == .background ? "rectangle.inset.filled" : "photo.on.rectangle")
                }
                if asset.isPremium { Text("PRO").fontWeight(.bold) }
            }
            .font(.system(size: 9))
            .foregroundStyle(.white)
            .padding(.horizontal, 5).padding(.vertical, 3)
            .background(.black.opacity(asset.kind == .overlay && !asset.isPremium ? 0 : 0.6), in: Capsule())
            .padding(4)
        }
    }
}
