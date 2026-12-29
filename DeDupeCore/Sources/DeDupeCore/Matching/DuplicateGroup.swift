import Foundation

/// Files whose contents are identical.
public struct DuplicateGroup: Sendable, Identifiable {
    /// The SHA-256 hash of the contents.
    public let id: String
    /// At least two files, with the one suggested to keep first.
    public let files: [MediaFile]
    /// Why the first file is suggested, in one sentence.
    public let reason: String
    /// Files that belong with another file, such as the video of a Live Photo.
    public let linkedFiles: Set<URL>

    public var suggestedKeeper: MediaFile { files[0] }
    public var fileSize: Int64 { files[0].size }
    /// The size of every copy except one.
    public var extraSize: Int64 { fileSize * Int64(files.count - 1) }

    /// Returns nil unless there are at least two files.
    init?(id: String, files: [MediaFile], linkedFiles: Set<URL>) {
        guard files.count > 1 else { return nil }
        let ranked = files.map { Rank($0, isLinked: linkedFiles.contains($0.url)) }.sorted()
        self.id = id
        self.files = ranked.map(\.file)
        self.reason = ranked[0].reasonToPrefer(over: ranked[1])
        self.linkedFiles = linkedFiles.intersection(files.map(\.url))
    }

    /// The group without some of its files, or nil if no duplicates are left.
    func without(_ urls: Set<URL>) -> DuplicateGroup? {
        DuplicateGroup(
            id: id, files: files.filter { !urls.contains($0.url) }, linkedFiles: linkedFiles)
    }
}

/// Orders identical files by which one is best to keep.
private struct Rank: Comparable {
    let file: MediaFile
    private let isLinked: Bool
    private let nameIsCopy: Bool
    private let copyFolders: Int
    private let depth: Int

    init(_ file: MediaFile, isLinked: Bool) {
        self.file = file
        self.isLinked = isLinked
        nameIsCopy = Self.looksLikeCopy(file.url.deletingPathExtension().lastPathComponent)
        let folders = file.url.deletingLastPathComponent().pathComponents
        copyFolders = folders.filter(Self.looksLikeCopy).count
        depth = folders.count
    }

    static func == (a: Rank, b: Rank) -> Bool { a.file == b.file }

    static func < (a: Rank, b: Rank) -> Bool {
        if a.isLinked != b.isLinked { return a.isLinked }
        if a.nameIsCopy != b.nameIsCopy { return b.nameIsCopy }
        if a.copyFolders != b.copyFolders { return a.copyFolders < b.copyFolders }
        if a.file.modified != b.file.modified { return a.file.modified < b.file.modified }
        if a.depth != b.depth { return a.depth < b.depth }
        return a.file.url.path < b.file.url.path
    }

    /// Must check the same things as `<`, in the same order.
    func reasonToPrefer(over other: Rank) -> String {
        if isLinked != other.isLinked {
            return "It belongs with another file, such as a Live Photo's video or a RAW file."
        }
        if nameIsCopy != other.nameIsCopy {
            return "The other file's name looks like a copy."
        }
        if copyFolders != other.copyFolders {
            return "The other file is in a folder that looks like a copy."
        }
        if file.modified != other.file.modified { return "It has the earliest date." }
        if depth != other.depth { return "It is in fewer nested folders." }
        return "The files are equally good, so the first one by location was picked."
    }

    /// Matches "IMG copy", "IMG copy 2", "IMG (1)" and "Copy of IMG".
    private static func looksLikeCopy(_ name: String) -> Bool {
        let name = name.lowercased()
        if name.hasPrefix("copy of ") { return true }
        return name.range(
            of: #"( copy( \d+)?| ?\(\d{1,2}\))$"#, options: .regularExpression) != nil
    }
}
