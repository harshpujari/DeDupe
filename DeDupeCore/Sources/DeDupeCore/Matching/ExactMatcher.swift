import Foundation

public struct MatchProgress: Sendable, Equatable {
    public let bytesRead: Int64
    public let totalBytes: Int64

    public var fraction: Double {
        totalBytes == 0 ? 0 : min(1, Double(bytesRead) / Double(totalBytes))
    }
}

public struct MatchResult: Sendable {
    /// Groups of identical files, with the ones that waste the most space first.
    public internal(set) var groups: [DuplicateGroup] = []
    /// Files that couldn't be compared. They are never part of a group.
    public internal(set) var problems: [SkippedItem] = []
}

/// Finds files with identical contents. It only reads.
public struct ExactMatcher: Sendable {
    public init() {}

    /// Compares sizes first, then the ends of each file, and finally the full contents.
    /// Only files whose full contents match are grouped.
    /// - Throws: `CancellationError` if the task is cancelled.
    public func findDuplicates(
        in files: [MediaFile],
        onProgress: @Sendable (MatchProgress) -> Void = { _ in }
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

        var candidates: [[MediaFile]] = []
        for group in sameSize {
            if group[0].size > Int64(2 * ContentHasher.sampleSize) {
                candidates += try split(group, by: hasher.sample).values
            } else {
                candidates.append(group)
            }
        }

        let totalBytes = candidates.joined().reduce(Int64(0)) { $0 + $1.size }
        var bytesRead: Int64 = 0
        var lastProgress = ContinuousClock.now
        onProgress(MatchProgress(bytesRead: 0, totalBytes: totalBytes))

        let linkedFiles = LinkedFiles.find(in: files)
        for group in candidates {
            let identical = try split(group) { file in
                try hasher.full(file) { count in
                    bytesRead += count
                    let now = ContinuousClock.now
                    if now - lastProgress > .milliseconds(100) {
                        lastProgress = now
                        onProgress(MatchProgress(bytesRead: bytesRead, totalBytes: totalBytes))
                    }
                }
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
