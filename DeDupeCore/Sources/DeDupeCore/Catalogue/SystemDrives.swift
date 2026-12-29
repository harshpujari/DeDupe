import Foundation

#if os(macOS)
import Darwin
import IOKit

extension DriveSource {
    static let system = DriveSource(
        mountPath: { path in fileSystem(at: path)?.mountPath },
        describe: { mountPath in
            guard let device = fileSystem(at: mountPath)?.device else { return nil }
            let url = URL(fileURLWithPath: mountPath, isDirectory: true)
            let values = try? url.resourceValues(forKeys: [
                .volumeUUIDStringKey, .volumeLocalizedNameKey, .volumeIsInternalKey,
                .volumeIsRemovableKey, .volumeIsEjectableKey,
            ])
            // The user's files are on a hidden partner of the startup disk. Show the name
            // that Finder shows.
            func name(of values: URLResourceValues?) -> String? {
                guard mountPath == "/System/Volumes/Data" else { return values?.volumeLocalizedName }
                return try? URL(fileURLWithPath: "/", isDirectory: true)
                    .resourceValues(forKeys: [.volumeLocalizedNameKey]).volumeLocalizedName
            }
            let isExternal =
                values?.volumeIsInternal != true || values?.volumeIsRemovable == true
                || values?.volumeIsEjectable == true
            return Drive(
                uuid: values?.volumeUUIDString,
                name: name(of: values) ?? url.lastPathComponent,
                mountPath: mountPath,
                diskID: diskID(device: device),
                isExternal: isExternal
            )
        },
        allMountPaths: {
            let urls = FileManager.default.mountedVolumeURLs(
                includingResourceValuesForKeys: nil, options: [.skipHiddenVolumes])
            return (urls ?? []).map(\.path)
        }
    )

    private static func fileSystem(at path: String) -> (mountPath: String, device: String)? {
        var info = statfs()
        guard statfs(path, &info) == 0 else { return nil }
        return (string(info.f_mntonname), string(info.f_mntfromname))
    }

    /// Reads a C string that is stored as a fixed-size tuple.
    private static func string<T>(_ tuple: T) -> String {
        withUnsafeBytes(of: tuple) { bytes in
            String(decoding: bytes.prefix { $0 != 0 }, as: UTF8.self)
        }
    }

    /// Follows a device such as "/dev/disk3s5" up to the physical disk that holds it.
    /// This is needed because APFS puts its volumes on a made-up disk of their own.
    private static func diskID(device: String) -> String? {
        let prefix = "/dev/"
        guard device.hasPrefix(prefix) else { return "network:" + device }
        let name = String(device.dropFirst(prefix.count))

        var entry = IOServiceGetMatchingService(
            kIOMainPortDefault, IOBSDNameMatching(kIOMainPortDefault, 0, name))
        guard entry != 0 else { return nil }
        defer { IOObjectRelease(entry) }

        var physicalDisk: String?
        while true {
            if property("Whole", of: entry) as? Bool == true,
                let disk = property("BSD Name", of: entry) as? String
            {
                physicalDisk = disk
            }
            if let connection = property("Protocol Characteristics", of: entry) as? [String: Any],
                connection["Physical Interconnect"] as? String == "Virtual Interface"
            {
                return nil  // A disk image
            }
            var parent: io_registry_entry_t = 0
            guard IORegistryEntryGetParentEntry(entry, kIOServicePlane, &parent) == KERN_SUCCESS
            else { return physicalDisk }
            IOObjectRelease(entry)
            entry = parent
        }
    }

    private static func property(_ key: String, of entry: io_registry_entry_t) -> Any? {
        IORegistryEntryCreateCFProperty(entry, key as CFString, kCFAllocatorDefault, 0)?
            .takeRetainedValue()
    }
}
#else
extension DriveSource {
    static let system = DriveSource(
        mountPath: { _ in nil }, describe: { _ in nil }, allMountPaths: { [] })
}
#endif
