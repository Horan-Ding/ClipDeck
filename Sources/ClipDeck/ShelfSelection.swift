import Foundation

/// Card focus and range selection share one anchor, including when a range shrinks.
struct ShelfSelection {
    private(set) var focusedID: String?
    private(set) var anchorID: String?
    private(set) var ids: Set<String> = []

    mutating func reset(to id: String?) {
        focusedID = id
        anchorID = id
        ids = id.map { [$0] } ?? []
    }

    mutating func choose(_ id: String, in orderedIDs: [String], extending: Bool = false, toggling: Bool = false) {
        guard orderedIDs.contains(id) else { return }
        if extending, let anchor = anchorID, let start = orderedIDs.firstIndex(of: anchor),
           let end = orderedIDs.firstIndex(of: id) {
            let range = Set(orderedIDs[min(start, end)...max(start, end)])
            ids = toggling ? ids.union(range) : range
            focusedID = id
        } else if toggling {
            if ids.contains(id) {
                // Keep a focused item available for Return and arrow navigation.
                if ids.count > 1 { ids.remove(id) }
            } else { ids.insert(id) }
            focusedID = ids.contains(id) ? id : orderedIDs.first { ids.contains($0) }
            anchorID = focusedID
        } else { reset(to: id) }
    }

    mutating func move(in orderedIDs: [String], direction: Int, extending: Bool = false) {
        guard !orderedIDs.isEmpty else { reset(to: nil); return }
        if focusedID == nil || !orderedIDs.contains(focusedID!) { reset(to: orderedIDs.first) }
        let current = orderedIDs.firstIndex(of: focusedID!) ?? 0
        let next = max(0, min(orderedIDs.count - 1, current + direction))
        choose(orderedIDs[next], in: orderedIDs, extending: extending)
    }

    mutating func selectAll(in orderedIDs: [String]) {
        ids = Set(orderedIDs)
        if let focusedID, !ids.contains(focusedID) { self.focusedID = orderedIDs.first }
        if focusedID == nil { focusedID = orderedIDs.first }
        anchorID = orderedIDs.first
    }

    mutating func reconcile(with orderedIDs: [String]) {
        ids.formIntersection(orderedIDs)
        guard !ids.isEmpty else { reset(to: orderedIDs.first); return }
        if focusedID == nil || !ids.contains(focusedID!) { focusedID = orderedIDs.first { ids.contains($0) } }
        if anchorID == nil || !orderedIDs.contains(anchorID!) { anchorID = focusedID }
    }
}
