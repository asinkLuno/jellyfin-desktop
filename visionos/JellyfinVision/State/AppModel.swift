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

    // Vision Pro playback preferences
    @Published var hdrEnabled: Bool {
        didSet { defaults.set(hdrEnabled, forKey: Keys.hdrEnabled) }
    }
    @Published var spatialAudioEnabled: Bool {
        didSet { defaults.set(spatialAudioEnabled, forKey: Keys.spatialAudioEnabled) }
    }
    @Published var autoRestoreExperience: Bool {
        didSet { defaults.set(autoRestoreExperience, forKey: Keys.autoRestoreExperience) }
    }
    @Published var preferredExperience: PlayerExperiencePreference {
        didSet { defaults.set(preferredExperience.rawValue, forKey: Keys.preferredExperience) }
    }
    @Published var playerWindowPreset: PlayerWindowPreset {
        didSet { defaults.set(playerWindowPreset.rawValue, forKey: Keys.playerWindowPreset) }
    }

    /// True when the session was restored from cache while the server is unreachable.
    @Published var isOffline = false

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
        static let hdrEnabled = "jf.hdrEnabled"
        static let spatialAudioEnabled = "jf.spatialAudioEnabled"
        static let autoRestoreExperience = "jf.autoRestoreExperience"
        static let preferredExperience = "jf.preferredExperience"
        static let playerWindowPreset = "jf.playerWindowPreset"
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
        hdrEnabled = defaults.object(forKey: Keys.hdrEnabled) as? Bool ?? true
        spatialAudioEnabled = defaults.object(forKey: Keys.spatialAudioEnabled) as? Bool ?? true
        autoRestoreExperience = defaults.object(forKey: Keys.autoRestoreExperience) as? Bool ?? true
        preferredExperience = PlayerExperiencePreference(rawValue: defaults.string(forKey: Keys.preferredExperience) ?? "") ?? .window
        playerWindowPreset = PlayerWindowPreset(rawValue: defaults.string(forKey: Keys.playerWindowPreset) ?? "") ?? .standard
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
            let userData = defaults.data(forKey: Keys.user)
        else {
            return
        }
        let cachedUser = try? JSONDecoder().decode(UserDto.self, from: userData)
        let restoredClient = JellyfinClient(baseURL: url, accessToken: token, deviceId: deviceId)
        do {
            async let userTask = restoredClient.currentUser()
            async let infoTask = Self.fetchSystemInfo(restoredClient)
            let verifiedUser = try await userTask
            let info = await infoTask
            baseURL = url
            serverInfo = info
            user = verifiedUser
            client = restoredClient
            isOffline = false
            phase = .signedIn
            await loadLibraries()
        } catch {
            if case JellyfinError.http(let status, _) = error, status == 401 || status == 403 {
                clearStoredSession()
            } else if let cachedUser {
                // Server unreachable: keep the cached session so offline downloads stay playable.
                baseURL = url
                user = cachedUser
                client = restoredClient
                isOffline = true
                phase = .signedIn
            } else {
                clearStoredSession()
            }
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
            isOffline = false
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
        isOffline = false
        phase = .signedOut
    }

    private nonisolated static func fetchSystemInfo(_ client: JellyfinClient) async -> PublicSystemInfo? {
        try? await client.systemInfo()
    }

    // MARK: - Library

    func loadLibraries() async {
        guard !isOffline, let client, let user else { return }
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
