import AppKit
import CoreData
import CloudKit
import Observation

@MainActor @Observable
final class ClipStore {
    private(set) var clips: [Clip] = []
    private(set) var boards: [Pinboard] = []
    private(set) var ready = false
    private(set) var syncStatus = L10n.tr("正在打开资料库…")
    var errorMessage: String?
    private(set) var undoActionName: String?
    private(set) var redoActionName: String?
    private(set) var libraryTransferNotice: String?
    let isDemo: Bool
    let cloudConfigured: Bool
    private(set) var cloudEnabled: Bool
    @ObservationIgnored private let container: NSPersistentContainer
    @ObservationIgnored private var observers: [NSObjectProtocol] = []
    @ObservationIgnored private var syncJournal: CloudSyncJournal?
    @ObservationIgnored private var syncCoordinator: CloudSyncCoordinator?
    @ObservationIgnored private var closed = false
    @ObservationIgnored private var syncPanelVisible = false
    private(set) var pendingSyncCount = 0
    @ObservationIgnored var paidFeatureAccess: () -> Bool = { !CommerceController.applicationEnabled }
    private func requirePaidAccess() -> Bool {
        guard paidFeatureAccess() else { errorMessage = CommerceError.locked.localizedDescription; return false }
        return true
    }
    @ObservationIgnored private var objects: [String: NSManagedObject] = [:]
    @ObservationIgnored private var undoHistory: [StoreHistoryEntry] = []
    @ObservationIgnored private var redoHistory: [StoreHistoryEntry] = []

    init(inMemory: Bool = false, demo: Bool = false, directory: URL? = nil, syncDefaults: UserDefaults? = .standard,
         cloudOptions: CloudSyncOptions = .applicationDefaults()) {
        isDemo = demo
        let identifier = Bundle.main.object(forInfoDictionaryKey: "CloudKitContainerIdentifier") as? String ?? ""
        let identity = CloudSyncIdentity.application(zone: cloudOptions.zoneName)
        cloudConfigured = !inMemory && !demo && identity != nil && CloudSyncPreferences.isConfigured(identifier)
        cloudEnabled = cloudConfigured && CloudSyncPreferences(defaults: syncDefaults, identity: identity).enabled
        container = NSPersistentContainer(name: "ClipDeck", managedObjectModel: Self.model())
        let description = NSPersistentStoreDescription()
        var root: URL?
        if inMemory || demo { description.type = NSInMemoryStoreType }
        else {
            #if DIRECT_LICENSE_CANDIDATE
            let libraryDirectory = "ClipDeckLicensePreview"
            #else
            let libraryDirectory = "ClipDeck"
            #endif
            let folder = directory ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
                .appendingPathComponent(libraryDirectory, isDirectory: true)
            do {
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                if cloudOptions.migrateLegacy { _ = try LegacyCloudMigration(root: folder).prepare() }
                root = folder
                description.url = folder.appendingPathComponent("Clips.sqlite")
            } catch {
                errorMessage = L10n.fmt("无法备份或打开本地资料库：%@", error.localizedDescription)
                syncStatus = L10n.tr("资料库备份未完成，原资料已保留")
                return
            }
        }
        description.shouldMigrateStoreAutomatically = true
        description.shouldInferMappingModelAutomatically = true
        description.setOption(true as NSNumber, forKey: NSPersistentHistoryTrackingKey)
        description.setOption(true as NSNumber, forKey: NSPersistentStoreRemoteChangeNotificationPostOptionKey)
        container.persistentStoreDescriptions = [description]
        container.viewContext.automaticallyMergesChangesFromParent = true
        container.viewContext.mergePolicy = NSMergeByPropertyObjectTrumpMergePolicy
        container.loadPersistentStores { [weak self] _, error in
            Task { @MainActor in
                guard let self, !self.closed else { return }
                if let error {
                    self.errorMessage = L10n.fmt("资料库打开失败：%@", error.localizedDescription)
                    self.syncStatus = L10n.tr("资料库不可用")
                    return
                }
                do {
                    let journal = try CloudSyncJournal(context: self.container.viewContext)
                    self.syncJournal = journal
                    if self.cloudConfigured, let identity, let root {
                        do {
                            try journal.prepareIdentity(identity, legacy: .legacy()) { prior in
                                _ = try CloudIdentityBackup.create(coordinator: self.container.persistentStoreCoordinator, root: root, from: prior, to: identity, defaults: syncDefaults ?? .standard)
                            }
                        } catch {
                            self.cloudEnabled = false
                            self.ready = true
                            self.reload()
                            self.errorMessage = error.localizedDescription
                            self.syncStatus = L10n.tr("同步环境迁移未完成 · 本机资料保留")
                            return
                        }
                    }
                    try journal.seedUntrackedRecords()
                    try self.finishPendingLibrarySettings(defaults: syncDefaults ?? .standard)
                    self.ready = true
                    self.reload()
                    if demo { self.seedDemo(); self.clearHistory() }
                    if self.cloudEnabled, let root {
                        self.syncCoordinator = CloudSyncCoordinator(identifier: identifier, journal: journal, root: root, options: cloudOptions,
                            status: { [weak self] in self?.syncStatus = $0 }, changed: { [weak self] in self?.reload() })
                        self.syncCoordinator?.start()
                        if self.syncPanelVisible { self.syncCoordinator?.setVisible(true) }
                    } else {
                        self.syncStatus = L10n.tr(demo ? "演示资料 · 不读取剪贴板" : self.cloudConfigured ? "仅本机 · 未启用 iCloud 同步" : "仅本机 · iCloud 尚未配置")
                    }
                } catch {
                    self.errorMessage = L10n.fmt("同步队列打开失败：%@", error.localizedDescription)
                    self.syncStatus = L10n.tr("资料库不可用")
                }
            }
        }
        observers.append(NotificationCenter.default.addObserver(
            forName: .NSPersistentStoreRemoteChange, object: container.persistentStoreCoordinator, queue: .main
        ) { [weak self] _ in Task { @MainActor in self?.reload() } })
        observers.append(NotificationCenter.default.addObserver(
            forName: NSManagedObjectContext.didMergeChangesObjectIDsNotification,
            object: container.viewContext, queue: .main
        ) { [weak self] _ in Task { @MainActor in self?.reload() } })
    }

    @discardableResult func synchronizeNow(fetch: Bool = true) async -> Bool {
        await syncCoordinator?.synchronize(fetch: fetch) ?? false
    }

    func requestSync() { Task { [weak self] in _ = await self?.synchronizeNow() } }
    func setSyncPanelVisible(_ value: Bool) { syncPanelVisible = value; syncCoordinator?.setVisible(value) }

    /// End an owned store session before its temporary backing directory is removed.
    func close() throws {
        if container.viewContext.hasChanges {
            try syncJournal?.prepareUserChanges()
            try container.viewContext.save()
        }
        closed = true
        ready = false
        syncCoordinator?.stop(); syncCoordinator = nil; syncJournal = nil
        observers.forEach(NotificationCenter.default.removeObserver)
        observers.removeAll()
        container.viewContext.reset()
        for store in container.persistentStoreCoordinator.persistentStores {
            try container.persistentStoreCoordinator.remove(store)
        }
        objects.removeAll(); clips.removeAll(); boards.removeAll(); clearHistory()
    }

    func reload() {
        guard ready else { return }
        do {
            pendingSyncCount = try syncJournal?.pendingKeys().count ?? 0
            let request = NSFetchRequest<NSManagedObject>(entityName: "StoredClip")
            request.sortDescriptors = [NSSortDescriptor(key: "lastCopiedAt", ascending: false)]
            let fetched = try container.viewContext.fetch(request)
            objects = [:]
            let loaded: [Clip] = fetched.compactMap { object in
                let id = object.value(forKey: "id") as? String ?? ""
                objects[id] = object
                let fingerprint = object.value(forKey: "fingerprint") as? String ?? ""
                guard !id.isEmpty else { return nil }
                return Clip(
                    id: id, fingerprint: fingerprint,
                    kind: ClipKind(rawValue: object.value(forKey: "kind") as? String ?? "text") ?? .text,
                    text: object.value(forKey: "text") as? String ?? "",
                    thumbnail: object.value(forKey: "thumbnail") as? Data,
                    sourceName: object.value(forKey: "sourceName") as? String ?? "",
                    sourceBundleID: object.value(forKey: "sourceBundleID") as? String ?? "",
                    createdAt: object.value(forKey: "createdAt") as? Date ?? .distantPast,
                    lastCopiedAt: object.value(forKey: "lastCopiedAt") as? Date ?? .distantPast,
                    byteCount: object.value(forKey: "byteCount") as? Int ?? 0,
                    imageWidth: object.value(forKey: "imageWidth") as? Int ?? 0,
                    imageHeight: object.value(forKey: "imageHeight") as? Int ?? 0,
                    pinned: object.value(forKey: "pinned") as? Bool ?? false,
                    boardIDs: Set((object.value(forKey: "boardIDs") as? String ?? "").split(separator: ",").map(String.init)),
                    label: object.value(forKey: "label") as? String ?? "",
                    boardOrder: (object.value(forKey: "boardOrder") as? Data).flatMap { try? JSONDecoder().decode([String: Int].self, from: $0) } ?? [:],
                    deviceName: object.value(forKey: "deviceName") as? String ?? "",
                    recognizedText: object.value(forKey: "recognizedText") as? String ?? "",
                    recognitionState: object.value(forKey: "recognitionState") as? String ?? "",
                    textRegions: (object.value(forKey: "textRegions") as? Data).flatMap { try? JSONDecoder().decode([ImageTextRegion].self, from: $0) } ?? [],
                    manual: object.value(forKey: "manual") as? Bool ?? false
                )
            }
            clips = Self.foldDuplicates(loaded)
            let boardRequest = NSFetchRequest<NSManagedObject>(entityName: "StoredBoard")
            boardRequest.sortDescriptors = [NSSortDescriptor(key: "sortIndex", ascending: true), NSSortDescriptor(key: "createdAt", ascending: true)]
            boards = try container.viewContext.fetch(boardRequest).map { object in
                Pinboard(id: object.value(forKey: "id") as? String ?? "",
                         name: object.value(forKey: "name") as? String ?? "",
                         colorIndex: object.value(forKey: "colorIndex") as? Int ?? 0,
                         createdAt: object.value(forKey: "createdAt") as? Date ?? .distantPast)
            }
        } catch { errorMessage = L10n.fmt("读取失败：%@", error.localizedDescription) }
    }

    @discardableResult
    func insert(_ capture: CapturedClip, at date: Date = .now, userInitiated: Bool = false, label: String = "") -> String? {
        guard ready, paidFeatureAccess() else {
            if userInitiated { _ = requirePaidAccess() }
            return nil
        }
        let fingerprint = capture.payload.fingerprint
        if !userInitiated, let existing = clips.first(where: { !$0.manual && $0.fingerprint == fingerprint }), let object = objects[existing.id] {
            object.setValue(date, forKey: "lastCopiedAt")
            return save(undoAction: userInitiated ? L10n.tr("新建内容") : nil) ? existing.id : nil
        }
        do {
            let payload = try JSONEncoder().encode(capture.payload)
            let object = NSEntityDescription.insertNewObject(forEntityName: "StoredClip", into: container.viewContext)
            let id = UUID().uuidString
            let values: [String: Any] = [
                "id": id, "fingerprint": fingerprint, "kind": capture.kind.rawValue, "text": String(capture.text.prefix(200_000)),
                "payload": payload, "sourceName": capture.sourceName, "sourceBundleID": capture.sourceBundleID,
                "createdAt": date, "lastCopiedAt": date, "byteCount": capture.payload.byteCount,
                "imageWidth": capture.imageWidth, "imageHeight": capture.imageHeight, "pinned": false, "boardIDs": "",
                "deviceName": Host.current().localizedName ?? L10n.tr("这台 Mac"), "label": String(label.prefix(120)), "manual": userInitiated
            ]
            object.setValuesForKeys(values)
            object.setValue(capture.thumbnail, forKey: "thumbnail")
            return save(undoAction: userInitiated ? L10n.tr("新建内容") : nil) ? id : nil
        } catch { errorMessage = L10n.fmt("保存失败：%@", error.localizedDescription); return nil }
    }

    /// Reusing a saved card updates recency without recreating it or changing its contents.
    @discardableResult func markCopied(_ clips: [Clip], at date: Date = .now) -> Bool {
        guard ready, !clips.isEmpty else { return false }
        // Older batch assignments can share a board rank or lack one. Freeze their
        // current visible order before recency changes, so only history moves.
        let boardIDs = Set(clips.flatMap { clip in
            matchingObjects(clip).flatMap { object in
                (object.value(forKey: "boardIDs") as? String ?? "").split(separator: ",").map(String.init)
            }
        })
        for boardID in boardIDs {
            let ordered = orderedClips(in: boardID)
            let ranks = ordered.compactMap { $0.boardOrder[boardID] }
            if ranks.count != ordered.count || Set(ranks).count != ordered.count {
                for (index, item) in ordered.enumerated() {
                    for object in matchingObjects(item) {
                        var order = (object.value(forKey: "boardOrder") as? Data)
                            .flatMap { try? JSONDecoder().decode([String: Int].self, from: $0) } ?? item.boardOrder
                        order[boardID] = index
                        if let data = try? JSONEncoder().encode(order) { object.setValue(data, forKey: "boardOrder") }
                    }
                }
            }
        }
        let latest = self.clips.map(\.lastCopiedAt).max() ?? .distantPast
        let start = max(date, latest.addingTimeInterval(0.000001))
        var changed = false
        // Assign distinct times so a batch retains its clipboard order at the front.
        for (offset, clip) in clips.reversed().enumerated() {
            let time = start.addingTimeInterval(Double(offset) * 0.000001)
            for object in matchingObjects(clip) where !object.isDeleted {
                // Keep the selected canonical ID when duplicate records are folded.
                let copiedAt = object.value(forKey: "id") as? String == clip.id ? time : time.addingTimeInterval(-0.000001)
                object.setValue(copiedAt, forKey: "lastCopiedAt")
                changed = true
            }
        }
        return changed && save()
    }

    func payload(for clip: Clip) -> PastePayload? {
        guard let data = objects[clip.id]?.value(forKey: "payload") as? Data else { return nil }
        do { return try JSONDecoder().decode(PastePayload.self, from: data) }
        catch { errorMessage = L10n.fmt("内容读取失败：%@", error.localizedDescription); return nil }
    }

    func togglePin(_ clip: Clip) {
        setPinned([clip], pinned: !clip.pinned)
    }

    func setPinned(_ clips: [Clip], pinned: Bool) {
        guard requirePaidAccess() else { return }
        for clip in clips { for object in matchingObjects(clip) { object.setValue(pinned, forKey: "pinned") } }
        save(undoAction: L10n.tr(pinned ? "收藏内容" : "取消收藏"))
    }

    func toggleBoard(_ clip: Clip, boardID: String) {
        setBoard([clip], boardID: boardID, included: !clip.boardIDs.contains(boardID))
    }

    func setBoard(_ clips: [Clip], boardID: String, included: Bool) {
        guard requirePaidAccess() else { return }
        guard boards.contains(where: { $0.id == boardID }) else { return }
        for clip in clips {
            var ids = clip.boardIDs
            var order = clip.boardOrder
            if included && !ids.contains(boardID) {
                order[boardID] = (self.clips.compactMap { $0.boardOrder[boardID] }.max() ?? -1) + 1
            }
            if included { ids = [boardID] } else { ids.remove(boardID) }
            for object in matchingObjects(clip) {
                object.setValue(ids.sorted().joined(separator: ","), forKey: "boardIDs")
                object.setValue(try? JSONEncoder().encode(order), forKey: "boardOrder")
            }
        }
        save(undoAction: L10n.tr(included ? "加入分类" : "移出分类"))
    }

    @discardableResult
    func addBoard(name: String) -> String? {
        guard requirePaidAccess() else { return nil }
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard ready, !trimmed.isEmpty else { return nil }
        let object = NSEntityDescription.insertNewObject(forEntityName: "StoredBoard", into: container.viewContext)
        let id = UUID().uuidString
        object.setValuesForKeys(["id": id, "name": String(trimmed.prefix(40)), "colorIndex": boards.count % 6,
                                "createdAt": Date.now, "sortIndex": boards.count])
        return save(undoAction: L10n.tr("新建分类")) ? id : nil
    }

    func updateBoard(_ board: Pinboard, name: String? = nil, colorIndex: Int? = nil) {
        guard requirePaidAccess() else { return }
        do {
            let request = NSFetchRequest<NSManagedObject>(entityName: "StoredBoard")
            request.predicate = NSPredicate(format: "id == %@", board.id)
            for object in try container.viewContext.fetch(request) {
                if let name {
                    let value = name.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !value.isEmpty else { return }
                    object.setValue(String(value.prefix(40)), forKey: "name")
                }
                if let colorIndex { object.setValue(max(0, min(5, colorIndex)), forKey: "colorIndex") }
            }
            save(undoAction: L10n.tr(name != nil ? "重命名分类" : "更改分类颜色"))
        } catch { errorMessage = error.localizedDescription }
    }

    func moveBoard(_ id: String, before target: String) {
        guard requirePaidAccess() else { return }
        guard id != target, let sourceIndex = boards.firstIndex(where: { $0.id == id }),
              boards.contains(where: { $0.id == target }) else { return }
        var ids = boards.map(\.id)
        ids.remove(at: sourceIndex)
        guard let targetIndex = ids.firstIndex(of: target) else { return }
        ids.insert(id, at: targetIndex)
        saveBoardOrder(ids)
    }

    func moveBoard(_ board: Pinboard, direction: Int) {
        guard requirePaidAccess() else { return }
        guard let index = boards.firstIndex(where: { $0.id == board.id }) else { return }
        let next = index + direction
        guard boards.indices.contains(next) else { return }
        var ids = boards.map(\.id)
        ids.swapAt(index, next)
        saveBoardOrder(ids)
    }

    private func saveBoardOrder(_ ids: [String]) {
        do {
            let request = NSFetchRequest<NSManagedObject>(entityName: "StoredBoard")
            let fetched = try container.viewContext.fetch(request)
            for (index, id) in ids.enumerated() {
                fetched.first { $0.value(forKey: "id") as? String == id }?.setValue(index, forKey: "sortIndex")
            }
            save(undoAction: L10n.tr("调整分类顺序"))
        } catch { errorMessage = error.localizedDescription }
    }

    func delete(_ clip: Clip) {
        delete([clip])
    }

    func delete(_ clips: [Clip]) {
        // Delete all duplicate records so a hidden copy cannot reappear after deletion.
        let hashes = Set(clips.filter { !$0.manual }.map(\.fingerprint))
        let ids = Set(clips.map(\.id))
        for object in objects.values where ids.contains(object.value(forKey: "id") as? String ?? "") ||
            (!(object.value(forKey: "manual") as? Bool ?? false) && hashes.contains(object.value(forKey: "fingerprint") as? String ?? "")) {
            container.viewContext.delete(object)
        }
        save(undoAction: L10n.tr("删除内容"))
    }

    func removeBoard(_ board: Pinboard, includingContents: Bool = false) {
        do {
            let request = NSFetchRequest<NSManagedObject>(entityName: "StoredBoard")
            request.predicate = NSPredicate(format: "id == %@", board.id)
            try container.viewContext.fetch(request).forEach(container.viewContext.delete)
            if includingContents {
                let ids = Set(clips.filter { $0.boardIDs.contains(board.id) }.map(\.id))
                for (id, object) in objects where ids.contains(id) { container.viewContext.delete(object) }
            }
            for object in objects.values where !object.isDeleted {
                var ids = Set((object.value(forKey: "boardIDs") as? String ?? "").split(separator: ",").map(String.init))
                if ids.remove(board.id) != nil { object.setValue(ids.sorted().joined(separator: ","), forKey: "boardIDs") }
            }
            save(undoAction: L10n.tr("删除分类"))
        } catch { errorMessage = error.localizedDescription }
    }

    /// Privacy deletion bypasses undo and includes records hidden by duplicate folding.
    @discardableResult func eraseLibrary() -> Bool {
        guard ready else { errorMessage = L10n.tr("资料库尚未就绪，请稍后重试。"); return false }
        do {
            for entity in ["StoredClip", "StoredBoard"] {
                let request = NSFetchRequest<NSManagedObject>(entityName: entity)
                for object in try container.viewContext.fetch(request) { container.viewContext.delete(object) }
            }
            if cloudEnabled { try syncJournal?.setControl("privacyEraseAt", JSONEncoder().encode(Date.now)) }
            try syncJournal?.prepareUserChanges()
            try container.viewContext.save()
            syncCoordinator?.localChangesCommitted()
            clearHistory()
            reload()
            for backups in [libraryBackupDirectory, cloudEnvironmentBackupDirectory].compactMap({ $0 }) where FileManager.default.fileExists(atPath: backups.path) {
                do { try FileManager.default.removeItem(at: backups) }
                catch {
                    errorMessage = L10n.tr("当前记录已删除，但自动备份未能清除。请在备份设置中打开相应目录并手动删除。")
                    return false
                }
            }
            return true
        } catch {
            container.viewContext.rollback(); reload()
            errorMessage = L10n.fmt("全部删除失败：%@", error.localizedDescription)
            return false
        }
    }

    func purge(olderThan cutoff: Date) {
        for object in objects.values {
            let pinned = object.value(forKey: "pinned") as? Bool ?? false
            let boards = object.value(forKey: "boardIDs") as? String ?? ""
            let last = object.value(forKey: "lastCopiedAt") as? Date ?? .distantPast
            if !pinned && boards.isEmpty && last < cutoff { container.viewContext.delete(object) }
        }
        save()
    }

    private func matchingObjects(_ clip: Clip) -> [NSManagedObject] {
        objects.values.filter {
            if clip.manual { return $0.value(forKey: "id") as? String == clip.id }
            return !($0.value(forKey: "manual") as? Bool ?? false) && $0.value(forKey: "fingerprint") as? String == clip.fingerprint
        }
    }

    static func foldDuplicates(_ records: [Clip]) -> [Clip] {
        // Two offline devices can create different IDs for the same content. Preserve both
        // devices' pinboard metadata on the visible card, and keep the newest copy first.
        let sorted = records.sorted {
            $0.lastCopiedAt == $1.lastCopiedAt ? $0.id < $1.id : $0.lastCopiedAt > $1.lastCopiedAt
        }
        var result: [Clip] = []
        var indices: [String: Int] = [:]
        for clip in sorted {
            let key = clip.manual ? "manual:" + clip.id : "captured:" + clip.fingerprint
            if let index = indices[key] {
                result[index].pinned = result[index].pinned || clip.pinned
                result[index].boardIDs.formUnion(clip.boardIDs)
            } else {
                indices[key] = result.count
                result.append(clip)
            }
        }
        return result
    }

    @discardableResult private func save(undoAction: String? = nil) -> Bool {
        do {
            let history = undoAction.map { StoreHistoryEntry.capture(container.viewContext, name: $0) }
            try syncJournal?.prepareUserChanges()
            try container.viewContext.save()
            syncCoordinator?.localChangesCommitted()
            if let history, !history.changes.isEmpty {
                redoHistory.removeAll()
                if history.byteCount <= 128 * 1_024 * 1_024 { undoHistory.append(history) }
                else { undoHistory.removeAll() }
                while undoHistory.count > 50 || undoHistory.reduce(0, { $0 + $1.byteCount }) > 128 * 1_024 * 1_024 {
                    undoHistory.removeFirst()
                }
                updateHistoryNames()
            }
            reload()
            return true
        } catch {
            container.viewContext.rollback()
            errorMessage = L10n.fmt("保存失败：%@", error.localizedDescription)
            reload()
            return false
        }
    }

    func clearHistory() {
        undoHistory.removeAll(); redoHistory.removeAll(); updateHistoryNames()
    }

    private func updateHistoryNames() {
        undoActionName = undoHistory.last?.name
        redoActionName = redoHistory.last?.name
    }

    @discardableResult func undo() -> Bool {
        guard paidFeatureAccess() || [L10n.tr("删除内容"), L10n.tr("删除分类")].contains(undoHistory.last?.name ?? "") else { _ = requirePaidAccess(); return false }
        guard let entry = undoHistory.last, applyHistory(entry, undoing: true) else { return false }
        undoHistory.removeLast(); redoHistory.append(entry); updateHistoryNames()
        return true
    }

    @discardableResult func redo() -> Bool {
        guard paidFeatureAccess() || [L10n.tr("删除内容"), L10n.tr("删除分类")].contains(redoHistory.last?.name ?? "") else { _ = requirePaidAccess(); return false }
        guard let entry = redoHistory.last, applyHistory(entry, undoing: false) else { return false }
        redoHistory.removeLast(); undoHistory.append(entry); updateHistoryNames()
        return true
    }

    private func applyHistory(_ entry: StoreHistoryEntry, undoing: Bool) -> Bool {
        do {
            for change in entry.changes {
                let request = NSFetchRequest<NSManagedObject>(entityName: change.entity)
                request.predicate = NSPredicate(format: "id == %@", change.id)
                let existing = try container.viewContext.fetch(request).first
                let values = undoing ? change.before : change.after
                if let values {
                    guard existing != nil || change.complete else {
                        throw NSError(domain: "ClipDeck", code: 1, userInfo: [NSLocalizedDescriptionKey: L10n.tr("内容已在其他位置删除，无法撤销这次修改。")])
                    }
                    let object = existing ?? NSEntityDescription.insertNewObject(forEntityName: change.entity, into: container.viewContext)
                    object.setValuesForKeys(values)
                } else if let existing { container.viewContext.delete(existing) }
            }
            return save()
        } catch {
            container.viewContext.rollback(); reload()
            errorMessage = error.localizedDescription
            return false
        }
    }

    @discardableResult func rename(_ clip: Clip, label: String) -> Bool {
        guard requirePaidAccess() else { return false }
        objects[clip.id]?.setValue(String(label.trimmingCharacters(in: .whitespacesAndNewlines).prefix(120)), forKey: "label")
        return save(undoAction: L10n.tr("重命名内容"))
    }

    @discardableResult func replace(_ clip: Clip, with capture: CapturedClip, label: String? = nil) -> Bool {
        guard requirePaidAccess() else { return false }
        guard let object = objects[clip.id] else { return false }
        do {
            object.setValuesForKeys(["fingerprint": capture.payload.fingerprint, "kind": capture.kind.rawValue,
                                    "text": String(capture.text.prefix(200_000)), "payload": try JSONEncoder().encode(capture.payload),
                                    "byteCount": capture.payload.byteCount, "imageWidth": capture.imageWidth,
                                    "imageHeight": capture.imageHeight, "recognizedText": "", "recognitionState": "", "manual": true])
            object.setValue(capture.thumbnail, forKey: "thumbnail")
            if let label { object.setValue(String(label.prefix(120)), forKey: "label") }
            object.setValue(nil, forKey: "textRegions")
            return save(undoAction: L10n.tr("编辑内容"))
        } catch { errorMessage = error.localizedDescription; return false }
    }

    func orderedClips(in boardID: String) -> [Clip] {
        clips.filter { $0.boardIDs.contains(boardID) }.sorted {
            let left = $0.boardOrder[boardID] ?? Int.max
            let right = $1.boardOrder[boardID] ?? Int.max
            return left == right ? $0.lastCopiedAt > $1.lastCopiedAt : left < right
        }
    }

    func moveClips(_ ids: [String], before target: String, in boardID: String) {
        guard requirePaidAccess() else { return }
        let ordered = orderedClips(in: boardID)
        let selected = ordered.filter { ids.contains($0.id) }
        guard !selected.isEmpty, !ids.contains(target) else { return }
        var result = ordered.filter { !ids.contains($0.id) }
        guard let index = result.firstIndex(where: { $0.id == target }) else { return }
        result.insert(contentsOf: selected, at: index)
        for (index, clip) in result.enumerated() {
            var order = clip.boardOrder; order[boardID] = index
            objects[clip.id]?.setValue(try? JSONEncoder().encode(order), forKey: "boardOrder")
        }
        save(undoAction: L10n.tr("调整内容顺序"))
    }

    func setRecognizedText(_ clipID: String, fingerprint: String, result: [ImageTextRegion]?) {
        guard paidFeatureAccess() else { return }
        guard let object = objects[clipID], object.value(forKey: "fingerprint") as? String == fingerprint else { return }
        object.setValue(String((result?.map(\.text).joined(separator: "\n") ?? "").prefix(200_000)), forKey: "recognizedText")
        object.setValue(result == nil ? "failed" : "done", forKey: "recognitionState")
        object.setValue(result.flatMap { try? JSONEncoder().encode($0) }, forKey: "textRegions")
        save()
    }

    nonisolated static func model(includeSyncMetadata: Bool = true) -> NSManagedObjectModel {
        func attribute(_ name: String, _ type: NSAttributeType, default value: Any? = nil, external: Bool = false) -> NSAttributeDescription {
            let attribute = NSAttributeDescription()
            attribute.name = name
            attribute.attributeType = type
            attribute.isOptional = true
            attribute.defaultValue = value
            attribute.allowsExternalBinaryDataStorage = external
            return attribute
        }
        let clip = NSEntityDescription()
        clip.name = "StoredClip"
        clip.managedObjectClassName = "NSManagedObject"
        clip.properties = [
            attribute("id", .stringAttributeType, default: ""),
            attribute("fingerprint", .stringAttributeType, default: ""),
            attribute("kind", .stringAttributeType, default: "text"),
            attribute("text", .stringAttributeType, default: ""),
            attribute("sourceName", .stringAttributeType, default: ""),
            attribute("sourceBundleID", .stringAttributeType, default: ""),
            attribute("label", .stringAttributeType, default: ""),
            attribute("deviceName", .stringAttributeType, default: ""),
            attribute("recognizedText", .stringAttributeType, default: ""),
            attribute("recognitionState", .stringAttributeType, default: ""),
            attribute("manual", .booleanAttributeType, default: false),
            attribute("boardOrder", .binaryDataAttributeType),
            attribute("textRegions", .binaryDataAttributeType, external: true),
            attribute("boardIDs", .stringAttributeType, default: ""),
            attribute("createdAt", .dateAttributeType), attribute("lastCopiedAt", .dateAttributeType),
            attribute("pinned", .booleanAttributeType, default: false),
            attribute("byteCount", .integer64AttributeType, default: 0),
            attribute("imageWidth", .integer64AttributeType, default: 0),
            attribute("imageHeight", .integer64AttributeType, default: 0),
            attribute("payload", .binaryDataAttributeType, external: true),
            attribute("thumbnail", .binaryDataAttributeType, external: true)
        ]
        let board = NSEntityDescription()
        board.name = "StoredBoard"
        board.managedObjectClassName = "NSManagedObject"
        board.properties = [attribute("id", .stringAttributeType, default: ""),
                            attribute("name", .stringAttributeType, default: ""),
                            attribute("colorIndex", .integer64AttributeType, default: 0),
                            attribute("sortIndex", .integer64AttributeType, default: 0),
                            attribute("createdAt", .dateAttributeType)]
        let model = NSManagedObjectModel()
        model.entities = [clip, board]
        if includeSyncMetadata {
            let metadata = NSEntityDescription()
            metadata.name = "SyncMetadata"; metadata.managedObjectClassName = "NSManagedObject"
            metadata.properties = [attribute("id", .stringAttributeType, default: ""), attribute("document", .binaryDataAttributeType),
                                   attribute("pending", .booleanAttributeType, default: true), attribute("systemFields", .binaryDataAttributeType)]
            metadata.uniquenessConstraints = [["id"]]
            let control = NSEntityDescription()
            control.name = "SyncControl"; control.managedObjectClassName = "NSManagedObject"
            control.properties = [attribute("id", .stringAttributeType, default: ""), attribute("value", .binaryDataAttributeType)]
            control.uniquenessConstraints = [["id"]]
            model.entities += [metadata, control]
        }
        return model
    }
}

struct LibraryImportReceipt {
    var backupURL: URL
    var clipCount: Int
    var boardCount: Int
}

// Kept beside ClipStore so the transfer shares its context and atomic journal transaction.
extension ClipStore {
    private struct PendingLibrarySettings: Codable {
        var settings: [String: LibraryValue]
        var backupFileName: String
    }
    private static let pendingSettingsKey = "libraryImport.pendingSettings.v1"

    func libraryArchive(defaults: UserDefaults = .standard) throws -> LibraryArchive {
        guard ready, !closed else { throw LibraryTransferError.unavailable }
        return try LibraryArchive.capture(container.viewContext, defaults: defaults)
    }

    var libraryBackupDirectory: URL? {
        container.persistentStoreCoordinator.persistentStores.first?.url?.deletingLastPathComponent()
            .appendingPathComponent("MigrationBackups", isDirectory: true)
    }
    var cloudEnvironmentBackupDirectory: URL? {
        container.persistentStoreCoordinator.persistentStores.first?.url?.deletingLastPathComponent()
            .appendingPathComponent("CloudEnvironmentBackups", isDirectory: true)
    }

    /// Content and the durable preference handoff commit together. The source is never modified.
    func importLibrary(_ archive: LibraryArchive, defaults: UserDefaults = .standard, backupDirectory: URL? = nil,
                       checkpoint: ((String) throws -> Void)? = nil) throws -> LibraryImportReceipt {
        guard paidFeatureAccess() else { throw CommerceError.locked }
        guard ready, !closed else { throw LibraryTransferError.unavailable }
        guard !cloudEnabled else { throw LibraryTransferError.cloudActive }
        let archive = try archive.validated()
        try finishPendingLibrarySettings(defaults: defaults)
        guard let directory = backupDirectory ?? libraryBackupDirectory else { throw LibraryTransferError.backupFailed }
        let backup = try libraryArchive(defaults: defaults)
        let backupURL = directory.appendingPathComponent("BeforeImport-" + UUID().uuidString + "." + LibraryArchive.fileExtension)
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            try backup.write(to: backupURL)
            guard try LibraryArchive.read(from: backupURL) == backup else { throw LibraryTransferError.backupFailed }
        } catch { throw LibraryTransferError.backupFailed }

        do {
            let context = container.viewContext
            for entity in ["StoredClip", "StoredBoard"] {
                let wanted = Dictionary(uniqueKeysWithValues: archive.records.filter { $0.entity == entity }.map { ($0.id, $0) })
                let existing = try context.fetch(NSFetchRequest<NSManagedObject>(entityName: entity))
                var byID: [String: NSManagedObject] = [:]
                for object in existing {
                    let id = object.value(forKey: "id") as? String ?? ""
                    guard wanted[id] != nil, byID[id] == nil else { context.delete(object); continue }
                    byID[id] = object
                }
                for record in wanted.values {
                    let object = byID[record.id] ?? NSEntityDescription.insertNewObject(forEntityName: entity, into: context)
                    for (key, value) in record.values { object.setValue(value.object, forKey: key) }
                }
            }
            let pending = PendingLibrarySettings(settings: archive.settings, backupFileName: backupURL.lastPathComponent)
            try syncJournal?.setControl(Self.pendingSettingsKey, JSONEncoder().encode(pending))
            try syncJournal?.prepareUserChanges()
            try checkpoint?("beforeCommit")
            try context.save()
        } catch {
            container.viewContext.rollback(); reload()
            throw error
        }
        // A crash here leaves the handoff in SQLite; startup completes it before the library is ready.
        clearHistory(); reload()
        do {
            try checkpoint?("afterCommit")
            try finishPendingLibrarySettings(defaults: defaults)
        } catch {
            libraryTransferNotice = LibraryTransferError.settingsPending.localizedDescription
            throw LibraryTransferError.settingsPending
        }
        libraryTransferNotice = L10n.fmt("已导入 %lld 条记录、%lld 个分类；导入前备份已保留。", archive.clipCount, archive.boardCount)
        return LibraryImportReceipt(backupURL: backupURL, clipCount: archive.clipCount, boardCount: archive.boardCount)
    }

    private func finishPendingLibrarySettings(defaults: UserDefaults) throws {
        guard let data = try syncJournal?.control(Self.pendingSettingsKey) else { return }
        let pending = try JSONDecoder().decode(PendingLibrarySettings.self, from: data)
        try LibraryArchive.applySettings(pending.settings, to: defaults)
        do {
            try syncJournal?.setControl(Self.pendingSettingsKey, nil)
            try container.viewContext.save()
        } catch { container.viewContext.rollback(); throw error }
        libraryTransferNotice = L10n.tr("已完成上次导入的设置恢复；导入前备份已保留。")
        NotificationCenter.default.post(name: .librarySettingsImported, object: self)
    }
}

extension Notification.Name {
    static let librarySettingsImported = Notification.Name("dev.clipdeck.librarySettingsImported")
}
