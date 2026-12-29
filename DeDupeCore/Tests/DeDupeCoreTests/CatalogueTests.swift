import Foundation
import Testing

@testable import DeDupeCore

@Suite struct CatalogueTests {
    private let simulated: SimulatedDrives
    private let catalogue: Catalogue

    init() throws {
        simulated = try SimulatedDrives()
        catalogue = try simulated.openCatalogue()
    }

    private func scan(_ drives: String..., remember: Bool = true) throws -> DuplicateScanResult {
        try DuplicateScan(
            catalogue: catalogue, drives: simulated.source(connected: drives),
            remembersExternalDrives: remember
        ).run(drives.map(simulated.url))
    }

    @Test func knowsWhatIsOnAnUnpluggedDrive() throws {
        try simulated.folder.add("mac/a.jpg", contents: "holiday")
        try simulated.folder.add("mac/b.jpg", contents: "only here")
        try simulated.folder.add("usb/old/x.jpg", contents: "holiday")
        _ = try scan("usb")

        let result = try scan("mac")

        #expect(result.groups.isEmpty)
        #expect(result.offlineCopies.count == 1)
        let copy = try #require(
            result.offlineCopies.first { $0.key.lastPathComponent == "a.jpg" }?.value.first)
        #expect(copy.driveName == "usb")
        #expect(copy.path == "/old/x.jpg")
        #expect(result.catalogueError == nil)
    }

    @Test func connectedDrivesAreNotCalledOffline() throws {
        try simulated.folder.add("mac/a.jpg", contents: "holiday")
        try simulated.folder.add("usb/x.jpg", contents: "holiday")
        _ = try scan("usb")
        let result = try scan("mac", "usb")
        #expect(result.offlineCopies.isEmpty)
        #expect(result.groups.count == 1)
    }

    @Test func externalFilesAreOnlyReadInFullWhenAsked() throws {
        try simulated.folder.add("usb/x.jpg")
        _ = try scan("usb", remember: false)
        #expect(try catalogue.drives().map(\.knownFileCount) == [0])
        #expect(try catalogue.drives().map(\.fileCount) == [1])
        _ = try scan("usb")
        #expect(try catalogue.drives().map(\.knownFileCount) == [1])
    }

    @Test func reusesHashesOnlyForUnchangedFiles() throws {
        try simulated.folder.add("mac/a.jpg", contents: "same")
        try simulated.folder.add("mac/b.jpg", contents: "same")
        let source = simulated.source(connected: ["mac"])
        #expect(try scan("mac").groups.count == 1)

        let files = try MediaScanner().scan([simulated.url("mac")]).files
        let drive = try #require(DriveLookup(source).drive(of: files[0]))
        #expect(try catalogue.hash(of: files[0], on: drive) != nil)

        // Same length, different contents
        try simulated.folder.add("mac/b.jpg", contents: "diff")
        let changed = try MediaScanner().scan([simulated.url("mac")]).files[1]
        #expect(try catalogue.hash(of: changed, on: drive) == nil)
        #expect(try scan("mac").groups.isEmpty)
    }

    @Test func aSecondScanReadsNothing() throws {
        for name in ["a", "b"] {
            try Data(repeating: 1, count: 500_000).write(
                to: simulated.folder.add("mac/\(name).jpg"))
        }
        _ = try scan("mac")
        let drive = simulated.source(connected: ["mac"])
        let catalogue = catalogue
        let files = try MediaScanner().scan([simulated.url("mac")]).files
        let lookup = DriveLookup(drive)
        let result = try ExactMatcher().findDuplicates(
            in: files, knownHash: { try? catalogue.hash(of: $0, on: lookup.drive(of: $0)!) },
            onHash: { file, _ in Issue.record("\(file.name) was read again") })
        #expect(result.groups.count == 1)
    }

    @Test func forgetsFilesThatAreGone() throws {
        let gone = try simulated.folder.add("usb/sub/x.jpg", contents: "holiday")
        try simulated.folder.add("usb/y.jpg", contents: "other")
        try simulated.folder.add("mac/a.jpg", contents: "holiday")
        _ = try scan("usb")
        try FileManager.default.removeItem(at: gone)
        _ = try scan("usb")
        #expect(try catalogue.drives().map(\.fileCount) == [1])
        #expect(try scan("mac").offlineCopies.isEmpty)
    }

    @Test func scanningOneFolderKeepsTheRestOfTheDrive() throws {
        try simulated.folder.add("usb/one/x.jpg")
        try simulated.folder.add("usb/one more/y.jpg")
        _ = try scan("usb")
        _ = try DuplicateScan(
            catalogue: catalogue, drives: simulated.source(connected: ["usb"]),
            remembersExternalDrives: true
        ).run([simulated.url("usb/one")])
        #expect(try catalogue.drives().map(\.fileCount) == [2])
    }

    @Test func forgetsTrashedFilesAndWholeDrives() throws {
        try simulated.folder.add("usb/x.jpg", contents: "1")
        try simulated.folder.add("usb/y.jpg", contents: "22")
        let result = try scan("usb")
        DuplicateScan(
            catalogue: catalogue, drives: simulated.source(connected: ["usb"]),
            remembersExternalDrives: true
        ).forget([result.scan.files[0]])
        #expect(try catalogue.drives().map(\.fileCount) == [1])
        try catalogue.forgetDrive("uuid-usb")
        #expect(try catalogue.drives().isEmpty)
    }

    @Test func staysOnDiskAfterReopening() throws {
        try simulated.folder.add("usb/it's \"été\".jpg")
        _ = try scan("usb")
        let reopened = try simulated.openCatalogue()
        #expect(try reopened.drives().map(\.knownFileCount) == [1])
    }

    @Test func worksWithoutACatalogue() throws {
        for name in ["a", "b"] { try simulated.folder.add("mac/\(name).jpg") }
        let result = try DuplicateScan(
            catalogue: nil, drives: simulated.source(connected: ["mac"]),
            remembersExternalDrives: true
        ).run([simulated.url("mac")])
        #expect(result.groups.count == 1)
    }
}
