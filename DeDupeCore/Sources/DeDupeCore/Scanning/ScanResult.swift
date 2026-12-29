import Foundation

/// A photo or video found by a scan.
public struct MediaFile: Sendable, Hashable, Identifiable {
    public let url: URL
    public let kind: MediaKind
    /// Size in bytes.
    public let size: Int64
    public let modified: Date
    /// Used to notice when a different file has taken this one's place.
    let identity: FileIdentity

    public var id: URL { url }
    public var name: String { url.lastPathComponent }
    public var folderPath: String { url.deletingLastPathComponent().path }

    init(url: URL, kind: MediaKind, size: Int64, modified: Date, identity: FileIdentity) {
        self.url = url
        self.kind = kind
        self.size = size
        self.modified = modified
        self.identity = identity
    }
}

/// Why a scan left something out.
public enum SkipReason: String, Sendable, Hashable, CaseIterable {
    case unreadable
    case cloudOnly
    case photosLibrary
    case package
    case trash
    case hidden
    case symbolicLink
    case sameFile
    case empty

    public var title: String {
        switch self {
        case .unreadable: "Couldn't be read"
        case .cloudOnly: "Not downloaded to this Mac"
        case .photosLibrary: "Photo libraries"
        case .package: "App and project packages"
        case .trash: "Trash"
        case .hidden: "Hidden items"
        case .symbolicLink: "Links to other items"
        case .sameFile: "Second names for the same file"
        case .empty: "Empty files"
        }
    }

    public var explanation: String {
        switch self {
        case .unreadable:
            "DeDupe couldn't open these, so it knows nothing about their contents."
        case .cloudOnly:
            "These are stored only in the cloud. Scanning them would download them."
        case .photosLibrary:
            "Changing files inside a photo library can damage it."
        case .package:
            "Files inside a package belong to the app or project that made it."
        case .trash:
            "Items in the Trash don't count as copies, because they can disappear."
        case .hidden:
            "Hidden items usually belong to macOS or to an app."
        case .symbolicLink:
            "A link points to another item. It isn't a separate copy."
        case .sameFile:
            "These share their storage with a file already found, so they aren't separate copies."
        case .empty:
            "These files have no contents."
        }
    }
}

/// A file or folder that a scan left out, with the reason.
public struct SkippedItem: Sendable, Hashable, Identifiable {
    public let url: URL
    public let reason: SkipReason
    public let isFolder: Bool
    /// More about this item, such as a system error message.
    public let detail: String?

    public var id: URL { url }

    public init(url: URL, reason: SkipReason, isFolder: Bool, detail: String? = nil) {
        self.url = url
        self.reason = reason
        self.isFolder = isFolder
        self.detail = detail
    }
}

public struct ScanResult: Sendable {
    public internal(set) var files: [MediaFile] = []
    public internal(set) var skipped: [SkippedItem] = []
    /// Files that aren't photos or videos.
    public internal(set) var otherFileCount = 0
    /// The files counted by `otherFileCount`, if the scan was asked to list them.
    var otherFiles: [URL] = []
    public internal(set) var foldersScanned = 0

    public init() {}

    /// False when a folder couldn't be read, so photos may be missing from the result.
    public var isComplete: Bool {
        !skipped.contains { $0.reason == .unreadable && $0.isFolder }
    }

    public var totalSize: Int64 { files.reduce(0) { $0 + $1.size } }

    /// Adds files that a later step couldn't read.
    public mutating func addSkipped(_ items: [SkippedItem]) {
        skipped += items
    }

    /// Takes files off the list, for example after they were moved to the Trash.
    public mutating func forget(_ urls: Set<URL>) {
        files.removeAll { urls.contains($0.url) }
    }
}

public struct ScanProgress: Sendable, Equatable {
    public let filesFound: Int
    public let foldersScanned: Int
    public let currentFolder: String

    public init(filesFound: Int, foldersScanned: Int, currentFolder: String) {
        self.filesFound = filesFound
        self.foldersScanned = foldersScanned
        self.currentFolder = currentFolder
    }
}
