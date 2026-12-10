import SwiftUI
import WatchKit

/// 播放页：大封面、进度条、控制键、表冠调音量、歌词、队列。
struct NowPlayingView: View {
    @EnvironmentObject var player: Player
    @EnvironmentObject var settings: AppSettings
    @EnvironmentObject var store: SourceStore

    @State private var sliderValue: Double = 0
    @State private var isScrubbing = false
    @State private var crownVolume: Double = AppSettings.shared.volume
    @State private var lyricLines: [LyricLine] = []
    @State private var showLyrics = false
    @State private var showQueue = false

    private var currentLine: LyricLine? {
        LyricsParser.currentLine(lyricLines, at: player.progress)
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 14) {
                if let song = player.currentSong {
                    cover(for: song)
                    titleBlock(for: song)
                    progressBlock
                    controlsBlock
                    volumeBlock
                    lyricPreview
                    if player.state == .failed, let message = player.errorMessage {
                        Text(message)
                            .font(.caption)
                            .foregroundStyle(.red)
                            .multilineTextAlignment(.center)
                    }
                } else {
                    Text("还没有播放歌曲")
                        .font(.headline)
                        .padding(.top, 40)
                    Text("去“发现”或“搜索”选一首吧")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
        }
        .digitalCrownRotation(
            $crownVolume, from: 0, through: 1, by: 0.05,
            sensitivity: .medium, isContinuous: true, isHapticFeedbackEnabled: true
        )
        .onChange(of: crownVolume) { _, newValue in player.volume = newValue }
        .onChange(of: player.volume) { _, newValue in crownVolume = newValue }
        .navigationTitle("正在播放")
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    showQueue = true
                } label: {
                    Image(systemName: "list.bullet")
                }
            }
        }
        .sheet(isPresented: $showLyrics) {
            LyricsSheet(lines: lyricLines)
        }
        .sheet(isPresented: $showQueue) {
            QueueSheet()
        }
        .task(id: player.currentSong.map { AppSettings.key(for: $0) }) {
            await loadLyrics()
        }
        .onChange(of: player.progress) { _, newValue in
            if !isScrubbing { sliderValue = newValue }
        }
    }

    // MARK: - 子视图

    private func cover(for song: Song) -> some View {
        AsyncImage(url: song.coverURL) { phase in
            switch phase {
            case .success(let image):
                image.resizable().scaledToFill()
            default:
                ZStack {
                    Color.gray.opacity(0.25)
                    Image(systemName: "music.note")
                        .font(.system(size: 60))
                        .foregroundStyle(.secondary)
                }
            }
        }
        .frame(width: 180, height: 180)
        .clipShape(RoundedRectangle(cornerRadius: 16))
        .shadow(radius: 8)
    }

    private func titleBlock(for song: Song) -> some View {
        VStack(spacing: 4) {
            Text(song.name)
                .font(.headline)
                .multilineTextAlignment(.center)
                .lineLimit(2)
            Text("\(song.singer) · \(song.platform.displayName)")
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(1)
            if player.state == .loading {
                ProgressView()
                    .padding(.top, 2)
            }
        }
    }

    private var progressBlock: some View {
        VStack(spacing: 2) {
            Slider(value: $sliderValue, in: 0...max(player.duration, 1)) { editing in
                isScrubbing = editing
                if !editing { player.seek(to: sliderValue) }
            }
            .tint(.accentColor)
            HStack {
                Text(formatTime(player.progress))
                Spacer()
                Text(formatTime(player.duration))
            }
            .font(.caption2)
            .foregroundStyle(.secondary)
        }
    }

    private var controlsBlock: some View {
        HStack(spacing: 28) {
            Button {
                player.previous()
            } label: {
                Image(systemName: "backward.fill")
                    .font(.title2)
            }
            .buttonStyle(.plain)

            Button {
                player.togglePlay()
                #if os(watchOS)
                WKInterfaceDevice.current().play(.click)
                #endif
            } label: {
                Image(systemName: player.state == .playing ? "pause.fill" : "play.fill")
                    .font(.system(size: 34))
                    .frame(width: 64, height: 64)
                    .background(Color.accentColor)
                    .foregroundStyle(.white)
                    .clipShape(Circle())
            }
            .buttonStyle(.plain)

            Button {
                player.next()
            } label: {
                Image(systemName: "forward.fill")
                    .font(.title2)
            }
            .buttonStyle(.plain)
        }
    }

    private var volumeBlock: some View {
        VStack(spacing: 4) {
            HStack(spacing: 8) {
                Image(systemName: "speaker.wave.1.fill")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                ProgressView(value: crownVolume)
                    .tint(.accentColor)
                Image(systemName: "speaker.wave.3.fill")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Text("转动表冠调音量")
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
    }

    private var lyricPreview: some View {
        Group {
            if let line = currentLine {
                Button {
                    showLyrics = true
                } label: {
                    Text(line.text)
                        .font(.callout)
                        .foregroundStyle(.primary)
                        .multilineTextAlignment(.center)
                        .lineLimit(2)
                        .padding(.top, 4)
                }
                .buttonStyle(.plain)
            } else if !lyricLines.isEmpty {
                Button {
                    showLyrics = true
                } label: {
                    Text("查看歌词")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
            }
        }
    }

    // MARK: - 歌词

    private func loadLyrics() async {
        lyricLines = []
        guard let song = player.currentSong, song.platform != .itunes else { return }
        // 找覆盖该平台的音源取歌词（多数音源只声明 musicUrl，取不到就静默跳过）。
        guard let source = store.sources.first(where: { $0.covers(song.platform) }) else { return }
        guard let info = try? await LxSourceEngine.shared.getLyric(sourceId: source.id, song: song) else { return }
        lyricLines = LyricsParser.parse(info.lyric)
    }
}

/// 完整歌词页：当前行高亮。
struct LyricsSheet: View {
    let lines: [LyricLine]
    @EnvironmentObject var player: Player

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 10) {
                    ForEach(lines) { line in
                        let isCurrent = LyricsParser.currentLine(lines, at: player.progress)?.id == line.id
                        Text(line.text)
                            .font(isCurrent ? .headline : .callout)
                            .foregroundStyle(isCurrent ? Color.accentColor : .secondary)
                            .multilineTextAlignment(.center)
                    }
                }
                .padding()
            }
            .navigationTitle("歌词")
        }
    }
}

/// 播放队列页。
struct QueueSheet: View {
    @EnvironmentObject var player: Player

    var body: some View {
        NavigationStack {
            List {
                ForEach(Array(player.queue.enumerated()), id: \.element.id) { index, song in
                    Button {
                        Task { await player.play(song: song, in: player.queue) }
                    } label: {
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(song.name).lineLimit(1)
                                Text(song.singer)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                            }
                            Spacer()
                            if index == player.queueIndex {
                                Image(systemName: "waveform")
                                    .foregroundStyle(.accent)
                            }
                        }
                    }
                    .buttonStyle(.plain)
                }
            }
            .navigationTitle("播放队列")
        }
    }
}
