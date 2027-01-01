import SwiftUI

struct CoverView: View {
    @EnvironmentObject private var library: LibraryStore
    let item: LibraryItem

    var body: some View {
        Color.clear
            .aspectRatio(2 / 3, contentMode: .fit)
            .overlay {
                if item.hasCover, let image = UIImage(contentsOfFile: library.coverURL(of: item).path) {
                    Image(uiImage: image).resizable().scaledToFill()
                } else {
                    designed
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 8))
            .overlay(RoundedRectangle(cornerRadius: 8).stroke(Palette.outline.opacity(0.5), lineWidth: 0.5))
            .accessibilityHidden(true)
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
