import Foundation

#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#endif

/// Identifies a file on disk, whatever path was used to reach it.
public struct FileIdentity: Hashable, Sendable {
    let device: UInt64
    let inode: UInt64
}

extension stat {
    var identity: FileIdentity {
        FileIdentity(
            device: UInt64(truncatingIfNeeded: st_dev), inode: UInt64(truncatingIfNeeded: st_ino))
    }

    var modified: Date {
        #if canImport(Darwin)
        let time = st_mtimespec
        #else
        let time = st_mtim
        #endif
        return Date(
            timeIntervalSince1970: Double(time.tv_sec) + Double(time.tv_nsec) / 1_000_000_000)
    }
}

struct SystemError: Error, Equatable {
    let code: Int32
    var message: String { String(cString: strerror(code)) }
}

/// What the scan rules need to know about an item. Reading it never opens the file,
/// so it can't trigger a cloud download.
struct ItemAttributes: Sendable {
    enum ItemType: Sendable { case file, folder, symbolicLink, other }

    var name: String
    var type: ItemType
    var size: Int64 = 0
    var modified = Date(timeIntervalSince1970: 0)
    var identity = FileIdentity(device: 0, inode: 0)
    /// The contents are in the cloud and not on this Mac.
    var isCloudOnly = false
    var hasHiddenFlag = false
    /// macOS shows this folder as a single item.
    var isPackage = false
    var linksToFolder = false

    static func read(path: String) throws(SystemError) -> ItemAttributes {
        var info = stat()
        guard lstat(path, &info) == 0 else { throw SystemError(code: errno) }

        let type: ItemType
        switch info.st_mode & S_IFMT {
        case S_IFREG: type = .file
        case S_IFDIR: type = .folder
        case S_IFLNK: type = .symbolicLink
        default: type = .other
        }

        var attributes = ItemAttributes(name: (path as NSString).lastPathComponent, type: type)
        attributes.size = Int64(info.st_size)
        attributes.identity = info.identity
        attributes.modified = info.modified

        #if canImport(Darwin)
        let hiddenFlag: UInt32 = 0x0000_8000  // UF_HIDDEN
        let datalessFlag: UInt32 = 0x4000_0000  // SF_DATALESS
        attributes.hasHiddenFlag = info.st_flags & hiddenFlag != 0
        attributes.isCloudOnly = info.st_flags & datalessFlag != 0
        if type == .folder {
            let values = try? URL(fileURLWithPath: path, isDirectory: true)
                .resourceValues(forKeys: [.isPackageKey])
            attributes.isPackage = values?.isPackage ?? false
        }
        #endif

        if type == .symbolicLink {
            var target = stat()
            attributes.linksToFolder =
                stat(path, &target) == 0 && target.st_mode & S_IFMT == S_IFDIR
        }
        return attributes
    }
}
