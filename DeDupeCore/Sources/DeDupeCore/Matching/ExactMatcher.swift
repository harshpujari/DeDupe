import Foundation

public struct MatchProgress: Sendable, Equatable {
    public let bytesRead: Int64
    public let totalBytes: Int64

    public var fraction: Double {
        totalBytes == 0 ? 0 : min(1, Double(bytesRead) / Double(totalBytes))
    }
}

struct MatchResult: Sendable {
    /// Groups of identical files, with the ones that waste the most space first.
    var groups: [DuplicateGroup] = []
    /// Files that couldn't be compared. They are never part of a group.
    var problems: [SkippedItem] = []
}

/// Adds up how much was read and reports it at most ten times a second.
final class ReadCounter {
    private let totalBytes: Int64
    private let report: (MatchProgress) -> Void
    private var bytesRead: Int64 = 0
    private var lastReport = ContinuousClock.now

    init(totalBytes: Int64, report: @escaping (MatchProgress) -> Void) {
        self.totalBytes = totalBytes
        self.report = report
        report(MatchProgress(bytesRead: 0, totalBytes: totalBytes))
    }

    func add(_ count: Int64) {
        bytesRead += count
        let now = ContinuousClock.now
        guard now - lastReport > .milliseconds(100) else { return }
        lastReport = now
        report(MatchProgress(bytesRead: bytesRead, totalBytes: totalBytes))
    }
}

/// Finds files with identical contents. It only reads.
struct ExactMatcher: Sendable {
    /// Compares sizes first, then the ends of each file, and finally the full contents.
    /// Only files whose full contents match are grouped.
    /// - Parameters:
    ///   - knownHash: Returns the hash of a file that was read earlier and hasn't changed.
    ///   - onHash: Called with the hash of each file that was read in full.
    /// - Throws: `CancellationError` if the task is cancelled.
    func findDuplicates(
        in files: [MediaFile],
        knownHash: (MediaFile) -> Data? = { _ in nil },
        onHash: (MediaFile, Data) -> Void = { _, _ in },
        onProgress: @escaping (MatchProgress) -> Void = { _ in }
    ) throws -> MatchResult {
        var result = MatchResult()
        let hasher = ContentHasher()
        defer { hasher.close() }

        /// Splits files into groups with the same key, dropping any file with no match.
        func split(_ files: [MediaFile], by key: (MediaFile) throws -> Data) throws
            -> [Data: [MediaFile]]
        {
            var groups: [Data: [MediaFile]] = [:]
            for file in files {
                try Task.checkCancellation()
                do {
                    groups[try key(file), default: []].append(file)
                } catch let problem as FileProblem {
                    result.problems.append(
                        SkippedItem(
                            url: file.url, reason: .unreadable, isFolder: false,
                            detail: problem.message))
                }
            }
            return groups.filter { $0.value.count > 1 }
        }

        var seen: Set<FileIdentity> = []
        let distinct = files.filter { seen.insert($0.identity).inserted }
        let sameSize = Dictionary(grouping: distinct, by: \.size).values.filter { $0.count > 1 }

        var known: [URL: Data] = [:]
        for file in sameSize.joined() { known[file.url] = knownHash(file) }

        var candidates: [[MediaFile]] = []
        for group in sameSize {
            let isLarge = group[0].size > Int64(2 * ContentHasher.sampleSize)
            if isLarge, group.contains(where: { known[$0.url] == nil }) {
                candidates += try split(group, by: hasher.sample).values
            } else {
                candidates.append(group)
            }
        }

        let totalBytes = candidates.joined().reduce(Int64(0)) {
            $0 + (known[$1.url] == nil ? $1.size : 0)
        }
        let counter = ReadCounter(totalBytes: totalBytes, report: onProgress)

        let linkedFiles = LinkedFiles.find(in: files)
        for group in candidates {
            let identical = try split(group) { file in
                if let hash = known[file.url] { return hash }
                let hash = try hasher.full(file, onRead: counter.add)
                onHash(file, hash)
                return hash
            }
            for (hash, files) in identical {
                let id = hash.map { String(format: "%02x", $0) }.joined()
                if let group = DuplicateGroup(id: id, files: files, linkedFiles: linkedFiles) {
                    result.groups.append(group)
                }
            }
        }

        result.groups.sort {
            ($1.extraSize, $0.files[0].url.path) < ($0.extraSize, $1.files[0].url.path)
        }
        return result
    }
}
