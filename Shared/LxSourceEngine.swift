import Foundation
import JavaScriptCore

/// 洛雪自定义音源引擎：在 JavaScriptCore 沙箱里运行洛雪 .js 音源脚本，
/// 暴露与洛雪移动端一致的 lx API（lx.request / lx.on / lx.send / lx.utils）。
/// 脚本只负责解析播放链接 / 歌词 / 封面；搜索由 Swift 端的平台适配器完成。
///
/// 线程模型：每个音源一个 JSContext，所有进出 JS 的调用都在 engine 串行队列上进行，
/// URLSession 回调先跳回该队列再进 JS。
final class LxSourceEngine {
    static let shared = LxSourceEngine()

    /// 脚本更新提示回调（iOS 端展示，watch 端可忽略）。
    var onUpdateAlert: ((String, String, String?) -> Void)?

    private let queue = DispatchQueue(label: "com.putao.lxwatch.engine", qos: .userInitiated)
    private var contexts: [String: SourceContext] = [:]

    private init() {}

    // MARK: - 类型

    struct SourceLoadResult {
        let platforms: [Platform]
        let qualitys: [Quality]
        let actions: [String]
    }

    enum HostResult {
        case url(URL)
        case lyric(LyricInfo)
        case pic(URL)
    }

    enum EngineError: Error, LocalizedError {
        case loadTimeout
        case initFailed(String)
        case scriptError(String)
        case requestTimeout
        case requestFailed(String)
        case invalidResponse
        case sourceNotLoaded
        case actionNotSupported(String)
        case preloadMissing

        var errorDescription: String? {
            switch self {
            case .loadTimeout: return "音源加载超时"
            case .initFailed(let message): return "音源初始化失败：\(message)"
            case .scriptError(let message): return "音源脚本错误：\(message)"
            case .requestTimeout: return "音源请求超时"
            case .requestFailed(let message): return "音源请求失败：\(message)"
            case .invalidResponse: return "音源返回了无效结果"
            case .sourceNotLoaded: return "音源尚未加载"
            case .actionNotSupported(let action): return "音源不支持该操作：\(action)"
            case .preloadMissing: return "缺少沙箱预加载脚本"
            }
        }
    }

    private final class SourceContext {
        let sourceId: String
        let key: String
        let context: JSContext
        var declaredPlatforms: [Platform] = []
        var declaredQualitys: [Quality] = []
        var declaredActions: [String] = []
        var initContinuation: CheckedContinuation<SourceLoadResult, Error>?
        var initTimeoutWork: DispatchWorkItem?
        var pendingHostRequests: [String: CheckedContinuation<HostResult, Error>] = [:]
        var pendingNativeRequests: [String: URLSessionTask] = [:]
        var hostTimeoutWorks: [String: DispatchWorkItem] = [:]

        init(sourceId: String, key: String, context: JSContext) {
            self.sourceId = sourceId
            self.key = key
            self.context = context
        }
    }

    // MARK: - 加载 / 卸载

    /// 加载一个音源脚本：建沙箱、跑 preload、跑用户脚本，等脚本 lx.send('inited')。
    func loadSource(_ source: SourceInfo) async throws -> SourceLoadResult {
        try await withCheckedThrowingContinuation { continuation in
            queue.async { [weak self] in
                self?.loadSourceSync(source, continuation: continuation)
            }
        }
    }

    private func loadSourceSync(_ source: SourceInfo, continuation: CheckedContinuation<SourceLoadResult, Error>) {
        unloadSourceSync(id: source.id)

        guard let preloadURL = Bundle.main.url(forResource: "LxPreload", withExtension: "js"),
              let preload = try? String(contentsOf: preloadURL, encoding: .utf8) else {
            continuation.resume(throwing: EngineError.preloadMissing)
            return
        }

        let key = UUID().uuidString
        let context = JSContext()!
        let ctx = SourceContext(sourceId: source.id, key: key, context: context)
        contexts[source.id] = ctx

        context.exceptionHandler = { [weak self] _, exception in
            guard let self else { return }
            self.queue.async {
                let message = exception?.toString() ?? "未知 JS 异常"
                if let cont = ctx.initContinuation {
                    ctx.initContinuation = nil
                    ctx.initTimeoutWork?.cancel()
                    cont.resume(throwing: EngineError.scriptError(message))
                }
            }
        }

        injectNatives(into: context, ctx: ctx)

        context.evaluateScript(preload)
        if let exception = context.exception {
            contexts.removeValue(forKey: source.id)
            continuation.resume(throwing: EngineError.scriptError(exception.toString() ?? "preload 失败"))
            return
        }

        ctx.initContinuation = continuation
        let timeoutWork = DispatchWorkItem { [weak self] in
            guard let self else { return }
            if let cont = ctx.initContinuation {
                ctx.initContinuation = nil
                self.contexts.removeValue(forKey: source.id)
                cont.resume(throwing: EngineError.loadTimeout)
            }
        }
        ctx.initTimeoutWork = timeoutWork
        queue.asyncAfter(deadline: .now() + 15, execute: timeoutWork)

        // 1) 跑 lx_setup；2) 跑用户脚本。脚本执行中会调 lx.send('inited')，
        // init 事件经 __lx_native_call__ 回到本机，见 handleNativeCall。
        context.objectForKeyedSubscript("lx_setup")?.call(withArguments: [
            key, source.id, source.name, source.description, source.version,
            source.author, source.homepage ?? "", source.script,
        ])
        if context.exception != nil {
            failInit(ctx: ctx, error: EngineError.scriptError("lx_setup 失败"))
            return
        }
        context.evaluateScript(source.script)
        if let exception = context.exception {
            callIntoJS(ctx: ctx, action: "__run_error__", data: nil)
            failInit(ctx: ctx, error: EngineError.scriptError(exception.toString() ?? "脚本执行失败"))
            return
        }
    }

    private func failInit(ctx: SourceContext, error: Error) {
        if let cont = ctx.initContinuation {
            ctx.initContinuation = nil
            ctx.initTimeoutWork?.cancel()
            contexts.removeValue(forKey: ctx.sourceId)
            cont.resume(throwing: error)
        }
    }

    func unloadSource(id: String) {
        queue.async { [weak self] in self?.unloadSourceSync(id: id) }
    }

    private func unloadSourceSync(id: String) {
        guard let ctx = contexts.removeValue(forKey: id) else { return }
        if let cont = ctx.initContinuation {
            ctx.initContinuation = nil
            ctx.initTimeoutWork?.cancel()
            cont.resume(throwing: EngineError.sourceNotLoaded)
        }
        for (_, cont) in ctx.pendingHostRequests {
            cont.resume(throwing: EngineError.sourceNotLoaded)
        }
        ctx.pendingHostRequests.removeAll()
        for (_, work) in ctx.hostTimeoutWorks { work.cancel() }
        ctx.hostTimeoutWorks.removeAll()
        for (_, task) in ctx.pendingNativeRequests { task.cancel() }
        ctx.pendingNativeRequests.removeAll()
    }

    func isLoaded(id: String) -> Bool {
        queue.sync { contexts[id] != nil }
    }

    // MARK: - 宿主向脚本发请求（取链 / 歌词 / 封面）

    func getMusicURL(sourceId: String, song: Song, quality: Quality) async throws -> URL {
        let result = try await hostRequest(
            sourceId: sourceId, action: "musicUrl",
            info: ["type": song.platform.rawValue, "musicInfo": song.musicInfoDictionary()]
        )
        guard case .url(let url) = result else { throw EngineError.invalidResponse }
        return url
    }

    func getLyric(sourceId: String, song: Song) async throws -> LyricInfo {
        let result = try await hostRequest(
            sourceId: sourceId, action: "lyric",
            info: ["type": song.platform.rawValue, "musicInfo": song.musicInfoDictionary()]
        )
        guard case .lyric(let info) = result else { throw EngineError.invalidResponse }
        return info
    }

    func getPicURL(sourceId: String, song: Song) async throws -> URL {
        let result = try await hostRequest(
            sourceId: sourceId, action: "pic",
            info: ["type": song.platform.rawValue, "musicInfo": song.musicInfoDictionary()]
        )
        guard case .pic(let url) = result else { throw EngineError.invalidResponse }
        return url
    }

    private func hostRequest(sourceId: String, action: String, info: [String: Any]) async throws -> HostResult {
        try await withCheckedThrowingContinuation { continuation in
            queue.async { [weak self] in
                guard let self, let ctx = self.contexts[sourceId] else {
                    continuation.resume(throwing: EngineError.sourceNotLoaded)
                    return
                }
                guard ctx.declaredActions.contains(action) else {
                    continuation.resume(throwing: EngineError.actionNotSupported(action))
                    return
                }
                let requestKey = UUID().uuidString
                ctx.pendingHostRequests[requestKey] = continuation
                let timeoutWork = DispatchWorkItem { [weak self] in
                    guard let self else { return }
                    if let cont = ctx.pendingHostRequests.removeValue(forKey: requestKey) {
                        ctx.hostTimeoutWorks.removeValue(forKey: requestKey)
                        cont.resume(throwing: EngineError.requestTimeout)
                    }
                }
                ctx.hostTimeoutWorks[requestKey] = timeoutWork
                queue.asyncAfter(deadline: .now() + 20, execute: timeoutWork)
                self.callIntoJS(ctx: ctx, action: "request", data: [
                    "requestKey": requestKey,
                    "data": ["source": info["type"] as? String ?? "", "action": action, "info": info],
                ])
            }
        }
    }

    // MARK: - 原生桥接（JS -> Swift）

    private func injectNatives(into context: JSContext, ctx: SourceContext) {
        let sourceId = ctx.sourceId

        let nativeCall: @convention(block) (String, String, String) -> Void = { [weak self] key, action, data in
            self?.queue.async {
                self?.handleNativeCall(sourceId: sourceId, key: key, action: action, data: data)
            }
        }
        context.setObject(nativeCall, forKeyedSubscript: "__lx_native_call__" as NSString)

        let setTimeout: @convention(block) (Int, Int) -> Void = { [weak self] id, ms in
            guard let self else { return }
            self.queue.asyncAfter(deadline: .now() + .milliseconds(ms)) { [weak self] in
                guard let self, let ctx = self.contexts[sourceId] else { return }
                self.callIntoJS(ctx: ctx, action: "__set_timeout__", data: "\(id)")
            }
        }
        context.setObject(setTimeout, forKeyedSubscript: "__lx_native_call__set_timeout" as NSString)

        let str2b64: @convention(block) (String) -> String = { string in
            LxCrypto.base64Encode(Data(string.utf8))
        }
        context.setObject(str2b64, forKeyedSubscript: "__lx_native_call__utils_str2b64" as NSString)

        let b642buf: @convention(block) (String) -> String = { string in
            LxCrypto.base64ToByteArrayJSON(string) ?? "[]"
        }
        context.setObject(b642buf, forKeyedSubscript: "__lx_native_call__utils_b642buf" as NSString)

        let str2md5: @convention(block) (String) -> String = { string in
            LxCrypto.md5Hex(of: string)
        }
        context.setObject(str2md5, forKeyedSubscript: "__lx_native_call__utils_str2md5" as NSString)

        let aesEncrypt: @convention(block) (String, String, String, String) -> String = { b64data, b64key, b64iv, mode in
            guard let data = LxCrypto.base64Decode(b64data),
                  let key = LxCrypto.base64Decode(b64key) else { return "" }
            let iv = b64iv.isEmpty ? nil : LxCrypto.base64Decode(b64iv)
            let aesMode: LxCrypto.AESMode = (mode == "AES/CBC/PKCS7Padding") ? .cbc128PKCS7 : .ecb128NoPadding
            guard let encrypted = try? LxCrypto.aesEncrypt(data: data, key: key, iv: iv, mode: aesMode) else { return "" }
            return LxCrypto.base64Encode(encrypted)
        }
        context.setObject(aesEncrypt, forKeyedSubscript: "__lx_native_call__utils_aes_encrypt" as NSString)
    }

    /// 处理脚本经 __lx_native_call__ 发来的事件。
    private func handleNativeCall(sourceId: String, key: String, action: String, data: String) {
        guard let ctx = contexts[sourceId], ctx.key == key else { return }
        let json = parseJSON(data)

        switch action {
        case "init":
            guard let info = json as? [String: Any] else { return }
            if info["status"] as? Bool == true,
               let infoDict = info["info"] as? [String: Any],
               let sources = infoDict["sources"] as? [String: [String: Any]] {
                var platforms: [Platform] = []
                var qualitys: Set<Quality> = []
                var actions: Set<String> = []
                for (platformRaw, detail) in sources {
                    guard let platform = Platform(rawValue: platformRaw) else { continue }
                    platforms.append(platform)
                    if let qs = detail["qualitys"] as? [String] {
                        for q in qs { if let quality = Quality(rawValue: q) { qualitys.insert(quality) } }
                    }
                    if let acts = detail["actions"] as? [String] {
                        for a in acts { actions.insert(a) }
                    }
                }
                ctx.declaredPlatforms = platforms
                ctx.declaredQualitys = Array(qualitys)
                ctx.declaredActions = Array(actions)
                if let cont = ctx.initContinuation {
                    ctx.initContinuation = nil
                    ctx.initTimeoutWork?.cancel()
                    cont.resume(returning: SourceLoadResult(
                        platforms: platforms, qualitys: Array(qualitys), actions: Array(actions)
                    ))
                }
            } else {
                let message = (info["errorMessage"] as? String) ?? "未知错误"
                failInit(ctx: ctx, error: EngineError.initFailed(message))
            }

        case "showUpdateAlert":
            if let dict = json as? [String: Any] {
                let log = dict["log"] as? String ?? ""
                let updateUrl = dict["updateUrl"] as? String
                onUpdateAlert?(sourceId, log, updateUrl)
            }

        case "request":
            // 脚本要发网络请求：{ requestKey, url, options }，由宿主 URLSession 代理。
            guard let dict = json as? [String: Any],
                  let requestKey = dict["requestKey"] as? String,
                  let urlString = dict["url"] as? String,
                  let url = URL(string: urlString) else { return }
            let options = dict["options"] as? [String: Any] ?? [:]
            performScriptRequest(ctx: ctx, requestKey: requestKey, url: url, options: options)

        case "cancelRequest":
            if let requestKey = json as? String {
                ctx.pendingNativeRequests.removeValue(forKey: requestKey)?.cancel()
            }

        case "response":
            // 脚本对宿主取链请求的回应：{ requestKey, status, result?, errorMessage? }。
            guard let dict = json as? [String: Any],
                  let requestKey = dict["requestKey"] as? String,
                  let cont = ctx.pendingHostRequests.removeValue(forKey: requestKey) else { return }
            ctx.hostTimeoutWorks.removeValue(forKey: requestKey)?.cancel()
            if dict["status"] as? Bool == true,
               let result = dict["result"] as? [String: Any],
               let action = result["action"] as? String {
                switch action {
                case "musicUrl":
                    if let data = result["data"] as? [String: Any],
                       let urlString = data["url"] as? String,
                       let url = URL(string: urlString) {
                        cont.resume(returning: .url(url))
                    } else {
                        cont.resume(throwing: EngineError.invalidResponse)
                    }
                case "lyric":
                    if let data = result["data"] as? [String: Any],
                       let lyric = data["lyric"] as? String {
                        cont.resume(returning: .lyric(LyricInfo(
                            lyric: lyric,
                            tlyric: data["tlyric"] as? String,
                            rlyric: data["rlyric"] as? String
                        )))
                    } else {
                        cont.resume(throwing: EngineError.invalidResponse)
                    }
                case "pic":
                    if let urlString = result["data"] as? String,
                       let url = URL(string: urlString) {
                        cont.resume(returning: .pic(url))
                    } else {
                        cont.resume(throwing: EngineError.invalidResponse)
                    }
                default:
                    cont.resume(throwing: EngineError.invalidResponse)
                }
            } else {
                let message = (dict["errorMessage"] as? String) ?? "音源未返回结果"
                cont.resume(throwing: EngineError.requestFailed(message))
            }

        default:
            break
        }
    }

    // MARK: - 脚本网络请求代理

    private func performScriptRequest(ctx: SourceContext, requestKey: String, url: URL, options: [String: Any]) {
        var request = URLRequest(url: url)
        let method = (options["method"] as? String ?? "get").uppercased()
        request.httpMethod = method
        let timeoutMs = options["timeout"] as? Double ?? 15_000
        request.timeoutInterval = min(max(timeoutMs / 1000, 1), 60)
        if let headers = options["headers"] as? [String: String] {
            for (key, value) in headers { request.setValue(value, forHTTPHeaderField: key) }
        }
        if let body = options["body"] as? String {
            request.httpBody = Data(body.utf8)
        } else if let form = options["form"] as? [String: String] {
            let encoded = form.map { key, value in
                "\(key.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? key)=\(value.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? value)"
            }.joined(separator: "&")
            request.httpBody = Data(encoded.utf8)
            if request.value(forHTTPHeaderField: "Content-Type") == nil {
                request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
            }
        } else if let formData = options["formData"] as? [String: String] {
            let boundary = "LxWatchBoundary\(UUID().uuidString.replacingOccurrences(of: "-", with: ""))"
            var body = Data()
            for (key, value) in formData {
                body.append(Data("--\(boundary)\r\n".utf8))
                body.append(Data("Content-Disposition: form-data; name=\"\(key)\"\r\n\r\n".utf8))
                body.append(Data("\(value)\r\n".utf8))
            }
            body.append(Data("--\(boundary)--\r\n".utf8))
            request.httpBody = body
            request.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
        }

        let task = URLSession.shared.dataTask(with: request) { [weak self] data, response, error in
            guard let self else { return }
            self.queue.async {
                guard let ctx = self.contexts[ctx.sourceId] else { return }
                ctx.pendingNativeRequests.removeValue(forKey: requestKey)
                if let error {
                    self.callIntoJS(ctx: ctx, action: "response", data: [
                        "requestKey": requestKey,
                        "error": error.localizedDescription,
                    ])
                    return
                }
                let httpResponse = response as? HTTPURLResponse
                let bodyString = data.map { String(decoding: $0, as: UTF8.self) } ?? ""
                var headers: [String: String] = [:]
                httpResponse?.allHeaderFields.forEach { key, value in
                    headers["\(key)"] = "\(value)"
                }
                self.callIntoJS(ctx: ctx, action: "response", data: [
                    "requestKey": requestKey,
                    "response": [
                        "statusCode": httpResponse?.statusCode ?? 0,
                        "statusMessage": HTTPURLResponse.localizedString(forStatusCode: httpResponse?.statusCode ?? 0),
                        "headers": headers,
                        "body": bodyString,
                    ] as [String: Any],
                ])
            }
        }
        ctx.pendingNativeRequests[requestKey] = task
        task.resume()
    }

    // MARK: - 工具

    /// 宿主调 JS：__lx_native__(key, action, jsonString?)。必须在 engine 队列上调用。
    private func callIntoJS(ctx: SourceContext, action: String, data: Any?) {
        guard let lxNative = ctx.context.objectForKeyedSubscript("__lx_native__") else { return }
        if let data {
            guard let jsonData = try? JSONSerialization.data(withJSONObject: data, options: []),
                  let jsonString = String(data: jsonData, encoding: .utf8) else { return }
            _ = lxNative.call(withArguments: [ctx.key, action, jsonString])
        } else {
            _ = lxNative.call(withArguments: [ctx.key, action])
        }
    }

    private func parseJSON(_ string: String) -> Any? {
        guard let data = string.data(using: .utf8) else { return nil }
        return try? JSONSerialization.jsonObject(with: data, options: [])
    }
}
