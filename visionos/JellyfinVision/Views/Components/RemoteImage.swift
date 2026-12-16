import SwiftUI

struct RemoteImage: View {
    let url: URL?
    var aspectRatio: CGFloat = 2.0 / 3.0
    var cornerRadius: CGFloat = 12
    var placeholderSystemImage: String = "photo"

    var body: some View {
        Color.secondary.opacity(0.15)
            .aspectRatio(aspectRatio, contentMode: .fit)
            .overlay {
                if let url {
                    AsyncImage(url: url) { phase in
                        switch phase {
                        case .success(let image):
                            image
                                .resizable()
                                .scaledToFill()
                        case .failure:
                            Image(systemName: placeholderSystemImage)
                                .font(.title2)
                                .foregroundStyle(.secondary)
                        case .empty:
                            ProgressView()
                        @unknown default:
                            EmptyView()
                        }
                    }
                } else {
                    Image(systemName: placeholderSystemImage)
                        .font(.title2)
                        .foregroundStyle(.secondary)
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: cornerRadius))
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
        guard let baseURL = appModel.baseURL else { return nil }
        if item.itemType == "Episode" {
            if let thumb = ImageURL.thumb(baseURL: baseURL, item: item, maxWidth: 600, token: appModel.client?.accessToken) {
                return thumb
            }
        }
        return ImageURL.primary(baseURL: baseURL, item: item, maxWidth: 400, token: appModel.client?.accessToken)
    }
}
