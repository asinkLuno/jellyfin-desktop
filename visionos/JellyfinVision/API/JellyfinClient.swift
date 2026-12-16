import Foundation

enum JellyfinError: LocalizedError {
    case invalidServerURL
    case http(status: Int, body: String?)
    case decoding(String)
    case noPlayableSource

    var errorDescription: String? {
        switch self {
        case .invalidServerURL:
            return "服务器地址无效"
        case .http(let status, let body):
            if status == 401 || status == 403 {
                return "认证失败（HTTP \(status)）"
            }
            let detail = body?.prefix(200).trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            return detail.isEmpty ? "服务器返回错误（HTTP \(status)）" : "服务器返回错误（HTTP \(status)）：\(detail)"
        case .decoding(let message):
            return "解析服务器响应失败：\(message)"
        case .noPlayableSource:
            return "服务器没有返回可播放的媒体源"
        }
    }
}

extension URL {
    /// 在保留 baseURL 子路径（例如 /jellyfin）的前提下拼接 API 路径与查询参数。
    func appendingJellyfinPath(_ path: String, query: [URLQueryItem] = []) -> URL {
        var url = self
        for component in path.split(separator: "/", omittingEmptySubsequences: true) {
            url.appendPathComponent(String(component))
        }
        guard !query.isEmpty else { return url }
        var components = URLComponents(url: url, resolvingAgainstBaseURL: false)
        var items = components?.queryItems ?? []
        items.append(contentsOf: query)
        components?.queryItems = items
        return components?.url ?? url
    }

    /// 源的 scheme://host[:port]，用于解析服务器返回的绝对路径（如 TranscodingUrl）。
    var jellyfinOrigin: URL {
        var components = URLComponents()
        components.scheme = scheme
        components.host = host
        components.port = port
        return components.url ?? self
    }

    /// 追加查询参数；同名参数已存在时不重复添加。
    func appendingQueryItem(_ item: URLQueryItem) -> URL {
        var components = URLComponents(url: self, resolvingAgainstBaseURL: false)
        var items = components?.queryItems ?? []
        if !items.contains(where: { $0.name.lowercased() == item.name.lowercased() }) {
            items.append(item)
        }
        components?.queryItems = items
        return components?.url ?? self
    }
}

final class JellyfinClient: Sendable {
    static let clientName = "Jellyfin Vision"
    static let deviceName = "Apple Vision Pro"
    static let clientVersion = "1.0.0"

    let baseURL: URL
    let accessToken: String?
    let deviceId: String

    private let session: URLSession

    init(baseURL: URL, accessToken: String? = nil, deviceId: String, timeout: TimeInterval = 20) {
        self.baseURL = baseURL
        self.accessToken = accessToken
        self.deviceId = deviceId
        let configuration = URLSessionConfiguration.default
        configuration.timeoutIntervalForRequest = timeout
        configuration.timeoutIntervalForResource = 120
        configuration.httpAdditionalHeaders = ["Accept": "application/json"]
        self.session = URLSession(configuration: configuration)
    }

    func withAccessToken(_ token: String) -> JellyfinClient {
        JellyfinClient(baseURL: baseURL, accessToken: token, deviceId: deviceId)
    }

    // MARK: - URL / Request helpers

    func endpoint(_ path: String, query: [URLQueryItem] = []) -> URL {
        baseURL.appendingJellyfinPath(path, query: query)
    }

    func downloadRequest(itemId: String) -> URLRequest {
        var request = URLRequest(url: endpoint("Items/\(itemId)/Download"))
        request.setValue(authorizationHeader(), forHTTPHeaderField: "Authorization")
        return request
    }

    private func authorizationHeader() -> String {
        var parts = [
            "Client=\"\(Self.clientName)\"",
            "Device=\"\(Self.deviceName)\"",
            "DeviceId=\"\(deviceId)\"",
            "Version=\"\(Self.clientVersion)\""
        ]
        if let accessToken {
            parts.append("Token=\"\(accessToken)\"")
        }
        return "MediaBrowser " + parts.joined(separator: ", ")
    }

    private func perform(_ request: URLRequest) async throws -> Data {
        var request = request
        request.setValue(authorizationHeader(), forHTTPHeaderField: "Authorization")
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw JellyfinError.http(status: -1, body: nil)
        }
        guard (200..<300).contains(http.statusCode) else {
            throw JellyfinError.http(status: http.statusCode, body: String(data: data, encoding: .utf8))
        }
        return data
    }

    private func request(
        method: String = "GET",
        path: String,
        query: [URLQueryItem] = [],
        body: [String: Any]? = nil
    ) throws -> URLRequest {
        var request = URLRequest(url: endpoint(path, query: query))
        request.httpMethod = method
        if let body {
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = try JSONSerialization.data(withJSONObject: body)
        }
        return request
    }

    private func get<T: Decodable>(_ path: String, query: [URLQueryItem] = []) async throws -> T {
        let data = try await perform(request(path: path, query: query))
        return try decode(data)
    }

    private func postJSON<T: Decodable>(_ path: String, query: [URLQueryItem] = [], body: [String: Any]) async throws -> T {
        let data = try await perform(request(method: "POST", path: path, query: query, body: body))
        return try decode(data)
    }

    private func send(method: String, path: String, query: [URLQueryItem] = [], body: [String: Any]? = nil) async throws {
        _ = try await perform(request(method: method, path: path, query: query, body: body))
    }

    private func decode<T: Decodable>(_ data: Data) throws -> T {
        do {
            return try JSONDecoder().decode(T.self, from: data)
        } catch {
            throw JellyfinError.decoding(error.localizedDescription)
        }
    }

    // MARK: - Discovery & auth

    /// 根据用户输入尝试连接服务器。无协议时先试 https 再试 http。
    static func discover(_ input: String, deviceId: String) async throws -> (url: URL, info: PublicSystemInfo) {
        let trimmed = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw JellyfinError.invalidServerURL }

        var candidates: [String] = []
        if trimmed.contains("://") {
            candidates = [trimmed]
        } else {
            candidates = ["https://\(trimmed)", "http://\(trimmed)"]
        }

        var lastError: Error = JellyfinError.invalidServerURL
        for candidate in candidates {
            guard let url = normalizeBaseURL(candidate) else { continue }
            // Keep the scheme probe short so an http-only LAN server is not
            // delayed by a full 20s https timeout.
            let client = JellyfinClient(baseURL: url, deviceId: deviceId, timeout: 5)
            do {
                let info: PublicSystemInfo = try await client.get("System/Info/Public")
                return (url, info)
            } catch {
                lastError = error
            }
        }
        throw lastError
    }

    static func normalizeBaseURL(_ input: String) -> URL? {
        var string = input.trimmingCharacters(in: .whitespacesAndNewlines)
        while string.hasSuffix("/") {
            string.removeLast()
        }
        guard let url = URL(string: string), let scheme = url.scheme?.lowercased(),
              scheme == "http" || scheme == "https", url.host != nil else {
            return nil
        }
        return url
    }

    static func publicUsers(baseURL: URL, deviceId: String) async throws -> [UserDto] {
        let client = JellyfinClient(baseURL: baseURL, deviceId: deviceId)
        return try await client.get("Users/Public")
    }

    func authenticate(username: String, password: String) async throws -> AuthResult {
        try await postJSON(
            "Users/AuthenticateByName",
            body: ["Username": username, "Pw": password]
        )
    }

    func systemInfo() async throws -> PublicSystemInfo {
        try await get("System/Info/Public")
    }
    func currentUser() async throws -> UserDto {
        try await get("Users/Me")
    }

    // MARK: - Browsing

    private static func itemQuery(limit: Int? = nil, extra: [URLQueryItem] = []) -> [URLQueryItem] {
        var query: [URLQueryItem] = []
        if let limit {
            query.append(URLQueryItem(name: "Limit", value: String(limit)))
        }
        query.append(contentsOf: [
            URLQueryItem(name: "Fields", value: itemFields),
            URLQueryItem(name: "EnableImageTypes", value: "Primary,Backdrop,Thumb"),
            URLQueryItem(name: "ImageTypeLimit", value: "1")
        ])
        query.append(contentsOf: extra)
        return query
    }

    private func getItems(_ path: String, query: [URLQueryItem]) async throws -> [BaseItemDto] {
        let result: QueryResult<BaseItemDto> = try await get(path, query: query)
        return result.Items
    }

    func userViews(userId: String) async throws -> [BaseItemDto] {
        try await getItems("UserViews", query: [URLQueryItem(name: "userId", value: userId)])
    }

    func resumeItems(userId: String, limit: Int = 12) async throws -> [BaseItemDto] {
        try await getItems(
            "Users/\(userId)/Items/Resume",
            query: Self.itemQuery(limit: limit, extra: [
                URLQueryItem(name: "MediaTypes", value: "Video,Audio")
            ])
        )
    }

    func nextUp(userId: String, limit: Int = 12) async throws -> [BaseItemDto] {
        try await getItems(
            "Shows/NextUp",
            query: Self.itemQuery(limit: limit, extra: [URLQueryItem(name: "userId", value: userId)])
        )
    }

    func latest(userId: String, parentId: String?, limit: Int = 12) async throws -> [BaseItemDto] {
        var extra = [URLQueryItem(name: "userId", value: userId)]
        if let parentId {
            extra.append(URLQueryItem(name: "ParentId", value: parentId))
        }
        return try await get("Users/\(userId)/Items/Latest", query: Self.itemQuery(limit: limit, extra: extra))
    }

    func items(
        userId: String,
        parentId: String,
        startIndex: Int,
        limit: Int,
        includeItemTypes: String?,
        recursive: Bool = true
    ) async throws -> QueryResult<BaseItemDto> {
        var extra: [URLQueryItem] = [
            URLQueryItem(name: "ParentId", value: parentId),
            URLQueryItem(name: "SortBy", value: "SortName"),
            URLQueryItem(name: "SortOrder", value: "Ascending"),
            URLQueryItem(name: "Recursive", value: recursive ? "true" : "false"),
            URLQueryItem(name: "StartIndex", value: String(startIndex))
        ]
        if let includeItemTypes, !includeItemTypes.isEmpty {
            extra.append(URLQueryItem(name: "IncludeItemTypes", value: includeItemTypes))
        }
        return try await get("Users/\(userId)/Items", query: Self.itemQuery(limit: limit, extra: extra))
    }

    func search(userId: String, term: String, limit: Int = 60) async throws -> [BaseItemDto] {
        try await getItems(
            "Items",
            query: Self.itemQuery(limit: limit, extra: [
                URLQueryItem(name: "userId", value: userId),
                URLQueryItem(name: "SearchTerm", value: term),
                URLQueryItem(name: "Recursive", value: "true"),
                URLQueryItem(name: "IncludeItemTypes", value: "Movie,Series,Episode,MusicAlbum,MusicArtist,Book")
            ])
        )
    }

    func item(userId: String, itemId: String) async throws -> BaseItemDto {
        try await get(
            "Users/\(userId)/Items/\(itemId)",
            query: [URLQueryItem(name: "Fields", value: Self.itemFields)]
        )
    }

    func seasons(userId: String, seriesId: String) async throws -> [BaseItemDto] {
        try await getItems(
            "Shows/\(seriesId)/Seasons",
            query: Self.itemQuery(extra: [URLQueryItem(name: "userId", value: userId)])
        )
    }

    func episodes(userId: String, seriesId: String, seasonId: String?) async throws -> [BaseItemDto] {
        var extra = [URLQueryItem(name: "userId", value: userId)]
        if let seasonId {
            extra.append(URLQueryItem(name: "SeasonId", value: seasonId))
        }
        return try await getItems("Shows/\(seriesId)/Episodes", query: Self.itemQuery(extra: extra))
    }
    // MARK: - User data

    func setFavorite(userId: String, itemId: String, favorite: Bool) async throws {
        try await send(
            method: favorite ? "POST" : "DELETE",
            path: "Users/\(userId)/FavoriteItems/\(itemId)"
        )
    }

    func setPlayed(userId: String, itemId: String, played: Bool) async throws {
        try await send(
            method: played ? "POST" : "DELETE",
            path: "Users/\(userId)/PlayedItems/\(itemId)"
        )
    }

    // MARK: - Playback

    func playbackInfo(
        itemId: String,
        userId: String,
        deviceProfile: [String: Any],
        mediaSourceId: String? = nil,
        audioStreamIndex: Int? = nil,
        subtitleStreamIndex: Int? = nil,
        allowDirectPlay: Bool
    ) async throws -> PlaybackInfoResponse {
        // Selecting "off" sends -1; only a real subtitle index requires a
        // transcode (AVPlayer cannot render embedded/server subtitles).
        let subtitleRequiresTranscode = (subtitleStreamIndex ?? -1) >= 0
        var body: [String: Any] = [
            "UserId": userId,
            "DeviceProfile": deviceProfile,
            "EnableDirectPlay": allowDirectPlay && !subtitleRequiresTranscode,
            "EnableDirectStream": allowDirectPlay && !subtitleRequiresTranscode,
            "EnableTranscoding": true,
            "AllowVideoStreamCopy": allowDirectPlay,
            "AllowAudioStreamCopy": allowDirectPlay,
            "AutoOpenLiveStream": true
        ]
        if let mediaSourceId {
            body["MediaSourceId"] = mediaSourceId
        }
        if let audioStreamIndex {
            body["AudioStreamIndex"] = audioStreamIndex
        }
        if let subtitleStreamIndex {
            body["SubtitleStreamIndex"] = subtitleStreamIndex
        }
        return try await postJSON(
            "Items/\(itemId)/PlaybackInfo",
            query: [URLQueryItem(name: "userId", value: userId)],
            body: body
        )
    }

    enum PlaybackReportPhase: String {
        case start = "Sessions/Playing"
        case progress = "Sessions/Playing/Progress"
        case stopped = "Sessions/Playing/Stopped"
    }

    func reportPlayback(_ phase: PlaybackReportPhase, payload: [String: Any]) async throws {
        try await send(method: "POST", path: phase.rawValue, body: payload)
    }

    static let itemFields = "PrimaryImageAspectRatio,Overview,MediaSources,UserData,SortName,SeriesPrimaryImage,SeriesThumbImage"
}
