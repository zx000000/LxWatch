import SwiftUI

/// iPhone 伴侣端：音源导入 / 管理 / 同步到手表。
/// 手表端只负责播放，音源的增删改都在这里做。
struct ContentView: View {
    @EnvironmentObject var store: SourceStore
    @EnvironmentObject var settings: AppSettings

    @State private var showImport = false
    @State private var verifyResult: String?
    @State private var showVerifyAlert = false

    var body: some View {
        NavigationStack {
            List {
                Section {
                    if store.sources.isEmpty {
                        VStack(alignment: .leading, spacing: 6) {
                            Text("还没有音源")
                                .font(.headline)
                            Text("点右上角 + 导入洛雪音乐自定义音源（.js 链接或文件），手表就能播网易云、QQ、酷狗、酷我等平台的完整歌曲。")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        .padding(.vertical, 4)
                    } else {
                        ForEach(store.sources) { source in
                            SourceRow(source: source, onVerify: { verify(source) })
                        }
                        .onDelete { indexSet in
                            for index in indexSet {
                                store.removeSource(id: store.sources[index].id)
                            }
                        }
                    }
                } header: {
                    Text("音源")
                } footer: {
                    Text("音源脚本在手表的 JS 沙箱里运行，只负责解析播放链接；搜索由 App 内置的平台接口完成。")
                }

                Section("播放") {
                    Picker("首选音质", selection: $settings.preferredQuality) {
                        ForEach(Quality.allCases, id: \.self) { quality in
                            Text(quality.displayName).tag(quality)
                        }
                    }
                    .onChange(of: settings.preferredQuality) { _, _ in
                        store.syncToWatch()
                    }
                    Text("解析失败时自动逐级降到更低音质；偏好会同步到手表。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                Section("同步") {
                    HStack {
                        Text("同步到手表")
                        Spacer()
                        if store.isSyncing {
                            ProgressView()
                        } else if let date = store.lastSyncDate {
                            Text(date, style: .time)
                                .foregroundStyle(.secondary)
                        } else {
                            Text("尚未同步")
                                .foregroundStyle(.secondary)
                        }
                    }
                    Button("立即同步") {
                        store.syncToWatch()
                    }
                    if let error = store.syncError {
                        Text(error)
                            .font(.caption)
                            .foregroundStyle(.red)
                    }
                    Text("手表需与 iPhone 配对并处于连接状态；不在线时会自动排队，下次连接后同步。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                Section("关于") {
                    Text("LxWatch 1.0 · 音源格式兼容洛雪音乐自定义音源")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Text("本 App 不内置任何第三方音源；内置 iTunes 源仅提供 30 秒试听。请支持正版音乐。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .navigationTitle("LxWatch")
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        showImport = true
                    } label: {
                        Image(systemName: "plus")
                    }
                }
            }
            .sheet(isPresented: $showImport) {
                SourceImportView()
            }
            .alert("验证结果", isPresented: $showVerifyAlert) {
                Button("好", role: .cancel) {}
            } message: {
                Text(verifyResult ?? "")
            }
        }
    }

    private func verify(_ source: SourceInfo) {
        Task {
            do {
                let result = try await LxSourceEngine.shared.loadSource(source)
                let platforms = result.platforms.map { $0.displayName }.joined(separator: "、")
                verifyResult = "「\(source.name)」加载成功，覆盖平台：\(platforms.isEmpty ? "无" : platforms)。"
            } catch {
                verifyResult = "「\(source.name)」加载失败：\((error as? LocalizedError)?.errorDescription ?? error.localizedDescription)"
            }
            showVerifyAlert = true
        }
    }
}

struct SourceRow: View {
    let source: SourceInfo
    var onVerify: () -> Void
    @EnvironmentObject var store: SourceStore

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Circle()
                    .fill(source.isEnabled ? Color.green : Color.gray)
                    .frame(width: 8, height: 8)
                Text(source.name)
                    .font(.headline)
                Spacer()
                Text(source.version)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            if !source.description.isEmpty {
                Text(source.description)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }
            HStack {
                ForEach(source.platforms, id: \.self) { platform in
                    PlatformBadgeiOS(platform: platform)
                }
                Spacer()
                Button("验证", action: onVerify)
                    .font(.caption)
                    .buttonStyle(.bordered)
                    .controlSize(.small)
            }
            Toggle("启用", isOn: Binding(
                get: { source.isEnabled },
                set: { store.setEnabled(id: source.id, isEnabled: $0) }
            ))
            .font(.caption)
        }
        .padding(.vertical, 4)
    }
}

struct PlatformBadgeiOS: View {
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
