import CoreData

struct StoredChange {
    let entity: String
    let id: String
    let before: [String: Any]?
    let after: [String: Any]?
    let complete: Bool
}

struct StoreHistoryEntry {
    let name: String
    let changes: [StoredChange]
    var byteCount: Int {
        changes.reduce(0) { result, change in
            result + [change.before, change.after].compactMap { $0 }.reduce(0) { size, values in
                size + values.values.reduce(0) { bytes, value in
                    bytes + ((value as? Data)?.count ?? (value as? String)?.utf8.count ?? 32)
                }
            }
        }
    }

    static func capture(_ context: NSManagedObjectContext, name: String) -> StoreHistoryEntry {
        context.processPendingChanges()
        var changes: [StoredChange] = []
        for object in context.insertedObjects where ["StoredClip", "StoredBoard"].contains(object.entity.name ?? "") {
            let keys = Array(object.entity.attributesByName.keys)
            guard let entity = object.entity.name, let id = object.value(forKey: "id") as? String else { continue }
            changes.append(StoredChange(entity: entity, id: id, before: nil,
                                        after: object.dictionaryWithValues(forKeys: keys), complete: true))
        }
        for object in context.deletedObjects where ["StoredClip", "StoredBoard"].contains(object.entity.name ?? "") {
            let keys = Array(object.entity.attributesByName.keys)
            guard let entity = object.entity.name, let id = object.value(forKey: "id") as? String else { continue }
            changes.append(StoredChange(entity: entity, id: id, before: object.committedValues(forKeys: keys),
                                        after: nil, complete: true))
        }
        for object in context.updatedObjects where !object.isInserted && !object.isDeleted && ["StoredClip", "StoredBoard"].contains(object.entity.name ?? "") {
            let keys = object.changedValues().keys.filter { object.entity.attributesByName[$0] != nil }
            guard !keys.isEmpty, let entity = object.entity.name,
                  let id = object.value(forKey: "id") as? String else { continue }
            changes.append(StoredChange(entity: entity, id: id, before: object.committedValues(forKeys: keys),
                                        after: object.dictionaryWithValues(forKeys: keys), complete: false))
        }
        return StoreHistoryEntry(name: name, changes: changes)
    }
}
