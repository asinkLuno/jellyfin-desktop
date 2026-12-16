import Foundation

enum Format {
    static let ticksPerSecond: Double = 10_000_000

    static func seconds(fromTicks ticks: Int64) -> Double {
        Double(ticks) / ticksPerSecond
    }

    static func ticks(seconds value: Double) -> Int64 {
        Int64(max(0, value) * ticksPerSecond)
    }

    /// "1 小时 32 分钟" / "45 分钟"
    static func runtime(_ ticks: Int64?) -> String? {
        guard let ticks, ticks > 0 else { return nil }
        let totalMinutes = Int(round(seconds(fromTicks: ticks) / 60))
        let hours = totalMinutes / 60
        let minutes = totalMinutes % 60
        if hours > 0 {
            return minutes > 0 ? "\(hours) 小时 \(minutes) 分钟" : "\(hours) 小时"
        }
        return "\(minutes) 分钟"
    }

    /// "12:34" / "1:02:03"
    static func clock(_ ticks: Int64) -> String {
        let total = Int(max(0, seconds(fromTicks: ticks)))
        let hours = total / 3600
        let minutes = (total % 3600) / 60
        let secs = total % 60
        if hours > 0 {
            return String(format: "%d:%02d:%02d", hours, minutes, secs)
        }
        return String(format: "%d:%02d", minutes, secs)
    }

    /// "S01E02" / "第 1 季 第 2 集"
    static func episodeCode(_ item: BaseItemDto) -> String? {
        guard let season = item.ParentIndexNumber, let episode = item.IndexNumber else { return nil }
        return String(format: "S%02dE%02d", season, episode)
    }

    static func subtitle(for item: BaseItemDto) -> String {
        if let code = episodeCode(item) {
            return code
        }
        if let year = item.ProductionYear {
            return String(year)
        }
        return item.itemType ?? ""
    }

    static func libraryIcon(for collectionType: String?) -> String {
        switch collectionType {
        case "movies": return "film"
        case "tvshows": return "tv"
        case "music": return "music.note"
        case "musicvideos": return "music.note.list"
        case "homevideos": return "video"
        case "books": return "book"
        case "boxsets": return "square.stack"
        case "playlists": return "music.note.list"
        case "livetv": return "dot.radiowaves.left.and.right"
        default: return "rectangle.stack"
        }
    }

    static func includeItemTypes(for collectionType: String?) -> String? {
        switch collectionType {
        case "movies": return "Movie"
        case "tvshows": return "Series"
        case "music": return "MusicAlbum"
        case "musicvideos": return "MusicVideo"
        case "homevideos": return "Video"
        case "books": return "Book"
        case "boxsets": return "BoxSet"
        case "playlists": return "Playlist"
        default: return nil
        }
    }
}
