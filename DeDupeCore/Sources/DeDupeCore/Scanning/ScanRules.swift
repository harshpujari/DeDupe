import Foundation

/// Decides what a scan does with one item. Has no side effects, so every rule can be tested.
enum ScanRules {
    enum Decision: Equatable {
        case media(MediaKind)
        case enterFolder
        case skip(SkipReason)
        /// Not a photo or video.
        case ignore
        /// Made by macOS or Windows for its own use, and recreated when needed.
        case systemItem
    }

    static func decide(_ item: ItemAttributes) -> Decision {
        if systemNames.contains(item.name.lowercased()) { return .systemItem }
        return switch item.type {
        case .folder: decideFolder(item)
        case .file: decideFile(item)
        case .symbolicLink:
            item.linksToFolder || mediaKind(ofName: item.name) != nil
                ? .skip(.symbolicLink) : .ignore
        case .other: .ignore
        }
    }

    private static func decideFolder(_ item: ItemAttributes) -> Decision {
        if let reason = protectedFolderReason(name: item.name) { return .skip(reason) }
        if item.isPackage { return .skip(.package) }
        if item.name.hasPrefix(".") || item.hasHiddenFlag { return .skip(.hidden) }
        return .enterFolder
    }

    private static func decideFile(_ item: ItemAttributes) -> Decision {
        // Older versions of macOS replace "photo.jpg" with ".photo.jpg.icloud".
        if item.name.hasPrefix("."), item.name.hasSuffix(".icloud") {
            let original = String(item.name.dropFirst().dropLast(".icloud".count))
            return mediaKind(ofName: original) == nil ? .ignore : .skip(.cloudOnly)
        }
        // On drives not formatted for Mac, macOS stores extra details for "photo.jpg"
        // in "._photo.jpg". It has a photo's extension but is not a photo.
        if item.name.hasPrefix("._") { return .systemItem }
        guard let kind = mediaKind(ofName: item.name) else { return .ignore }
        if item.name.hasPrefix(".") || item.hasHiddenFlag { return .skip(.hidden) }
        if item.isCloudOnly { return .skip(.cloudOnly) }
        if item.size == 0 { return .skip(.empty) }
        return .media(kind)
    }

    /// Folders that are never scanned, even when the user picks them or a folder inside them.
    static func protectedFolderReason(name: String) -> SkipReason? {
        let lowercased = name.lowercased()
        if trashNames.contains(lowercased) { return .trash }
        let ext = (lowercased as NSString).pathExtension
        if photoLibraryExtensions.contains(ext) { return .photosLibrary }
        if packageExtensions.contains(ext) { return .package }
        return nil
    }

    private static func mediaKind(ofName name: String) -> MediaKind? {
        MediaKind(fileExtension: (name as NSString).pathExtension)
    }

    private static let systemNames: Set<String> = [
        ".ds_store", ".spotlight-v100", ".fseventsd", ".temporaryitems", ".apdisk", ".localized",
        ".documentrevisions-v100", "system volume information", "thumbs.db", "desktop.ini",
    ]
    private static let trashNames: Set<String> = [".trash", ".trashes", "$recycle.bin"]
    private static let photoLibraryExtensions: Set<String> = [
        "photoslibrary", "photolibrary", "migratedphotolibrary", "aplibrary",
    ]
    // macOS only recognises a package when the app that made it is installed.
    private static let packageExtensions: Set<String> = [
        "app", "bundle", "framework", "fcpbundle", "imovielibrary", "tvlibrary", "lrdata",
    ]
}
