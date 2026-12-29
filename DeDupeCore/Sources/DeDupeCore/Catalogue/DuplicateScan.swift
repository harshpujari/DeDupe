import Foundation

public enum WorkStage: Sendable {
    case scanning(ScanProgress)
    case comparing(MatchProgress)
    /// Reading files so that they can be recognised later, or on drives that aren't plugged in.
    case remembering(MatchProgress)
}

public struct DuplicateScanResult: Sendable {
    public var scan = ScanResult()
    public var groups: [DuplicateGroup] = []
    /// Copies on drives that aren't plugged in. This is information, never a reason to remove
    /// a file, because nobody can check that they are still there.
    public var offlineCopies: [URL: [RememberedCopy]] = [:]
    /// External drives that have no identifier, so DeDupe can't recognise them later.
    public var unidentifiedDrives: [String] = []
    /// Set if the scan worked but couldn't be fully remembered.
    public var catalogueError: String?
}

/// Scans folders, finds duplicates and remembers what was found.
public struct DuplicateScan: Sendable {
    private let catalogue: Catalogue?
    private let drives: DriveSource
    private let remembersExternalDrives: Bool

    /// - Parameter remembersExternalDrives: Reads every photo and video on external drives, so
    ///   they can be recognised after the drive is unplugged.
    public init(catalogue: Catalogue?, remembersExternalDrives: Bool) {
        self.init(
            catalogue: catalogue, drives: .system, remembersExternalDrives: remembersExternalDrives)
    }

    init(catalogue: Catalogue?, drives: DriveSource, remembersExternalDrives: Bool) {
        self.catalogue = catalogue
        self.drives = drives
        self.remembersExternalDrives = remembersExternalDrives
    }

    /// - Throws: `CancellationError` if the task is cancelled.
    public func run(
        _ folders: [URL], onProgress: @escaping @Sendable (WorkStage) -> Void = { _ in }
    ) throws -> DuplicateScanResult {
        var result = DuplicateScanResult()
        result.scan = try MediaScanner().scan(folders) { onProgress(.scanning($0)) }
        let files = result.scan.files
        let lookup = DriveLookup(drives)
        var hashes: [URL: Data] = [:]

        /// A problem with the catalogue must never stop a scan.
        func tryCatalogue<T>(_ body: (Catalogue) throws -> T?) -> T? {
            guard let catalogue else { return nil }
            do {
                return try body(catalogue)
            } catch {
                result.catalogueError = error.localizedDescription
                return nil
            }
        }
        func knownHash(_ file: MediaFile) -> Data? {
            if let hash = hashes[file.url] { return hash }
            guard let drive = lookup.drive(of: file) else { return nil }
            let hash = tryCatalogue { try $0.hash(of: file, on: drive) }
            hashes[file.url] = hash
            return hash
        }
        /// Saves each hash at once, so that stopping a long scan doesn't lose the work.
        func save(_ file: MediaFile, _ hash: Data) {
            hashes[file.url] = hash
            guard let drive = lookup.drive(of: file) else { return }
            _ = tryCatalogue { try $0.record([(file, hash)], on: drive) }
        }

        let matches = try ExactMatcher().findDuplicates(
            in: files, knownHash: knownHash, onHash: save
        ) { onProgress(.comparing($0)) }
        result.groups = matches.groups
        result.scan.addSkipped(matches.problems)
        guard catalogue != nil else { return result }

        result.unidentifiedDrives = Set(files.compactMap(lookup.drive))
            .filter { $0.isExternal && $0.uuid == nil }.map(\.name).sorted()
        let connected = Set(
            (lookup.mountedDrives() + files.compactMap(lookup.drive)).compactMap(\.uuid))
        let offlineSizes =
            tryCatalogue { try $0.knownSizes(excludingDrives: connected) } ?? []
        let failed = Set(matches.problems.map(\.url))
        let toRead = files.filter { file in
            guard !failed.contains(file.url) else { return false }
            let isWanted =
                offlineSizes.contains(file.size)
                || remembersExternalDrives && lookup.drive(of: file)?.isExternal == true
            return isWanted && knownHash(file) == nil
        }
        if !toRead.isEmpty {
            let hasher = ContentHasher()
            defer { hasher.close() }
            let counter = ReadCounter(totalBytes: toRead.reduce(0) { $0 + $1.size }) {
                onProgress(.remembering($0))
            }
            for file in toRead {
                do {
                    save(file, try hasher.full(file, onRead: counter.add))
                } catch let problem as FileProblem {
                    result.scan.addSkipped([
                        SkippedItem(
                            url: file.url, reason: .unreadable, isFolder: false,
                            detail: problem.message)
                    ])
                }
            }
        }

        for file in files where offlineSizes.contains(file.size) {
            guard let hash = hashes[file.url] else { continue }
            let copies = tryCatalogue { try $0.copies(withHash: hash, excludingDrives: connected) }
            if let copies, !copies.isEmpty { result.offlineCopies[file.url] = copies }
        }

        // Remembered files can only be called gone if every folder was read.
        let scanned = result.scan.isComplete ? folders.map { resolvedPath($0) } : []
        let filesByDrive = Dictionary(grouping: files) { lookup.drive(of: $0) }
        let foldersByDrive = Dictionary(grouping: scanned) { lookup.drive(ofFolder: $0) }
        for drive in Set(filesByDrive.keys).union(foldersByDrive.keys) {
            guard let drive else { continue }
            let found = (filesByDrive[drive] ?? []).map { (file: $0, hash: hashes[$0.url]) }
            _ = tryCatalogue {
                try $0.record(found, on: drive, scannedFolders: foldersByDrive[drive] ?? [])
            }
        }
        return result
    }

    /// Forgets files that were moved to the Trash.
    public func forget(_ files: [MediaFile]) {
        let lookup = DriveLookup(drives)
        for (drive, files) in Dictionary(grouping: files, by: { lookup.drive(of: $0) }) {
            if let drive { try? catalogue?.forget(files, on: drive) }
        }
    }

    /// The identifiers of the drives that are plugged in now.
    public static func connectedDriveIDs() -> Set<String> {
        let lookup = DriveLookup(.system)
        let home = lookup.drive(ofFolder: NSHomeDirectory())
        return Set((lookup.mountedDrives() + [home].compactMap { $0 }).compactMap(\.uuid))
    }
}

/// The path a scan uses for a folder, with any links followed.
func resolvedPath(_ folder: URL) -> String {
    guard let resolved = realpath(folder.path, nil) else { return folder.path }
    defer { free(resolved) }
    return String(cString: resolved)
}
