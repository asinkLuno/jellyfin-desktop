import SwiftUI

struct DownloadsView: View {
    @EnvironmentObject private var downloads: DownloadStore
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        Group {
            if downloads.records.isEmpty && downloads.activeRecords.isEmpty {
                ContentUnavailableView(
                    "暂无离线下载",
                    systemImage: "arrow.down.circle",
                    description: Text("在影片或音频详情页点击“下载离线”，即可离线观看。")
                )
            } else {
                List {
                    if !downloads.activeRecords.isEmpty {
                        Section("下载中") {
                            ForEach(downloads.activeRecords) { record in
                                HStack(spacing: 12) {
                                    VStack(alignment: .leading, spacing: 4) {
                                        Text(record.displayName)
                                            .lineLimit(1)
                                        ProgressView(value: downloads.progress[record.itemId] ?? 0)
                                            .frame(maxWidth: 260)
                                    }
                                    Spacer()
                                    Text("\(Int((downloads.progress[record.itemId] ?? 0) * 100))%")
                                        .monospacedDigit()
                                        .foregroundStyle(.secondary)
                                    Button("取消", role: .destructive) {
                                        downloads.delete(itemId: record.itemId)
                                    }
                                    .buttonStyle(.bordered)
                                }
                            }
                        }
                    }

                    if !downloads.records.isEmpty {
                        Section("已完成") {
                            ForEach(downloads.records) { record in
                                HStack(spacing: 12) {
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(record.displayName)
                                            .lineLimit(1)
                                        Text(record.downloadedAt, style: .date)
                                            .font(.caption)
                                            .foregroundStyle(.secondary)
                                    }
                                    Spacer()
                                    Button {
                                        openWindow(
                                            id: PlayerWindow.id,
                                            value: PlaybackRequest(
                                                itemId: record.itemId,
                                                itemName: record.displayName,
                                                startPositionTicks: downloads.localPositionTicks(for: record.itemId)
                                            )
                                        )
                                    } label: {
                                        Label("播放", systemImage: "play.fill")
                                    }
                                    .buttonStyle(.borderedProminent)

                                    Button(role: .destructive) {
                                        downloads.delete(itemId: record.itemId)
                                    } label: {
                                        Label("删除", systemImage: "trash")
                                    }
                                    .buttonStyle(.bordered)
                                }
                            }
                        }
                    }
                }
            }
        }
        .navigationTitle("离线下载")
    }
}
