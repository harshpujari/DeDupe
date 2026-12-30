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
        case disconnectedFolder(SavedFolder.ID)
        case drive(RememberedDrive.ID)
    }

    enum Activity {
        case scan(WorkStage?)
        case check(WorkStage?)
    }

    var page = Page.duplicates
    private(set) var folders: [URL] = []
    /// Folders that come back to the list when their drive is plugged in.
    private(set) var disconnectedFolders: [SavedFolder] = []
    /// Why a folder can't be remembered for the next launch.
    private(set) var folderListError: String?
    /// The scan or check that is running.
    private(set) var activity: Activity?

    private(set) var scanResult: DuplicateScanResult?
    /// The list of folders changed after the last scan.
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
    var remembersExternalDrives: Bool {
        didSet { defaults.set(remembersExternalDrives, forKey: Self.remembersDrivesKey) }
    }

    private static let foldersKey = "folders"
    private static let remembersDrivesKey = "remembersExternalDrives"

    @ObservationIgnored private let catalogue: Catalogue?
    @ObservationIgnored private var task: Task<Void, Never>?
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let access: FolderAccess
    /// Folders that macOS gave access to, which must be handed back when removed.
    @ObservationIgnored private var accessedFolders: Set<URL> = []
    @ObservationIgnored private var bookmarks: [URL: Data] = [:]

    var isRemoving: Bool { removalProgress != nil }
    var isBusy: Bool { activity != nil || isRemoving }
    var canScan: Bool { !folders.isEmpty && !isBusy }

    init(defaults: UserDefaults = .standard, access: FolderAccess = .system) {
        self.defaults = defaults
        self.access = access
        remembersExternalDrives = defaults.object(forKey: Self.remembersDrivesKey) as? Bool ?? true
        do {
            catalogue = try Catalogue.openDefault()
        } catch {
            catalogue = nil
            catalogueError = error.localizedDescription
        }
        if let data = defaults.data(forKey: Self.foldersKey) {
            disconnectedFolders = (try? JSONDecoder().decode([SavedFolder].self, from: data)) ?? []
        }
        drivesChanged()
    }

    // MARK: Folders

    /// Updates everything that depends on which drives are plugged in.
    func drivesChanged() {
        // While work is running this waits, because the work ends by calling it again.
        guard !isBusy else { return }
        for url in folders where !access.exists(url) { disconnect(url) }
        for folder in disconnectedFolders { reconnect(folder) }
        saveFolders()
        refreshDrives()
    }

    private func disconnect(_ url: URL) {
        // Without a bookmark the folder couldn't come back, so it stays in the list.
        guard let bookmark = bookmarks[url] else { return }
        let folder = SavedFolder(path: url.path, bookmark: bookmark)
        takeOffList(url)
        disconnectedFolders.append(folder)
        if page == .folder(url) { page = .disconnectedFolder(folder.id) }
    }

    private func reconnect(_ folder: SavedFolder) {
        guard let (url, isStale) = try? access.resolveBookmark(folder.bookmark) else { return }
        let hasAccess = access.start(url)
        guard access.exists(url) else {
            if hasAccess { access.stop(url) }
            return
        }
        disconnectedFolders.removeAll { $0.id == folder.id }
        if page == .disconnectedFolder(folder.id) { page = .folder(url) }
        guard !isListed(url) else {
            if hasAccess { access.stop(url) }
            return
        }
        if hasAccess { accessedFolders.insert(url) }
        folders.append(url)
        bookmarks[url] = isStale ? (try? access.makeBookmark(url)) ?? folder.bookmark : folder.bookmark
        isScanOutdated = scanResult != nil
    }

    private func isListed(_ url: URL) -> Bool { folders.contains { $0.path == url.path } }

    private func takeOffList(_ url: URL) {
        folders.removeAll { $0 == url }
        bookmarks[url] = nil
        if accessedFolders.remove(url) != nil { access.stop(url) }
        if folderToCheck == url { folderToCheck = nil }
        isScanOutdated = scanResult != nil
    }

    private func saveFolders() {
        let connected = folders.compactMap { url in
            bookmarks[url].map { SavedFolder(path: url.path, bookmark: $0) }
        }
        guard let data = try? JSONEncoder().encode(connected + disconnectedFolders) else { return }
        defaults.set(data, forKey: Self.foldersKey)
    }

    func addFolders(_ urls: [URL]) {
        guard !isBusy else { return }
        folderListError = nil
        for url in urls where !isListed(url) {
            if access.start(url) { accessedFolders.insert(url) }
            folders.append(url)
            disconnectedFolders.removeAll { $0.path == url.path }
            isScanOutdated = scanResult != nil
            do {
                bookmarks[url] = try access.makeBookmark(url)
            } catch {
                folderListError =
                    "\(url.lastPathComponent) won't be in the list next time: \(error.localizedDescription)"
            }
        }
        saveFolders()
    }

    func removeFolder(_ url: URL) {
        guard !isBusy, folders.contains(url) else { return }
        takeOffList(url)
        // DeDupe may no longer open files in this folder, so results that include it are useless.
        clearScan()
        checkReport = nil
        placesNotToSearch.remove(url)
        if page == .folder(url) { page = .duplicates }
        saveFolders()
    }

    func removeDisconnectedFolder(_ folder: SavedFolder) {
        guard !isBusy else { return }
        disconnectedFolders.removeAll { $0.id == folder.id }
        if page == .disconnectedFolder(folder.id) { page = .duplicates }
        saveFolders()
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
                drivesChanged()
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
                drivesChanged()
            } onCancel: {
                work.cancel()
            }
        }
    }

    // MARK: Remembered drives

    private func refreshDrives() {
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
