import Foundation

/// Parameter-only steps reuse the store's current assets. Each step that can
/// remove or replace any asset captures the entire portable theme on BOTH
/// traversals. Thus the next parameter step always has its original images,
/// even after the store has deleted the old PNGs. Never retain decoded images.
struct MotionStudioHistory {
    struct Snapshot {
        let settings: MotionSettings
        let part: MotionPart
        let selection: [MotionPart: UUID]
        let document: Data?

        // Reserve 64 KiB per value snapshot for up to 16 layers, 512 frame
        // records, keyframes and selections. Count portable bytes in full.
        var cost: Int { 64 * 1024 + (document?.count ?? 0) }
    }

    static let maximumSteps = 64
    static let maximumBytes = 96 * 1024 * 1024
    private var undo: [Snapshot] = []
    private var redo: [Snapshot] = []
    private var draftSteps = 0
    private(set) var byteCount = 0

    var canUndo: Bool { !undo.isEmpty }
    var canRedo: Bool { !redo.isEmpty }

    func target(redoing: Bool) -> Snapshot? {
        redoing ? redo.last : undo.last
    }

    mutating func record(_ snapshot: Snapshot, draft: Bool = false) {
        for step in redo { byteCount -= step.cost }
        redo.removeAll()
        undo.append(snapshot)
        if draft { draftSteps += 1 }
        byteCount += snapshot.cost
        trim()
        draftSteps = min(draftSteps, undo.count)
    }

    mutating func commitDraft() {
        draftSteps = 0
    }

    mutating func discardDraft() {
        for step in undo.suffix(draftSteps) { byteCount -= step.cost }
        undo.removeLast(draftSteps)
        draftSteps = 0
    }

    // Move the cursor only after the store has durably accepted the change.
    mutating func didRestore(redoing: Bool, inverse: Snapshot) {
        if redoing {
            byteCount -= redo.removeLast().cost
            undo.append(inverse)
        } else {
            byteCount -= undo.removeLast().cost
            redo.append(inverse)
        }
        byteCount += inverse.cost
        trim()
    }

    private mutating func trim() {
        while undo.count + redo.count > Self.maximumSteps || byteCount > Self.maximumBytes {
            // Keep the nearest steps in both directions. Dropping an interior
            // step could separate settings from their matching asset boundary.
            if undo.count >= redo.count {
                byteCount -= undo.removeFirst().cost
            } else {
                byteCount -= redo.removeFirst().cost
            }
        }
    }
}
