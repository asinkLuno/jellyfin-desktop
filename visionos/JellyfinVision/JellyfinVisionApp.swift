import SwiftUI

@main
struct JellyfinVisionApp: App {
    @StateObject private var appModel = AppModel()

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(appModel)
                .frame(minWidth: 960, minHeight: 640)
        }
        .defaultSize(width: 1280, height: 900)

        WindowGroup(id: PlayerWindow.id, for: PlaybackRequest.self) { $request in
            if let request {
                PlayerView(request: request)
                    .environmentObject(appModel)
            }
        }
        .defaultSize(width: 1280, height: 720)
    }
}
