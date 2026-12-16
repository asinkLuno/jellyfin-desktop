import AVFoundation
import AVKit
import Combine
import SwiftUI

struct PlayerView: View {
    @EnvironmentObject private var appModel: AppModel
    @Environment(\.dismissWindow) private var dismissWindow
    let request: PlaybackRequest

    @State private var player = AVPlayer()
    @State private var isLoading = true
    @State private var errorMessage: String?
    @State private var mediaStreams: [MediaStream] = []
    @State private var selectedAudioIndex: Int?
    @State private var selectedSubtitleIndex: Int?
    @State private var activePlayback: ActivePlayback?
    @State private var didInitializeSelection = false

    private struct ActivePlayback {
        let mediaSourceId: String?
        let playSessionId: String?
        let playMethod: String
    }

    private var audioStreams: [MediaStream] {
        mediaStreams.filter { $0.streamType == "Audio" }
    }

    private var subtitleStreams: [MediaStream] {
        mediaStreams.filter { $0.streamType == "Subtitle" }
    }

    var body: some View {
        ZStack {
            Color.black
                .ignoresSafeArea()

            VideoPlayer(player: player)
                .ignoresSafeArea()

            VStack(spacing: 0) {
                topBar
                    .padding(.top, 12)
                    .padding(.horizontal, 16)
                Spacer()
            }

            if isLoading {
                ProgressView("准备播放…")
                    .padding(20)
                    .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 16))
            }

            if let errorMessage {
                VStack(spacing: 16) {
                    Label(errorMessage, systemImage: "exclamationmark.triangle")
                        .multilineTextAlignment(.center)
                    Button("重试") {
                        Task { await load(seekSeconds: nil) }
                    }
                    .buttonStyle(.borderedProminent)
                }
                .padding(24)
                .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 20))
                .padding(32)
            }
        }
        .task {
            configureAudioSession()
            await load(seekSeconds: nil)
            await runProgressLoop()
        }
        .onDisappear {
            stopPlayback()
        }
        .onReceive(NotificationCenter.default.publisher(for: AVPlayerItem.didPlayToEndTimeNotification)) { _ in
            Task { await finishPlayback(completed: true) }
        }
    }

    // MARK: - Top bar

    private var topBar: some View {
        HStack(spacing: 12) {
            Text(request.itemName)
                .font(.headline)
                .lineLimit(1)
            Spacer(minLength: 16)
            if !audioStreams.isEmpty {
                audioMenu
            }
            if !subtitleStreams.isEmpty {
                subtitleMenu
            }
            Button {
                stopPlayback()
                dismissWindow(id: PlayerWindow.id)
            } label: {
                Label("关闭", systemImage: "xmark")
            }
            .buttonStyle(.bordered)
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 10)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 16))
    }

    private var audioMenu: some View {
        Menu {
            ForEach(audioStreams) { stream in
                Button {
                    selectAudio(stream.Index)
                } label: {
                    if selectedAudioIndex == stream.Index {
                        Label(streamLabel(stream), systemImage: "checkmark")
                    } else {
                        Text(streamLabel(stream))
                    }
                }
            }
        } label: {
            Label("音轨", systemImage: "waveform")
        }
        .buttonStyle(.bordered)
    }

    private var subtitleMenu: some View {
        Menu {
            Button {
                selectSubtitle(-1)
            } label: {
                if selectedSubtitleIndex == -1 {
                    Label("关闭字幕", systemImage: "checkmark")
                } else {
                    Text("关闭字幕")
                }
            }
            ForEach(subtitleStreams) { stream in
                Button {
                    selectSubtitle(stream.Index)
                } label: {
                    if selectedSubtitleIndex == stream.Index {
                        Label(streamLabel(stream), systemImage: "checkmark")
                    } else {
                        Text(streamLabel(stream))
                    }
                }
            }
        } label: {
            Label("字幕", systemImage: "captions.bubble")
        }
        .buttonStyle(.bordered)
    }

    private func streamLabel(_ stream: MediaStream) -> String {
        if let display = stream.DisplayTitle, !display.isEmpty {
            return display
        }
        if let language = stream.Language, !language.isEmpty {
            return "\(language) (\(stream.Codec ?? "?"))"
        }
        if let title = stream.Title, !title.isEmpty {
            return title
        }
        return "轨道 \(stream.Index)"
    }

    // MARK: - Track switching

    private func selectAudio(_ index: Int) {
        guard index != selectedAudioIndex else { return }
        selectedAudioIndex = index
        reloadFromCurrentPosition()
    }

    private func selectSubtitle(_ index: Int) {
        guard index != selectedSubtitleIndex else { return }
        selectedSubtitleIndex = index
        reloadFromCurrentPosition()
    }

    private func reloadFromCurrentPosition() {
        let seconds = player.currentTime().seconds
        let seek = seconds.isFinite ? seconds : nil
        Task { await load(seekSeconds: seek) }
    }

    // MARK: - Playback loading

    private func load(seekSeconds: Double?) async {
        guard let client = appModel.authedClient, let userId = appModel.userId else {
            isLoading = false
            errorMessage = "尚未登录"
            return
        }

        isLoading = true
        errorMessage = nil

        // 切换轨道时先结束上一段上报
        if activePlayback != nil {
            await finishPlayback(completed: false, reportOnly: true)
        }

        do {
            let profile = DeviceProfileBuilder.build(
                maxBitrate: appModel.maxBitrate,
                directPlayEnabled: appModel.directPlayEnabled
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
                    // 反向代理子路径下，服务器返回的根路径需要补上子路径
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
        guard let client = appModel.authedClient, let active = activePlayback else { return }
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

    private func finishPlayback(completed: Bool, reportOnly: Bool = false) async {
        guard let client = appModel.authedClient, let active = activePlayback else { return }
        let payload = reportPayload(positionTicks: currentPositionTicks(), active: active, isPaused: false)
        activePlayback = nil
        if completed || !reportOnly {
            player.pause()
        }
        try? await client.reportPlayback(.stopped, payload: payload)
        appModel.bumpRefresh()
    }

    private func stopPlayback() {
        Task { await finishPlayback(completed: false) }
    }

    private func configureAudioSession() {
        do {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.playback, mode: .moviePlayback)
            try session.setActive(true)
        } catch {
            // 不支持音频会话的环境（如某些模拟器）忽略即可
        }
    }
}
