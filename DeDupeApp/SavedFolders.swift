import Foundation

/// A folder from the list that can't be opened now, usually because its drive isn't plugged in.
struct SavedFolder: Codable, Hashable, Identifiable {
    /// Where the folder was the last time it could be opened.
    let path: String
    /// Lets macOS find the folder again, and gives DeDupe permission to open it.
    let bookmark: Data

    var id: String { path }
    var name: String { (path as NSString).lastPathComponent }
}

/// How to keep access to folders between launches. Tests can replace this.
struct FolderAccess {
    var makeBookmark: (URL) throws -> Data
    var resolveBookmark: (Data) throws -> (url: URL, isStale: Bool)
    var start: (URL) -> Bool
    var stop: (URL) -> Void
    var exists: (URL) -> Bool = { FileManager.default.fileExists(atPath: $0.path) }
}

#if os(macOS)
extension FolderAccess {
    static let system = FolderAccess(
        makeBookmark: { try $0.bookmarkData(options: .withSecurityScope) },
        resolveBookmark: { bookmark in
            var isStale = false
            // Without the last two options, macOS could try to connect to a network drive or
            // show a window while DeDupe starts.
            let url = try URL(
                resolvingBookmarkData: bookmark,
                options: [.withSecurityScope, .withoutUI, .withoutMounting],
                bookmarkDataIsStale: &isStale)
            return (url, isStale)
        },
        start: { $0.startAccessingSecurityScopedResource() },
        stop: { $0.stopAccessingSecurityScopedResource() }
    )
}
#endif
