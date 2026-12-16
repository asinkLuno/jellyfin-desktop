import SwiftUI
import UIKit

struct RemoteImage: View {
    let url: URL?
    var aspectRatio: CGFloat = 2.0 / 3.0
    var cornerRadius: CGFloat = 12
    var placeholderSystemImage: String = "photo"

    @State private var image: UIImage?
    @State private var failed = false

    var body: some View {
        let displayed = image ?? url.flatMap { ImageCache.shared.image(for: $0) }
        Color.secondary.opacity(0.15)
            .aspectRatio(aspectRatio, contentMode: .fit)
            .overlay {
                if let displayed {
                    Image(uiImage: displayed)
                        .resizable()
                        .scaledToFill()
                } else if url == nil || failed {
                    Image(systemName: placeholderSystemImage)
                        .font(.title2)
                        .foregroundStyle(.secondary)
                } else {
                    ProgressView()
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: cornerRadius))
            .task(id: url) {
                failed = false
                guard let url else {
                    image = nil
                    return
                }
                image = nil
                let loaded = await ImageCache.shared.load(url)
                guard !Task.isCancelled else { return }
                if let loaded {
                    image = loaded
                } else {
                    failed = true
                }
            }
    }
}

struct PosterCard: View {
    @EnvironmentObject private var appModel: AppModel
    let item: BaseItemDto
    var width: CGFloat = 170

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            RemoteImage(
                url: imageURL,
                aspectRatio: posterAspectRatio,
                placeholderSystemImage: placeholderIcon
            )
            Text(item.Name ?? "未命名")
                .font(.callout)
                .lineLimit(2)
                .multilineTextAlignment(.leading)
            Text(Format.subtitle(for: item))
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
        .frame(width: width)
        .contentShape(Rectangle())
    }

    private var isAudio: Bool {
        item.itemType == "Audio" || item.itemType == "MusicAlbum" || item.itemType == "MusicArtist"
    }

    private var posterAspectRatio: CGFloat {
        isAudio ? 1.0 : 2.0 / 3.0
    }

    private var placeholderIcon: String {
        switch item.itemType {
        case "Series": return "tv"
        case "MusicAlbum": return "music.note"
        case "Audio": return "music.note"
        case "Episode": return "play.rectangle"
        default: return "film"
        }
    }

    private var imageURL: URL? {
        guard let client = appModel.client else { return nil }
        if item.itemType == "Episode" {
            if let thumb = ImageURL.thumb(client: client, item: item, maxWidth: 600) {
                return thumb
            }
        }
        return ImageURL.primary(client: client, item: item, maxWidth: 400)
    }
}
