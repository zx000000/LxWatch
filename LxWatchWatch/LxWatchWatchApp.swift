import SwiftUI

@main
struct LxWatchWatchApp: App {
    @StateObject private var player = Player.shared
    @StateObject private var store = SourceStore.shared
    @StateObject private var settings = AppSettings.shared

    var body: some Scene {
        WindowGroup {
            HomeView()
                .environmentObject(player)
                .environmentObject(store)
                .environmentObject(settings)
                .task {
                    // 启动时加载已启用的音源进沙箱。
                    await store.loadEnabledSources()
                }
        }
    }
}
