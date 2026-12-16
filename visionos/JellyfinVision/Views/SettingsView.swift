import SwiftUI

struct SettingsView: View {
    @EnvironmentObject private var appModel: AppModel

    private let bitrateOptions = [4, 8, 12, 20, 40]

    var body: some View {
        Form {
            Section("服务器") {
                LabeledContent("名称", value: appModel.serverInfo?.ServerName ?? "—")
                LabeledContent("地址", value: appModel.baseURL?.absoluteString ?? "—")
                LabeledContent("版本", value: appModel.serverInfo?.Version ?? "—")
            }

            Section("账号") {
                LabeledContent("用户", value: appModel.user?.Name ?? "—")
                Button("退出登录", role: .destructive) {
                    appModel.signOut()
                }
            }

            Section("播放") {
                Toggle("允许直连播放（AVPlayer 支持的格式）", isOn: $appModel.directPlayEnabled)
                Picker("最大码率", selection: $appModel.maxBitrateMbps) {
                    ForEach(bitrateOptions, id: \.self) { mbps in
                        Text("\(mbps) Mbps").tag(mbps)
                    }
                }
                Toggle("HDR / 杜比视界直连", isOn: $appModel.hdrEnabled)
                Toggle("空间音频与头部追踪（AirPods）", isOn: $appModel.spatialAudioEnabled)
                Toggle("自动恢复上次观影模式", isOn: $appModel.autoRestoreExperience)
                Picker("默认观影模式", selection: $appModel.preferredExperience) {
                    ForEach(PlayerExperiencePreference.allCases) { preference in
                        Label(preference.title, systemImage: preference.icon).tag(preference)
                    }
                }
                .disabled(!appModel.autoRestoreExperience)
                Picker("播放窗口尺寸", selection: $appModel.playerWindowPreset) {
                    ForEach(PlayerWindowPreset.allCases) { preset in
                        Text(preset.title).tag(preset)
                    }
                }
                Text("不支持的容器或编码（如 MKV、DTS、PGS 字幕）会由服务器转码为 HLS（H.264 + AAC）。播放器支持原生控件、画中画、后台音频与沉浸式观影。")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }

            Section("关于") {
                LabeledContent("客户端", value: "Jellyfin Vision \(JellyfinClient.clientVersion)")
                LabeledContent("设备", value: "Apple Vision Pro")
                Text("基于仓库内 Jellyfin Desktop 的功能整理，使用 SwiftUI + AVPlayer 原生实现。")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
        .navigationTitle("设置")
    }
}
