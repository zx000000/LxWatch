import Foundation

/// 内置源：iTunes Search API（Apple 官方免费接口，无需 key）。
/// 返回 30 秒试听直链，开箱即用；同时提供热门榜单给“发现”页。
/// 注意：这是试听片段，不是完整歌曲——完整歌曲走第三方音源解析。
enum ITunesSource {

    /// 搜索歌曲。
    static func search(keyword: String, limit: Int = 25) async throws -> [Song] {
        var components = URLComponents(string: "https://itunes.apple.com/search")!
        components.queryItems = [
            URLQueryItem(name: "term", value: keyword),
            URLQueryItem(name: "media", value: "music"),
            URLQueryItem(name: "entity", value: "song"),
            URLQueryItem(name: "country", value: "CN"),
            URLQueryItem(name: "lang", value: "zh_cn"),
            URLQueryItem(name: "limit", value: "\(limit)"),
        ]
        let (data, _) = try await URLSession.shared.data(from: components.url!)
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let results = json["results"] as? [[String: Any]] else {
            throw ITunesError.badResponse
        }
        return results.compactMap { item in
            guard let trackId = item["trackId"] as? Int,
                  let preview = item["previewUrl"] as? String,
                  let previewURL = URL(string: preview) else { return nil }
            let artwork = (item["artworkUrl100"] as? String)?
                .replacingOccurrences(of: "100x100bb.jpg", with: "600x600bb.jpg")
            return Song(
                id: "\(trackId)", platform: .itunes,
                name: item["trackName"] as? String ?? "",
                singer: item["artistName"] as? String ?? "",
                album: item["collectionName"] as? String ?? "",
                duration: (item["trackTimeMillis"] as? Double ?? 0) / 1000,
                coverURL: artwork.flatMap(URL.init(string:)),
                streamURL: previewURL,
                meta: ["trackId": "\(trackId)"]
            )
        }
    }

    /// 热门榜单（iTunes RSS 中国区 Top Songs），给“发现”页用。
    /// 只有带试听链接的条目才会返回，保证点开就能播。
    static func topSongs(limit: Int = 25) async throws -> [Song] {
        let url = URL(string: "https://itunes.apple.com/cn/rss/topsongs/limit=\(limit)/json")!
        let (data, _) = try await URLSession.shared.data(from: url)
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let feed = json["feed"] as? [String: Any],
              let entries = feed["entry"] as? [[String: Any]] else {
            throw ITunesError.badResponse
        }
        return entries.compactMap { entry in
            let name = (entry["im:name"] as? [String: Any])?["label"] as? String ?? ""
            let artist = (entry["im:artist"] as? [String: Any])?["label"] as? String ?? ""
            let collection = (entry["im:collection"] as? [String: Any])?["im:name"] as? [String: Any]
            let album = collection?["label"] as? String ?? ""
            let trackId = ((entry["id"] as? [String: Any])?["attributes"] as? [String: Any])?["im:id"] as? String ?? ""
            let images = entry["im:image"] as? [[String: Any]] ?? []
            let artwork = images.last?["label"] as? String
            // link 里 rel=enclosure、type=audio 的那条就是试听地址。
            let links = entry["link"] as? [[String: Any]] ?? []
            let previewString = links.first { link in
                let attrs = link["attributes"] as? [String: Any]
                return attrs?["rel"] as? String == "enclosure"
            }.flatMap { ($0["attributes"] as? [String: Any])?["href"] as? String }
            guard !trackId.isEmpty, let previewString, let previewURL = URL(string: previewString) else { return nil }
            return Song(
                id: trackId, platform: .itunes, name: name, singer: artist, album: album,
                duration: 30, coverURL: artwork.flatMap(URL.init(string:)),
                streamURL: previewURL, meta: ["trackId": trackId]
            )
        }
    }

    enum ITunesError: Error, LocalizedError {
        case badResponse

        var errorDescription: String? { "iTunes 接口无响应" }
    }
}
