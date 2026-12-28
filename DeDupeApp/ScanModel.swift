import DeDupeCore
import Foundation
import Observation

/// The chosen folders and the current scan.
@MainActor
@Observable
final class ScanModel {
    enum Phase {
        case ready
        case scanning(ScanProgress?)
        case finished(ScanResult)
    }

    private(set) var folders: [URL] = []
    private(set) var phase = Phase.ready

    @ObservationIgnored private var scanTask: Task<Void, Never>?
    /// Folders that macOS gave access to, which must be handed back when removed.
    @ObservationIgnored private var accessedFolders: Set<URL> = []

    var isScanning: Bool {
        if case .scanning = phase { true } else { false }
    }

    var canScan: Bool { !folders.isEmpty && !isScanning }

    func addFolders(_ urls: [URL]) {
        guard !isScanning else { return }
        for url in urls where !folders.contains(url) {
            if url.startAccessingSecurityScopedResource() { accessedFolders.insert(url) }
            folders.append(url)
            // The old result no longer matches the list of folders.
            phase = .ready
        }
    }

    func removeFolder(_ url: URL) {
        guard !isScanning, let index = folders.firstIndex(of: url) else { return }
        folders.remove(at: index)
        if accessedFolders.remove(url) != nil { url.stopAccessingSecurityScopedResource() }
        phase = .ready
    }

    func startScan() {
        guard canScan else { return }
        phase = .scanning(nil)
        let folders = folders

        scanTask = Task {
            let (updates, continuation) = AsyncStream.makeStream(
                of: ScanProgress.self, bufferingPolicy: .bufferingNewest(1))
            // Detached, so the scan never runs on the main thread and freezes the window.
            let work = Task.detached(priority: .userInitiated) {
                defer { continuation.finish() }
                return try MediaScanner().scan(folders) { continuation.yield($0) }
            }
            await withTaskCancellationHandler {
                for await progress in updates { phase = .scanning(progress) }
                do {
                    phase = .finished(try await work.value)
                } catch {
                    phase = .ready  // Cancelled
                }
            } onCancel: {
                work.cancel()
            }
        }
    }

    func cancelScan() { scanTask?.cancel() }
}
