import SwiftUI

/// Covers that were shown before, so that scrolling doesn't load them again.
enum CoverCache {
    static let images = NSCache<NSString, UIImage>()
}

struct CoverView: View {
    @EnvironmentObject private var library: LibraryStore
    let item: LibraryItem
    @State private var image: UIImage?

    private var key: String { item.id == 0 ? item.cover ?? item.title : "\(item.id)|\(item.cover ?? "")" }

    var body: some View {
        Color.clear
            .aspectRatio(2 / 3, contentMode: .fit)
            .overlay {
                if let image = image ?? CoverCache.images.object(forKey: key as NSString) {
                    Image(uiImage: image).resizable().scaledToFill()
                } else {
                    // In the dark its colors would be the brightest on the screen
                    designed.environment(\.colorScheme, .light)
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 8))
            .overlay(RoundedRectangle(cornerRadius: 8).stroke(Palette.outline.opacity(0.5), lineWidth: 0.5))
            .accessibilityHidden(true)
            .task(id: key) { await load() }
    }

    private func load() async {
        if let known = CoverCache.images.object(forKey: key as NSString) {
            image = known
            return
        }
        image = nil
        let file = item.id == 0 ? nil : library.coverURL(of: item)
        let cover = item.cover.flatMap(URL.init(string:))
        let loaded = await Task.detached { () -> UIImage? in
            if let file, let image = UIImage(contentsOfFile: file.path) { return image.preparingThumbnail(of: image.fitting(480)) ?? image }
            guard let cover, let data = try? await Web.data(from: cover, referer: cover), let image = UIImage(data: data) else { return nil }
            if let file { try? data.write(to: file) }
            return image.preparingThumbnail(of: image.fitting(480)) ?? image
        }.value
        guard let loaded, !Task.isCancelled else { return }
        CoverCache.images.setObject(loaded, forKey: key as NSString)
        image = loaded
    }

    private var designed: some View {
        VStack(alignment: .leading) {
            Text(item.title).font(.custom(BookFont.semibold, size: 16)).minimumScaleFactor(0.6)
            Spacer()
            Text(item.author ?? "").font(.caption2).lineLimit(2)
        }
        .foregroundStyle(Palette.onPrimary)
        .padding(10)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(Palette.primary)
    }
}

extension UIImage {
    /// The size in pixels at which it is `width` wide, or its own if that is smaller.
    func fitting(_ width: CGFloat) -> CGSize {
        let scale = min(1, width / max(size.width * self.scale, 1))
        return CGSize(width: size.width * self.scale * scale, height: size.height * self.scale * scale)
    }
}
