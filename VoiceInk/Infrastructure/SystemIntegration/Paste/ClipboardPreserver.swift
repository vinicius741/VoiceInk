import AppKit

/// Keeps the user's clipboard across temporary pastes, including consecutive dictations.
@MainActor
final class ClipboardPreserver {
    struct Session: Equatable {
        let id: String
        let changeCount: Int
    }

    private typealias Snapshot = [[(NSPasteboard.PasteboardType, Data)]]
    private struct PendingRestore {
        let session: Session
        let originalContents: Snapshot
    }

    private let pasteboard: NSPasteboard
    private var pendingRestore: PendingRestore?
    private var restoreTask: Task<Void, Never>?

    init(pasteboard: NSPasteboard = .general) {
        self.pasteboard = pasteboard
    }

    func prepare(_ text: String, restoreClipboard: Bool) -> Session? {
        // A second paste can arrive before the first restore timer fires. Carry
        // the original clipboard forward instead of saving the previous dictation.
        let originalContents: Snapshot
        if let pendingRestore, isCurrent(pendingRestore.session) {
            originalContents = pendingRestore.originalContents
        } else {
            originalContents = snapshot()
        }
        restoreTask?.cancel()
        restoreTask = nil
        pendingRestore = nil

        let id = UUID().uuidString
        guard ClipboardManager.setClipboard(
            text,
            transient: restoreClipboard,
            sessionID: restoreClipboard ? id : nil,
            on: pasteboard
        ) else {
            restore(originalContents)
            return nil
        }

        let session = Session(id: id, changeCount: pasteboard.changeCount)
        if restoreClipboard {
            pendingRestore = PendingRestore(session: session, originalContents: originalContents)
        }
        return session
    }

    func isCurrent(_ session: Session) -> Bool {
        // Even copying identical text is a new user copy and must be left alone.
        pasteboard.changeCount == session.changeCount
    }

    func scheduleRestore(for session: Session, after delay: TimeInterval) {
        guard pendingRestore?.session == session else { return }
        restoreTask?.cancel()
        restoreTask = Task { @MainActor [weak self] in
            do {
                try await Task.sleep(nanoseconds: UInt64(max(0, delay) * 1_000_000_000))
            } catch {
                return
            }
            self?.restoreNow(for: session)
        }
    }

    func restoreNow(for session: Session) {
        guard let pendingRestore, pendingRestore.session == session else { return }
        restoreTask?.cancel()
        restoreTask = nil
        self.pendingRestore = nil
        guard isCurrent(session) else { return }
        restore(pendingRestore.originalContents)
    }

    private func snapshot() -> Snapshot {
        (pasteboard.pasteboardItems ?? []).map { item in
            item.types.compactMap { type in
                item.data(forType: type).map { (type, $0) }
            }
        }
    }

    private func restore(_ contents: Snapshot) {
        let items = contents.map { savedItem in
            let item = NSPasteboardItem()
            for (type, data) in savedItem {
                item.setData(data, forType: type)
            }
            return item
        }
        pasteboard.clearContents()
        if !items.isEmpty {
            pasteboard.writeObjects(items)
        }
    }
}
