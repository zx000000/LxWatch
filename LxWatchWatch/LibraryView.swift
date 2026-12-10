import SwiftUI

/// 我的页：最近播放、收藏、音源状态、设置入口。
struct LibraryView: View {
    @EnvironmentObject var player: Player
    @EnvironmentObject var settings: AppSettings
    @EnvironmentObject var store: SourceStore

    @State private var showNowPlaying = false
    @State private var showSettings = false

    private var likedSongs: [Song] {
        settings.recentSongs.filter { settings.isLiked($0) }
    }

    var body: some View {
        NavigationStack {
            List {
                MiniPlayerBar()

                Section("最近播放") {
                    if settings.recentSongs.isEmpty {
                        Text("还没有播放记录")
                            .foregroundStyle(.secondary)
                    } else {
                        ForEach(settings.recentSongs) { song in
                            SongRow(song: song) {
                                Task {
                                    await player.play(song: song, in: settings.recentSongs)
                                    showNowPlaying = true
                                }
                            }
                            .swipeActions {
                                Button {
                                    settings.toggleLike(song)
                                } label: {
                                    Label(
                                        settings.isLiked(song) ? "取消收藏" : "收藏",
                                        systemImage: settings.isLiked(song) ? "heart.slash" : "heart"
                                    )
                                }
                                .tint(.pink)
                            }
                        }
                    }
                }

                Section("收藏") {
                    if likedSongs.isEmpty {
                        Text("在播放页点爱心收藏歌曲")
                            .foregroundStyle(.secondary)
                    } else {
                        ForEach(likedSongs) { song in
                            SongRow(song: song) {
                                Task {
                                    await player.play(song: song, in: likedSongs)
                                    showNowPlaying = true
                                }
                            }
                        }
                    }
                }

                Section("音源") {
                    if store.sources.isEmpty {
                        Text("未安装第三方音源")
                            .foregroundStyle(.secondary)
                        Text("在 iPhone 上打开 LxWatch 导入洛雪音源")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    } else {
                        ForEach(store.sources) { source in
                            HStack {
                                Circle()
                                    .fill(source.isEnabled ? Color.green : Color.gray)
                                    .frame(width: 8, height: 8)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(source.name).lineLimit(1)
                                    Text(source.platforms.map { $0.displayName }.joined(separator: " · "))
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                        .lineLimit(1)
                                }
                                Spacer()
                                Text(source.version)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                }

                Section {
                    Button {
                        showSettings = true
                    } label: {
                        Label("设置", systemImage: "gear")
                    }
                    .buttonStyle(.plain)
                }
            }
            .navigationTitle("我的")
            .navigationDestination(isPresented: $showNowPlaying) {
                NowPlayingView()
            }
            .navigationDestination(isPresented: $showSettings) {
                SettingsView()
            }
        }
    }
}
