import Foundation

/// A mounted volume.
public struct Drive: Sendable, Hashable {
    /// Stays the same when the drive is renamed or plugged in again. Drives without one
    /// can be scanned, but not remembered.
    public let uuid: String?
    public let name: String
    public let mountPath: String
    /// Identifies the physical disk. Nil when it isn't known, as with disk images, which are
    /// files that could themselves be stored on any disk.
    public let diskID: String?
    /// Can be unplugged or ejected.
    public let isExternal: Bool

    /// True only when the two are known to be on different physical disks.
    func isSeparate(from other: Drive) -> Bool {
        guard let diskID, let otherID = other.diskID else { return false }
        return diskID != otherID
    }

    /// The path from the top of the drive, which doesn't depend on where it is mounted.
    func relativePath(_ path: String) -> String {
        // The startup disk also appears at "/", so its files often don't start with its
        // mount path. Those keep their full path.
        guard mountPath != "/", path.hasPrefix(mountPath + "/") || path == mountPath else {
            return path
        }
        return String(path.dropFirst(mountPath.count))
    }
}

/// How to find out about drives. Tests replace this with simulated drives.
struct DriveSource: Sendable {
    /// Where the volume that holds a path is mounted.
    var mountPath: @Sendable (_ path: String) -> String?
    var describe: @Sendable (_ mountPath: String) -> Drive?
    var allMountPaths: @Sendable () -> [String]
}

/// Looks up drives, asking the system only once about each.
final class DriveLookup {
    private let source: DriveSource
    private var byFolder: [String: Drive?] = [:]
    private var byMount: [String: Drive?] = [:]

    init(_ source: DriveSource) { self.source = source }

    func drive(of file: MediaFile) -> Drive? { drive(ofFolder: file.folderPath) }

    func drive(ofFolder path: String) -> Drive? {
        if let known = byFolder[path] { return known }
        let drive = source.mountPath(path).flatMap(describe)
        byFolder[path] = .some(drive)
        return drive
    }

    func mountedDrives() -> [Drive] { source.allMountPaths().compactMap(describe) }

    private func describe(_ mountPath: String) -> Drive? {
        if let known = byMount[mountPath] { return known }
        let drive = source.describe(mountPath)
        byMount[mountPath] = .some(drive)
        return drive
    }
}
