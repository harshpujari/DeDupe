import Foundation

#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#endif

/// Why a file found by a scan can't be relied on any more.
public enum FileProblem: Error, Hashable, Sendable {
    case missing
    case changed
    case cloudOnly
    case unreadable(String)

    public var message: String {
        switch self {
        case .missing: "The file is no longer there."
        case .changed: "The file changed after the scan."
        case .cloudOnly: "The file is no longer downloaded to this Mac."
        case .unreadable(let message): "The file couldn't be read: \(message)"
        }
    }

    init(_ error: SystemError) {
        self = error.code == ENOENT || error.code == ENOTDIR
            ? .missing : .unreadable(error.message)
    }
}

extension MediaFile {
    /// Checks that the file is still the one that was scanned. Doesn't open it.
    func checkUnchanged() throws(FileProblem) {
        let now: ItemAttributes
        do {
            now = try ItemAttributes.read(path: url.path)
        } catch {
            throw FileProblem(error)
        }
        guard now.type == .file, now.identity == identity, now.size == size,
            now.modified == modified
        else { throw .changed }
        guard !now.isCloudOnly else { throw .cloudOnly }
        guard access(url.path, R_OK) == 0 else { throw FileProblem(SystemError(code: errno)) }
    }
}
