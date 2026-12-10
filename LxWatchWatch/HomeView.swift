import SwiftUI

struct HomeView: View {
    var body: some View {
        TabView {
            DiscoverView()
                .tabItem { Label("发现", systemImage: "square.grid.2x2") }
            SearchView()
                .tabItem { Label("搜索", systemImage: "magnifyingglass") }
            LibraryView()
                .tabItem { Label("我的", systemImage: "person.crop.circle") }
        }
    }
}

/// 发现页：iTunes 热门榜单（开箱即用，无需音源）。
struct DiscoverView: View {
    @EnvironmentObject var player: Player
    @State private var topSongs: [Song] = []
    @State private var isLoading = false
    @State private var loadError: String?
    @State private var showNowPlaying = false

    var body: some View {
        NavigationStack {
            List {
                MiniPlayerBar()
                if isLoading {
                    HStack {
                        Spacer()
                        ProgressView()
                        Spacer()
                    }
                } else if let loadError {
                    Text(loadError)
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(topSongs) { song in
                        SongRow(song: song) {
                            Task {
                                await player.play(song: song, in: topSongs)
                                showNowPlaying = true
                            }
                        }
                    }
                }
            }
            .navigationTitle("发现")
            .navigationDestination(isPresented: $showNowPlaying) {
                NowPlayingView()
            }
            .task { await loadTopSongs() }
            .refreshable { await loadTopSongs() }
        }
    }

    private func loadTopSongs() async {
        isLoading = true
        loadError = nil
        do {
            topSongs = try await ITunesSource.topSongs(limit: 25)
        } catch {
            loadError = "榜单加载失败，请下拉重试"
        }
        isLoading = false
    }
}
