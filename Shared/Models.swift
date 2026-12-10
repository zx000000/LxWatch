import Foundation

// MARK: - 平台

/// 音乐平台。wy / tx / kg / kw / mg 与洛雪音源的平台代号保持一致，
/// itunes 为内置的合法免费源（iTunes Search API，30 秒试听）。
enum Platform: String, Codable, CaseIterable, Hashable {
    case itunes = "itunes"
    case wy = "wy"
    case tx = "tx"
    case kg = "kg"
    case kw = "kw"
    case mg = "mg"

    var displayName: String {
        switch self {
        case .itunes: return "iTunes"
        case .wy: return "网易云"
        case .tx: return "QQ 音乐"
        case .kg: return "酷狗"
        case .kw: return "酷我"
        case .mg: return "咪咕"
        }
    }

    /// 是否有内置搜索适配器（不需要第三方音源也能搜到歌）。
    var hasBuiltinSearch: Bool {
        switch self {
        case .itunes, .wy, .kg, .kw, .tx: return true
        case .mg: return true // 实验性适配器，可能不稳定
        }
    }
}

// MARK: - 音质

enum Quality: String, Codable, CaseIterable, Hashable {
    case q128 = "128k"
    case q320 = "320k"
    case flac = "flac"
    case flac24 = "flac24bit"

    var displayName: String {
        switch self {
        case .q128: return "流畅 128K"
        case .q320: return "高清 320K"
        case .flac: return "无损 FLAC"
        case .flac24: return "Hi-Res 24bit"
        }
    }

    /// 解析失败时的降级顺序：优先想要的音质，逐级下降。
    static func fallbackChain(preferred: Quality) -> [Quality] {
        switch preferred {
        case .flac24: return [.flac24, .flac, .q320, .q128]
        case .flac: return [.flac, .q320, .q128]
        case .q320: return [.q320, .q128]
        case .q128: return [.q128]
        }
    }
}

// MARK: - 歌曲

struct Song: Identifiable, Codable, Hashable {
    /// 平台内唯一标识：网易 = 歌曲 id，QQ = songmid，酷狗 = hash，
    /// 酷我 = MUSICRID 数字部分，iTunes = trackId。
    var id: String
    var platform: Platform
    var name: String
    var singer: String
    var album: String
    var duration: TimeInterval // 秒
    var coverURL: URL?
    /// 已知的直链（iTunes 试听地址）。第三方平台歌曲为空，需走音源解析。
    var streamURL: URL?
    /// 传给音源脚本的原始字段，如 songmid / hash / rid / albumId 等。
    var meta: [String: String]

    /// 传给洛雪音源脚本的 musicInfo，与洛雪移动端 toOldMusicInfo 的字段保持一致。
    func musicInfoDictionary() -> [String: Any] {
        var dict: [String: Any] = [
            "name": name,
            "singer": singer,
            "albumName": album,
            "source": platform.rawValue,
            "type": "music",
            "duration": Int(duration),
        ]
        for (key, value) in meta { dict[key] = value }
        // 常用别名字段：不同脚本取的字段名不统一，这里都补上。
        if let songmid = meta["songmid"] { dict["songmid"] = songmid }
        if let hash = meta["hash"] { dict["hash"] = hash }
        if let rid = meta["rid"] { dict["rid"] = rid }
        if let albumId = meta["albumId"] { dict["albumId"] = albumId }
        dict["id"] = id
        return dict
    }
}

// MARK: - 音源（洛雪自定义音源 .js 脚本）

struct SourceInfo: Identifiable, Codable, Hashable {
    /// user_api_<随机>_<时间戳>，与洛雪一致。
    var id: String
    var name: String
    var version: String
    var author: String
    var description: String
    var homepage: String?
    /// 原始脚本全文。
    var script: String
    var isEnabled: Bool
    /// 脚本 lx.send('inited') 声明覆盖的平台（引擎加载后回填）。
    var platforms: [Platform]
    /// 脚本声明支持的音质（引擎加载后回填，取各平台并集）。
    var qualitys: [Quality]
    var updatedAt: Date

    /// 是否覆盖某个平台的取链能力。
    func covers(_ platform: Platform) -> Bool {
        isEnabled && platforms.contains(platform)
    }
}

struct SourceHeader {
    var name: String
    var version: String
    var description: String
    var author: String
    var homepage: String?
}

// MARK: - 歌词

struct LyricInfo: Codable {
    var lyric: String
    var tlyric: String?
    var rlyric: String?
}

struct LyricLine: Identifiable, Hashable {
    var id = UUID()
    var time: TimeInterval
    var text: String
}

// MARK: - 播放状态

enum PlaybackState: String, Codable {
    case idle
    case loading
    case playing
    case paused
    case failed
}
