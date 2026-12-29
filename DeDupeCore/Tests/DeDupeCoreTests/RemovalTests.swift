import Foundation
import Testing

@testable import DeDupeCore

/// One test for each safety rule in plan.md that applies to removal.
@Suite struct RemovalTests {
    private let folder: TemporaryFolder
    private let trash: TemporaryFolder

    init() throws {
        folder = try TemporaryFolder()
        trash = try TemporaryFolder()
    }

    private var remover: DuplicateRemover {
        let trashURL = trash.url
        return DuplicateRemover { url in
            let name = UUID().uuidString + "-" + url.lastPathComponent
            try FileManager.default.moveItem(at: url, to: trashURL.appendingPathComponent(name))
        }
    }

    private func selection() throws -> RemovalSelection {
        let files = try MediaScanner().scan([folder.url]).files
        return RemovalSelection(groups: try ExactMatcher().findDuplicates(in: files).groups)
    }

    private func exists(_ name: String) -> Bool {
        FileManager.default.fileExists(atPath: folder.url.appendingPathComponent(name).path)
    }

    private func trashCount() throws -> Int {
        try FileManager.default.contentsOfDirectory(atPath: trash.url.path).count
    }

    @Test func movesTheExtrasToTheTrash() throws {
        for name in ["a.jpg", "a copy.jpg", "a copy 2.jpg"] { try folder.add(name) }

        let report = remover.remove(try selection())

        #expect(report.trashed.count == 2)
        #expect(report.skipped.isEmpty)
        #expect(report.trashedSize == 8)
        #expect(exists("a.jpg"))
        #expect(!exists("a copy.jpg"))
        #expect(try trashCount() == 2)
    }

    @Test func theLastCopyCannotBeSelected() throws {
        for name in ["a.jpg", "b.jpg", "c.jpg"] { try folder.add(name) }
        var selection = try selection()
        let group = try #require(selection.groups.first)

        for file in group.files { selection.setSelected(true, file, in: group) }

        #expect(selection.selected.count == 2)
        #expect(!selection.canSelect(group.suggestedKeeper, in: group))

        // Freeing another copy makes it possible to change which one stays.
        selection.setSelected(false, group.files[1], in: group)
        selection.setSelected(true, group.files[0], in: group)
        #expect(selection.isSelected(group.files[0]))
        #expect(selection.selected.count == 2)
    }

    @Test func nothingIsRemovedWhenTheKeptCopyIsGone() throws {
        for name in ["a.jpg", "a copy.jpg"] { try folder.add(name) }
        let selection = try selection()
        try FileManager.default.removeItem(at: folder.url.appendingPathComponent("a.jpg"))

        let report = remover.remove(selection)

        #expect(report.trashed.isEmpty)
        #expect(report.skipped.count == 1)
        #expect(exists("a copy.jpg"))
    }

    @Test func nothingIsRemovedWhenTheKeptCopyChanged() throws {
        for name in ["a.jpg", "a copy.jpg"] { try folder.add(name) }
        let selection = try selection()
        try folder.add("a.jpg", contents: "edit")  // Same length, different contents

        #expect(remover.remove(selection).trashed.isEmpty)
        #expect(exists("a copy.jpg"))
    }

    @Test func aFileThatChangedIsNotRemoved() throws {
        for name in ["a.jpg", "a copy.jpg"] { try folder.add(name) }
        let selection = try selection()
        try folder.add("a copy.jpg", contents: "my new edit")

        let report = remover.remove(selection)

        #expect(report.trashed.isEmpty)
        #expect(report.skipped.first?.message == FileProblem.changed.message)
        #expect(exists("a copy.jpg"))
    }

    @Test func aKeptCopyReplacedByALinkIsNotTrusted() throws {
        let keeper = try folder.add("a.jpg")
        let extra = try folder.add("a copy.jpg")
        let selection = try selection()
        try FileManager.default.removeItem(at: keeper)
        try FileManager.default.createSymbolicLink(at: keeper, withDestinationURL: extra)

        #expect(remover.remove(selection).trashed.isEmpty)
        #expect(exists("a copy.jpg"))
    }

    @Test func aDriveWithoutATrashKeepsItsFiles() throws {
        struct NoTrash: Error {}
        for name in ["a.jpg", "a copy.jpg"] { try folder.add(name) }

        let report = DuplicateRemover { _ in throw NoTrash() }.remove(try selection())

        #expect(report.trashed.isEmpty)
        #expect(report.skipped.count == 1)
        #expect(exists("a copy.jpg"))
    }

    @Test func linkedFilesAreNeverPreselected() throws {
        for place in ["one", "two"] {
            try folder.add("\(place)/IMG.HEIC", contents: "photo")
            try folder.add("\(place)/IMG.MOV", contents: "video!")
        }
        let selection = try selection()
        #expect(selection.groups.count == 2)
        #expect(selection.selected.isEmpty)
    }

    @Test func removedFilesLeaveTheList() throws {
        for name in ["a.jpg", "b.jpg", "c.jpg"] { try folder.add(name) }
        for name in ["d.png", "e.png"] { try folder.add(name, contents: "other") }
        var selection = try selection()
        let three = try #require(selection.groups.first { $0.files.count == 3 })
        let two = try #require(selection.groups.first { $0.files.count == 2 })

        selection.forget([three.files[2].url, two.files[1].url])

        #expect(selection.groups.map(\.files.count) == [2])
        #expect(selection.selected == [three.files[1].url])
    }

    @Test func stoppingLeavesTheRestInPlace() async throws {
        for name in ["a.jpg", "a copy.jpg"] { try folder.add(name) }
        let selection = try selection()
        let remover = remover
        let task = Task {
            while !Task.isCancelled { await Task.yield() }
            return remover.remove(selection)
        }
        task.cancel()
        let report = await task.value
        #expect(report.wasStopped)
        #expect(report.trashed.isEmpty)
        #expect(exists("a copy.jpg"))
    }
}
