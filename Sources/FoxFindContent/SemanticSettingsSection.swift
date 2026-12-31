import SwiftUI
import FoxFindApp

struct SemanticSettingsSection: View {
    @ObservedObject var model: ContentSettings
    @ObservedObject var models: SemanticModels
    let rebuild: () -> Void
    let chooseFolder: () -> Void
    @State private var confirmClear = false
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Divider()
            Toggle(isOn: $model.semanticEnabled) {
                SettingsOptionLabel(model.text("本地语义搜索 · 实验功能", "Local semantic search · Experimental"), symbol: "sparkle.magnifyingglass",
                    note: model.text("用描述查找图片或文档，或从「更多操作」选择参考图找相似。仅搜索所选文件夹，文件和查询均不上传。", "Describe images or documents, or choose a reference image in More (…). Searches only selected folders. Files and queries stay on this Mac."))
            }
            if model.folders.isEmpty {
                Text(model.text("尚未添加内容文件夹，所以描述搜索和相似图片暂时没有结果。", "No content folders have been added, so description and similar-image searches have nothing to search."))
                    .font(.footnote)
                Button(model.text("添加要搜索的文件夹…", "Add a Folder to Search…"), action: chooseFolder)
            } else {
                Text(model.text("搜索范围：", "Search folders: ") + model.folders.map { URL(fileURLWithPath: $0).lastPathComponent }.joined(separator: "、"))
                    .font(.footnote).foregroundStyle(.secondary).textSelection(.enabled)
                if model.semanticPieces == 0 && model.semanticEnabled {
                    Text(model.text(model.paused ? "索引已暂停，请先继续内容索引。" : "正在等待首批内容就绪。建好一部分即可开始搜索。", model.paused ? "Indexing is paused. Resume Content Indexing first." : "Waiting for the first indexed batch. You can search as soon as part of it is ready."))
                        .font(.footnote)
                }
            }
            if !models.ready {
                Text(model.text("需下载约 865 MB 模型；首次索引后可离线使用。", "Requires a 865 MB model download. Works offline after initial indexing."))
                    .font(.footnote).foregroundStyle(.secondary)
                if models.downloading {
                    ProgressView(value:models.progress)
                    HStack { Text("\(Int(models.progress * 100))%").monospacedDigit(); Button(model.text("取消下载", "Cancel Download")) { models.cancel() } }
                } else { Button(model.text("下载本地模型", "Download Local Models")) { models.download() } }
            } else {
                HStack {
                    Image(systemName:model.semanticRunning ? "arrow.triangle.2.circlepath" : "sparkles")
                    Text(model.text("\(model.semanticFiles) 个文件 · \(model.semanticPieces) 个片段", "\(model.semanticFiles) files · \(model.semanticPieces) segments"))
                    Spacer()
                    if model.semanticRunning { ProgressView().controlSize(.small) }
                }.font(.footnote)
                if !model.semanticStatus.isEmpty { Text(model.semanticStatus).font(.caption).lineLimit(1).foregroundStyle(.secondary) }
                if model.semanticIncomplete > 0 {
                    Text(model.text("\(model.semanticIncomplete) 个文件等待续建或未完整处理。", "\(model.semanticIncomplete) files pending or partially processed."))
                        .font(.footnote).foregroundStyle(.secondary)
                }
                Button(model.text("重建语义索引…", "Rebuild Semantic Index…")) { confirmClear = true }
                    .confirmationDialog(model.text("只重建语义缓存，原文件和文字索引不受影响。", "Rebuild semantic cache. Source files and text index are kept."),isPresented:$confirmClear) {
                        Button(model.text("重建", "Rebuild"),action:rebuild)
                    }
            }
            DisclosureGroup(model.text("匹配页码与索引限制", "Page matches and indexing limits")) {
                VStack(alignment: .leading, spacing: 6) {
                    Text(model.text("PDF 结果标出「可能相关 · 第 N 页」时，可从「更多操作」查看对应页，或按 ⌘⇧Y。其他 PDF 结果按 ⌘⇧Y 查看识别文字。", "For a PDF labeled Possibly related · Page N, choose View Related Content in More (…) or press ⌘⇧Y to open that page. For other PDFs, ⌘⇧Y shows extracted text."))
                    Text(model.text("输入时让出资源，节能或温度较高时暂缓。暂停内容索引也会暂停语义索引。PDF 分页续建，最多 5000 页。其他文档沿用文字提取上限。相似结果不代表精确匹配。", "Yields while typing and waits during Low Power Mode or thermal pressure. Pausing content indexing also pauses semantic indexing. PDFs resume by page, up to 5,000 pages. Other documents keep the text extraction limits above. Similarity is not an exact match."))
                }.font(.footnote).foregroundStyle(.secondary).padding(.top, 4).fixedSize(horizontal: false, vertical: true)
            }.font(.system(size: 12))
            if !models.error.isEmpty { Text(models.error).font(.caption).foregroundStyle(.red).textSelection(.enabled) }
            if !model.semanticError.isEmpty { Text(model.semanticError).font(.caption).foregroundStyle(.red).textSelection(.enabled) }
        }
    }
}
