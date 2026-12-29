import Testing

@testable import DeDupeCore

@Suite struct ScanRulesTests {
    private func file(_ name: String, size: Int64 = 10) -> ItemAttributes {
        ItemAttributes(name: name, type: .file, size: size)
    }

    private func folder(_ name: String) -> ItemAttributes {
        ItemAttributes(name: name, type: .folder)
    }

    @Test func recognisesMediaWhateverTheCase() {
        #expect(ScanRules.decide(file("a.JPG")) == .media(.photo))
        #expect(ScanRules.decide(file("a.HeIc")) == .media(.photo))
        #expect(ScanRules.decide(file("a.cr3")) == .media(.photo))
        #expect(ScanRules.decide(file("a.MOV")) == .media(.video))
    }

    @Test(arguments: ["notes.txt", "jpg", "script.ts", "photo.jpg.zip"])
    func ignoresOtherFiles(name: String) {
        #expect(ScanRules.decide(file(name)) == .ignore)
    }

    @Test func recognisesFilesMadeByTheSystem() {
        #expect(ScanRules.decide(file("._IMG_1.JPG")) == .systemItem)
        #expect(ScanRules.decide(file(".DS_Store")) == .systemItem)
        #expect(ScanRules.decide(folder(".Spotlight-V100")) == .systemItem)
        #expect(ScanRules.decide(folder("System Volume Information")) == .systemItem)
    }

    @Test func skipsCloudOnlyFiles() {
        var item = file("a.jpg")
        item.isCloudOnly = true
        #expect(ScanRules.decide(item) == .skip(.cloudOnly))
        #expect(ScanRules.decide(file(".a.jpg.icloud")) == .skip(.cloudOnly))
        #expect(ScanRules.decide(file(".a.txt.icloud")) == .ignore)
    }

    @Test func skipsEmptyAndHiddenFiles() {
        #expect(ScanRules.decide(file("a.jpg", size: 0)) == .skip(.empty))
        #expect(ScanRules.decide(file(".a.jpg")) == .skip(.hidden))
        var flagged = file("a.jpg")
        flagged.hasHiddenFlag = true
        #expect(ScanRules.decide(flagged) == .skip(.hidden))
    }

    @Test func skipsProtectedFolders() {
        #expect(ScanRules.decide(folder("Photos Library.photoslibrary")) == .skip(.photosLibrary))
        #expect(ScanRules.decide(folder("Old.PHOTOSLIBRARY")) == .skip(.photosLibrary))
        #expect(ScanRules.decide(folder("Film.fcpbundle")) == .skip(.package))
        #expect(ScanRules.decide(folder(".Trashes")) == .skip(.trash))
        #expect(ScanRules.decide(folder(".git")) == .skip(.hidden))
        #expect(ScanRules.decide(folder("Holiday.2024")) == .enterFolder)
        var package = folder("Unknown.thing")
        package.isPackage = true
        #expect(ScanRules.decide(package) == .skip(.package))
    }

    @Test func skipsLinksThatCouldLeadToMedia() {
        var link = ItemAttributes(name: "a.jpg", type: .symbolicLink)
        #expect(ScanRules.decide(link) == .skip(.symbolicLink))
        link.name = "tool"
        #expect(ScanRules.decide(link) == .ignore)
        link.linksToFolder = true
        #expect(ScanRules.decide(link) == .skip(.symbolicLink))
    }
}
