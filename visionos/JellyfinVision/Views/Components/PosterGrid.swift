import SwiftUI

struct PosterLink: View {
    let item: BaseItemDto
    var width: CGFloat = 170

    var body: some View {
        NavigationLink(value: item) {
            PosterCard(item: item, width: width)
        }
        .buttonStyle(.plain)
        .hoverEffect(.highlight)
    }
}

struct PosterGrid: View {
    let items: [BaseItemDto]

    var body: some View {
        LazyVGrid(
            columns: [GridItem(.adaptive(minimum: 180), spacing: 24)],
            alignment: .leading,
            spacing: 28
        ) {
            ForEach(items) { item in
                PosterLink(item: item, width: 180)
            }
        }
        .padding(32)
    }
}
