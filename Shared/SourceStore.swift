import Foundation
import WatchConnectivity

/// 音源仓库：导入 / 解析 / 持久化 / 同步。
///
/// 分工：iPhone 端负责导入音源（粘贴链接、从文件选择），
/// 通过 WatchConnectivity 把脚本文件 + 清单同步到手表；
/// 手表端只负责接收、加载、播放。
@MainActor
final class SourceStore: NSObject, ObservableObject {
    static let shared = SourceStore()

    @Published private(set) var sources: [SourceInfo] = []
    @Published private(set) var isSyncing = false
    @Published private(set) var lastSyncDate: Date?
    @Published var syncError: String?

    private let session = WCSession.default
    private let fileManager = FileManager.default

    private var storeURL: URL {
        let dir = fileManager.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
        let folder = dir.appendingPathComponent("lxwatch", isDirectory: true)
        try? fileManager.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder.appendingPathComponent("sources.json")
    }

    private override init() {
        super.init()
        loadFromDisk()
        if WCSession.isSupported() {
            session.delegate = self
            session.activate()
        }
    }

    // MARK: - 持久化

    private func loadFromDisk() {
        guard let data = try? Data(contentsOf: storeURL),
              let decoded = try? JSONDecoder().decode([SourceInfo].self, from: data) else {
            sources = []
            return
        }
        sources = decoded
    }

    private func saveToDisk() {
        guard let data = try? JSONEncoder().encode(sources) else { return }
        try? data.write(to: storeURL, options: .atomic)
    }

    // MARK: - 导入

    /// 从链接下载脚本并导入（iPhone 端）。
    func importFromURL(_ url: URL) async throws -> SourceInfo {
        let (data, _) = try await URLSession.shared.data(from: url)
        guard let script = String(data: data, encoding: .utf8), !script.isEmpty else {
            throw ImportError.emptyScript
        }
        return try await importScript(script)
    }

    /// 从文件数据导入（iPhone 端，.fileImporter 回调）。
    func importFromData(_ data: Data, filename: String) async throws -> SourceInfo {
        guard let script = String(data: data, encoding: .utf8), !script.isEmpty else {
            throw ImportError.emptyScript
        }
        return try await importScript(script)
    }

    /// 解析头部、建沙箱验证（脚本必须能 lx.send('inited')），通过后入库并同步。
    func importScript(_ script: String) async throws -> SourceInfo {
        guard let header = Self.parseHeader(script) else {
            throw ImportError.invalidHeader
        }
        var info = SourceInfo(
            id: "user_api_\(Int.random(in: 100000...999999))_\(Int(Date().timeIntervalSince1970 * 1000))",
            name: header.name, version: header.version, author: header.author,
            description: header.description, homepage: header.homepage,
            script: script, isEnabled: true, platforms: [], qualitys: [],
            updatedAt: Date()
        )
        // 沙箱验证：加载一次，看脚本能不能正常声明平台与音质。
        let result = try await LxSourceEngine.shared.loadSource(info)
        info.platforms = result.platforms
        info.qualitys = result.qualitys
        sources.append(info)
        saveToDisk()
        syncToWatch()
        return info
    }

    /// 解析脚本头部注释里的 @name / @version / @description / @author / @homepage。
    static func parseHeader(_ script: String) -> SourceHeader? {
        // 只看开头的注释块（/* ... */）。
        guard let start = script.range(of: "/*"),
              let end = script.range(of: "*/", range: start.upperBound..<script.endIndex) else {
            return nil
        }
        let headerText = String(script[start.upperBound..<end.lowerBound])
        func value(for key: String) -> String? {
            let pattern = "@\(key)\\s+([^\\n\\r*]+)"
            guard let regex = try? NSRegularExpression(pattern: pattern),
                  let match = regex.firstMatch(in: headerText, range: NSRange(headerText.startIndex..., in: headerText)),
                  let range = Range(match.range(at: 1), in: headerText) else { return nil }
            return String(headerText[range]).trimmingCharacters(in: .whitespaces)
        }
        guard let name = value(for: "name"), !name.isEmpty else { return nil }
        return SourceHeader(
            name: name,
            version: value(for: "version") ?? "1.0.0",
            description: value(for: "description") ?? "",
            author: value(for: "author") ?? "未知",
            homepage: value(for: "homepage")
        )
    }

    func setEnabled(id: String, isEnabled: Bool) {
        guard let index = sources.firstIndex(where: { $0.id == id }) else { return }
        sources[index].isEnabled = isEnabled
        saveToDisk()
        if isEnabled {
            Task { [weak self] in
                guard let self else { return }
                let source = self.sources[index]
                if let result = try? await LxSourceEngine.shared.loadSource(source) {
                    await MainActor.run {
                        if let i = self.sources.firstIndex(where: { $0.id == id }) {
                            self.sources[i].platforms = result.platforms
                            self.sources[i].qualitys = result.qualitys
                            self.saveToDisk()
                        }
                    }
                }
            }
        } else {
            LxSourceEngine.shared.unloadSource(id: id)
        }
        syncToWatch()
    }

    func removeSource(id: String) {
        sources.removeAll { $0.id == id }
        LxSourceEngine.shared.unloadSource(id: id)
        saveToDisk()
        syncToWatch()
    }

    /// 手表启动时加载全部已启用的音源。
    func loadEnabledSources() async {
        for source in sources where source.isEnabled {
            if let result = try? await LxSourceEngine.shared.loadSource(source),
               let index = sources.firstIndex(where: { $0.id == source.id }) {
                sources[index].platforms = result.platforms
                sources[index].qualitys = result.qualitys
            }
        }
        saveToDisk()
    }

    // MARK: - 同步（WatchConnectivity）

    /// iPhone -> 手表：每个启用的音源传一个 .js 文件，再传一份清单（含音质偏好）。
    func syncToWatch() {
#if os(iOS)
        guard WCSession.isSupported() else { return }
        isSyncing = true
        for source in sources where source.isEnabled {
            let tempURL = fileManager.temporaryDirectory
                .appendingPathComponent("\(source.id).js")
            try? source.script.write(to: tempURL, atomically: true, encoding: .utf8)
            var metadata: [String: Any] = [
                "id": source.id, "name": source.name, "version": source.version,
                "author": source.author, "description": source.description,
            ]
            if let homepage = source.homepage { metadata["homepage"] = homepage }
            session.transferFile(tempURL, metadata: metadata)
        }
        let manifest: [String: Any] = [
            "sourceIds": sources.filter { $0.isEnabled }.map { $0.id },
            "quality": AppSettings.shared.preferredQuality.rawValue,
            "updatedAt": Date().timeIntervalSince1970,
        ]
        session.transferUserInfo(manifest)
        if session.isReachable {
            session.sendMessage(manifest, replyHandler: nil) { [weak self] error in
                Task { @MainActor in self?.syncError = error.localizedDescription }
            }
        }
        lastSyncDate = Date()
        isSyncing = false
#endif
    }

    /// 手表收到清单：删掉不在清单里的音源，同步音质偏好。
    private func applyManifest(_ manifest: [String: Any]) {
        if let qualityRaw = manifest["quality"] as? String,
           let quality = Quality(rawValue: qualityRaw) {
            AppSettings.shared.preferredQuality = quality
        }
        guard let activeIds = manifest["sourceIds"] as? [String] else { return }
        let removed = sources.filter { !activeIds.contains($0.id) }
        for source in removed {
            LxSourceEngine.shared.unloadSource(id: source.id)
        }
        sources.removeAll { !activeIds.contains($0.id) }
        saveToDisk()
        lastSyncDate = Date()
    }

    /// 手表收到脚本文件：解析入库并加载进沙箱。
    private func receiveSourceFile(_ file: WCSessionFile) {
        guard let script = try? String(contentsOf: file.fileURL, encoding: .utf8),
              let header = Self.parseHeader(script) else { return }
        let id = (file.metadata?["id"] as? String) ?? "user_api_\(Int.random(in: 100000...999999))_\(Int(Date().timeIntervalSince1970 * 1000))"
        let info = SourceInfo(
            id: id,
            name: (file.metadata?["name"] as? String) ?? header.name,
            version: (file.metadata?["version"] as? String) ?? header.version,
            author: (file.metadata?["author"] as? String) ?? header.author,
            description: (file.metadata?["description"] as? String) ?? header.description,
            homepage: file.metadata?["homepage"] as? String ?? header.homepage,
            script: script, isEnabled: true, platforms: [], qualitys: [],
            updatedAt: Date()
        )
        sources.removeAll { $0.id == id }
        sources.append(info)
        saveToDisk()
        Task { [weak self] in
            guard let self else { return }
            if let result = try? await LxSourceEngine.shared.loadSource(info) {
                await MainActor.run {
                    if let index = self.sources.firstIndex(where: { $0.id == id }) {
                        self.sources[index].platforms = result.platforms
                        self.sources[index].qualitys = result.qualitys
                        self.saveToDisk()
                    }
                }
            }
        }
    }

    enum ImportError: Error, LocalizedError {
        case emptyScript
        case invalidHeader

        var errorDescription: String? {
            switch self {
            case .emptyScript: return "脚本为空或不是 UTF-8 文本"
            case .invalidHeader: return "不是有效的洛雪音源：头部缺少 @name"
            }
        }
    }
}

// MARK: - WCSessionDelegate

extension SourceStore: WCSessionDelegate {
    func session(_ session: WCSession, activationDidCompleteWith activationState: WCSessionActivationState, error: Error?) {
        if let error { syncError = error.localizedDescription }
    }

#if os(iOS)
    func sessionDidBecomeInactive(_ session: WCSession) {}
    func sessionDidDeactivate(_ session: WCSession) {
        session.activate()
    }
#endif

    func session(_ session: WCSession, didReceiveUserInfo userInfo: [String: Any] = [:]) {
        Task { @MainActor in
            self.applyManifest(userInfo)
        }
    }

    func session(_ session: WCSession, didReceiveMessage message: [String: Any]) {
        Task { @MainActor in
            self.applyManifest(message)
        }
    }

    func session(_ session: WCSession, didReceive file: WCSessionFile) {
        Task { @MainActor in
            self.receiveSourceFile(file)
        }
    }

    func session(_ session: WCSession, didFinish fileTransfer: WCSessionFileTransfer, error: Error?) {
        if let error {
            Task { @MainActor in self.syncError = error.localizedDescription }
        }
    }
}
