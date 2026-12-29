import Foundation

public struct RemovalReport: Sendable {
    public struct Skipped: Sendable, Identifiable {
        public let file: MediaFile
        public let message: String
        public var id: URL { file.url }
    }

    public internal(set) var trashed: [MediaFile] = []
    public internal(set) var skipped: [Skipped] = []
    /// True if the user stopped before every file was handled.
    public internal(set) var wasStopped = false

    public var trashedSize: Int64 { trashed.reduce(0) { $0 + $1.size } }
}

/// Moves duplicates to the Trash. It never deletes a file directly.
public struct DuplicateRemover: Sendable {
    private let moveToTrash: @Sendable (URL) throws -> Void

    #if os(macOS)
    /// Uses the macOS Trash, which reports an error on drives that have none.
    public init() {
        self.init { try FileManager.default.trashItem(at: $0, resultingItemURL: nil) }
    }
    #endif

    init(moveToTrash: @escaping @Sendable (URL) throws -> Void) {
        self.moveToTrash = moveToTrash
    }

    /// Moves the selected files to the Trash, one at a time.
    ///
    /// Before each move, it checks that the file is unchanged since the scan, and that an
    /// unselected copy is still there, readable and unchanged. Otherwise the file is skipped.
    public func remove(
        _ selection: RemovalSelection,
        onProgress: @Sendable (_ handled: Int) -> Void = { _ in }
    ) -> RemovalReport {
        var report = RemovalReport()
        var handled = 0
        for group in selection.groups {
            let keepers = group.files.filter { !selection.isSelected($0) }
            for file in group.files where selection.isSelected(file) {
                guard !Task.isCancelled else {
                    report.wasStopped = true
                    return report
                }
                if let message = tryToRemove(file, keepers: keepers) {
                    report.skipped.append(.init(file: file, message: message))
                } else {
                    report.trashed.append(file)
                }
                handled += 1
                onProgress(handled)
            }
        }
        return report
    }

    /// Returns nil if the file was moved, or the reason it wasn't.
    private func tryToRemove(_ file: MediaFile, keepers: [MediaFile]) -> String? {
        do {
            try file.checkUnchanged()
        } catch {
            return error.message
        }
        let hasSafeCopy = keepers.contains { keeper in
            keeper.identity != file.identity && (try? keeper.checkUnchanged()) != nil
        }
        guard hasSafeCopy else {
            return "The copy to keep is missing or has changed, so this one was left in place."
        }
        do {
            try moveToTrash(file.url)
            return nil
        } catch {
            return "It couldn't be moved to the Trash: \(error.localizedDescription)"
        }
    }
}
