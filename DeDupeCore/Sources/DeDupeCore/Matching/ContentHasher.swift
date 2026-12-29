import CryptoKit
import Foundation

#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#endif

/// Reads files and turns their contents into SHA-256 hashes.
struct ContentHasher {
    /// How much is read from each end of a file by `sample`.
    static let sampleSize = 64 * 1024
    private static let chunkSize = 1024 * 1024

    private let buffer = UnsafeMutableRawBufferPointer.allocate(
        byteCount: chunkSize, alignment: 16)

    func close() { buffer.deallocate() }

    /// Hashes the start and end of a file. Different results mean different files, but equal
    /// results prove nothing.
    func sample(_ file: MediaFile) throws -> Data {
        try withOpenFile(file) { descriptor in
            var hasher = SHA256()
            for start in [0, file.size - Int64(Self.sampleSize)] {
                try hash(descriptor, from: start, count: Int64(Self.sampleSize), into: &hasher)
            }
            return Data(hasher.finalize())
        }
    }

    /// Hashes the whole file.
    func full(_ file: MediaFile, onRead: (Int64) -> Void) throws -> Data {
        try withOpenFile(file) { descriptor in
            var hasher = SHA256()
            try hash(descriptor, from: 0, count: file.size, into: &hasher, onRead: onRead)
            return Data(hasher.finalize())
        }
    }

    private func hash(
        _ descriptor: Int32, from start: Int64, count: Int64, into hasher: inout SHA256,
        onRead: (Int64) -> Void = { _ in }
    ) throws {
        var position = start
        let end = start + count
        while position < end {
            try Task.checkCancellation()
            let wanted = Int(min(Int64(buffer.count), end - position))
            let received = pread(descriptor, buffer.baseAddress, wanted, off_t(position))
            if received < 0 {
                if errno == EINTR { continue }
                throw FileProblem(SystemError(code: errno))
            }
            // The file is now shorter than it was during the scan.
            guard received > 0 else { throw FileProblem.changed }
            hasher.update(bufferPointer: UnsafeRawBufferPointer(rebasing: buffer[..<received]))
            position += Int64(received)
            onRead(Int64(received))
        }
    }

    /// Makes sure that what is read is the scanned file, and that it doesn't change meanwhile.
    private func withOpenFile(_ file: MediaFile, _ body: (Int32) throws -> Data) throws -> Data {
        try file.checkUnchanged()
        let descriptor = open(file.url.path, O_RDONLY | O_NOFOLLOW | O_CLOEXEC)
        guard descriptor >= 0 else { throw FileProblem(SystemError(code: errno)) }
        defer { _ = closeDescriptor(descriptor) }
        let result = try body(descriptor)
        var info = stat()
        guard fstat(descriptor, &info) == 0, info.identity == file.identity,
            Int64(info.st_size) == file.size, info.modified == file.modified
        else { throw FileProblem.changed }
        return result
    }
}

// Inside ContentHasher, "close" would mean its own method.
private func closeDescriptor(_ descriptor: Int32) -> Int32 { close(descriptor) }
