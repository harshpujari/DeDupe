import Foundation

@testable import DeDupeCore

/// Pretends that folders are drives, so that tests can plug them in and out.
struct SimulatedDrives {
    let folder: TemporaryFolder
    let root: String

    init() throws {
        folder = try TemporaryFolder()
        root = resolvedPath(folder.url)
    }

    func url(_ drive: String) -> URL { URL(fileURLWithPath: root + "/" + drive) }

    /// The name before the dash is the physical disk: "usb-a" and "usb-b" are two partitions of
    /// one disk. A disk called "unknown" can't be identified, and "mac" is built in.
    func source(connected: [String]) -> DriveSource {
        let root = root
        return DriveSource(
            mountPath: { path in
                connected.map { root + "/" + $0 }.first { path == $0 || path.hasPrefix($0 + "/") }
            },
            describe: { mountPath in
                let name = String(mountPath.dropFirst(root.count + 1))
                let disk = String(name.split(separator: "-")[0])
                return Drive(
                    uuid: "uuid-" + name, name: name, mountPath: mountPath,
                    diskID: disk == "unknown" ? nil : disk, isExternal: disk != "mac")
            },
            allMountPaths: { connected.map { root + "/" + $0 } }
        )
    }

    func openCatalogue() throws -> Catalogue { try Catalogue(path: root + "/catalogue.sqlite") }
}
