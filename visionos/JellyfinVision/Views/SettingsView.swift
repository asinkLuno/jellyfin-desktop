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
                Text("不支持的容器或编码（如 MKV、DTS、PGS 字幕）会由服务器转码为 HLS（H.264 + AAC）。")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }

            Section("关于") {
                LabeledContent("客户端", value: "Jellyfin Vision 1.0.0")
                LabeledContent("设备", value: "Apple Vision Pro")
                Text("基于仓库内 Jellyfin Desktop 的功能整理，使用 SwiftUI + AVPlayer 原生实现。")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
        .navigationTitle("设置")
    }
}
