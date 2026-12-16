import Foundation
import SwiftUI

@main
struct JellyfinVisionApp: App {
    @StateObject private var appModel = AppModel()
    @StateObject private var downloads = DownloadStore()

    init() {
        URLCache.shared = URLCache(
            memoryCapacity: 64 * 1024 * 1024,
            diskCapacity: 256 * 1024 * 1024
        )
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(appModel)
                .environmentObject(downloads)
                .frame(minWidth: 960, minHeight: 640)
        }
        .defaultSize(width: 1280, height: 900)

        WindowGroup(id: PlayerWindow.id, for: PlaybackRequest.self) { $request in
            if let request {
                PlayerView(request: request)
                    .environmentObject(appModel)
                    .environmentObject(downloads)
            }
        }
        .defaultSize(
            width: appModel.playerWindowPreset.size.width,
            height: appModel.playerWindowPreset.size.height
        )
    }
}
