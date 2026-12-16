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
    @Published private(set) var availableExperiences: [AVExperienceController.Experience] = []
    @Published private(set) var currentExperience: AVExperienceController.Experience = .embedded

    private enum PlaybackSource {
        case local
        case network(mediaSourceId: String?, playSessionId: String?, playMethod: String)

        var isLocal: Bool {
            if case .local = self { return true }
            return false
        }

        var mediaSourceId: String? {
            if case .network(let id, _, _) = self { return id }
            return nil
        }

        var playSessionId: String? {
            if case .network(_, let id, _) = self { return id }
            return nil
        }

        var playMethod: String {
            switch self {
            case .local: return "DirectPlay"
            case .network(_, _, let method): return method
            }
        }
    }

    private weak var appModel: AppModel?
    private weak var downloads: DownloadStore?
    private weak var viewController: AVPlayerViewController?
    @Published private var playbackSource: PlaybackSource?
    private var didInitializeSelection = false
    private var hasAppliedPreferredExperience = false
    private var cancellables = Set<AnyCancellable>()
    private var progressTask: Task<Void, Never>?
    private var loadTask: Task<Void, Never>?
    private var loadGeneration = 0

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

    var isLocalPlayback: Bool {
        playbackSource?.isLocal ?? false
    }

    // MARK: - Lifecycle

    func start(appModel: AppModel, downloads: DownloadStore) async {
        self.appModel = appModel
        self.downloads = downloads
        configureAudioSession(spatialAudioEnabled: appModel.spatialAudioEnabled)

        loadGeneration += 1
        await performLoad(seekSeconds: nil, generation: loadGeneration)

        if progressTask == nil {
            progressTask = Task { [weak self] in
                await self?.runProgressLoop()
            }
        }
    }

    func attach(viewController: AVPlayerViewController) {
        self.viewController = viewController
        let experienceController = viewController.experienceController
        experienceController.delegate = self
        // makeUIViewController calls this during a SwiftUI view update; defer
        // @Published changes to the next main-actor turn.
        Task { @MainActor [weak self] in
            guard let self else { return }
            self.updateAvailableExperiences(experienceController.availableExperiences)
            self.currentExperience = experienceController.experience
            await self.applyPreferredExperienceIfNeeded()
        }
    }

    func stopPlayback() {
        loadGeneration += 1
        loadTask?.cancel()
        loadTask = nil
        progressTask?.cancel()
        progressTask = nil
        Task { await finishPlayback(completed: false) }
    }

    func retry() {
        scheduleLoad()
    }

    private func scheduleLoad(seekSeconds: Double? = nil) {
        loadTask?.cancel()
        loadGeneration += 1
        let generation = loadGeneration
        loadTask = Task { [weak self] in
            guard let self else { return }
            await self.performLoad(seekSeconds: seekSeconds, generation: generation)
        }
    }

    private func performLoad(seekSeconds: Double?, generation: Int) async {
        if let localURL = downloads?.localURL(for: request.itemId) {
            await loadLocal(url: localURL, generation: generation)
        } else {
            await loadNetwork(seekSeconds: seekSeconds, generation: generation)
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
        scheduleLoad(seekSeconds: seek)
    }

    // MARK: - Loading

    private func isCurrent(_ generation: Int) -> Bool {
        generation == loadGeneration && !Task.isCancelled
    }

    @discardableResult
    private func beginLoad(generation: Int) async -> Bool {
        guard isCurrent(generation) else { return false }
        isLoading = true
        errorMessage = nil
        if playbackSource != nil {
            await finishPlayback(completed: false, reportOnly: true)
        }
        return isCurrent(generation)
    }

    private func startPlayback(
        source: PlaybackSource,
        startSeconds: Double,
        generation: Int,
        reportingClient: JellyfinClient?
    ) async {
        if startSeconds > 1 {
            _ = await player.seek(
                to: CMTime(seconds: startSeconds, preferredTimescale: 600),
                toleranceBefore: .zero,
                toleranceAfter: .zero
            )
            guard isCurrent(generation) else { return }
        }
        player.play()
        isLoading = false

        if let reportingClient {
            let payload = reportPayload(
                positionTicks: Format.ticks(seconds: startSeconds),
                source: source,
                isPaused: false
            )
            Task { try? await reportingClient.reportPlayback(.start, payload: payload) }
        }

        await applyPreferredExperienceIfNeeded()
    }

    private func loadLocal(url: URL, generation: Int) async {
        guard await beginLoad(generation: generation) else { return }

        mediaStreams = []
        let asset = AVURLAsset(url: url)
        let item = AVPlayerItem(asset: asset)
        configureSpatialAudio(on: item, enabled: appModel?.spatialAudioEnabled ?? true)
        player.replaceCurrentItem(with: item)

        let source = PlaybackSource.local
        playbackSource = source

        var startSeconds = 0.0
        if let ticks = request.startPositionTicks ?? downloads?.localPositionTicks(for: request.itemId), ticks > 0 {
            startSeconds = Format.seconds(fromTicks: ticks)
        }
        if startSeconds > 0 {
            let duration = (try? await asset.load(.duration))?.seconds ?? 0
            if duration.isFinite, duration > 0, startSeconds >= duration * 0.95 {
                startSeconds = 0
            }
        }
        guard isCurrent(generation) else { return }

        var reportingClient: JellyfinClient?
        if let appModel, !appModel.isOffline {
            reportingClient = appModel.client
        }
        await startPlayback(
            source: source,
            startSeconds: startSeconds,
            generation: generation,
            reportingClient: reportingClient
        )
    }

    private func loadNetwork(seekSeconds: Double?, generation: Int) async {
        guard let appModel, let client = appModel.client, let userId = appModel.user?.Id else {
            isLoading = false
            errorMessage = "尚未登录"
            return
        }
        guard await beginLoad(generation: generation) else { return }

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
            guard isCurrent(generation) else { return }

            guard let mediaSource = response.MediaSources?.first(where: {
                $0.SupportsDirectPlay == true && ($0.TranscodingUrl ?? "").isEmpty
            }) ?? response.MediaSources?.first(where: {
                $0.TranscodingUrl != nil || $0.SupportsDirectPlay == true
            }) ?? response.MediaSources?.first else {
                throw JellyfinError.noPlayableSource
            }

            let streams = mediaSource.MediaStreams ?? []
            mediaStreams = streams
            if !didInitializeSelection {
                didInitializeSelection = true
                if selectedAudioIndex == nil {
                    selectedAudioIndex = mediaSource.DefaultAudioStreamIndex
                        ?? streams.first(where: { $0.streamType == "Audio" })?.Index
                }
                if selectedSubtitleIndex == nil {
                    selectedSubtitleIndex = mediaSource.DefaultSubtitleStreamIndex
                }
            }

            guard let url = playbackURL(source: mediaSource, client: client) else {
                throw JellyfinError.noPlayableSource
            }

            let isTranscode = !(mediaSource.TranscodingUrl ?? "").isEmpty
            let asset = AVURLAsset(url: url)
            let playerItem = AVPlayerItem(asset: asset)
            configureSpatialAudio(on: playerItem, enabled: appModel.spatialAudioEnabled)
            player.replaceCurrentItem(with: playerItem)

            let source = PlaybackSource.network(
                mediaSourceId: mediaSource.Id,
                playSessionId: response.PlaySessionId ?? mediaSource.PlaySessionId,
                playMethod: isTranscode ? "Transcode" : "DirectPlay"
            )
            playbackSource = source

            let startSeconds = resolveStartSeconds(source: mediaSource, override: seekSeconds)
            await startPlayback(
                source: source,
                startSeconds: startSeconds,
                generation: generation,
                reportingClient: client
            )
        } catch {
            guard isCurrent(generation) else { return }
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

    func selectExperience(_ experience: AVExperienceController.Experience) {
        guard let viewController, viewController.experienceController.experience != experience else { return }
        hasAppliedPreferredExperience = true
        if let preference = PlayerExperiencePreference(experience: experience) {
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
        guard let target = appModel.preferredExperience.experience else { return }
        if target == .embedded {
            hasAppliedPreferredExperience = true
            return
        }
        guard availableExperiences.contains(target) else { return }
        hasAppliedPreferredExperience = true
        _ = await viewController.experienceController.transition(to: target)
        currentExperience = viewController.experienceController.experience
    }

    // MARK: - Playback reporting

    private func reportPayload(positionTicks: Int64, source: PlaybackSource, isPaused: Bool) -> [String: Any] {
        var body: [String: Any] = [
            "ItemId": request.itemId,
            "PositionTicks": positionTicks,
            "IsPaused": isPaused,
            "IsMuted": player.isMuted,
            "VolumeLevel": 100,
            "CanSeek": true,
            "PlayMethod": source.playMethod
        ]
        if let sourceId = source.mediaSourceId {
            body["MediaSourceId"] = sourceId
        }
        if let sessionId = source.playSessionId {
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
        guard let source = playbackSource else { return }
        let seconds = player.currentTime().seconds
        guard seconds.isFinite, seconds > 0 else { return }
        let ticks = Format.ticks(seconds: seconds)
        if source.isLocal {
            downloads?.setLocalPositionTicks(ticks, for: request.itemId)
        }
        guard let appModel, !appModel.isOffline,
              let client = appModel.client else { return }
        let payload = reportPayload(
            positionTicks: ticks,
            source: source,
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
        guard let source = playbackSource else { return }
        let ticks = currentPositionTicks()
        let payload = reportPayload(positionTicks: ticks, source: source, isPaused: false)
        playbackSource = nil
        if source.isLocal {
            downloads?.setLocalPositionTicks(completed ? nil : ticks, for: request.itemId)
        }
        if completed || !reportOnly {
            player.pause()
        }
        if let appModel, !appModel.isOffline, let client = appModel.client {
            try? await client.reportPlayback(.stopped, payload: payload)
        }
        if !reportOnly {
            appModel?.bumpRefresh()
        }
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
