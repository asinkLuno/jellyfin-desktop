import Foundation
import SwiftUI

@MainActor
final class AppModel: ObservableObject {
    enum Phase: Equatable {
        case loading
        case signedOut
        case signedIn
    }

    // Session
    @Published var phase: Phase = .loading
    @Published var serverInfo: PublicSystemInfo?
    @Published var baseURL: URL?
    @Published var user: UserDto?
    @Published var client: JellyfinClient?
    @Published var libraries: [BaseItemDto] = []
    @Published var isBusy = false
    @Published var errorMessage: String?

    // Onboarding pending server before login
    @Published var pendingServerURL: URL?
    @Published var pendingServerInfo: PublicSystemInfo?
    @Published var pendingUsers: [UserDto] = []

    // Settings
    @Published var directPlayEnabled: Bool {
        didSet { defaults.set(directPlayEnabled, forKey: Keys.directPlay) }
    }
    @Published var maxBitrateMbps: Int {
        didSet { defaults.set(maxBitrateMbps, forKey: Keys.maxBitrate) }
    }

    @Published var refreshToken = 0

    let deviceId: String
    private let defaults: UserDefaults

    private enum Keys {
        static let deviceId = "jf.deviceId"
        static let serverURL = "jf.serverURL"
        static let accessToken = "jf.accessToken"
        static let user = "jf.user"
        static let directPlay = "jf.directPlay"
        static let maxBitrate = "jf.maxBitrateMbps"
    }

    var maxBitrate: Int {
        maxBitrateMbps * 1_000_000
    }

    init() {
        let defaults = UserDefaults.standard
        if let saved = defaults.string(forKey: Keys.deviceId) {
            deviceId = saved
        } else {
            let generated = UUID().uuidString
            defaults.set(generated, forKey: Keys.deviceId)
            deviceId = generated
        }
        directPlayEnabled = defaults.object(forKey: Keys.directPlay) as? Bool ?? true
        maxBitrateMbps = defaults.object(forKey: Keys.maxBitrate) as? Int ?? 20
        self.defaults = defaults
        // 注意：init 中给 @Published 赋值不会触发 didSet，因此不会回写默认值

        Task { [weak self] in
            await self?.restoreSession()
        }
    }

    func restoreSession() async {
        defer { if phase == .loading { phase = .signedOut } }
        guard
            let urlString = defaults.string(forKey: Keys.serverURL),
            let url = URL(string: urlString),
            let token = defaults.string(forKey: Keys.accessToken),
            defaults.data(forKey: Keys.user) != nil
        else {
            return
        }

        let restoredClient = JellyfinClient(baseURL: url, accessToken: token, deviceId: deviceId)
        do {
            let verifiedUser = try await restoredClient.currentUser()
            let info = try? await restoredClient.systemInfo()
            baseURL = url
            serverInfo = info
            user = verifiedUser
            client = restoredClient
            phase = .signedIn
            await loadLibraries()
        } catch {
            // token 失效或服务器不可达：清除本地会话，回到登录页
            clearStoredSession()
        }
    }

    // MARK: - Onboarding

    func connectServer(_ input: String) async {
        isBusy = true
        errorMessage = nil
        defer { isBusy = false }

        do {
            let result = try await JellyfinClient.discover(input, deviceId: deviceId)
            pendingServerURL = result.url
            pendingServerInfo = result.info
            pendingUsers = (try? await JellyfinClient.publicUsers(baseURL: result.url, deviceId: deviceId)) ?? []
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func resetPendingServer() {
        pendingServerURL = nil
        pendingServerInfo = nil
        pendingUsers = []
        errorMessage = nil
    }

    func signIn(username: String, password: String) async {
        guard let url = pendingServerURL else { return }
        isBusy = true
        errorMessage = nil
        defer { isBusy = false }

        do {
            let anonymous = JellyfinClient(baseURL: url, deviceId: deviceId)
            let auth = try await anonymous.authenticate(username: username, password: password)
            let authed = anonymous.withAccessToken(auth.AccessToken)

            baseURL = url
            serverInfo = pendingServerInfo
            user = auth.User
            client = authed

            defaults.set(url.absoluteString, forKey: Keys.serverURL)
            defaults.set(auth.AccessToken, forKey: Keys.accessToken)
            if let encoded = try? JSONEncoder().encode(auth.User) {
                defaults.set(encoded, forKey: Keys.user)
            }

            pendingServerURL = nil
            pendingServerInfo = nil
            pendingUsers = []
            phase = .signedIn

            await loadLibraries()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func signOut() {
        clearStoredSession()
    }

    private func clearStoredSession() {
        defaults.removeObject(forKey: Keys.serverURL)
        defaults.removeObject(forKey: Keys.accessToken)
        defaults.removeObject(forKey: Keys.user)
        baseURL = nil
        serverInfo = nil
        user = nil
        client = nil
        libraries = []
        phase = .signedOut
    }

    // MARK: - Library

    func loadLibraries() async {
        guard let client, let user else { return }
        do {
            libraries = try await client.userViews(userId: user.Id)
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func bumpRefresh() {
        refreshToken += 1
    }
}

extension AppModel {
    /// 供视图使用：已登录客户端与用户的便捷访问。
    var authedClient: JellyfinClient? { client }
    var userId: String? { user?.Id }
}
