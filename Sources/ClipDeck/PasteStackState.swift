import Foundation
import Observation

struct PasteStackEntry: Identifiable {
    let id = UUID().uuidString
    let clip: Clip
    let payload: PastePayload
}

@MainActor @Observable
final class PasteStackState {
    var isActive = false
    var reversed = false
    private(set) var entries: [PasteStackEntry] = []
    var orderedEntries: [PasteStackEntry] { reversed ? Array(entries.reversed()) : entries }
    var next: PasteStackEntry? { reversed ? entries.last : entries.first }

    @discardableResult func append(_ clip: Clip, payload: PastePayload) -> Bool {
        guard isActive, entries.count < 100,
              entries.reduce(0, { $0 + $1.payload.byteCount }) + payload.byteCount <= 128 * 1_024 * 1_024 else { return false }
        // Repeated copies are separate steps, even if history deduplicates their content.
        entries.append(PasteStackEntry(clip: clip, payload: payload))
        return true
    }

    @discardableResult func consume(using write: (PastePayload) -> Bool) -> Bool {
        guard let next, write(next.payload) else { return false }
        remove(next.id)
        return true
    }
    func remove(_ id: String) { entries.removeAll { $0.id == id } }
    func clear() { entries.removeAll() }
}
