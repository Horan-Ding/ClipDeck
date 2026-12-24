import Foundation
import SwiftUI

@MainActor
final class MobileLibraryModel: ObservableObject {
    @Published private(set) var snapshot = MobileLibraryStore.Snapshot()
    @Published private(set) var isRefreshing = false
    @Published private(set) var cloudMessage: String?
    @Published var errorMessage: String?

    var cards: [DemoSnippet] { snapshot.cards }

    init() {
        do { try MobileLibraryStore.bootstrap(); snapshot = try MobileLibraryStore.read() }
        catch { snapshot.cards = []; errorMessage = error.localizedDescription }
    }

    func reload() {
        do { snapshot = try MobileLibraryStore.read() }
        catch { errorMessage = "无法读取现有资料库，原文件未改动。" }
    }

    @discardableResult
    func saveCard(existing: DemoSnippet?, title: String, text: String) -> Bool {
        do {
            var latest = try MobileLibraryStore.read()
            // Editing a downloaded record creates a local card; the Mac copy
            // and its cloud identity are never changed by this demonstration.
            let id = existing?.origin == .cloud ? UUID().uuidString : existing?.id ?? UUID().uuidString
            let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
            let fallback = text.split(whereSeparator: \.isNewline).first.map(String.init) ?? "文字卡片"
            let card = DemoSnippet(id: id, title: String((trimmed.isEmpty ? fallback : trimmed).prefix(80)),
                                   subtitle: "手机本地文字", symbol: "text.alignleft", tone: .apricot,
                                   text: text, origin: .local, updatedAt: Date())
            try MobileLibraryStore.upsert(card, in: &latest)
            try persist(latest)
            return true
        } catch { errorMessage = error.localizedDescription; return false }
    }

    func delete(_ card: DemoSnippet) {
        do {
            var latest = try MobileLibraryStore.read()
            MobileLibraryStore.remove(ids: [card.id], from: &latest)
            try persist(latest)
        } catch { errorMessage = error.localizedDescription }
    }

    func restoreDemoCards() {
        do {
            var latest = try MobileLibraryStore.read()
            for card in DemoSnippet.all.reversed() { try MobileLibraryStore.upsert(card, in: &latest) }
            try persist(latest)
        } catch { errorMessage = error.localizedDescription }
    }

    func clearAllLocalRecords() {
        do {
            var latest = try MobileLibraryStore.read()
            latest.cards = []
            latest.cloudEnabled = false
            latest.cloudToken = nil
            latest.cloudAccountHash = nil
            latest.cloudIdentity = nil
            latest.cloudLastSuccess = nil
            try persist(latest)
            cloudMessage = "手机记录已清空，下载已暂停；Mac 和 iCloud 中的记录没有改变。"
        } catch { errorMessage = error.localizedDescription }
    }

    func clearCloudCopies() {
        do {
            var latest = try MobileLibraryStore.read()
            latest.cards.removeAll { $0.origin == .cloud }
            latest.cloudEnabled = false
            latest.cloudToken = nil
            latest.cloudAccountHash = nil
            latest.cloudIdentity = nil
            latest.cloudLastSuccess = nil
            try persist(latest)
            cloudMessage = "云端下载副本已从手机清除，下载已暂停；Mac 和 iCloud 中的原记录没有改变。"
        } catch { errorMessage = error.localizedDescription }
    }

    func setCloudEnabled(_ enabled: Bool) {
        guard !enabled || MobileCloudReader.configuration != nil else {
            cloudMessage = MobileCloudError.notConfigured.errorDescription
            return
        }
        do {
            var latest = try MobileLibraryStore.read()
            latest.cloudEnabled = enabled
            try persist(latest)
            if enabled { Task { await refreshCloud() } }
            else { cloudMessage = "iCloud 下载已暂停，已下载的文字仍可使用。" }
        } catch { errorMessage = error.localizedDescription }
    }

    func refreshCloud() async {
        guard !isRefreshing else { return }
        do {
            let start = try MobileLibraryStore.read()
            guard start.cloudEnabled else { return }
            isRefreshing = true
            defer { isRefreshing = false }
            cloudMessage = "正在从私人 iCloud 下载文字…"
            let pull = try await MobileCloudReader.pull(snapshot: start)
            let latest = try MobileLibraryStore.read()
            // A clear/disable action during the request revokes this result.
            guard latest.cloudEnabled,
                  latest.cloudAccountHash == start.cloudAccountHash,
                  latest.cloudIdentity == start.cloudIdentity,
                  latest.cloudToken == start.cloudToken else { return }
            let merged = pull.applying(to: latest)
            try persist(merged)
            let count = merged.cards.filter { $0.origin == .cloud }.count
            var summary = "手机现有 \(count) 条 iCloud 文字记录。键盘和快捷指令下次读取时会更新。"
            if pull.skipped > 0 { summary += " 本次跳过 \(pull.skipped) 条非文字或过长记录。" }
            cloudMessage = summary
        } catch { cloudMessage = MobileCloudReader.message(for: error) }
    }

    private func persist(_ latest: MobileLibraryStore.Snapshot) throws {
        try MobileLibraryStore.save(latest)
        snapshot = latest
    }
}
