import Foundation
import AVFoundation
import MediaPlayer
import SwiftUI

/// 播放器：AVPlayer 队列 + 锁屏 / 控制中心 Now Playing + 远程命令。
/// 取链流程：iTunes 直接用试听直链；第三方平台按音质偏好逐级降级，
/// 找已安装且覆盖该平台的音源脚本解析真实播放地址。
@MainActor
final class Player: ObservableObject {
    static let shared = Player()

    @Published private(set) var currentSong: Song?
    @Published private(set) var state: PlaybackState = .idle
    @Published private(set) var progress: Double = 0
    @Published private(set) var duration: Double = 0
    @Published private(set) var queue: [Song] = []
    @Published private(set) var queueIndex: Int = 0
    @Published private(set) var errorMessage: String?
    @Published var volume: Double = AppSettings.shared.volume {
        didSet {
            player.volume = Float(volume)
            AppSettings.shared.volume = volume
        }
    }

    private let player = AVPlayer()
    private var timeObserver: Any?
    private var endObserver: NSObjectProtocol?
    private var currentItem: AVPlayerItem?

    private init() {
        player.volume = Float(volume)
        setupAudioSession()
        setupRemoteCommands()
        timeObserver = player.addPeriodicTimeObserver(
            forInterval: CMTime(seconds: 0.5, preferredTimescale: 600),
            queue: .main
        ) { [weak self] time in
            guard let self else { return }
            Task { @MainActor in
                self.progress = time.seconds
                self.updateNowPlayingElapsed()
            }
        }
        endObserver = NotificationCenter.default.addObserver(
            forName: .AVPlayerItemDidPlayToEndTime, object: nil, queue: .main
        ) { [weak self] _ in
            Task { @MainActor in self?.next() }
        }
    }

    // MARK: - 播放控制

    /// 播放一首歌（可附带队列）。先解析地址，再起播。
    func play(song: Song, in queue: [Song]? = nil) async {
        if let queue {
            self.queue = queue
            self.queueIndex = queue.firstIndex(of: song) ?? 0
        } else if self.queue.isEmpty || self.queue[queueIndex] != song {
            self.queue = [song]
            self.queueIndex = 0
        }
        currentSong = song
        state = .loading
        errorMessage = nil
        progress = 0

        // 封面懒加载（搜索结果里没有封面时）。
        if song.coverURL == nil {
            if let cover = await PlatformSearch.fetchCover(for: song) {
                var updated = song
                updated.coverURL = cover
                currentSong = updated
                if let index = self.queue.firstIndex(of: song) {
                    self.queue[index] = updated
                }
            }
        }

        do {
            let url = try await resolveURL(for: song)
            let item = AVPlayerItem(url: url)
            currentItem = item
            player.replaceCurrentItem(with: item)
            duration = song.duration > 0 ? song.duration : 0
            player.play()
            state = .playing
            AppSettings.shared.pushRecent(song)
            updateNowPlaying()
        } catch {
            state = .failed
            errorMessage = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        }
    }

    func togglePlay() {
        guard currentSong != nil else { return }
        if state == .playing {
            player.pause()
            state = .paused
        } else {
            player.play()
            state = .playing
        }
        updateNowPlaying()
    }

    func next() {
        guard !queue.isEmpty else { return }
        let nextIndex = queueIndex + 1
        guard nextIndex < queue.count else { return }
        queueIndex = nextIndex
        Task { await play(song: queue[nextIndex]) }
    }

    func previous() {
        guard !queue.isEmpty else { return }
        // 进度超过 3 秒先回到开头，否则切上一首。
        if progress > 3 {
            seek(to: 0)
            return
        }
        let prevIndex = queueIndex - 1
        guard prevIndex >= 0 else { return }
        queueIndex = prevIndex
        Task { await play(song: queue[prevIndex]) }
    }

    func seek(to seconds: Double) {
        guard currentItem != nil else { return }
        player.seek(to: CMTime(seconds: seconds, preferredTimescale: 600))
        progress = seconds
        updateNowPlayingElapsed()
    }

    func stop() {
        player.pause()
        player.replaceCurrentItem(with: nil)
        currentSong = nil
        state = .idle
        progress = 0
        updateNowPlaying()
    }

    // MARK: - 取链

    private func resolveURL(for song: Song) async throws -> URL {
        // 内置 iTunes 源：直接就是 30 秒试听直链。
        if song.platform == .itunes, let url = song.streamURL {
            return url
        }
        // 第三方平台：找已安装且覆盖该平台的音源，按音质逐级降级解析。
        let store = SourceStore.shared
        let candidates = store.sources.filter { $0.covers(song.platform) }
        guard !candidates.isEmpty else {
            throw ResolveError.noSource(platform: song.platform)
        }
        var lastError: Error?
        for quality in Quality.fallbackChain(preferred: AppSettings.shared.preferredQuality) {
            for source in candidates {
                do {
                    return try await LxSourceEngine.shared.getMusicURL(sourceId: source.id, song: song, quality: quality)
                } catch {
                    lastError = error
                }
            }
        }
        throw lastError ?? ResolveError.noSource(platform: song.platform)
    }

    enum ResolveError: Error, LocalizedError {
        case noSource(platform: Platform)

        var errorDescription: String? {
            switch self {
            case .noSource(let platform):
                return "未安装\(platform.displayName)音源，请在 iPhone 上导入音源"
            }
        }
    }

    // MARK: - 音频会话与 Now Playing

    private func setupAudioSession() {
        do {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.playback, mode: .default, options: [])
            try session.setActive(true)
        } catch {
            // 手表上音频会话失败时仍可尝试播放，错误会在播放时体现。
            print("Audio session setup failed: \(error)")
        }
    }

    private func setupRemoteCommands() {
        let center = MPRemoteCommandCenter.shared()
        center.playCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.resumePlayback() }
            return .success
        }
        center.pauseCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.pausePlayback() }
            return .success
        }
        center.nextTrackCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.next() }
            return .success
        }
        center.previousTrackCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.previous() }
            return .success
        }
        center.changePlaybackPositionCommand.addTarget { [weak self] event in
            guard let event = event as? MPChangePlaybackPositionCommandEvent else { return .commandFailed }
            Task { @MainActor in self?.seek(to: event.positionTime) }
            return .success
        }
    }

    private func resumePlayback() {
        guard currentSong != nil else { return }
        player.play()
        state = .playing
        updateNowPlaying()
    }

    private func pausePlayback() {
        guard state == .playing else { return }
        player.pause()
        state = .paused
        updateNowPlaying()
    }

    private func updateNowPlaying() {
        var info: [String: Any] = [:]
        if let song = currentSong {
            info[MPMediaItemPropertyTitle] = song.name
            info[MPMediaItemPropertyArtist] = song.singer
            info[MPMediaItemPropertyAlbumTitle] = song.album
            info[MPMediaItemPropertyPlaybackDuration] = duration
            info[MPNowPlayingInfoPropertyElapsedPlaybackTime] = progress
            info[MPNowPlayingInfoPropertyPlaybackRate] = (state == .playing) ? 1.0 : 0.0
            if let coverURL = song.coverURL {
                Task {
                    if let (data, _) = try? await URLSession.shared.data(from: coverURL),
                       let image = UIImage(data: data) {
                        let artwork = MPMediaItemArtwork(boundsSize: image.size) { _ in image }
                        await MainActor.run {
                            var updated = MPNowPlayingInfoCenter.default().nowPlayingInfo ?? [:]
                            updated[MPMediaItemPropertyArtwork] = artwork
                            MPNowPlayingInfoCenter.default().nowPlayingInfo = updated
                        }
                    }
                }
            }
        }
        MPNowPlayingInfoCenter.default().nowPlayingInfo = info.isEmpty ? nil : info
    }

    private func updateNowPlayingElapsed() {
        guard var info = MPNowPlayingInfoCenter.default().nowPlayingInfo else { return }
        info[MPNowPlayingInfoPropertyElapsedPlaybackTime] = progress
        info[MPNowPlayingInfoPropertyPlaybackRate] = (state == .playing) ? 1.0 : 0.0
        MPNowPlayingInfoCenter.default().nowPlayingInfo = info
    }
}
