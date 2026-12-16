import Foundation

enum ImageURL {
    static func primary(baseURL: URL, item: BaseItemDto, maxWidth: Int, token: String?) -> URL? {
        if let tag = item.ImageTags?["Primary"] {
            return imageURL(baseURL: baseURL, path: "Items/\(item.Id)/Images/Primary", tag: tag, maxWidth: maxWidth, token: token)
        }
        if let seriesId = item.SeriesId, let tag = item.SeriesPrimaryImageTag {
            return imageURL(baseURL: baseURL, path: "Items/\(seriesId)/Images/Primary", tag: tag, maxWidth: maxWidth, token: token)
        }
        return nil
    }

    static func backdrop(baseURL: URL, item: BaseItemDto, maxWidth: Int = 1600, token: String?) -> URL? {
        if let tag = item.BackdropImageTags?.first {
            return imageURL(baseURL: baseURL, path: "Items/\(item.Id)/Images/Backdrop/0", tag: tag, maxWidth: maxWidth, token: token)
        }
        if let parentId = item.ParentBackdropItemId, let tag = item.ParentBackdropImageTags?.first {
            return imageURL(baseURL: baseURL, path: "Items/\(parentId)/Images/Backdrop/0", tag: tag, maxWidth: maxWidth, token: token)
        }
        return nil
    }

    static func thumb(baseURL: URL, item: BaseItemDto, maxWidth: Int = 600, token: String?) -> URL? {
        if let tag = item.ImageTags?["Thumb"] {
            return imageURL(baseURL: baseURL, path: "Items/\(item.Id)/Images/Thumb", tag: tag, maxWidth: maxWidth, token: token)
        }
        if let seriesId = item.SeriesId, let tag = item.SeriesThumbImageTag {
            return imageURL(baseURL: baseURL, path: "Items/\(seriesId)/Images/Thumb", tag: tag, maxWidth: maxWidth, token: token)
        }
        return primary(baseURL: baseURL, item: item, maxWidth: maxWidth, token: token)
    }

    static func imageURL(baseURL: URL, path: String, tag: String?, maxWidth: Int, token: String?) -> URL {
        var query: [URLQueryItem] = [
            URLQueryItem(name: "maxWidth", value: String(maxWidth)),
            URLQueryItem(name: "quality", value: "90")
        ]
        if let tag {
            query.append(URLQueryItem(name: "tag", value: tag))
        }
        var url = baseURL.appendingJellyfinPath(path, query: query)
        if let token {
            url = url.appendingQueryItem(URLQueryItem(name: "api_key", value: token))
        }
        return url
    }
}
