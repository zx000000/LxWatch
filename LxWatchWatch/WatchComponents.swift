import SwiftUI

/// 秒数 -> m:ss。
func formatTime(_ seconds: Double) -> String {
    guard seconds.isFinite, seconds >= 0 else { return "0:00" }
    let total = Int(seconds)
    return String(format: "%d:%02d", total / 60, total % 60)
}

/// 歌曲行：封面 + 歌名 / 歌手·平台 + 时长。
struct SongRow: View {
    let song: Song
    var onTap: (() -> Void)?

    var body: some View {
        Button {
            onTap?()
        } label: {
            HStack(spacing: 10) {
                AsyncImage(url: song.coverURL) { phase in
                    switch phase {
                    case .success(let image):
                        image.resizable().scaledToFill()
                    default:
                        ZStack {
                            Color.gray.opacity(0.25)
                            Image(systemName: "music.note")
                                .foregroundStyle(.secondary)
                        }
                    }
                }
                .frame(width: 44, height: 44)
                .clipShape(RoundedRectangle(cornerRadius: 8))

                VStack(alignment: .leading, spacing: 2) {
                    Text(song.name)
                        .lineLimit(1)
                    Text("\(song.singer) · \(song.platform.displayName)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Spacer()
                if song.duration > 0 {
                    Text(formatTime(song.duration))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .buttonStyle(.plain)
    }
}

/// 底部迷你播放条：有在播的歌时出现，点进播放页。
struct MiniPlayerBar: View {
    @EnvironmentObject var player: Player

    var body: some View {
        if let song = player.currentSong {
            NavigationLink {
                NowPlayingView()
            } label: {
                HStack(spacing: 10) {
                    AsyncImage(url: song.coverURL) { phase in
                        switch phase {
                        case .success(let image):
                            image.resizable().scaledToFill()
                        default:
                            ZStack {
                                Color.gray.opacity(0.25)
                                Image(systemName: "music.note")
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                    .frame(width: 36, height: 36)
                    .clipShape(RoundedRectangle(cornerRadius: 6))

                    VStack(alignment: .leading, spacing: 2) {
                        Text(song.name).lineLimit(1)
                        Text(song.singer)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                    Spacer()
                    Button {
                        player.togglePlay()
                    } label: {
                        Image(systemName: player.state == .playing ? "pause.fill" : "play.fill")
                            .font(.title3)
                    }
                    .buttonStyle(.plain)
                }
                .padding(.vertical, 4)
            }
            .buttonStyle(.plain)
        }
    }
}

/// 平台徽标。
struct PlatformBadge: View {
    let platform: Platform

    var body: some View {
        Text(platform.displayName)
            .font(.caption2)
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(Color.accentColor.opacity(0.15))
            .foregroundStyle(.accent)
            .clipShape(Capsule())
    }
}
