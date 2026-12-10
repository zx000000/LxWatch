import Foundation
import SwiftUI

/// 全局可调设置，存在 UserDefaults，iOS 与手表各自维护一份，
/// 音质偏好由 iPhone 同步到手表（见 SourceStore 的 manifest）。
final class AppSettings: ObservableObject {
    static let shared = AppSettings()

    @Published var preferredQuality: Quality {
        didSet { defaults.set(preferredQuality.rawValue, forKey: Keys.quality) }
    }
    @Published var volume: Double {
        didSet { defaults.set(volume, forKey: Keys.volume) }
    }
    @Published var recentSongs: [Song] {
        didSet {
            if let data = try? JSONEncoder().encode(recentSongs) {
                defaults.set(data, forKey: Keys.recent)
            }
        }
    }
    @Published var likedSongKeys: Set<String> {
        didSet { defaults.set(Array(likedSongKeys), forKey: Keys.liked) }
    }

    private let defaults = UserDefaults.standard

    private enum Keys {
        static let quality = "lxwatch.preferredQuality"
        static let volume = "lxwatch.volume"
        static let recent = "lxwatch.recentSongs"
        static let liked = "lxwatch.likedSongs"
    }

    init() {
        let rawQuality = defaults.string(forKey: Keys.quality) ?? Quality.q320.rawValue
        self.preferredQuality = Quality(rawValue: rawQuality) ?? .q320
        let savedVolume = defaults.object(forKey: Keys.volume) as? Double
        self.volume = savedVolume ?? 0.7
        if let data = defaults.data(forKey: Keys.recent),
           let songs = try? JSONDecoder().decode([Song].self, from: data) {
            self.recentSongs = songs
        } else {
            self.recentSongs = []
        }
        self.likedSongKeys = Set(defaults.stringArray(forKey: Keys.liked) ?? [])
    }

    /// 歌曲的收藏 key：平台 + 平台内 id。
    static func key(for song: Song) -> String {
        "\(song.platform.rawValue):\(song.id)"
    }

    func isLiked(_ song: Song) -> Bool {
        likedSongKeys.contains(Self.key(for: song))
    }

    func toggleLike(_ song: Song) {
        let key = Self.key(for: song)
        if likedSongKeys.contains(key) {
            likedSongKeys.remove(key)
        } else {
            likedSongKeys.insert(key)
        }
    }

    /// 加入最近播放（去重、置顶、最多保留 20 首）。
    func pushRecent(_ song: Song) {
        recentSongs.removeAll { $0.id == song.id && $0.platform == song.platform }
        recentSongs.insert(song, at: 0)
        if recentSongs.count > 20 {
            recentSongs = Array(recentSongs.prefix(20))
        }
    }
}
