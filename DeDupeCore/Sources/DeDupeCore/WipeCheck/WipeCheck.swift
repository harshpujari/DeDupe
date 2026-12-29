import Foundation

/// Finds out whether everything on a drive, or in a folder, also exists somewhere else.
/// It only reads.
public struct WipeCheck: Sendable {
    private let catalogue: Catalogue?
    private let drives: DriveSource

    public init(catalogue: Catalogue?) { self.init(catalogue: catalogue, drives: .system) }

    init(catalogue: Catalogue?, drives: DriveSource) {
        self.catalogue = catalogue
        self.drives = drives
    }

    /// Checks a folder against others. If the folder is a whole drive, copies only count when
    /// they are on another physical disk.
    ///
    /// Hashes from earlier scans are never used for the folder or for verified copies: files
    /// that could match are read again, because the user may erase a drive based on the answer.
    /// - Throws: `CancellationError` if the task is cancelled.
    public func run(
        _ folder: URL, searching others: [URL],
        onProgress: @escaping @Sendable (WorkStage) -> Void = { _ in }
    ) throws -> WipeReport {
        let scanner = MediaScanner(listsOtherFiles: true)
        let target = try scanner.scan([folder]) { onProgress(.scanning($0)) }
        let search = try MediaScanner().scan(others) { onProgress(.scanning($0)) }

        let lookup = DriveLookup(drives)
        let targetPath = resolvedPath(folder)
        let targetDrive = lookup.drive(ofFolder: targetPath)
        let scope = targetDrive?.mountPath == targetPath ? WipeScope.drive : .folder
        let targetFiles = Set(target.files.map(\.identity))
        let targetSizes = Set(target.files.map(\.size))
        // One of the other folders may contain, or be inside, the folder being checked.
        let candidates = search.files.filter {
            targetSizes.contains($0.size) && !targetFiles.contains($0.identity)
                && !$0.url.path.hasPrefix(targetPath + "/")
        }

        // A connected drive that isn't known to be on another disk could be wiped as well.
        let notSeparateDrives = (lookup.mountedDrives() + [targetDrive].compactMap { $0 })
            .filter { drive in targetDrive.map { !drive.isSeparate(from: $0) } ?? true }
        let excludedDrives = Set(notSeparateDrives.compactMap(\.uuid))
        let rememberedSizes =
            (try? catalogue?.knownSizes(excludingDrives: excludedDrives)) ?? []

        let possibleSizes = Set(candidates.map(\.size)).union(rememberedSizes)
        let toCheck = target.files.filter { possibleSizes.contains($0.size) }

        let hasher = ContentHasher()
        defer { hasher.close() }
        let counter = ReadCounter(
            totalBytes: (candidates + toCheck).reduce(0) { $0 + $1.size }
        ) { onProgress(.comparing($0)) }

        var searchProblems = search.skipped.filter { $0.reason == .unreadable }
        var copies: [Data: [MediaFile]] = [:]
        for file in candidates {
            do {
                copies[try hasher.full(file, onRead: counter.add), default: []].append(file)
            } catch let problem as FileProblem {
                searchProblems.append(
                    SkippedItem(
                        url: file.url, reason: .unreadable, isFolder: false,
                        detail: problem.message))
            }
        }

        func check(_ file: MediaFile) throws -> WipeItem {
            guard possibleSizes.contains(file.size) else {
                return WipeItem(url: file.url, status: .noCopy, detail: nil)
            }
            let hash: Data
            do {
                hash = try hasher.full(file, onRead: counter.add)
            } catch let problem as FileProblem {
                return WipeItem(url: file.url, status: .notChecked, detail: problem.message)
            }
            let matches = copies[hash] ?? []
            func isOnAnotherDisk(_ copy: MediaFile) -> Bool {
                guard let targetDrive, let drive = lookup.drive(of: copy) else { return false }
                return drive.isSeparate(from: targetDrive)
            }
            // The check can take hours, so make sure the copy is still there.
            let present = matches.filter { (try? $0.checkUnchanged()) != nil }
            let best = present.first(where: isOnAnotherDisk)
                ?? (scope == .folder ? present.first : nil)
            if let best {
                return WipeItem(url: file.url, status: .verified, detail: best.url.path)
            }
            let remembered = try? catalogue?.copies(
                withHash: hash, excludingDrives: excludedDrives)
            if let copy = remembered?.first {
                let date = copy.lastSeen.formatted(date: .abbreviated, time: .omitted)
                return WipeItem(
                    url: file.url, status: .lastSeen,
                    detail: "\(copy.driveName): \(copy.path) (\(date))")
            }
            if let copy = present.first {
                return WipeItem(url: file.url, status: .notSeparate, detail: copy.url.path)
            }
            return WipeItem(url: file.url, status: .noCopy, detail: nil)
        }

        var items = try target.files.map(check)
        items += target.otherFiles.map {
            WipeItem(url: $0, status: .notChecked, detail: "Not a photo or video")
        }
        items += target.skipped.filter { Self.couldBeLost($0.reason) }.map {
            WipeItem(url: $0.url, status: .notChecked, detail: $0.detail ?? $0.reason.title)
        }

        let after = try scanner.scan([folder])
        let changed =
            after.files != target.files || after.otherFiles != target.otherFiles
            || after.skipped != target.skipped

        let order = Dictionary(
            uniqueKeysWithValues: WipeStatus.allCases.enumerated().map { ($1, $0) })
        items.sort { (order[$0.status]!, $0.url.path) < (order[$1.status]!, $1.url.path) }
        return WipeReport(
            folder: folder, scope: scope, searched: others, date: Date(), items: items, changedDuringCheck: changed,
            searchProblems: searchProblems)
    }

    /// Items in the Trash were already thrown away, empty files hold nothing, and a second name
    /// for a file is covered by the first.
    private static func couldBeLost(_ reason: SkipReason) -> Bool {
        switch reason {
        case .trash, .empty, .sameFile: false
        case .unreadable, .cloudOnly, .photosLibrary, .package, .hidden, .symbolicLink: true
        }
    }
}
