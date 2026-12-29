import Foundation
import Testing

@testable import DeDupeCore

/// One test for each result in plan.md, and for each way the check could wrongly say "safe".
@Suite struct WipeCheckTests {
    private let simulated: SimulatedDrives
    private let catalogue: Catalogue

    init() throws {
        simulated = try SimulatedDrives()
        catalogue = try simulated.openCatalogue()
    }

    private func check(
        _ target: String, searching others: [String], connected: [String]? = nil,
        onProgress: @escaping @Sendable (WorkStage) -> Void = { _ in }
    ) throws -> WipeReport {
        let connected = connected ?? [target] + others
        return try WipeCheck(catalogue: catalogue, drives: simulated.source(connected: connected))
            .run(simulated.url(target), searching: others.map(simulated.url), onProgress: onProgress)
    }

    private func remember(_ drive: String) throws {
        _ = try DuplicateScan(
            catalogue: catalogue, drives: simulated.source(connected: [drive]),
            remembersExternalDrives: true
        ).run([simulated.url(drive)])
    }

    @Test func safeWhenEverythingIsOnAnotherDisk() throws {
        try simulated.folder.add("usb/a.jpg", contents: "one")
        try simulated.folder.add("usb/deep/b.mov", contents: "two!")
        try simulated.folder.add("mac/x.jpg", contents: "one")
        try simulated.folder.add("mac/y.mov", contents: "two!")

        let report = try check("usb", searching: ["mac"])

        #expect(report.verdict == .safe)
        #expect(report.items.map(\.status) == [.verified, .verified])
        #expect(report.items[0].detail?.hasSuffix("/mac/x.jpg") == true)
    }

    @Test func oneFileWithoutACopyIsEnoughToSayNo() throws {
        try simulated.folder.add("usb/a.jpg", contents: "one")
        try simulated.folder.add("usb/b.jpg", contents: "two")  // Same size as a copy
        try simulated.folder.add("mac/x.jpg", contents: "one")

        let report = try check("usb", searching: ["mac"])

        #expect(report.verdict == .notSafe)
        #expect(report.items.map(\.status) == [.noCopy, .verified])
    }

    @Test func aCopyOnTheSameDiskIsNotEnough() throws {
        try simulated.folder.add("usb-a/a.jpg")
        try simulated.folder.add("usb-b/a.jpg")
        let report = try check("usb-a", searching: ["usb-b"])
        #expect(report.verdict == .notSafe)
        #expect(report.items.map(\.status) == [.notSeparate])
    }

    @Test func aFolderCanBeDeletedWhenItsCopiesAreElsewhereOnTheDisk() throws {
        try simulated.folder.add("mac/old/a.jpg")
        try simulated.folder.add("mac/backup/a.jpg")
        let report = try check("mac/old", searching: ["mac/backup"], connected: ["mac"])
        #expect(report.scope == .folder)
        #expect(report.verdict == .safe)
        // Searching the parent finds the same copy, and not the file itself.
        let parent = try check("mac/old", searching: ["mac"], connected: ["mac"])
        #expect(parent.items.first?.detail?.hasSuffix("/mac/backup/a.jpg") == true)
    }

    @Test func aCopyInsideTheFolderIsNotEnough() throws {
        try simulated.folder.add("mac/old/a.jpg")
        try simulated.folder.add("mac/old/.hidden/a.jpg")
        let report = try check("mac/old", searching: ["mac/old/.hidden"], connected: ["mac"])
        #expect(report.verdict == .notSafe)
        #expect(report.items.contains { $0.status == .noCopy })
    }

    @Test func aWholeDriveIsRecognised() throws {
        try simulated.folder.add("usb/a.jpg")
        #expect(try check("usb", searching: []).scope == .drive)
    }

    @Test func aCopyOnAnUnidentifiedDiskIsNotEnough() throws {
        try simulated.folder.add("usb/a.jpg")
        try simulated.folder.add("unknown/a.jpg")
        #expect(try check("usb", searching: ["unknown"]).items.map(\.status) == [.notSeparate])
        #expect(try check("unknown", searching: ["usb"]).items.map(\.status) == [.notSeparate])
    }

    @Test func aRememberedCopyIsNotEnough() throws {
        try simulated.folder.add("usb/a.jpg")
        try simulated.folder.add("blue/photos/a.jpg")
        try remember("blue")

        let report = try check("usb", searching: [])

        #expect(report.verdict == .notSafe)
        #expect(report.items.map(\.status) == [.lastSeen])
        #expect(report.items[0].detail?.hasPrefix("blue: /photos/a.jpg") == true)
    }

    @Test func theDriveItselfIsNeverItsOwnCopy() throws {
        try simulated.folder.add("usb-a/a.jpg")
        try simulated.folder.add("usb-b/a.jpg")
        try remember("usb-a")
        try remember("usb-b")
        #expect(try check("usb-a", searching: []).items.map(\.status) == [.lastSeen])
        // Now that the other partition is connected, it is known to be on the same disk.
        let report = try check("usb-a", searching: [], connected: ["usb-a", "usb-b"])
        #expect(report.items.map(\.status) == [.noCopy])
    }

    @Test func searchingTheSameDriveFindsNothing() throws {
        try simulated.folder.add("usb/a.jpg")
        let report = try check("usb", searching: ["usb"], connected: ["usb"])
        #expect(report.items.map(\.status) == [.noCopy])
    }

    @Test func otherContentsMustBeLookedAt() throws {
        try simulated.folder.add("usb/a.jpg")
        try simulated.folder.add("mac/a.jpg")
        try simulated.folder.add("usb/taxes.pdf")
        try simulated.folder.add("usb/.secret/x.txt")
        try simulated.folder.add("usb/My.photoslibrary/x.jpg")

        let report = try check("usb", searching: ["mac"])

        #expect(report.verdict == .notSafe)
        let unchecked = report.items.filter { $0.status == .notChecked }
        #expect(
            Set(unchecked.map(\.url.lastPathComponent))
                == ["taxes.pdf", ".secret", "My.photoslibrary"])
    }

    @Test func systemFilesTrashAndEmptyFilesDoNotBlock() throws {
        try simulated.folder.add("usb/a.jpg")
        try simulated.folder.add("mac/a.jpg")
        for path in [
            ".DS_Store", "._a.jpg", ".Spotlight-V100/store", ".Trashes/501/old.jpg",
            "System Volume Information/x",
        ] { try simulated.folder.add("usb/" + path) }
        try simulated.folder.add("usb/empty.jpg", contents: "")
        #expect(try check("usb", searching: ["mac"]).verdict == .safe)
    }

    @Test func aStaleHashIsNeverTrusted() throws {
        let copy = try simulated.folder.add("mac/a.jpg", contents: "good")
        try simulated.folder.add("usb/a.jpg", contents: "good")
        try remember("mac")
        // Damage the copy without changing its size or date.
        let date = try FileManager.default.attributesOfItem(atPath: copy.path)[.modificationDate]!
        let handle = try FileHandle(forWritingTo: copy)
        try handle.write(contentsOf: Data("bad!".utf8))
        try handle.close()
        try FileManager.default.setAttributes([.modificationDate: date], ofItemAtPath: copy.path)

        #expect(try check("usb", searching: ["mac"]).verdict == .notSafe)
    }

    @Test func filesAddedDuringTheCheckMakeItUnsafe() throws {
        try simulated.folder.add("usb/a.jpg")
        try simulated.folder.add("mac/a.jpg")
        let new = simulated.url("usb").appendingPathComponent("new.jpg")

        let report = try check("usb", searching: ["mac"]) { stage in
            if case .comparing = stage { try? Data("new".utf8).write(to: new) }
        }

        #expect(report.changedDuringCheck)
        #expect(report.verdict == .notSafe)
    }

    @Test func anEmptyOrMissingDriveIsNotCalledSafe() throws {
        try simulated.folder.add("mac/a.jpg")
        try FileManager.default.createDirectory(
            at: simulated.url("usb"), withIntermediateDirectories: true)
        #expect(try check("usb", searching: ["mac"]).verdict == .empty)
        #expect(try check("gone", searching: ["mac"]).verdict == .notSafe)
    }

    @Test func theTableIsSafeToOpenInASpreadsheet() throws {
        try simulated.folder.add("usb/a, \"b\".jpg")
        let csv = try check("usb", searching: []).csv()
        #expect(csv.contains("a, \"\"b\"\".jpg\""))
        #expect(csv.components(separatedBy: "\r\n").count == 3)
    }
}
