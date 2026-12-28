import AppKit
import SwiftUI

struct LibraryTransferView: View {
    @Bindable var controller: AppController
    @State private var candidate: LibraryArchive?
    @State private var showConfirmation = false
    @State private var message: String?
    @State private var busy = false

    var body: some View {
        Form {
            Section("备份与迁移") {
                Text("备份包含全部历史、原始图片、富文本、收藏、分类及日常设置。可以用来迁移旧版或恢复本机资料。")
                    .font(.callout).foregroundStyle(.secondary)
                Button("导出完整备份…") { exportArchive() }
                Button("导入完整备份…") { chooseArchive() }
                    .disabled(controller.store.cloudEnabled || !controller.commerce.allowsPaidFeatures)
                if controller.store.cloudEnabled {
                    Text("导入会替换本机资料。请先关闭 iCloud 同步并重启，再执行导入。")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            Section("恢复与隐私") {
                Text("导入或切换同步空间前自动保留本机备份。失败时原资料可恢复；需要回退时，可选择对应的备份文件。")
                Button("打开导入前备份…") {
                    if let url = controller.store.libraryBackupDirectory {
                        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
                        NSWorkspace.shared.open(url)
                    }
                }
                Button("打开同步迁移备份…") {
                    if let url = controller.store.cloudEnvironmentBackupDirectory {
                        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
                        NSWorkspace.shared.open(url)
                    }
                }
                Text("备份未加密，可能包含敏感内容，请妥善保管。不包含记录或云同步许可、系统授权及登录项。文件记录仅保留原路径，不包含原文件。")
                    .font(.caption).foregroundStyle(.secondary)
                if let text = message ?? controller.store.libraryTransferNotice {
                    Text(text).font(.callout).textSelection(.enabled)
                }
            }
        }
        .formStyle(.grouped)
        .disabled(busy || !controller.store.ready)
        .alert("替换当前资料库？", isPresented: $showConfirmation, presenting: candidate) { archive in
            Button("取消", role: .cancel) { candidate = nil }
            Button("备份当前资料并导入", role: .destructive) { importArchive(archive) }
        } message: { archive in
            Text(L10n.fmt("将导入 %lld 条记录（含 %lld 张图片）和 %lld 个分类，并替换日常设置。当前资料会先自动备份。记录许可与云同步许可不变。", archive.clipCount, archive.imageCount, archive.boardCount))
        }
    }

    private func exportArchive() {
        let panel = NSSavePanel()
        panel.title = L10n.tr("导出小贴完整备份")
        panel.allowedContentTypes = [LibraryArchive.contentType]
        panel.nameFieldStringValue = L10n.tr("小贴备份-") + Date.now.formatted(.iso8601.year().month().day()) + "." + LibraryArchive.fileExtension
        guard panel.runModal() == .OK, let url = panel.url else { return }
        busy = true; defer { busy = false }
        let access = url.startAccessingSecurityScopedResource()
        defer { if access { url.stopAccessingSecurityScopedResource() } }
        do {
            let archive = try controller.store.libraryArchive()
            try archive.write(to: url)
            message = L10n.fmt("已导出 %lld 条记录和 %lld 个分类。备份未加密，请妥善保管。", archive.clipCount, archive.boardCount)
        } catch { message = error.localizedDescription }
    }

    private func chooseArchive() {
        guard controller.requirePaidFeature() else { return }
        let panel = NSOpenPanel()
        panel.title = L10n.tr("选择小贴完整备份")
        panel.allowedContentTypes = [LibraryArchive.contentType]
        panel.allowsMultipleSelection = false
        guard panel.runModal() == .OK, let url = panel.url else { return }
        busy = true; defer { busy = false }
        let access = url.startAccessingSecurityScopedResource()
        defer { if access { url.stopAccessingSecurityScopedResource() } }
        do { candidate = try LibraryArchive.read(from: url); showConfirmation = true }
        catch { message = error.localizedDescription }
    }

    private func importArchive(_ archive: LibraryArchive) {
        candidate = nil; busy = true; defer { busy = false }
        controller.prepareLibraryImport()
        do {
            _ = try controller.store.importLibrary(archive)
            controller.completeLibraryImport()
            message = controller.store.libraryTransferNotice
        } catch { controller.completeLibraryImport(); message = error.localizedDescription }
    }
}
