import Foundation

enum ImageURL {
    static func primary(client: JellyfinClient, item: BaseItemDto, maxWidth: Int) -> URL? {
        if let tag = item.ImageTags?["Primary"] {
            return imageURL(client: client, path: "Items/\(item.Id)/Images/Primary", tag: tag, maxWidth: maxWidth)
        }
        if let seriesId = item.SeriesId, let tag = item.SeriesPrimaryImageTag {
            return imageURL(client: client, path: "Items/\(seriesId)/Images/Primary", tag: tag, maxWidth: maxWidth)
        }
        return nil
    }

    static func backdrop(client: JellyfinClient, item: BaseItemDto, maxWidth: Int = 1600) -> URL? {
        if let tag = item.BackdropImageTags?.first {
            return imageURL(client: client, path: "Items/\(item.Id)/Images/Backdrop/0", tag: tag, maxWidth: maxWidth)
        }
        if let parentId = item.ParentBackdropItemId, let tag = item.ParentBackdropImageTags?.first {
            return imageURL(client: client, path: "Items/\(parentId)/Images/Backdrop/0", tag: tag, maxWidth: maxWidth)
        }
        return nil
    }

    static func thumb(client: JellyfinClient, item: BaseItemDto, maxWidth: Int = 600) -> URL? {
        if let tag = item.ImageTags?["Thumb"] {
            return imageURL(client: client, path: "Items/\(item.Id)/Images/Thumb", tag: tag, maxWidth: maxWidth)
        }
        if let seriesId = item.SeriesId, let tag = item.SeriesThumbImageTag {
            return imageURL(client: client, path: "Items/\(seriesId)/Images/Thumb", tag: tag, maxWidth: maxWidth)
        }
        return primary(client: client, item: item, maxWidth: maxWidth)
    }

    private static func imageURL(client: JellyfinClient, path: String, tag: String?, maxWidth: Int) -> URL {
        var query: [URLQueryItem] = [
            URLQueryItem(name: "maxWidth", value: String(maxWidth)),
            URLQueryItem(name: "quality", value: "90")
        ]
        if let tag {
            query.append(URLQueryItem(name: "tag", value: tag))
        }
        var url = client.baseURL.appendingJellyfinPath(path, query: query)
        if let token = client.accessToken {
            url = url.appendingQueryItem(URLQueryItem(name: "api_key", value: token))
        }
        return url
    }
}
