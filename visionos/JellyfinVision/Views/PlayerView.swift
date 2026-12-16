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
                if !controller.isLoading && controller.errorMessage == nil {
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
        .frame(width: appModel.playerWindowPreset.size.width, height: appModel.playerWindowPreset.size.height)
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
                    Label(experienceTitle(experience), systemImage: experienceIcon(experience))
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
        Menu {
            ForEach(controller.audioStreams) { stream in
                Button {
                    controller.selectAudio(stream.Index)
                } label: {
                    if controller.selectedAudioIndex == stream.Index {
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
                controller.selectSubtitle(-1)
            } label: {
                if controller.selectedSubtitleIndex == -1 {
                    Label("关闭字幕", systemImage: "checkmark")
                } else {
                    Text("关闭字幕")
                }
            }
            ForEach(controller.subtitleStreams) { stream in
                Button {
                    controller.selectSubtitle(stream.Index)
                } label: {
                    if controller.selectedSubtitleIndex == stream.Index {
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

    private func experienceTitle(_ experience: AVExperienceController.Experience) -> String {
        switch experience {
        case .embedded:
            return "窗口"
        case .expanded:
            return "剧院"
        case .multiview:
            return "多视图"
        default:
            if #available(visionOS 26.0, *), experience == .immersive {
                return "沉浸式"
            }
            return "视角"
        }
    }

    private func experienceIcon(_ experience: AVExperienceController.Experience) -> String {
        switch experience {
        case .embedded:
            return "macwindow"
        case .expanded:
            return "rectangle.inset.filled"
        case .multiview:
            return "rectangle.on.rectangle"
        default:
            if #available(visionOS 26.0, *), experience == .immersive {
                return "visionpro"
            }
            return "eye"
        }
    }
}
