import AVFoundation
import AVKit
import Combine
import Foundation

@MainActor
final class PlaybackController: NSObject, ObservableObject {
    let request: PlaybackRequest
    let player = AVPlayer()

    @Published var isLoading = true
    @Published var errorMessage: String?
    @Published var mediaStreams: [MediaStream] = []
    @Published var selectedAudioIndex: Int?
    @Published var selectedSubtitleIndex: Int?
    @Published var isPlaying = false
    @Published private(set) var isLocalPlayback = false
    @Published private(set) var availableExperiences: [AVExperienceController.Experience] = []
    @Published private(set) var currentExperience: AVExperienceController.Experience = .embedded

    private struct ActivePlayback {
        let mediaSourceId: String?
        let playSessionId: String?
        let playMethod: String
    }

    private weak var appModel: AppModel?
    private weak var downloads: DownloadStore?
    private weak var viewController: AVPlayerViewController?
    private var activePlayback: ActivePlayback?
    private var didInitializeSelection = false
    private var hasAppliedPreferredExperience = false
    private var cancellables = Set<AnyCancellable>()
    private var progressTask: Task<Void, Never>?

    init(request: PlaybackRequest) {
        self.request = request
        super.init()
        player.publisher(for: \.timeControlStatus)
            .sink { [weak self] status in
                Task { @MainActor in
                    self?.isPlaying = status == .playing
                }
            }
            .store(in: &cancellables)
    }

    var audioStreams: [MediaStream] {
        mediaStreams.filter { $0.streamType == "Audio" }
    }

    var subtitleStreams: [MediaStream] {
        mediaStreams.filter { $0.streamType == "Subtitle" }
    }

    // MARK: - Lifecycle

    func start(appModel: AppModel, downloads: DownloadStore) async {
        self.appModel = appModel
        self.downloads = downloads
        configureAudioSession(spatialAudioEnabled: appModel.spatialAudioEnabled)

        if let localURL = downloads.localURL(for: request.itemId) {
            await loadLocal(url: localURL)
        } else {
            await loadNetwork(seekSeconds: nil)
        }

        if progressTask == nil {
            progressTask = Task { [weak self] in
                await self?.runProgressLoop()
            }
        }
    }

    func attach(viewController: AVPlayerViewController) {
        self.viewController = viewController
        if viewController.player !== player {
            viewController.player = player
        }
        let experienceController = viewController.experienceController
        experienceController.delegate = self
        updateAvailableExperiences(experienceController.availableExperiences)
        currentExperience = experienceController.experience
        Task { @MainActor in
            await self.applyPreferredExperienceIfNeeded()
        }
    }

    func stopPlayback() {
        progressTask?.cancel()
        progressTask = nil
        Task { await finishPlayback(completed: false) }
    }

    func retry() {
        guard let downloads else { return }
        Task {
            if let localURL = downloads.localURL(for: request.itemId) {
                await loadLocal(url: localURL)
            } else {
                await loadNetwork(seekSeconds: nil)
            }
        }
    }

    // MARK: - Playback controls

    func togglePlayPause() {
        if player.timeControlStatus == .playing {
            player.pause()
        } else {
            player.play()
        }
    }

    func skip(by seconds: Double) {
        let current = player.currentTime().seconds
        let base = current.isFinite ? current : 0
        let target = max(0, base + seconds)
        let time = CMTime(seconds: target, preferredTimescale: 600)
        Task {
            _ = await player.seek(to: time, toleranceBefore: .zero, toleranceAfter: .zero)
        }
    }

    // MARK: - Track switching

    func selectAudio(_ index: Int) {
        guard index != selectedAudioIndex, !isLocalPlayback else { return }
        selectedAudioIndex = index
        reloadFromCurrentPosition()
    }

    func selectSubtitle(_ index: Int) {
        guard index != selectedSubtitleIndex, !isLocalPlayback else { return }
        selectedSubtitleIndex = index
        reloadFromCurrentPosition()
    }

    private func reloadFromCurrentPosition() {
        let seconds = player.currentTime().seconds
        let seek = seconds.isFinite ? seconds : nil
        Task { await loadNetwork(seekSeconds: seek) }
    }

    // MARK: - Loading

    private func loadLocal(url: URL) async {
        isLoading = true
        errorMessage = nil

        if activePlayback != nil {
            await finishPlayback(completed: false, reportOnly: true)
        }

        isLocalPlayback = true
        mediaStreams = []
        let item = AVPlayerItem(url: url)
        configureSpatialAudio(on: item, enabled: appModel?.spatialAudioEnabled ?? true)
        player.replaceCurrentItem(with: item)

        let active = ActivePlayback(mediaSourceId: nil, playSessionId: nil, playMethod: "DirectPlay")
        activePlayback = active

        let startSeconds: Double
        if let ticks = request.startPositionTicks, ticks > 0 {
            startSeconds = Format.seconds(fromTicks: ticks)
        } else {
            startSeconds = 0
        }
        if startSeconds > 1 {
            _ = await player.seek(
                to: CMTime(seconds: startSeconds, preferredTimescale: 600),
                toleranceBefore: .zero,
                toleranceAfter: .zero
            )
        }
        player.play()
        isLoading = false

        if let appModel, !appModel.isOffline, let client = appModel.authedClient {
            let payload = reportPayload(
                positionTicks: Format.ticks(seconds: startSeconds),
                active: active,
                isPaused: false
            )
            Task { try? await client.reportPlayback(.start, payload: payload) }
        }

        await applyPreferredExperienceIfNeeded()
    }

    private func loadNetwork(seekSeconds: Double?) async {
        guard let appModel, let client = appModel.authedClient, let userId = appModel.userId else {
            isLoading = false
            errorMessage = "尚未登录"
            return
        }

        isLoading = true
        errorMessage = nil

        if activePlayback != nil {
            await finishPlayback(completed: false, reportOnly: true)
        }

        isLocalPlayback = false

        do {
            let profile = DeviceProfileBuilder.build(
                maxBitrate: appModel.maxBitrate,
                directPlayEnabled: appModel.directPlayEnabled,
                hdrEnabled: appModel.hdrEnabled
            )
            let response = try await client.playbackInfo(
                itemId: request.itemId,
                userId: userId,
                deviceProfile: profile,
                audioStreamIndex: selectedAudioIndex,
                subtitleStreamIndex: selectedSubtitleIndex,
                allowDirectPlay: appModel.directPlayEnabled
            )

            guard let source = response.MediaSources?.first(where: {
                $0.TranscodingUrl != nil || $0.SupportsDirectPlay == true
            }) ?? response.MediaSources?.first else {
                throw JellyfinError.noPlayableSource
            }

            let streams = source.MediaStreams ?? []
            mediaStreams = streams
            if !didInitializeSelection {
                didInitializeSelection = true
                if selectedAudioIndex == nil {
                    selectedAudioIndex = source.DefaultAudioStreamIndex
                        ?? streams.first(where: { $0.streamType == "Audio" })?.Index
                }
                if selectedSubtitleIndex == nil {
                    selectedSubtitleIndex = source.DefaultSubtitleStreamIndex
                }
            }

            guard let url = playbackURL(source: source, client: client) else {
                throw JellyfinError.noPlayableSource
            }

            let isTranscode = !(source.TranscodingUrl ?? "").isEmpty
            let asset = AVURLAsset(url: url)
            let playerItem = AVPlayerItem(asset: asset)
            configureSpatialAudio(on: playerItem, enabled: appModel.spatialAudioEnabled)
            player.replaceCurrentItem(with: playerItem)

            let active = ActivePlayback(
                mediaSourceId: source.Id,
                playSessionId: response.PlaySessionId ?? source.PlaySessionId,
                playMethod: isTranscode ? "Transcode" : "DirectPlay"
            )
            activePlayback = active

            let startSeconds = resolveStartSeconds(source: source, override: seekSeconds)
            if startSeconds > 1 {
                _ = await player.seek(
                    to: CMTime(seconds: startSeconds, preferredTimescale: 600),
                    toleranceBefore: .zero,
                    toleranceAfter: .zero
                )
            }
            player.play()
            isLoading = false

            let startPayload = reportPayload(
                positionTicks: Format.ticks(seconds: startSeconds),
                active: active,
                isPaused: false
            )
            try? await client.reportPlayback(.start, payload: startPayload)
            await applyPreferredExperienceIfNeeded()
        } catch {
            isLoading = false
            errorMessage = error.localizedDescription
        }
    }

    private func resolveStartSeconds(source: MediaSourceInfo, override: Double?) -> Double {
        if let override {
            return override
        }
        guard let ticks = request.startPositionTicks, ticks > 0 else { return 0 }
        let seconds = Format.seconds(fromTicks: ticks)
        let runtime = Format.seconds(fromTicks: source.RunTimeTicks ?? 0)
        if runtime > 0 && seconds >= runtime * 0.95 {
            return 0
        }
        return seconds
    }

    private func playbackURL(source: MediaSourceInfo, client: JellyfinClient) -> URL? {
        let baseURL = client.baseURL
        let token = client.accessToken

        if let transcoding = source.TranscodingUrl, !transcoding.isEmpty {
            var url: URL?
            let basePath = baseURL.path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
            if transcoding.hasPrefix("http://") || transcoding.hasPrefix("https://") {
                url = URL(string: transcoding)
            } else if !basePath.isEmpty {
                let prefix = "/" + basePath
                if transcoding.hasPrefix(prefix) || transcoding.hasPrefix(basePath) {
                    url = URL(string: transcoding, relativeTo: baseURL.jellyfinOrigin)?.absoluteURL
                } else if transcoding.hasPrefix("/") {
                    // Behind a reverse-proxy sub-path, server-root paths need the prefix.
                    url = URL(string: prefix + transcoding, relativeTo: baseURL.jellyfinOrigin)?.absoluteURL
                } else {
                    url = URL(string: prefix + "/" + transcoding, relativeTo: baseURL.jellyfinOrigin)?.absoluteURL
                }
            } else {
                url = URL(string: transcoding, relativeTo: baseURL.jellyfinOrigin)?.absoluteURL
            }
            guard let finalURL = url else { return nil }
            return appendingAPIKey(finalURL, token: token)
        }

        // Direct play
        let containerRaw = source.Container?
            .split(separator: ",")
            .first
            .map(String.init) ?? "mp4"
        let container = containerRaw.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "mp4" : containerRaw
        let hasVideo = source.MediaStreams?.contains(where: { $0.streamType == "Video" }) ?? true
        let path = hasVideo
            ? "Videos/\(request.itemId)/stream.\(container)"
            : "Audio/\(request.itemId)/stream.\(container)"
        var query: [URLQueryItem] = [URLQueryItem(name: "Static", value: "true")]
        if let sourceId = source.Id {
            query.append(URLQueryItem(name: "MediaSourceId", value: sourceId))
        }
        if let token {
            query.append(URLQueryItem(name: "api_key", value: token))
        }
        return baseURL.appendingJellyfinPath(path, query: query)
    }

    private func appendingAPIKey(_ url: URL, token: String?) -> URL {
        guard let token else { return url }
        return url.appendingQueryItem(URLQueryItem(name: "api_key", value: token))
    }

    // MARK: - Audio / spatial audio

    private func configureAudioSession(spatialAudioEnabled: Bool) {
        do {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.playback, mode: .moviePlayback, options: [.allowAirPlay])
            try session.setActive(true)
            if spatialAudioEnabled {
                try session.setIntendedSpatialExperience(
                    .headTracked(soundStageSize: .large, anchoringStrategy: .automatic)
                )
            } else {
                try session.setIntendedSpatialExperience(.bypassed)
            }
        } catch {
            // Simulators may not support every audio session configuration.
        }
    }

    private func configureSpatialAudio(on item: AVPlayerItem, enabled: Bool) {
        if enabled {
            item.allowedAudioSpatializationFormats = [.monoAndStereo, .multichannel]
        } else {
            item.allowedAudioSpatializationFormats = []
        }
    }

    // MARK: - Experiences

    private func updateAvailableExperiences(_ experiences: AVExperienceController.Experiences) {
        let available = Array(experiences)
        var order: [AVExperienceController.Experience] = [.embedded, .expanded]
        if #available(visionOS 26.0, *) {
            order.append(.immersive)
        }
        order.append(.multiview)
        availableExperiences = order.filter { available.contains($0) }
    }

    private func preference(for experience: AVExperienceController.Experience) -> PlayerExperiencePreference? {
        switch experience {
        case .embedded:
            return .window
        case .expanded:
            return .theater
        case .multiview:
            return nil
        default:
            if #available(visionOS 26.0, *), experience == .immersive {
                return .immersive
            }
            return nil
        }
    }

    func selectExperience(_ experience: AVExperienceController.Experience) {
        guard let viewController else { return }
        hasAppliedPreferredExperience = true
        if let preference = preference(for: experience) {
            appModel?.preferredExperience = preference
        }
        Task { @MainActor in
            _ = await viewController.experienceController.transition(to: experience)
            self.currentExperience = viewController.experienceController.experience
        }
    }

    private func applyPreferredExperienceIfNeeded() async {
        guard !isLoading, !hasAppliedPreferredExperience, let appModel, let viewController else { return }
        guard appModel.autoRestoreExperience else { return }

        switch appModel.preferredExperience {
        case .window:
            hasAppliedPreferredExperience = true
        case .theater:
            guard availableExperiences.contains(.expanded) else { return }
            hasAppliedPreferredExperience = true
            _ = await viewController.experienceController.transition(to: .expanded)
            currentExperience = viewController.experienceController.experience
        case .immersive:
            if #available(visionOS 26.0, *) {
                guard availableExperiences.contains(.immersive) else { return }
                hasAppliedPreferredExperience = true
                _ = await viewController.experienceController.transition(to: .immersive)
                currentExperience = viewController.experienceController.experience
            }
        }
    }

    // MARK: - Playback reporting

    private func reportPayload(positionTicks: Int64, active: ActivePlayback, isPaused: Bool) -> [String: Any] {
        var body: [String: Any] = [
            "ItemId": request.itemId,
            "PositionTicks": positionTicks,
            "IsPaused": isPaused,
            "IsMuted": player.isMuted,
            "VolumeLevel": 100,
            "CanSeek": true,
            "PlayMethod": active.playMethod
        ]
        if let sourceId = active.mediaSourceId {
            body["MediaSourceId"] = sourceId
        }
        if let sessionId = active.playSessionId {
            body["PlaySessionId"] = sessionId
        }
        return body
    }

    private func runProgressLoop() async {
        while !Task.isCancelled {
            do {
                try await Task.sleep(nanoseconds: 10_000_000_000)
            } catch {
                return
            }
            await reportProgress()
        }
    }

    private func reportProgress() async {
        guard let appModel, !appModel.isOffline,
              let client = appModel.authedClient, let active = activePlayback else { return }
        let seconds = player.currentTime().seconds
        guard seconds.isFinite, seconds > 0 else { return }
        let payload = reportPayload(
            positionTicks: Format.ticks(seconds: seconds),
            active: active,
            isPaused: player.timeControlStatus == .paused
        )
        try? await client.reportPlayback(.progress, payload: payload)
    }

    private func currentPositionTicks() -> Int64 {
        let seconds = player.currentTime().seconds
        if seconds.isFinite && seconds > 0 {
            return Format.ticks(seconds: seconds)
        }
        return request.startPositionTicks ?? 0
    }

    func finishPlayback(completed: Bool, reportOnly: Bool = false) async {
        guard let active = activePlayback else { return }
        let payload = reportPayload(positionTicks: currentPositionTicks(), active: active, isPaused: false)
        activePlayback = nil
        if completed || !reportOnly {
            player.pause()
        }
        if let appModel, !appModel.isOffline, let client = appModel.authedClient {
            try? await client.reportPlayback(.stopped, payload: payload)
        }
        appModel?.bumpRefresh()
    }
}

extension PlaybackController: AVExperienceController.Delegate {
    func experienceController(
        _ controller: AVExperienceController,
        didChangeAvailableExperiences availableExperiences: AVExperienceController.Experiences
    ) {
        updateAvailableExperiences(availableExperiences)
        Task { @MainActor in
            await self.applyPreferredExperienceIfNeeded()
        }
    }

    func experienceController(
        _ controller: AVExperienceController,
        didChangeTransitionContext context: AVExperienceController.TransitionContext
    ) {
        currentExperience = context.toExperience
    }

    func experienceController(
        _ controller: AVExperienceController,
        prepareForTransitionUsing context: AVExperienceController.TransitionContext
    ) async {
        // No preparation needed.
    }
}
