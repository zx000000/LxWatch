import SwiftUI

/// 设置页：首选音质、同步状态、关于。
struct SettingsView: View {
    @EnvironmentObject var settings: AppSettings
    @EnvironmentObject var store: SourceStore

    private var appVersion: String {
        Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.0"
    }

    var body: some View {
        List {
            Section("播放") {
                Picker("首选音质", selection: $settings.preferredQuality) {
                    ForEach(Quality.allCases, id: \.self) { quality in
                        Text(quality.displayName).tag(quality)
                    }
                }
                Text("解析失败时自动逐级降到更低音质")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section("同步") {
                HStack {
                    Text("iPhone 同步")
                    Spacer()
                    if let date = store.lastSyncDate {
                        Text(date, style: .time)
                            .foregroundStyle(.secondary)
                    } else {
                        Text("尚未同步")
                            .foregroundStyle(.secondary)
                    }
                }
                if let error = store.syncError {
                    Text(error)
                        .font(.caption)
                        .foregroundStyle(.red)
                }
            }

            Section("关于") {
                HStack {
                    Text("版本")
                    Spacer()
                    Text(appVersion)
                        .foregroundStyle(.secondary)
                }
                Text("音源格式兼容洛雪音乐自定义音源（.js），在 iPhone 上导入。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Text("本 App 不内置任何第三方音源；内置 iTunes 源仅提供 30 秒试听。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Button(role: .destructive) {
                    settings.recentSongs = []
                } label: {
                    Text("清除最近播放")
                }
            }
        }
        .navigationTitle("设置")
    }
}
