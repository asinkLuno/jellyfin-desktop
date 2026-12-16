import SwiftUI

struct SearchView: View {
    @EnvironmentObject private var appModel: AppModel
    @State private var query = ""
    @State private var results: [BaseItemDto] = []
    @State private var isSearching = false
    @State private var searched = false
    @State private var errorMessage: String?

    var body: some View {
        ScrollView {
            if isSearching {
                ProgressView()
                    .frame(maxWidth: .infinity, minHeight: 300)
            }
            if let errorMessage {
                Text(errorMessage)
                    .foregroundStyle(.red)
                    .padding()
            }
            if !isSearching && searched && results.isEmpty && errorMessage == nil {
                ContentUnavailableView(
                    "没有找到结果",
                    systemImage: "magnifyingglass",
                    description: Text("换个关键词试试")
                )
                .frame(maxWidth: .infinity, minHeight: 300)
            }
            if !results.isEmpty {
                PosterGrid(items: results)
            }
        }
        .navigationTitle("搜索")
        .searchable(text: $query, prompt: "搜索电影、剧集、音乐")
        .onSubmit(of: .search) {
            Task { await search() }
        }
    }

    private func search() async {
        let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !term.isEmpty,
              let client = appModel.authedClient,
              let userId = appModel.userId else { return }
        isSearching = true
        searched = true
        errorMessage = nil
        defer { isSearching = false }

        do {
            results = try await client.search(userId: userId, term: term)
        } catch {
            results = []
            errorMessage = error.localizedDescription
        }
    }
}
