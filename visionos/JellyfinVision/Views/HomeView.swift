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
                    ContentUnavailableView(
                        "还没有内容",
                        systemImage: "film.stack",
                        description: Text("媒体库为空，或服务器上还没有可展示的媒体")
                    )
                    .frame(maxWidth: .infinity, minHeight: 300)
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
        guard let client = appModel.authedClient, let userId = appModel.userId else { return }
        isLoading = true
        errorMessage = nil

        resume = (try? await client.resumeItems(userId: userId)) ?? []
        nextUp = (try? await client.nextUp(userId: userId)) ?? []

        if appModel.libraries.isEmpty {
            await appModel.loadLibraries()
        }

        var shelves: [LatestShelf] = []
        for library in appModel.libraries.prefix(4) {
            if let items = try? await client.latest(userId: userId, parentId: library.Id), !items.isEmpty {
                shelves.append(LatestShelf(id: library.Id, title: library.Name ?? "最新添加", items: items))
            }
        }
        latestShelves = shelves
        isLoading = false
    }
}
