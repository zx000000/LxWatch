import SwiftUI
import UniformTypeIdentifiers

/// 音源导入页：粘贴链接，或从“文件”里选 .js。
struct SourceImportView: View {
    @EnvironmentObject var store: SourceStore
    @Environment(\.dismiss) private var dismiss

    @State private var urlText = ""
    @State private var showFileImporter = false
    @State private var isImporting = false
    @State private var errorMessage: String?
    @State private var successMessage: String?

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("粘贴洛雪音源链接（.js）", text: $urlText)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .keyboardType(.URL)
                    Button("导入") {
                        Task { await importFromURL() }
                    }
                    .disabled(urlText.trimmingCharacters(in: .whitespaces).isEmpty || isImporting)
                } header: {
                    Text("在线链接")
                } footer: {
                    Text("例如 GitHub 上公开的洛雪音源 raw 链接。导入后会自动校验脚本，失败不会入库。")
                }

                Section {
                    Button("从文件选择 .js") {
                        showFileImporter = true
                    }
                    .disabled(isImporting)
                } header: {
                    Text("本地文件")
                }

                if isImporting {
                    Section {
                        ProgressView("正在校验音源…")
                    }
                }
                if let errorMessage {
                    Section {
                        Text(errorMessage)
                            .foregroundStyle(.red)
                    }
                }
                if let successMessage {
                    Section {
                        Text(successMessage)
                            .foregroundStyle(.green)
                    }
                }

                Section {
                    Text("音源脚本来自第三方作者，质量参差不齐；建议从洛雪音乐官网或可信仓库获取。脚本在沙箱里运行，只能发网络请求、解析链接，不能读写你的文件。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } header: {
                    Text("提示")
                }
            }
            .navigationTitle("导入音源")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("完成") { dismiss() }
                }
            }
            .fileImporter(
                isPresented: $showFileImporter,
                allowedContentTypes: [UTType(filenameExtension: "js") ?? .text],
                allowsMultipleSelection: false
            ) { result in
                Task { await importFromFile(result) }
            }
        }
    }

    private func importFromURL() async {
        let text = urlText.trimmingCharacters(in: .whitespaces)
        guard let url = URL(string: text), url.scheme == "http" || url.scheme == "https" else {
            errorMessage = "链接格式不正确，请粘贴 http(s) 开头的 .js 链接"
            return
        }
        isImporting = true
        errorMessage = nil
        successMessage = nil
        do {
            let source = try await store.importFromURL(url)
            successMessage = "已导入「\(source.name)」并同步到手表"
            urlText = ""
        } catch {
            errorMessage = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        }
        isImporting = false
    }

    private func importFromFile(_ result: Result<[URL], Error>) async {
        guard case .success(let urls) = result, let url = urls.first else { return }
        isImporting = true
        errorMessage = nil
        successMessage = nil
        do {
            let needsAccess = url.startAccessingSecurityScopedResource()
            defer { if needsAccess { url.stopAccessingSecurityScopedResource() } }
            let data = try Data(contentsOf: url)
            let source = try await store.importFromData(data, filename: url.lastPathComponent)
            successMessage = "已导入「\(source.name)」并同步到手表"
        } catch {
            errorMessage = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        }
        isImporting = false
    }
}
