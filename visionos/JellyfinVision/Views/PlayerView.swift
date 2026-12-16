import AVKit
import Combine
import SwiftUI

struct PlayerView: View {
    @EnvironmentObject private var appModel: AppModel
    @EnvironmentObject private var downloads: DownloadStore
    @Environment(\.dismissWindow) private var dismissWindow
    let request: PlaybackRequest

    @StateObject private var controller: PlaybackController

    init(request: PlaybackRequest) {
        self.request = request
        _controller = StateObject(wrappedValue: PlaybackController(request: request))
    }

    var body: some View {
        ZStack {
            Color.black
                .ignoresSafeArea()

            PlayerSurface(player: controller.player) { viewController in
                controller.attach(viewController: viewController)
            }
            .ignoresSafeArea()

            VStack(spacing: 0) {
                topBar
                    .padding(.top, 12)
                    .padding(.horizontal, 16)
                Spacer()
                // Native AVPlayer controls take over while playing; keep the
                // custom transport bar out of the picture until paused.
                if !controller.isLoading && controller.errorMessage == nil && !controller.isPlaying {
                    bottomControls
                        .padding(.bottom, 24)
                }
            }

            if controller.isLoading {
                ProgressView("准备播放…")
                    .padding(20)
                    .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 16))
            }

            if let errorMessage = controller.errorMessage {
                VStack(spacing: 16) {
                    Label(errorMessage, systemImage: "exclamationmark.triangle")
                        .multilineTextAlignment(.center)
                    Button("重试") {
                        controller.retry()
                    }
                    .buttonStyle(.borderedProminent)
                }
                .padding(24)
                .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 20))
                .padding(32)
            }
        }
        .task {
            await controller.start(appModel: appModel, downloads: downloads)
        }
        .onDisappear {
            controller.stopPlayback()
        }
        .onReceive(NotificationCenter.default.publisher(for: AVPlayerItem.didPlayToEndTimeNotification)) { notification in
            guard let item = notification.object as? AVPlayerItem, item === controller.player.currentItem else { return }
            Task { await controller.finishPlayback(completed: true) }
        }
    }

    // MARK: - Top bar

    private var topBar: some View {
        HStack(spacing: 10) {
            Text(request.itemName)
                .font(.headline)
                .lineLimit(1)
            Spacer(minLength: 12)

            ForEach(controller.availableExperiences, id: \.self) { experience in
                Button {
                    controller.selectExperience(experience)
                } label: {
                    Label(experience.displayTitle, systemImage: experience.displayIcon)
                }
                .buttonStyle(.bordered)
                .tint(controller.currentExperience == experience ? Color.accentColor : Color.secondary)
            }

            if !controller.isLocalPlayback {
                if !controller.audioStreams.isEmpty {
                    audioMenu
                }
                if !controller.subtitleStreams.isEmpty {
                    subtitleMenu
                }
            }

            Button {
                controller.stopPlayback()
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
        streamMenu(
            title: "音轨",
            systemImage: "waveform",
            streams: controller.audioStreams,
            selectedIndex: controller.selectedAudioIndex,
            includeOffOption: false,
            select: controller.selectAudio
        )
    }

    private var subtitleMenu: some View {
        streamMenu(
            title: "字幕",
            systemImage: "captions.bubble",
            streams: controller.subtitleStreams,
            selectedIndex: controller.selectedSubtitleIndex,
            includeOffOption: true,
            select: controller.selectSubtitle
        )
    }

    private func streamMenu(
        title: String,
        systemImage: String,
        streams: [MediaStream],
        selectedIndex: Int?,
        includeOffOption: Bool,
        select: @escaping (Int) -> Void
    ) -> some View {
        Menu {
            if includeOffOption {
                Button {
                    select(-1)
                } label: {
                    menuLabel("关闭字幕", selected: selectedIndex == -1)
                }
            }
            ForEach(streams) { stream in
                Button {
                    select(stream.Index)
                } label: {
                    menuLabel(streamLabel(stream), selected: selectedIndex == stream.Index)
                }
            }
        } label: {
            Label(title, systemImage: systemImage)
        }
        .buttonStyle(.bordered)
    }

    @ViewBuilder
    private func menuLabel(_ title: String, selected: Bool) -> some View {
        if selected {
            Label(title, systemImage: "checkmark")
        } else {
            Text(title)
        }
    }

    // MARK: - Bottom controls

    private var bottomControls: some View {
        HStack(spacing: 24) {
            controlButton(title: "后退 10 秒", systemImage: "gobackward.10", size: 64) {
                controller.skip(by: -10)
            }
            controlButton(
                title: controller.isPlaying ? "暂停" : "播放",
                systemImage: controller.isPlaying ? "pause.fill" : "play.fill",
                size: 76
            ) {
                controller.togglePlayPause()
            }
            controlButton(title: "前进 10 秒", systemImage: "goforward.10", size: 64) {
                controller.skip(by: 10)
            }
        }
        .padding(.horizontal, 28)
        .padding(.vertical, 14)
        .background(.ultraThinMaterial, in: Capsule())
    }

    private func controlButton(
        title: String,
        systemImage: String,
        size: CGFloat,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(.system(size: size * 0.4, weight: .semibold))
                .frame(width: size, height: size)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .hoverEffect(.highlight)
        .accessibilityLabel(title)
        .help(title)
    }

    // MARK: - Helpers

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

}
