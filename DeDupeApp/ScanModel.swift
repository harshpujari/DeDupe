import DeDupeCore
import Foundation
import Observation

/// The chosen folders, the current scan and what the user wants to remove.
@MainActor
@Observable
final class ScanModel {
    enum Phase {
        case ready
        case scanning(ScanProgress?)
        case comparing(MatchProgress)
        case finished(ScanResult)
    }

    private enum Update: Sendable {
        case scanning(ScanProgress)
        case comparing(MatchProgress)
    }

    private(set) var folders: [URL] = []
    private(set) var phase = Phase.ready
    private(set) var selection = RemovalSelection()
    /// How many files have been handled, while files are being moved to the Trash.
    private(set) var removalProgress: Int?
    private(set) var removalReport: RemovalReport?

    @ObservationIgnored private var task: Task<Void, Never>?
    /// Folders that macOS gave access to, which must be handed back when removed.
    @ObservationIgnored private var accessedFolders: Set<URL> = []

    var isScanning: Bool {
        switch phase {
        case .scanning, .comparing: true
        case .ready, .finished: false
        }
    }

    var isRemoving: Bool { removalProgress != nil }
    var isBusy: Bool { isScanning || isRemoving }
    var canScan: Bool { !folders.isEmpty && !isBusy }

    // MARK: Folders

    func addFolders(_ urls: [URL]) {
        guard !isBusy else { return }
        for url in urls where !folders.contains(url) {
            if url.startAccessingSecurityScopedResource() { accessedFolders.insert(url) }
            folders.append(url)
            // The old result no longer matches the list of folders.
            reset()
        }
    }

    func removeFolder(_ url: URL) {
        guard !isBusy, let index = folders.firstIndex(of: url) else { return }
        folders.remove(at: index)
        if accessedFolders.remove(url) != nil { url.stopAccessingSecurityScopedResource() }
        reset()
    }

    private func reset() {
        phase = .ready
        selection = RemovalSelection()
        removalReport = nil
    }

    // MARK: Scanning

    func startScan() {
        guard canScan else { return }
        reset()
        phase = .scanning(nil)
        let folders = folders

        task = Task {
            let (updates, continuation) = AsyncStream.makeStream(
                of: Update.self, bufferingPolicy: .bufferingNewest(1))
            // Detached, so the scan never runs on the main thread and freezes the window.
            let work = Task.detached(priority: .userInitiated) {
                defer { continuation.finish() }
                var result = try MediaScanner().scan(folders) {
                    continuation.yield(.scanning($0))
                }
                let matches = try ExactMatcher().findDuplicates(in: result.files) {
                    continuation.yield(.comparing($0))
                }
                result.addSkipped(matches.problems)
                return (result, RemovalSelection(groups: matches.groups))
            }
            await withTaskCancellationHandler {
                for await update in updates {
                    switch update {
                    case .scanning(let progress): phase = .scanning(progress)
                    case .comparing(let progress): phase = .comparing(progress)
                    }
                }
                do {
                    let (result, newSelection) = try await work.value
                    selection = newSelection
                    phase = .finished(result)
                } catch {
                    phase = .ready  // Stopped by the user
                }
            } onCancel: {
                work.cancel()
            }
        }
    }

    /// Stops the current scan or removal. Files already in the Trash stay there.
    func stop() { task?.cancel() }

    // MARK: Removing

    func setSelected(_ isSelected: Bool, _ file: MediaFile, in group: DuplicateGroup) {
        guard !isBusy else { return }
        selection.setSelected(isSelected, file, in: group)
    }

    func selectSuggested() {
        guard !isBusy else { return }
        selection.selectSuggested()
    }

    func clearSelection() {
        guard !isBusy else { return }
        selection.clear()
    }

    func dismissReport() { removalReport = nil }

    /// Moves the selected files to the Trash. Only call this after the user has confirmed.
    func moveSelectedToTrash() {
        guard !isBusy, !selection.selected.isEmpty else { return }
        removalReport = nil
        removalProgress = 0
        let selection = selection

        task = Task {
            let (updates, continuation) = AsyncStream.makeStream(
                of: Int.self, bufferingPolicy: .bufferingNewest(1))
            let work = Task.detached(priority: .userInitiated) {
                defer { continuation.finish() }
                return DuplicateRemover().remove(selection) { continuation.yield($0) }
            }
            await withTaskCancellationHandler {
                for await handled in updates { removalProgress = handled }
                let report = await work.value
                let trashed = Set(report.trashed.map(\.url))
                self.selection.forget(trashed)
                if case .finished(var result) = phase {
                    result.forget(trashed)
                    phase = .finished(result)
                }
                removalReport = report
                removalProgress = nil
            } onCancel: {
                work.cancel()
            }
        }
    }
}
