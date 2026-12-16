import SwiftUI

struct ItemDetailView: View {
    @EnvironmentObject private var appModel: AppModel
    @EnvironmentObject private var downloads: DownloadStore
    @Environment(\.openWindow) private var openWindow
    let item: BaseItemDto

    @State private var detail: BaseItemDto?
    @State private var seasons: [BaseItemDto] = []
    @State private var episodes: [BaseItemDto] = []
    @State private var isLoading = true
    @State private var errorMessage: String?

    private var current: BaseItemDto { detail ?? item }

    private var isSeries: Bool { current.itemType == "Series" }
    private var isSeason: Bool { current.itemType == "Season" }

    private var isPlayable: Bool {
        guard let type = current.itemType else { return true }
        return !["Series", "Season", "Folder", "CollectionFolder", "MusicArtist", "Book"].contains(type)
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 28) {
                if let errorMessage {
                    Text(errorMessage)
                        .foregroundStyle(.red)
                }

                backdrop

                HStack(alignment: .top, spacing: 28) {
                    RemoteImage(
                        url: posterURL,
                        aspectRatio: 2.0 / 3.0,
                        placeholderSystemImage: "film"
                    )
                    .frame(width: 200)

                    VStack(alignment: .leading, spacing: 14) {
                        Text(titleText)
                            .font(.largeTitle.bold())

                        if !metaLine.isEmpty {
                            Text(metaLine)
                                .font(.callout)
                                .foregroundStyle(.secondary)
                        }

                        if let overview = current.Overview, !overview.isEmpty {
                            Text(overview)
                                .font(.body)
                                .lineLimit(12)
                        }

                        actionButtons
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }

                if isSeries && !seasons.isEmpty {
                    seasonsSection
                }

                if isSeason && !episodes.isEmpty {
                    episodesSection
                }

                if isLoading {
                    ProgressView()
                        .frame(maxWidth: .infinity)
                }
            }
            .padding(32)
        }
        .navigationTitle(current.Name ?? "")
        .task(id: item.Id) {
            await load()
        }
    }

    // MARK: - Sections

    @ViewBuilder
    private var backdrop: some View {
        if let client = appModel.client,
           let url = ImageURL.backdrop(client: client, item: current) {
            RemoteImage(url: url, aspectRatio: 16.0 / 7.0, cornerRadius: 18, placeholderSystemImage: "photo")
                .frame(maxWidth: .infinity)
        }
    }

    private var seasonsSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("季")
                .font(.title2.bold())
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(alignment: .top, spacing: 20) {
                    ForEach(seasons) { season in
                        PosterLink(item: season, width: 160)
                    }
                }
                .padding(.vertical, 4)
            }
        }
    }

    private var episodesSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("剧集")
                .font(.title2.bold())
            LazyVStack(alignment: .leading, spacing: 14) {
                ForEach(episodes) { episode in
                    NavigationLink(value: episode) {
                        EpisodeRow(episode: episode)
                    }
                    .buttonStyle(.plain)
                    .hoverEffect(.highlight)
                }
            }
        }
    }

    @ViewBuilder
    private var actionButtons: some View {
        HStack(spacing: 14) {
            if isPlayable {
                Button {
                    play(current)
                } label: {
                    Label(playLabel, systemImage: "play.fill")
                }
                .buttonStyle(.borderedProminent)
                downloadButton(for: current)
            }

            Button {
                Task { await toggleFavorite() }
            } label: {
                Label(isFavorite ? "已收藏" : "收藏", systemImage: isFavorite ? "heart.fill" : "heart")
            }
            .buttonStyle(.bordered)

            Button {
                Task { await togglePlayed() }
            } label: {
                Label(isPlayed ? "标记未看" : "标记已看", systemImage: isPlayed ? "checkmark.circle.fill" : "checkmark.circle")
            }
            .buttonStyle(.bordered)
        }
    }

    @ViewBuilder
    private func downloadButton(for target: BaseItemDto) -> some View {
        switch downloads.state(for: target.Id) {
        case .downloaded:
            Button(role: .destructive) {
                downloads.delete(itemId: target.Id)
            } label: {
                Label("删除下载", systemImage: "arrow.down.circle.fill")
            }
            .buttonStyle(.bordered)
        case .downloading(let progress):
            HStack(spacing: 8) {
                ProgressView(value: progress)
                    .frame(width: 90)
                Text("下载中 \(Int(progress * 100))%")
                    .font(.callout)
                    .monospacedDigit()
                Button("取消", role: .destructive) {
                    downloads.delete(itemId: target.Id)
                }
                .buttonStyle(.bordered)
            }
        case .failed(let message):
            VStack(alignment: .leading, spacing: 4) {
                Button {
                    startDownload(target)
                } label: {
                    Label("重试下载", systemImage: "arrow.down.circle")
                }
                .buttonStyle(.bordered)
                Text(message)
                    .font(.caption)
                    .foregroundStyle(.red)
            }
        case .notDownloaded:
            let canDownload = DownloadStore.canDownload(item: target)
            Button {
                startDownload(target)
            } label: {
                Label("下载离线", systemImage: "arrow.down.circle")
            }
            .buttonStyle(.bordered)
            .disabled(!canDownload)
            .help(canDownload ? "保存到本机，离线观看" : "仅支持 MP4/MOV 或常见音频格式离线下载")
        }
    }

    // MARK: - Derived values

    private var titleText: String {
        if let series = current.SeriesName, current.itemType == "Episode" {
            return series
        }
        return current.Name ?? "未命名"
    }

    private var subtitleLine: String? {
        if current.itemType == "Episode" {
            var parts: [String] = []
            if let code = Format.episodeCode(current) { parts.append(code) }
            if let name = current.Name { parts.append(name) }
            return parts.joined(separator: " · ")
        }
        return nil
    }

    private var metaLine: String {
        var parts: [String] = []
        if let line = subtitleLine { parts.append(line) }
        if let year = current.ProductionYear { parts.append(String(year)) }
        if let runtime = Format.runtime(current.RunTimeTicks) { parts.append(runtime) }
        if let rating = current.OfficialRating { parts.append(rating) }
        if let score = current.CommunityRating { parts.append(String(format: "★ %.1f", score)) }
        return parts.joined(separator: " · ")
    }

    private var playLabel: String {
        let position = current.UserData?.PlaybackPositionTicks ?? 0
        if position > 0 {
            return "继续播放 · \(Format.clock(position))"
        }
        return "播放"
    }

    private var isFavorite: Bool {
        current.UserData?.IsFavorite ?? false
    }

    private var isPlayed: Bool {
        current.UserData?.Played ?? false
    }

    private var posterURL: URL? {
        guard let client = appModel.client else { return nil }
        return ImageURL.primary(client: client, item: current, maxWidth: 500)
    }

    // MARK: - Actions

    private func play(_ target: BaseItemDto) {
        let request = PlaybackRequest(
            itemId: target.Id,
            itemName: target.Name ?? "播放",
            startPositionTicks: target.UserData?.PlaybackPositionTicks
        )
        openWindow(id: PlayerWindow.id, value: request)
    }

    private func startDownload(_ target: BaseItemDto) {
        guard let client = appModel.client else { return }
        downloads.download(item: target, client: client)
    }

    private func load() async {
        guard let client = appModel.client, let userId = appModel.user?.Id else { return }
        isLoading = true
        errorMessage = nil
        seasons = []
        episodes = []

        do {
            let full = try await client.item(userId: userId, itemId: item.Id)
            guard !Task.isCancelled else { return }
            detail = full

            switch full.itemType {
            case "Series":
                let loadedSeasons = try await client.seasons(userId: userId, seriesId: full.Id)
                guard !Task.isCancelled else { return }
                seasons = loadedSeasons
            case "Season":
                let seriesId = full.SeriesId ?? item.SeriesId
                if let seriesId {
                    let loadedEpisodes = try await client.episodes(userId: userId, seriesId: seriesId, seasonId: full.Id)
                    guard !Task.isCancelled else { return }
                    episodes = loadedEpisodes
                }
            default:
                break
            }
        } catch {
            guard !Task.isCancelled else { return }
            errorMessage = error.localizedDescription
        }
        guard !Task.isCancelled else { return }
        isLoading = false
    }

    private func reload() async {
        guard let client = appModel.client, let userId = appModel.user?.Id else { return }
        if let full = try? await client.item(userId: userId, itemId: item.Id) {
            detail = full
        }
        appModel.bumpRefresh()
    }

    private func toggleFavorite() async {
        guard let client = appModel.client, let userId = appModel.user?.Id else { return }
        do {
            try await client.setFavorite(userId: userId, itemId: current.Id, favorite: !isFavorite)
            await reload()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func togglePlayed() async {
        guard let client = appModel.client, let userId = appModel.user?.Id else { return }
        do {
            try await client.setPlayed(userId: userId, itemId: current.Id, played: !isPlayed)
            await reload()
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}

private struct EpisodeRow: View {
    @EnvironmentObject private var appModel: AppModel
    let episode: BaseItemDto

    var body: some View {
        HStack(alignment: .top, spacing: 16) {
            RemoteImage(
                url: thumbURL,
                aspectRatio: 16.0 / 9.0,
                cornerRadius: 10,
                placeholderSystemImage: "play.rectangle"
            )
            .frame(width: 220)

            VStack(alignment: .leading, spacing: 6) {
                Text(title)
                    .font(.headline)
                    .lineLimit(2)
                Text(meta)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                if let overview = episode.Overview, !overview.isEmpty {
                    Text(overview)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .lineLimit(3)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(12)
        .background(Color.secondary.opacity(0.12), in: RoundedRectangle(cornerRadius: 14))
        .contentShape(Rectangle())
    }

    private var title: String {
        if let name = episode.Name, !name.isEmpty {
            return name
        }
        return Format.episodeCode(episode) ?? "未命名"
    }

    private var meta: String {
        var parts: [String] = []
        if let code = Format.episodeCode(episode) { parts.append(code) }
        if let runtime = Format.runtime(episode.RunTimeTicks) { parts.append(runtime) }
        if let position = episode.UserData?.PlaybackPositionTicks, position > 0 {
            parts.append("已看到 \(Format.clock(position))")
        }
        return parts.joined(separator: " · ")
    }

    private var thumbURL: URL? {
        guard let client = appModel.client else { return nil }
        return ImageURL.thumb(client: client, item: episode, maxWidth: 600)
    }
}
