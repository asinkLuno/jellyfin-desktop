import SwiftUI

struct HomeView: View {
    @EnvironmentObject private var appModel: AppModel
    @State private var resume: [BaseItemDto] = []
    @State private var nextUp: [BaseItemDto] = []
    @State private var latestShelves: [LatestShelf] = []
    @State private var isLoading = true
    @State private var errorMessage: String?

    struct LatestShelf: Identifiable {
        let id: String
        let title: String
        let items: [BaseItemDto]
    }

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 32) {
                if isLoading && resume.isEmpty && nextUp.isEmpty && latestShelves.isEmpty {
                    ProgressView()
                        .frame(maxWidth: .infinity, minHeight: 300)
                }
                if let errorMessage {
                    Text(errorMessage)
                        .foregroundStyle(.red)
                }
                if !resume.isEmpty {
                    shelf("继续观看", items: resume)
                }
                if !nextUp.isEmpty {
                    shelf("接下来", items: nextUp)
                }
                ForEach(latestShelves) { shelfData in
                    shelf(shelfData.title, items: shelfData.items)
                }
                if !isLoading && resume.isEmpty && nextUp.isEmpty && latestShelves.isEmpty && errorMessage == nil {
                    if appModel.isOffline {
                        ContentUnavailableView(
                            "当前离线",
                            systemImage: "wifi.slash",
                            description: Text("服务器暂时无法连接，已下载的内容仍可离线播放")
                        )
                        .frame(maxWidth: .infinity, minHeight: 300)
                    } else {
                        ContentUnavailableView(
                            "还没有内容",
                            systemImage: "film.stack",
                            description: Text("媒体库为空，或服务器上还没有可展示的媒体")
                        )
                        .frame(maxWidth: .infinity, minHeight: 300)
                    }
                }
            }
            .padding(32)
        }
        .navigationTitle("首页")
        .task(id: appModel.refreshToken) {
            await load()
        }
    }

    @ViewBuilder
    private func shelf(_ title: String, items: [BaseItemDto]) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(title)
                .font(.title2.bold())
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(alignment: .top, spacing: 20) {
                    ForEach(items) { item in
                        PosterLink(item: item)
                    }
                }
                .padding(.vertical, 4)
            }
        }
    }

    private func load() async {
        guard let client = appModel.client, let userId = appModel.user?.Id else { return }
        guard !appModel.isOffline else {
            isLoading = false
            return
        }
        isLoading = true
        errorMessage = nil

        if appModel.libraries.isEmpty {
            await appModel.loadLibraries()
        }
        guard !Task.isCancelled else { return }

        let libraries = Array(appModel.libraries.prefix(4))
        async let resumeFetch = Self.capture { try await client.resumeItems(userId: userId) }
        async let nextUpFetch = Self.capture { try await client.nextUp(userId: userId) }
        async let shelvesFetch = Self.fetchShelves(client: client, userId: userId, libraries: libraries)

        let resumeResult = await resumeFetch
        let nextUpResult = await nextUpFetch
        let shelves = await shelvesFetch
        guard !Task.isCancelled else { return }

        resume = (try? resumeResult.get()) ?? []
        nextUp = (try? nextUpResult.get()) ?? []
        latestShelves = shelves.map {
            LatestShelf(id: $0.library.Id, title: $0.library.Name ?? "最新添加", items: $0.items)
        }
        errorMessage = Self.firstFailure(resumeResult, nextUpResult)?.localizedDescription
        isLoading = false
    }

    nonisolated private static func firstFailure(_ results: Result<[BaseItemDto], Error>...) -> Error? {
        for result in results {
            if case .failure(let error) = result { return error }
        }
        return nil
    }

    nonisolated private static func capture(
        _ operation: @escaping @Sendable () async throws -> [BaseItemDto]
    ) async -> Result<[BaseItemDto], Error> {
        do {
            return .success(try await operation())
        } catch {
            return .failure(error)
        }
    }

    nonisolated private static func fetchShelves(
        client: JellyfinClient,
        userId: String,
        libraries: [BaseItemDto]
    ) async -> [(library: BaseItemDto, items: [BaseItemDto])] {
        await withTaskGroup(of: (Int, [BaseItemDto]).self) { group in
            for (index, library) in libraries.enumerated() {
                group.addTask {
                    let items = (try? await client.latest(userId: userId, parentId: library.Id)) ?? []
                    return (index, items)
                }
            }
            var collected: [Int: [BaseItemDto]] = [:]
            for await pair in group {
                if !pair.1.isEmpty {
                    collected[pair.0] = pair.1
                }
            }
            var shelves: [(library: BaseItemDto, items: [BaseItemDto])] = []
            for (index, library) in libraries.enumerated() {
                if let items = collected[index], !items.isEmpty {
                    shelves.append((library, items))
                }
            }
            return shelves
        }
    }
}
