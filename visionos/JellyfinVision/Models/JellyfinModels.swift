import Foundation

struct PublicSystemInfo: Codable, Hashable, Sendable {
    let ServerName: String?
    let Version: String?
    let Id: String?
}

struct UserDto: Codable, Hashable, Identifiable, Sendable {
    let Id: String
    let Name: String

    var id: String { Id }
}

struct AuthResult: Codable, Sendable {
    let User: UserDto
    let AccessToken: String
}

struct UserItemData: Codable, Hashable, Sendable {
    let PlaybackPositionTicks: Int64?
    let IsFavorite: Bool?
    let Played: Bool?
}

struct BaseItemDto: Codable, Hashable, Identifiable, Sendable {
    let Id: String
    let Name: String?
    let itemType: String?
    let Overview: String?
    let ProductionYear: Int?
    let RunTimeTicks: Int64?
    let IndexNumber: Int?
    let ParentIndexNumber: Int?
    let SeriesName: String?
    let SeriesId: String?
    let SeasonId: String?
    let CollectionType: String?
    let OfficialRating: String?
    let CommunityRating: Double?
    let MediaSources: [MediaSourceInfo]?
    let UserData: UserItemData?
    let ImageTags: [String: String]?
    let BackdropImageTags: [String]?
    let ParentBackdropImageTags: [String]?
    let ParentBackdropItemId: String?
    let SeriesPrimaryImageTag: String?
    let SeriesThumbImageTag: String?
    let ChildCount: Int?
    let RecursiveItemCount: Int?
    var id: String { Id }

    private enum CodingKeys: String, CodingKey {
        case Id, Name, Overview, ProductionYear, RunTimeTicks, IndexNumber, ParentIndexNumber
        case SeriesName, SeriesId, SeasonId, CollectionType, OfficialRating, CommunityRating
        case MediaSources, UserData, ImageTags, BackdropImageTags, ParentBackdropImageTags
        case ParentBackdropItemId, SeriesPrimaryImageTag, SeriesThumbImageTag, ChildCount, RecursiveItemCount
        case itemType = "Type"
    }
}

struct QueryResult<Item: Codable & Sendable>: Codable, Sendable {
    let Items: [Item]
    let TotalRecordCount: Int?
    let StartIndex: Int?
}

struct MediaStream: Codable, Hashable, Identifiable, Sendable {
    let Index: Int
    let streamType: String?
    let Codec: String?
    let Language: String?
    let DisplayTitle: String?
    let Title: String?

    var id: Int { Index }
    private enum CodingKeys: String, CodingKey {
        case Index, Codec, Language, DisplayTitle, Title
        case streamType = "Type"
    }
}

struct MediaSourceInfo: Codable, Hashable, Sendable {
    let Id: String?
    let Name: String?
    let Container: String?
    let RunTimeTicks: Int64?
    let SupportsDirectPlay: Bool?
    let TranscodingUrl: String?
    let DefaultAudioStreamIndex: Int?
    let DefaultSubtitleStreamIndex: Int?
    let MediaStreams: [MediaStream]?
    let PlaySessionId: String?
}

struct PlaybackInfoResponse: Codable, Sendable {
    let MediaSources: [MediaSourceInfo]?
    let PlaySessionId: String?
}

struct PlaybackRequest: Codable, Hashable, Sendable {
    let itemId: String
    let itemName: String
    let startPositionTicks: Int64?
}
