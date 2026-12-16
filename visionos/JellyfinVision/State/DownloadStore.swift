import Combine
import Foundation

struct DownloadRecord: Codable, Identifiable, Hashable {
    let itemId: String
    let name: String
    let seriesName: String?
    let fileExtension: String
    let downloadedAt: Date

    var id: String { itemId }

    var displayName: String {
        if let seriesName, !seriesName.isEmpty {
            return "\(seriesName) · \(name)"
        }
        return name
    }
}

enum DownloadState {
    case notDownloaded
    case downloading(Double)
    case downloaded
    case failed(String)
}

@MainActor
final class DownloadStore: ObservableObject {
    @Published private(set) var records: [DownloadRecord] = []
    @Published private(set) var activeRecords: [DownloadRecord] = []
    @Published private(set) var progress: [String: Double] = [:]
    @Published private(set) var errors: [String: String] = [:]

    private let directory: URL
    private let indexURL: URL
    private let defaults: UserDefaults
    private var sessions: [String: URLSession] = [:]
    private var tokens: [String: UUID] = [:]
    private var positions: [String: Int64] = [:]

    private enum Keys {
        static let positions = "jf.downloadPositions"
    }

    private static let videoExtensions = Set(PlaybackFormats.videoContainers)
    private static let audioExtensions = Set(PlaybackFormats.audioContainers)

    init() {
        defaults = .standard
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        directory = base.appendingPathComponent("JellyfinVision/Downloads", isDirectory: true)
        indexURL = directory.appendingPathComponent("index.json")
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        loadIndex()
        loadPositions()
    }

    static func downloadExtension(for item: BaseItemDto) -> String? {
        let containers = (item.MediaSources ?? []).flatMap { source in
            (source.Container ?? "")
                .split(separator: ",")
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }
                .filter { !$0.isEmpty }
        }
        if item.itemType == "Audio" {
            return containers.first(where: audioExtensions.contains)
        }
        return containers.first(where: videoExtensions.contains)
    }

    static func canDownload(item: BaseItemDto) -> Bool {
        downloadExtension(for: item) != nil
    }

    func state(for itemId: String) -> DownloadState {
        if let value = progress[itemId] {
            return .downloading(value)
        }
        if let message = errors[itemId] {
            return .failed(message)
        }
        if records.contains(where: { $0.itemId == itemId }), localURL(for: itemId) != nil {
            return .downloaded
        }
        return .notDownloaded
    }

    func localURL(for itemId: String) -> URL? {
        guard let record = records.first(where: { $0.itemId == itemId }) else { return nil }
        let url = fileURL(for: record)
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }

    // MARK: - Local resume positions

    func localPositionTicks(for itemId: String) -> Int64? {
        guard let ticks = positions[itemId], ticks > 0 else { return nil }
        return ticks
    }

    func setLocalPositionTicks(_ ticks: Int64?, for itemId: String) {
        if let ticks, ticks > 0 {
            guard positions[itemId] != ticks else { return }
            positions[itemId] = ticks
        } else {
            guard positions.removeValue(forKey: itemId) != nil else { return }
        }
        savePositions()
    }

    func download(item: BaseItemDto, client: JellyfinClient) {
        let itemId = item.Id
        guard records.allSatisfy({ $0.itemId != itemId }), progress[itemId] == nil else { return }
        guard let fileExtension = Self.downloadExtension(for: item) else {
            errors[itemId] = "仅支持 MP4/MOV 或常见音频格式离线下载"
            return
        }

        errors[itemId] = nil
        progress[itemId] = 0
        let record = DownloadRecord(
            itemId: itemId,
            name: item.Name ?? "未命名",
            seriesName: item.SeriesName,
            fileExtension: fileExtension,
            downloadedAt: Date()
        )
        activeRecords.removeAll { $0.itemId == itemId }
        activeRecords.append(record)

        let destination = fileURL(for: record)
        let token = UUID()
        tokens[itemId] = token
        let delegate = DownloadDelegate(
            destination: destination,
            onProgress: { [weak self] value in
                Task { @MainActor in
                    self?.updateProgress(value, for: itemId, token: token)
                }
            },
            onFinish: { [weak self] result in
                Task { @MainActor in
                    self?.finish(result, record: record, token: token)
                }
            }
        )
        let session = URLSession(configuration: .default, delegate: delegate, delegateQueue: nil)
        let task = session.downloadTask(with: client.downloadRequest(itemId: itemId))
        sessions[itemId] = session
        task.resume()
    }

    func delete(itemId: String) {
        tokens[itemId] = nil
        sessions[itemId]?.invalidateAndCancel()
        sessions[itemId] = nil

        if let record = records.first(where: { $0.itemId == itemId })
            ?? activeRecords.first(where: { $0.itemId == itemId }) {
            try? FileManager.default.removeItem(at: fileURL(for: record))
        }
        records.removeAll { $0.itemId == itemId }
        activeRecords.removeAll { $0.itemId == itemId }
        progress[itemId] = nil
        errors[itemId] = nil
        setLocalPositionTicks(nil, for: itemId)
        saveIndex()
    }

    // MARK: - Private

    private func fileURL(for record: DownloadRecord) -> URL {
        directory.appendingPathComponent("\(record.itemId).\(record.fileExtension)")
    }

    private func updateProgress(_ value: Double, for itemId: String, token: UUID) {
        guard tokens[itemId] == token, progress[itemId] != nil else { return }
        progress[itemId] = min(1, max(0, value))
    }

    private func finish(_ result: Result<Void, Error>, record: DownloadRecord, token: UUID) {
        guard tokens[record.itemId] == token else { return }
        tokens[record.itemId] = nil
        sessions.removeValue(forKey: record.itemId)?.finishTasksAndInvalidate()
        activeRecords.removeAll { $0.itemId == record.itemId }

        switch result {
        case .success:
            progress[record.itemId] = nil
            errors[record.itemId] = nil
            records.removeAll { $0.itemId == record.itemId }
            records.append(record)
            records.sort { $0.displayName.localizedCompare($1.displayName) == .orderedAscending }
            saveIndex()
        case .failure(let error):
            if (error as NSError).code == NSURLErrorCancelled {
                progress[record.itemId] = nil
            } else {
                progress[record.itemId] = nil
                errors[record.itemId] = error.localizedDescription
                try? FileManager.default.removeItem(at: fileURL(for: record))
            }
        }
    }

    private func loadIndex() {
        guard
            let data = try? Data(contentsOf: indexURL),
            let saved = try? JSONDecoder().decode([DownloadRecord].self, from: data)
        else {
            return
        }
        records = saved.filter { FileManager.default.fileExists(atPath: fileURL(for: $0).path) }
        records.sort { $0.displayName.localizedCompare($1.displayName) == .orderedAscending }
    }

    private func saveIndex() {
        guard let data = try? JSONEncoder().encode(records) else { return }
        try? data.write(to: indexURL, options: .atomic)
    }

    private func loadPositions() {
        guard let data = defaults.data(forKey: Keys.positions),
              let saved = try? JSONDecoder().decode([String: Int64].self, from: data) else { return }
        positions = saved
    }

    private func savePositions() {
        guard let data = try? JSONEncoder().encode(positions) else { return }
        defaults.set(data, forKey: Keys.positions)
    }
}

private final class DownloadDelegate: NSObject, URLSessionDownloadDelegate {
    private let destination: URL
    private let onProgress: (Double) -> Void
    private let onFinish: (Result<Void, Error>) -> Void
    private let lock = NSLock()
    private var finished = false
    private var lastReportedProgress = -1.0
    private var lastReportedAt = Date.distantPast

    init(
        destination: URL,
        onProgress: @escaping (Double) -> Void,
        onFinish: @escaping (Result<Void, Error>) -> Void
    ) {
        self.destination = destination
        self.onProgress = onProgress
        self.onFinish = onFinish
    }

    func urlSession(
        _ session: URLSession,
        downloadTask: URLSessionDownloadTask,
        didWriteData bytesWritten: Int64,
        totalBytesWritten: Int64,
        totalBytesExpectedToWrite: Int64
    ) {
        guard totalBytesExpectedToWrite > 0 else { return }
        let value = Double(totalBytesWritten) / Double(totalBytesExpectedToWrite)
        let now = Date()
        let shouldReport = value >= 1
            || value - lastReportedProgress >= 0.01
            || now.timeIntervalSince(lastReportedAt) >= 0.25
        guard shouldReport else { return }
        lastReportedProgress = value
        lastReportedAt = now
        onProgress(value)
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {
        if let response = downloadTask.response as? HTTPURLResponse, !(200...299).contains(response.statusCode) {
            finish(.failure(JellyfinError.http(status: response.statusCode, body: nil)))
            return
        }
        do {
            try? FileManager.default.removeItem(at: destination)
            try FileManager.default.moveItem(at: location, to: destination)
            finish(.success(()))
        } catch {
            finish(.failure(error))
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        if let error {
            finish(.failure(error))
        }
    }

    private func finish(_ result: Result<Void, Error>) {
        lock.lock()
        let shouldFinish = !finished
        finished = true
        lock.unlock()
        guard shouldFinish else { return }
        onFinish(result)
    }
}
