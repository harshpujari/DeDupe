import Foundation

#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#endif

/// Finds photos and videos in folders. It only reads: it never changes, moves or opens a file.
public struct MediaScanner: Sendable {
    /// Lists files that aren't photos or videos, instead of only counting them.
    private let listsOtherFiles: Bool

    public init() { self.init(listsOtherFiles: false) }

    init(listsOtherFiles: Bool) { self.listsOtherFiles = listsOtherFiles }

    /// Scans folders and everything inside them.
    ///
    /// Problems with single items are reported in the result, so one bad file or folder
    /// doesn't stop the scan.
    /// - Throws: `CancellationError` if the task is cancelled.
    public func scan(
        _ folders: [URL],
        onProgress: @Sendable (ScanProgress) -> Void = { _ in }
    ) throws -> ScanResult {
        var scan = Scan(listsOtherFiles: listsOtherFiles)
        // Shortest first, so a folder is scanned before any folder inside it.
        for folder in folders.sorted(by: { $0.path.utf8.count < $1.path.utf8.count }) {
            try scan.addRoot(folder.path, onProgress: onProgress)
        }
        return scan.result
    }
}

/// The working state of one scan.
private struct Scan {
    var result = ScanResult()
    private let listsOtherFiles: Bool
    private var visitedFolders: Set<String> = []
    private var visitedFiles: Set<FileIdentity> = []
    private var pendingFolders: [String] = []
    private var lastProgress: ContinuousClock.Instant?

    init(listsOtherFiles: Bool) { self.listsOtherFiles = listsOtherFiles }

    mutating func addRoot(
        _ chosenPath: String, onProgress: (ScanProgress) -> Void
    ) throws {
        guard let resolved = realpath(chosenPath, nil) else {
            skip(chosenPath, .unreadable, isFolder: true, detail: SystemError(code: errno).message)
            return
        }
        let root = String(cString: resolved)
        free(resolved)

        for component in root.split(separator: "/") {
            if let reason = ScanRules.protectedFolderReason(name: String(component)) {
                skip(root, reason, isFolder: true)
                return
            }
        }

        // The user picked this folder, so it is scanned even if it is hidden.
        pendingFolders = [root]
        while let folder = pendingFolders.popLast() {
            try Task.checkCancellation()
            guard visitedFolders.insert(folder).inserted else { continue }
            reportProgress(folder, to: onProgress)
            try withPool { try scanFolder(folder) }
        }
    }

    private mutating func scanFolder(_ folder: String) throws {
        let names: [String]
        do {
            names = try FileManager.default.contentsOfDirectory(atPath: folder).sorted()
        } catch {
            skip(folder, .unreadable, isFolder: true, detail: error.localizedDescription)
            return
        }
        result.foldersScanned += 1

        var subfolders: [String] = []
        for (index, name) in names.enumerated() {
            if index.isMultiple(of: 256) { try Task.checkCancellation() }
            let path = folder == "/" ? "/" + name : folder + "/" + name
            if visit(path) { subfolders.append(path) }
        }
        // Folders are taken from the end of the list, so add them in reverse order.
        pendingFolders.append(contentsOf: subfolders.reversed())
    }

    /// Records one item. Returns true if it is a folder to scan.
    private mutating func visit(_ path: String) -> Bool {
        let item: ItemAttributes
        do {
            item = try ItemAttributes.read(path: path)
        } catch {
            skip(path, .unreadable, isFolder: false, detail: error.message)
            return false
        }

        switch ScanRules.decide(item) {
        case .enterFolder:
            return true
        case .ignore:
            result.otherFileCount += 1
            if listsOtherFiles {
                result.otherFiles.append(URL(fileURLWithPath: path, isDirectory: false))
            }
        case .systemItem:
            break
        case .skip(let reason):
            skip(path, reason, isFolder: item.type == .folder)
        case .media(let kind):
            guard access(path, R_OK) == 0 else {
                skip(path, .unreadable, isFolder: false, detail: SystemError(code: errno).message)
                return false
            }
            // Hard links, and system folders that appear in two places, lead to the same file.
            // Treating those as copies could mean removing the only one.
            guard visitedFiles.insert(item.identity).inserted else {
                skip(path, .sameFile, isFolder: false)
                return false
            }
            result.files.append(
                MediaFile(
                    url: URL(fileURLWithPath: path, isDirectory: false),
                    kind: kind, size: item.size, modified: item.modified,
                    identity: item.identity
                )
            )
        }
        return false
    }

    private mutating func skip(
        _ path: String, _ reason: SkipReason, isFolder: Bool, detail: String? = nil
    ) {
        let url = URL(fileURLWithPath: path, isDirectory: isFolder)
        result.skipped.append(
            SkippedItem(url: url, reason: reason, isFolder: isFolder, detail: detail)
        )
    }

    /// Reports at most ten times a second.
    private mutating func reportProgress(_ folder: String, to onProgress: (ScanProgress) -> Void) {
        let now = ContinuousClock.now
        if let lastProgress, now - lastProgress < .milliseconds(100) { return }
        lastProgress = now
        onProgress(
            ScanProgress(
                filesFound: result.files.count,
                foldersScanned: result.foldersScanned,
                currentFolder: folder
            )
        )
    }
}

/// Frees temporary system objects after each folder, so long scans don't build up memory.
private func withPool(_ body: () throws -> Void) rethrows {
    #if canImport(ObjectiveC)
    try autoreleasepool(invoking: body)
    #else
    try body()
    #endif
}
