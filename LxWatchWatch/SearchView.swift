import SwiftUI

/// 搜索页：歌名 / 歌手，平台筛选 chips，结果点开即播。
struct SearchView: View {
    @EnvironmentObject var player: Player
    @EnvironmentObject var store: SourceStore

    @State private var query = ""
    @State private var selectedPlatform: Platform? = nil // nil = 全部
    @State private var results: [Song] = []
    @State private var isSearching = false
    @State private var searchNote: String?
    @State private var showNowPlaying = false

    private var platformOptions: [Platform?] {
        [nil, .itunes, .wy, .tx, .kg, .kw, .mg]
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                // 平台筛选。
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(platformOptions, id: \.self) { platform in
                            Button {
                                selectedPlatform = platform
                                Task { await runSearch() }
                            } label: {
                                Text(platform?.displayName ?? "全部")
                                    .font(.caption)
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 5)
                                    .background(selectedPlatform == platform ? Color.accentColor : Color.gray.opacity(0.2))
                                    .foregroundStyle(selectedPlatform == platform ? .white : .primary)
                                    .clipShape(Capsule())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                }

                List {
                    MiniPlayerBar()
                    if isSearching {
                        HStack {
                            Spacer()
                            ProgressView()
                            Spacer()
                        }
                    } else if let searchNote {
                        Text(searchNote)
                            .foregroundStyle(.secondary)
                    } else {
                        ForEach(results) { song in
                            SongRow(song: song) {
                                Task {
                                    await player.play(song: song, in: results)
                                    showNowPlaying = true
                                }
                            }
                        }
                    }
                }
            }
            .navigationTitle("搜索")
            .searchable(text: $query, prompt: "歌名、歌手")
            .onSubmit(of: .search) { Task { await runSearch() } }
            .navigationDestination(isPresented: $showNowPlaying) {
                NowPlayingView()
            }
        }
    }

    private func runSearch() async {
        let keyword = query.trimmingCharacters(in: .whitespaces)
        guard !keyword.isEmpty else {
            results = []
            searchNote = nil
            return
        }
        isSearching = true
        searchNote = nil
        if let platform = selectedPlatform {
            do {
                results = try await PlatformSearch.search(keyword: keyword, platform: platform)
                if results.isEmpty { searchNote = "没有找到相关歌曲" }
            } catch {
                results = []
                searchNote = (error as? LocalizedError)?.errorDescription ?? "搜索失败"
            }
        } else {
            results = await PlatformSearch.searchAll(
                keyword: keyword, platforms: [.itunes, .wy, .tx, .kg, .kw]
            )
            if results.isEmpty { searchNote = "没有找到相关歌曲" }
        }
        isSearching = false
    }
}
