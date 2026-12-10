import Foundation

/// 各平台搜索适配器。
///
/// 洛雪的自定义音源只负责“解析播放链接”，搜索由宿主完成。
/// 这里用各平台公开的搜索接口（与市面第三方客户端相同的接口），
/// 接口随时可能变化——搜不到时会在界面上提示，不会闪退。
/// 搜索结果里的 meta 字段会原样传给音源脚本解析取链。
enum PlatformSearch {

    static func search(keyword: String, platform: Platform) async throws -> [Song] {
        switch platform {
        case .itunes:
            return try await ITunesSource.search(keyword: keyword)
        case .wy:
            return try await searchNetEase(keyword: keyword)
        case .tx:
            return try await searchTencent(keyword: keyword)
        case .kg:
            return try await searchKugou(keyword: keyword)
        case .kw:
            return try await searchKuwo(keyword: keyword)
        case .mg:
            return try await searchMigu(keyword: keyword)
        }
    }

    /// 多平台并发搜索，返回合并后的歌曲（按平台顺序分组）。
    static func searchAll(keyword: String, platforms: [Platform]) async -> [Song] {
        await withTaskGroup(of: [Song].self) { group in
            for platform in platforms {
                group.addTask {
                    (try? await search(keyword: keyword, platform: platform)) ?? []
                }
            }
            var merged: [Song] = []
            for await songs in group { merged.append(contentsOf: songs) }
            // 按平台顺序稳定分组。
            return platforms.flatMap { platform in merged.filter { $0.platform == platform } }
        }
    }

    // MARK: - 网易云

    private static func searchNetEase(keyword: String) async throws -> [Song] {
        var request = URLRequest(url: URL(string: "https://music.163.com/api/cloudsearch/pc")!)
        request.httpMethod = "POST"
        request.setValue("https://music.163.com/", forHTTPHeaderField: "Referer")
        request.setValue("Mozilla/5.0 (iPhone; CPU iPhone OS 17_0 like Mac OS X) AppleWebKit/605.1.15", forHTTPHeaderField: "User-Agent")
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        let body = "s=\(keyword.urlEncoded)&type=1&limit=20&offset=0"
        request.httpBody = Data(body.utf8)
        let (data, _) = try await URLSession.shared.data(for: request)
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let result = json["result"] as? [String: Any],
              let songs = result["songs"] as? [[String: Any]] else {
            throw SearchError.badResponse("网易云")
        }
        return songs.compactMap { item in
            guard let id = item["id"] as? Int else { return nil }
            let name = item["name"] as? String ?? ""
            // cloudsearch 用 ar/al/dt；老接口用 artists/album/duration，做双兼容。
            let artists = item["ar"] as? [[String: Any]] ?? item["artists"] as? [[String: Any]] ?? []
            let singer = artists.compactMap { $0["name"] as? String }.joined(separator: " / ")
            let album = (item["al"] as? [String: Any])?["name"] as? String
                ?? (item["album"] as? [String: Any])?["name"] as? String ?? ""
            let coverString = (item["al"] as? [String: Any])?["picUrl"] as? String
                ?? (item["album"] as? [String: Any])?["picUrl"] as? String
            let durationMs = item["dt"] as? Double ?? (item["duration"] as? Double ?? 0)
            return Song(
                id: "\(id)", platform: .wy, name: name, singer: singer, album: album,
                duration: durationMs / 1000,
                coverURL: coverString.flatMap(URL.init(string:)),
                streamURL: nil,
                meta: ["id": "\(id)", "songid": "\(id)"]
            )
        }
    }

    // MARK: - QQ 音乐

    private static func searchTencent(keyword: String) async throws -> [Song] {
        var components = URLComponents(string: "https://c.y.qq.com/soso/fcgi-bin/client_search_cp")!
        components.queryItems = [
            URLQueryItem(name: "ct", value: "24"),
            URLQueryItem(name: "qqmusic_ver", value: "1298"),
            URLQueryItem(name: "new_json", value: "1"),
            URLQueryItem(name: "remoteplace", value: "txt.yqq.song"),
            URLQueryItem(name: "t", value: "0"),
            URLQueryItem(name: "aggr", value: "1"),
            URLQueryItem(name: "cr", value: "1"),
            URLQueryItem(name: "catZhida", value: "1"),
            URLQueryItem(name: "lossless", value: "0"),
            URLQueryItem(name: "flag_qc", value: "0"),
            URLQueryItem(name: "p", value: "1"),
            URLQueryItem(name: "n", value: "20"),
            URLQueryItem(name: "w", value: keyword),
        ]
        var request = URLRequest(url: components.url!)
        request.setValue("https://y.qq.com/", forHTTPHeaderField: "Referer")
        request.setValue("Mozilla/5.0", forHTTPHeaderField: "User-Agent")
        let (data, _) = try await URLSession.shared.data(for: request)
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let dataDict = json["data"] as? [String: Any],
              let songDict = dataDict["song"] as? [String: Any],
              let list = songDict["list"] as? [[String: Any]] else {
            throw SearchError.badResponse("QQ 音乐")
        }
        return list.compactMap { item in
            guard let songmid = item["songmid"] as? String else { return nil }
            let name = item["songname"] as? String ?? ""
            let singers = item["singer"] as? [[String: Any]] ?? []
            let singer = singers.compactMap { $0["name"] as? String }.joined(separator: " / ")
            let album = item["albumname"] as? String ?? ""
            let albummid = item["albummid"] as? String ?? ""
            let interval = item["interval"] as? Double ?? 0
            let cover = albummid.isEmpty ? nil : URL(string: "https://y.gtimg.cn/music/photo_new/T002R300x300M000\(albummid).jpg")
            return Song(
                id: songmid, platform: .tx, name: name, singer: singer, album: album,
                duration: interval, coverURL: cover, streamURL: nil,
                meta: ["songmid": songmid, "albummid": albummid]
            )
        }
    }

    // MARK: - 酷狗

    private static func searchKugou(keyword: String) async throws -> [Song] {
        var components = URLComponents(string: "http://mobilecdn.kugou.com/api/v3/search/song")!
        components.queryItems = [
            URLQueryItem(name: "format", value: "json"),
            URLQueryItem(name: "keyword", value: keyword),
            URLQueryItem(name: "page", value: "1"),
            URLQueryItem(name: "pagesize", value: "20"),
            URLQueryItem(name: "showtype", value: "1"),
        ]
        var request = URLRequest(url: components.url!)
        request.setValue("Mozilla/5.0", forHTTPHeaderField: "User-Agent")
        let (data, _) = try await URLSession.shared.data(for: request)
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let dataDict = json["data"] as? [String: Any],
              let info = dataDict["info"] as? [[String: Any]] else {
            throw SearchError.badResponse("酷狗")
        }
        return info.compactMap { item in
            guard let hash = item["hash"] as? String else { return nil }
            let name = item["songname"] as? String ?? ""
            let singer = item["singername"] as? String ?? ""
            let album = item["album_name"] as? String ?? ""
            let albumId = item["album_id"] as? String ?? ""
            let duration = item["duration"] as? Double ?? 0
            return Song(
                id: hash, platform: .kg, name: name, singer: singer, album: album,
                duration: duration, coverURL: nil, streamURL: nil,
                meta: [
                    "hash": hash,
                    "sqhash": item["sqhash"] as? String ?? "",
                    "albumId": albumId,
                    "album_id": albumId,
                ]
            )
        }
    }

    // MARK: - 酷我

    private static func searchKuwo(keyword: String) async throws -> [Song] {
        var components = URLComponents(string: "http://search.kuwo.cn/r.s")!
        components.queryItems = [
            URLQueryItem(name: "client", value: "kt"),
            URLQueryItem(name: "all", value: keyword),
            URLQueryItem(name: "pn", value: "0"),
            URLQueryItem(name: "rn", value: "20"),
            URLQueryItem(name: "ft", value: "music"),
            URLQueryItem(name: "rformat", value: "json"),
            URLQueryItem(name: "encoding", value: "utf8"),
            URLQueryItem(name: "vipver", value: "1"),
        ]
        var request = URLRequest(url: components.url!)
        request.setValue("Mozilla/5.0", forHTTPHeaderField: "User-Agent")
        let (data, _) = try await URLSession.shared.data(for: request)
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let list = json["abslist"] as? [[String: Any]] else {
            throw SearchError.badResponse("酷我")
        }
        return list.compactMap { item in
            guard let musicRid = item["MUSICRID"] as? String else { return nil }
            let rid = musicRid.replacingOccurrences(of: "MUSIC_", with: "")
            let name = item["NAME"] as? String ?? ""
            let artist = item["ARTIST"] as? String ?? ""
            let album = item["ALBUM"] as? String ?? ""
            let duration = Double(item["DURATION"] as? String ?? "") ?? 0
            let cover = (item["albumpic"] as? String).flatMap(URL.init(string:))
            return Song(
                id: rid, platform: .kw, name: name, singer: artist, album: album,
                duration: duration, coverURL: cover, streamURL: nil,
                meta: ["rid": rid, "MUSICRID": musicRid]
            )
        }
    }

    // MARK: - 咪咕（实验性）

    private static func searchMigu(keyword: String) async throws -> [Song] {
        var components = URLComponents(string: "https://pd.music.migu.cn/MIGUM2.0/v1.0/content/search_all.do")!
        components.queryItems = [
            URLQueryItem(name: "text", value: keyword),
            URLQueryItem(name: "pageNo", value: "1"),
            URLQueryItem(name: "pageSize", value: "20"),
            URLQueryItem(name: "searchSwitch", value: "{song:1}"),
        ]
        var request = URLRequest(url: components.url!)
        request.setValue("Mozilla/5.0", forHTTPHeaderField: "User-Agent")
        let (data, _) = try await URLSession.shared.data(for: request)
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let songData = json["songResultData"] as? [String: Any],
              let list = songData["result"] as? [[String: Any]] else {
            throw SearchError.badResponse("咪咕")
        }
        return list.compactMap { item in
            guard let id = item["id"] as? String ?? (item["id"] as? Int).map(String.init) else { return nil }
            let name = item["name"] as? String ?? ""
            let singers = item["singers"] as? [[String: Any]] ?? []
            let singer = singers.compactMap { $0["name"] as? String }.joined(separator: " / ")
            let albums = item["albums"] as? [[String: Any]] ?? []
            let album = albums.first?["name"] as? String ?? ""
            return Song(
                id: id, platform: .mg, name: name, singer: singer, album: album,
                duration: 0, coverURL: nil, streamURL: nil,
                meta: ["id": id, "copyrightId": item["copyrightId"] as? String ?? ""]
            )
        }
    }

    // MARK: - 封面懒加载

    /// 搜索结果里没有封面时，按需再取一次（只在进入播放页时调用）。
    static func fetchCover(for song: Song) async -> URL? {
        if let cover = song.coverURL { return cover }
        switch song.platform {
        case .wy:
            // 歌曲详情接口返回 al.picUrl。
            guard let url = URL(string: "https://music.163.com/api/song/detail/?id=\(song.id)&ids=[\(song.id)]") else { return nil }
            var request = URLRequest(url: url)
            request.setValue("https://music.163.com/", forHTTPHeaderField: "Referer")
            guard let (data, _) = try? await URLSession.shared.data(for: request),
                  let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let songs = json["songs"] as? [[String: Any]],
                  let al = songs.first?["al"] as? [String: Any],
                  let picUrl = al["picUrl"] as? String else { return nil }
            return URL(string: picUrl)
        case .kg:
            guard let albumId = song.meta["albumId"], !albumId.isEmpty,
                  let url = URL(string: "http://mobilecdn.kugou.com/api/v3/album/info?albumid=\(albumId)") else { return nil }
            guard let (data, _) = try? await URLSession.shared.data(from: url),
                  let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let dataDict = json["data"] as? [String: Any],
                  let imgurl = dataDict["imgurl"] as? String else { return nil }
            return URL(string: imgurl.replacingOccurrences(of: "{size}", with: "400"))
        default:
            return nil
        }
    }

    enum SearchError: Error, LocalizedError {
        case badResponse(String)

        var errorDescription: String? {
            switch self {
            case .badResponse(let platform): return "\(platform)搜索接口无响应，可能接口已变"
            }
        }
    }
}

private extension String {
    var urlEncoded: String {
        addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? self
    }
}
