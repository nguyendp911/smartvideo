import SwiftUI
import CoreImage

/// Large preview of one asset applied to the user's own photo with its default
/// settings (the long-press preview of a card). Rendered by the real compositor.
struct MockupPreview: View {
    @ObservedObject var store: MockupStudioStore
    let asset: MockupAsset
    @State private var image: UIImage?

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ZStack {
                RoundedRectangle(cornerRadius: 12).fill(Color.white.opacity(0.06))
                if let image {
                    Image(uiImage: image).resizable().scaledToFit()
                } else {
                    ProgressView()
                }
            }
            .frame(width: 280, height: 280)
            .clipShape(RoundedRectangle(cornerRadius: 12))

            Text(asset.name).font(.headline)
            Text(asset.description).font(.caption).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 8) {
                Text(asset.category.title)
                Text("•")
                Text(asset.kind == .overlay ? "\(asset.defaultBlend.title) · \(Int(asset.defaultOpacity * 100))%" : asset.kind.title)
            }
            .font(.caption2).foregroundStyle(MockupTheme.accent)
        }
        .padding(14)
        .frame(width: 308)
        .task(id: asset.id) {
            let source = store.previewBase
            let layer = MockupLayer.make(from: asset)
            let rendered = await Task.detached(priority: .userInitiated) {
                MockupCompositor.render(source, layers: [layer])
            }.value
            image = rendered
        }
    }
}
