import Foundation
import Testing

@testable import DeDupeCore

@Suite struct ExactMatcherTests {
    private let folder: TemporaryFolder

    init() throws { folder = try TemporaryFolder() }

    private func match() throws -> MatchResult {
        try ExactMatcher().findDuplicates(in: MediaScanner().scan([folder.url]).files)
    }

    private func names(_ group: DuplicateGroup) -> [String] { group.files.map(\.name) }

    @Test func groupsIdenticalFilesWhateverTheirName() throws {
        try folder.add("a.jpg", contents: "same")
        try folder.add("x/holiday.png", contents: "same")
        try folder.add("other.jpg", contents: "diff")
        try folder.add("longer.jpg", contents: "same but longer")

        let result = try match()

        #expect(result.groups.count == 1)
        #expect(Set(names(result.groups[0])) == ["a.jpg", "holiday.png"])
        #expect(result.problems.isEmpty)
    }

    @Test func hashIsRealSHA256() throws {
        try folder.add("a.jpg", contents: "abc")
        try folder.add("b.jpg", contents: "abc")
        #expect(
            try match().groups.first?.id
                == "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad")
    }

    /// The quick check only reads the ends, so this fails if the full comparison is left out.
    @Test func largeFilesThatDifferOnlyInTheMiddleAreNotDuplicates() throws {
        var data = Data(repeating: 7, count: 3_000_000)
        try data.write(to: folder.url.appendingPathComponent("a.mov"))
        try data.write(to: folder.url.appendingPathComponent("b.mov"))
        data[1_500_000] = 8
        try data.write(to: folder.url.appendingPathComponent("c.mov"))

        let groups = try match().groups

        #expect(groups.map(names) == [["a.mov", "b.mov"]])
    }

    @Test func largestSavingComesFirst() throws {
        for name in ["a1.jpg", "a2.jpg"] { try folder.add(name, contents: "12") }
        for name in ["b1.jpg", "b2.jpg"] { try folder.add(name, contents: "1234567") }
        #expect(try match().groups.map(\.extraSize) == [7, 2])
    }

    @Test func aFileChangedAfterTheScanIsReportedNotMatched() throws {
        try folder.add("a.jpg", contents: "same")
        let changed = try folder.add("b.jpg", contents: "same")
        let files = try MediaScanner().scan([folder.url]).files
        try Data("diff".utf8).write(to: changed)

        let result = try ExactMatcher().findDuplicates(in: files)

        #expect(result.groups.isEmpty)
        #expect(result.problems.map(\.url.lastPathComponent) == ["b.jpg"])
    }

    @Test func progressIsAFraction() {
        #expect(MatchProgress(bytesRead: 5, totalBytes: 10).fraction == 0.5)
        #expect(MatchProgress(bytesRead: 0, totalBytes: 0).fraction == 0)
    }

    @Test(arguments: [
        ("IMG.jpg", "IMG copy.jpg"), ("IMG.jpg", "IMG copy 2.jpg"), ("IMG.jpg", "IMG (1).jpg"),
        ("IMG.jpg", "Copy of IMG.jpg"), ("z/IMG.jpg", "a copy/IMG.jpg"),
    ])
    func prefersTheOriginalOverACopy(original: String, copy: String) throws {
        // The copy is older, so the name has to matter more than the date.
        let old = try folder.add(copy)
        try folder.add(original)
        try FileManager.default.setAttributes(
            [.modificationDate: Date(timeIntervalSince1970: 1)], ofItemAtPath: old.path)

        let group = try #require(try match().groups.first)

        #expect(group.suggestedKeeper.url.path.hasSuffix("/" + original))
        #expect(group.reason.contains("looks like a copy"))
    }

    @Test func prefersTheEarliestDate() throws {
        try folder.add("a.jpg")
        let old = try folder.add("b.jpg")
        try FileManager.default.setAttributes(
            [.modificationDate: Date(timeIntervalSince1970: 1)], ofItemAtPath: old.path)
        let group = try #require(try match().groups.first)
        #expect(group.suggestedKeeper.name == "b.jpg")
        #expect(group.reason.contains("earliest date"))
    }

    @Test func keepsAndMarksLinkedFiles() throws {
        try folder.add("a.heic", contents: "photo")
        try folder.add("live/IMG.HEIC", contents: "photo")
        try folder.add("live/IMG.MOV", contents: "video!")
        let group = try #require(try match().groups.first)
        #expect(group.suggestedKeeper.name == "IMG.HEIC")
        #expect(group.linkedFiles.map(\.lastPathComponent) == ["IMG.HEIC"])
    }

    @Test func recognisesRawPairsButNotTwoPhotos() throws {
        for name in ["a.CR3", "a.JPG", "b.heic", "b.jpg"] { try folder.add(name) }
        let linked = LinkedFiles.find(in: try MediaScanner().scan([folder.url]).files)
        #expect(Set(linked.map(\.lastPathComponent)) == ["a.CR3", "a.JPG"])
    }
}
