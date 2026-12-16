import SwiftUI

enum PlayerWindow {
    static let id = "player"
}

struct RootView: View {
    @EnvironmentObject private var appModel: AppModel

    var body: some View {
        Group {
            switch appModel.phase {
            case .loading:
                ProgressView("正在恢复登录状态…")
            case .signedOut:
                OnboardingView()
            case .signedIn:
                MainView()
            }
        }
    }
}
