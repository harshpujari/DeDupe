import DeDupeCore
import Foundation
import Observation

/// The chosen folders, the current work, and what the user wants to remove.
@MainActor
@Observable
final class ScanModel {
    /// What the main part of the window shows.
    enum Page: Hashable {
        case duplicates
        case safeToDelete
        case folder(URL)
        case drive(RememberedDrive.ID)
    }

    enum Activity {
        case scan(WorkStage?)
        case check(WorkStage?)
    }

    var page = Page.duplicates
    private(set) var folders: [URL] = []
    /// The scan or check that is running.
    private(set) var activity: Activity?

    private(set) var scanResult: DuplicateScanResult?
    /// Folders were added after the last scan.
    private(set) var isScanOutdated = false
    private(set) var selection = RemovalSelection()
    /// How many files have been handled, while files are being moved to the Trash.
    private(set) var removalProgress: Int?
    private(set) var removalReport: RemovalReport?

    /// The folder or drive the user wants to delete.
    private(set) var folderToCheck: URL?
    /// Folders in the list that the user doesn't want to search for copies.
    private(set) var placesNotToSearch: Set<URL> = []
    private(set) var checkReport: WipeReport?

    private(set) var rememberedDrives: [RememberedDrive] = []
    private(set) var connectedDrives: Set<String> = []
    /// Why drives can't be remembered, if the catalogue has a problem.
    private(set) var catalogueError: String?
    var remembersExternalDrives = true

    @ObservationIgnored private let catalogue: Catalogue?
    @ObservationIgnored private var task: Task<Void, Never>?
    /// Folders that macOS gave access to, which must be handed back when removed.
    @ObservationIgnored private var accessedFolders: Set<URL> = []

    var isRemoving: Bool { removalProgress != nil }
    var isBusy: Bool { activity != nil || isRemoving }
    var canScan: Bool { !folders.isEmpty && !isBusy }

    init() {
        do {
            catalogue = try Catalogue.openDefault()
        } catch {
            catalogue = nil
            catalogueError = error.localizedDescription
        }
        refreshDrives()
    }

    // MARK: Folders

    func addFolders(_ urls: [URL]) {
        guard !isBusy else { return }
        for url in urls where !folders.contains(url) {
            if url.startAccessingSecurityScopedResource() { accessedFolders.insert(url) }
            folders.append(url)
            isScanOutdated = scanResult != nil
        }
    }

    func removeFolder(_ url: URL) {
        guard !isBusy, let index = folders.firstIndex(of: url) else { return }
        folders.remove(at: index)
        if accessedFolders.remove(url) != nil { url.stopAccessingSecurityScopedResource() }
        // DeDupe may no longer open files in this folder, so results that include it are useless.
        clearScan()
        checkReport = nil
        placesNotToSearch.remove(url)
        if folderToCheck == url { folderToCheck = nil }
        if page == .folder(url) { page = .duplicates }
    }

    /// Goes back to the start of the duplicates page.
    func clearScan() {
        guard !isBusy else { return }
        scanResult = nil
        isScanOutdated = false
        selection = RemovalSelection()
        removalReport = nil
    }

    // MARK: Scanning

    func startScan() {
        guard canScan else { return }
        page = .duplicates
        clearScan()
        let folders = folders
        let scan = DuplicateScan(
            catalogue: catalogue, remembersExternalDrives: remembersExternalDrives)
        start(Activity.scan) { report in
            try scan.run(folders, onProgress: report)
        } onFinish: { [weak self] result in
            guard let self else { return }
            selection = RemovalSelection(groups: result.groups)
            catalogueError = result.catalogueError
            scanResult = result
            refreshDrives()
        }
    }

    private func start<Result: Sendable>(
        _ activity: @escaping (WorkStage?) -> Activity,
        _ work: @escaping @Sendable (@escaping @Sendable (WorkStage) -> Void) throws -> Result,
        onFinish: @escaping (Result) -> Void
    ) {
        self.activity = activity(nil)
        task = Task {
            let (updates, continuation) = AsyncStream.makeStream(
                of: WorkStage.self, bufferingPolicy: .bufferingNewest(1))
            // Detached, so the work never runs on the main thread and freezes the window.
            let running = Task.detached(priority: .userInitiated) {
                defer { continuation.finish() }
                return try work { continuation.yield($0) }
            }
            await withTaskCancellationHandler {
                for await stage in updates { self.activity = activity(stage) }
                // Fails only when the user stops it, and then there is no result to show.
                let result = try? await running.value
                self.activity = nil
                if let result { onFinish(result) }
            } onCancel: {
                running.cancel()
            }
        }
    }

    // MARK: Safe to delete

    /// Folders in the list where copies could be. One inside the folder being checked can't help,
    /// because it would be deleted too.
    var possiblePlaces: [URL] {
        guard let folderToCheck else { return folders }
        return folders.filter {
            $0 != folderToCheck && !$0.path.hasPrefix(folderToCheck.path + "/")
        }
    }

    var placesToSearch: [URL] { possiblePlaces.filter { !placesNotToSearch.contains($0) } }

    var canCheck: Bool {
        folderToCheck != nil && !isBusy && !(placesToSearch.isEmpty && rememberedDrives.isEmpty)
    }

    /// Chooses what to check, and shows the page where the check is set up.
    func prepareCheck(of folder: URL?) {
        guard !isBusy else { return }
        folderToCheck = folder
        checkReport = nil
        page = .safeToDelete
    }

    func setSearches(_ searches: Bool, _ place: URL) {
        if searches { placesNotToSearch.remove(place) } else { placesNotToSearch.insert(place) }
    }

    func startCheck() {
        guard canCheck, let folder = folderToCheck else { return }
        checkReport = nil
        let places = placesToSearch
        let check = WipeCheck(catalogue: catalogue)
        start(Activity.check) { report in
            try check.run(folder, searching: places, onProgress: report)
        } onFinish: { [weak self] report in
            self?.checkReport = report
        }
    }

    /// Goes back to the setup, keeping the choices.
    func clearCheck() { checkReport = nil }

    /// Stops the current scan, check or removal. Files already in the Trash stay there.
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
        let scan = DuplicateScan(
            catalogue: catalogue, remembersExternalDrives: remembersExternalDrives)

        task = Task {
            let (updates, continuation) = AsyncStream.makeStream(
                of: Int.self, bufferingPolicy: .bufferingNewest(1))
            let work = Task.detached(priority: .userInitiated) {
                defer { continuation.finish() }
                let report = DuplicateRemover().remove(selection) { continuation.yield($0) }
                scan.forget(report.trashed)
                return report
            }
            await withTaskCancellationHandler {
                for await handled in updates { removalProgress = handled }
                let report = await work.value
                let trashed = Set(report.trashed.map(\.url))
                self.selection.forget(trashed)
                scanResult?.scan.forget(trashed)
                // The copies it relied on may be in the Trash now.
                checkReport = nil
                removalReport = report
                removalProgress = nil
                refreshDrives()
            } onCancel: {
                work.cancel()
            }
        }
    }

    // MARK: Remembered drives

    func refreshDrives() {
        connectedDrives = DuplicateScan.connectedDriveIDs()
        guard let catalogue else { return }
        do {
            rememberedDrives = try catalogue.drives()
        } catch {
            catalogueError = error.localizedDescription
        }
    }

    func forgetDrive(_ drive: RememberedDrive) {
        guard !isBusy, let catalogue else { return }
        do {
            try catalogue.forgetDrive(drive.id)
            if page == .drive(drive.id) { page = .duplicates }
        } catch {
            catalogueError = error.localizedDescription
        }
        refreshDrives()
    }
}
