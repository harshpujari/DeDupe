import Foundation
import Testing

@testable import DeDupeCore

@Suite struct MediaScannerTests {
    private let folder: TemporaryFolder
    private let scanner = MediaScanner()

    init() throws { folder = try TemporaryFolder() }

    private func names(_ result: ScanResult) -> [String] { result.files.map(\.name) }

    private func reasons(_ result: ScanResult) -> [String: SkipReason] {
        Dictionary(uniqueKeysWithValues: result.skipped.map { ($0.url.lastPathComponent, $0.reason) })
    }

    @Test func findsMediaInSubfolders() throws {
        try folder.add("a.jpg", contents: "12345")
        try folder.add("trip/day 1/b.mov")
        try folder.add("trip/été 📷.heic")
        try folder.add("notes.txt")

        let result = try scanner.scan([folder.url])

        #expect(Set(names(result)) == ["a.jpg", "b.mov", "été 📷.heic"])
        #expect(result.files.first { $0.name == "a.jpg" }?.size == 5)
        #expect(result.files.first { $0.name == "b.mov" }?.kind == .video)
        #expect(result.otherFileCount == 1)
        #expect(result.foldersScanned == 3)
        #expect(result.skipped.isEmpty)
        #expect(result.isComplete)
    }

    @Test func readsTheModifiedDate() throws {
        let file = try folder.add("a.jpg")
        let date = Date(timeIntervalSince1970: 1_600_000_000)
        try FileManager.default.setAttributes([.modificationDate: date], ofItemAtPath: file.path)

        let found = try #require(try scanner.scan([folder.url]).files.first)
        #expect(abs(found.modified.timeIntervalSince(date)) < 1)
    }

    @Test func explainsEverythingItSkips() throws {
        try folder.add("keep.jpg")
        try folder.add("My.photoslibrary/originals/x.jpg")
        try folder.add(".Trashes/501/x.jpg")
        try folder.add(".cache/x.jpg")
        try folder.add("empty.jpg", contents: "")
        try folder.add(".cloud.jpg.icloud")

        let result = try scanner.scan([folder.url])

        #expect(names(result) == ["keep.jpg"])
        #expect(
            reasons(result) == [
                "My.photoslibrary": .photosLibrary, ".Trashes": .trash, ".cache": .hidden,
                "empty.jpg": .empty, ".cloud.jpg.icloud": .cloudOnly,
            ])
    }

    @Test func doesNotCountLinksAsCopies() throws {
        let original = try folder.add("a.jpg")
        let manager = FileManager.default
        try manager.linkItem(at: original, to: folder.url.appendingPathComponent("hard.jpg"))
        try manager.createSymbolicLink(
            at: folder.url.appendingPathComponent("soft.jpg"), withDestinationURL: original)
        // A link back to its own parent would loop forever if it were followed.
        try manager.createSymbolicLink(
            at: folder.url.appendingPathComponent("loop"), withDestinationURL: folder.url)

        let result = try scanner.scan([folder.url])

        #expect(names(result) == ["a.jpg"])
        #expect(
            reasons(result) == [
                "hard.jpg": .sameFile, "soft.jpg": .symbolicLink, "loop": .symbolicLink,
            ])
    }

    @Test func realCopiesAreBothListed() throws {
        try folder.add("a.jpg", contents: "same")
        try folder.add("b/a.jpg", contents: "same")
        #expect(try scanner.scan([folder.url]).files.count == 2)
    }

    @Test func overlappingFoldersAreScannedOnce() throws {
        try folder.add("sub/a.jpg")
        let sub = folder.url.appendingPathComponent("sub")

        let result = try scanner.scan([sub, folder.url, folder.url])

        #expect(names(result) == ["a.jpg"])
        #expect(result.skipped.isEmpty)
    }

    @Test func scansAHiddenFolderOnlyWhenChosen() throws {
        try folder.add(".private/a.jpg")
        let hidden = folder.url.appendingPathComponent(".private")
        #expect(try scanner.scan([folder.url]).files.isEmpty)
        #expect(try scanner.scan([hidden]).files.count == 1)
    }

    @Test func refusesAFolderInsideAPhotoLibrary() throws {
        try folder.add("My.photoslibrary/originals/x.jpg")
        let inside = folder.url.appendingPathComponent("My.photoslibrary/originals")

        let result = try scanner.scan([inside])

        #expect(result.files.isEmpty)
        #expect(result.skipped.map(\.reason) == [.photosLibrary])
    }

    @Test func aMissingFolderMakesTheScanIncomplete() throws {
        try folder.add("a.jpg")
        let missing = folder.url.appendingPathComponent("unplugged")

        let result = try scanner.scan([folder.url, missing])

        #expect(names(result) == ["a.jpg"])
        #expect(result.skipped.map(\.reason) == [.unreadable])
        #expect(result.skipped.first?.detail != nil)
        #expect(!result.isComplete)
    }

    // The administrator can read everything, so this rule can't be tested as that user.
    @Test(.enabled(if: getuid() != 0))
    func reportsItemsWithoutPermission() throws {
        let file = try folder.add("a.jpg")
        try folder.add("locked/b.jpg")
        let locked = folder.url.appendingPathComponent("locked")
        let manager = FileManager.default
        try manager.setAttributes([.posixPermissions: 0], ofItemAtPath: file.path)
        try manager.setAttributes([.posixPermissions: 0], ofItemAtPath: locked.path)
        defer { try? manager.setAttributes([.posixPermissions: 0o700], ofItemAtPath: locked.path) }

        let result = try scanner.scan([folder.url])

        #expect(result.files.isEmpty)
        #expect(reasons(result) == ["a.jpg": .unreadable, "locked": .unreadable])
        #expect(!result.isComplete)
    }

    @Test func stopsWhenCancelled() async throws {
        try folder.add("a.jpg")
        let url = folder.url
        let task = Task {
            while !Task.isCancelled { await Task.yield() }
            return try MediaScanner().scan([url])
        }
        task.cancel()
        await #expect(throws: CancellationError.self) { try await task.value }
    }

    @Test func neverChangesTheFolder() throws {
        try folder.add("a.jpg")
        try folder.add("b/c.mov")
        let before = try FileManager.default.subpathsOfDirectory(atPath: folder.url.path).sorted()
        _ = try scanner.scan([folder.url])
        let after = try FileManager.default.subpathsOfDirectory(atPath: folder.url.path).sorted()
        #expect(before == after)
    }
}
