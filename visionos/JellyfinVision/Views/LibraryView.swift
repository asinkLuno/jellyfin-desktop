import SwiftUI

struct LibraryView: View {
    @EnvironmentObject private var appModel: AppModel
    let library: BaseItemDto

    @State private var items: [BaseItemDto] = []
    @State private var total = 0
    @State private var isLoading = false
    @State private var errorMessage: String?

    private let pageSize = 100

    var body: some View {
        ScrollView {
            if isLoading && items.isEmpty {
                ProgressView()
                    .frame(maxWidth: .infinity, minHeight: 300)
            }

            if let errorMessage {
                Text(errorMessage)
                    .foregroundStyle(.red)
                    .padding()
            }

            PosterGrid(items: items)

            if items.count < total {
                Button("加载更多") {
                    Task { await load(reset: false) }
                }
                .buttonStyle(.bordered)
                .disabled(isLoading)
                .padding(.bottom, 32)
            }

            if !isLoading && items.isEmpty && errorMessage == nil {
                ContentUnavailableView("这个媒体库是空的", systemImage: "film")
                    .frame(maxWidth: .infinity, minHeight: 300)
            }
        }
        .navigationTitle(library.Name ?? "媒体库")
        .task(id: appModel.refreshToken) {
            await load(reset: true)
        }
    }

    private func load(reset: Bool) async {
        guard let client = appModel.authedClient, let userId = appModel.userId else { return }
        if isLoading { return }
        isLoading = true
        errorMessage = nil

        let startIndex = reset ? 0 : items.count
        do {
            let result = try await client.items(
                userId: userId,
                parentId: library.Id,
                startIndex: startIndex,
                limit: pageSize,
                includeItemTypes: Format.includeItemTypes(for: library.CollectionType)
            )
            total = result.TotalRecordCount ?? (startIndex + result.Items.count)
            if reset {
                items = result.Items
            } else {
                items.append(contentsOf: result.Items)
            }
        } catch {
            errorMessage = error.localizedDescription
        }
        isLoading = false
    }
}
