import SwiftUI

@main
struct LxWatchApp: App {
    @StateObject private var store = SourceStore.shared
    @StateObject private var settings = AppSettings.shared

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environmentObject(store)
                .environmentObject(settings)
                .task {
                    // 启动时加载已启用的音源（用于“验证”与取链测试）。
                    await store.loadEnabledSources()
                }
        }
    }
}
