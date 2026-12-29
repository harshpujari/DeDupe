import Foundation

/// What the user could safely do with the checked folder.
public enum WipeScope: Sendable, Hashable {
    /// Delete a folder. A copy anywhere outside it is enough.
    case folder
    /// Erase a whole drive. Copies have to be on another physical disk.
    case drive
}

/// What would happen to a file if it were deleted, or its drive erased. The most worrying comes first.
public enum WipeStatus: String, Sendable, Hashable, CaseIterable {
    case noCopy
    case notChecked
    case notSeparate
    case lastSeen
    case verified

    public var title: String {
        switch self {
        case .noCopy: "No copy found"
        case .notChecked: "Not checked"
        case .notSeparate: "Copy not on a separate disk"
        case .lastSeen: "Copy last seen on another drive"
        case .verified: "Verified copy"
        }
    }

    public func explanation(for scope: WipeScope) -> String {
        switch self {
        case .noCopy:
            "No identical file was found in the places you chose, so these would be lost."
        case .notChecked:
            "These aren't photos or videos, or they couldn't be read. Look at them yourself."
        case .notSeparate:
            "An identical file exists, but on the same disk or on one that couldn't be identified."
        case .lastSeen:
            "An identical file was on another drive when DeDupe last scanned it. It may have changed since."
        case .verified:
            switch scope {
            case .folder:
                "An identical file is outside this folder, and both were read in full during this check."
            case .drive:
                "An identical file is on another disk, and both were read in full during this check."
            }
        }
    }
}

public struct WipeItem: Sendable, Identifiable, Hashable {
    public let url: URL
    public let status: WipeStatus
    /// Where the copy is, or why the file wasn't checked.
    public let detail: String?

    public var id: URL { url }
}

public struct WipeReport: Sendable {
    public enum Verdict: Sendable, Equatable {
        /// Every file has a verified copy.
        case safe
        case notSafe
        /// There was nothing to check.
        case empty
    }

    public let folder: URL
    public let scope: WipeScope
    /// Where copies were looked for.
    public let searched: [URL]
    public let date: Date
    /// Sorted by status, with the most worrying first.
    public let items: [WipeItem]
    /// The contents changed while the check was running, so it has to be done again.
    public let changedDuringCheck: Bool
    /// Problems with the places that were searched for copies.
    public let searchProblems: [SkippedItem]

    public var verdict: Verdict {
        if changedDuringCheck { return .notSafe }
        if items.isEmpty { return .empty }
        return items.allSatisfy { $0.status == .verified } ? .safe : .notSafe
    }

    /// A table for a spreadsheet app.
    public func csv() -> String {
        var rows = [["Result", "File", "Details"]]
        rows += items.map { [$0.status.title, $0.url.path, $0.detail ?? ""] }
        let text = rows.map { row in
            row.map { "\"" + $0.replacingOccurrences(of: "\"", with: "\"\"") + "\"" }
                .joined(separator: ",")
        }
        // The first character tells Excel that the text is UTF-8.
        return "\u{FEFF}" + text.joined(separator: "\r\n") + "\r\n"
    }
}
