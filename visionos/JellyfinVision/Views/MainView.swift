import SwiftUI

enum SidebarSelection: Hashable {
    case home
    case search
    case downloads
    case settings
    case library(String)
}

struct MainView: View {
    @EnvironmentObject private var appModel: AppModel
    @State private var selection: SidebarSelection? = .home

    var body: some View {
        NavigationSplitView {
            List(selection: $selection) {
                Section {
                    Label("首页", systemImage: "house")
                        .tag(SidebarSelection.home)
                    Label("搜索", systemImage: "magnifyingglass")
                        .tag(SidebarSelection.search)
                    Label("离线下载", systemImage: "arrow.down.circle")
                        .tag(SidebarSelection.downloads)
                }
                if !appModel.libraries.isEmpty {
                    Section("媒体库") {
                        ForEach(appModel.libraries) { library in
                            Label(library.Name ?? "媒体库", systemImage: Format.libraryIcon(for: library.CollectionType))
                                .tag(SidebarSelection.library(library.Id))
                        }
                    }
                }
                Section {
                    Label("设置", systemImage: "gearshape")
                        .tag(SidebarSelection.settings)
                }
            }
            .listStyle(.sidebar)
            .navigationTitle("Jellyfin")
        } detail: {
            NavigationStack {
                detailView
                    .navigationDestination(for: BaseItemDto.self) { item in
                        ItemDetailView(item: item)
                    }
            }
        }
        .task {
            await appModel.loadLibraries()
        }
    }

    @ViewBuilder
    private var detailView: some View {
        switch selection ?? .home {
        case .home:
            HomeView()
        case .search:
            SearchView()
        case .downloads:
            DownloadsView()
        case .settings:
            SettingsView()
        case .library(let id):
            if let library = appModel.libraries.first(where: { $0.Id == id }) {
                LibraryView(library: library)
            } else {
                ContentUnavailableView("媒体库不可用", systemImage: "exclamationmark.triangle")
            }
        }
    }
}
