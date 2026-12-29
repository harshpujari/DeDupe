import Foundation

/// Which duplicates the user wants to remove. At least one file in every group stays unselected.
public struct RemovalSelection: Sendable {
    public private(set) var groups: [DuplicateGroup]
    public private(set) var selected: Set<URL> = []

    /// Starts with the suggested files selected.
    public init(groups: [DuplicateGroup] = []) {
        self.groups = groups
        selectSuggested()
    }

    /// Selects every copy except the one suggested to keep. Linked files are left for the user
    /// to decide.
    public mutating func selectSuggested() {
        selected = []
        for group in groups {
            for file in group.files.dropFirst() where !group.linkedFiles.contains(file.url) {
                selected.insert(file.url)
            }
        }
    }

    public mutating func clear() { selected = [] }

    public func isSelected(_ file: MediaFile) -> Bool { selected.contains(file.url) }

    /// False for the last unselected file in a group.
    public func canSelect(_ file: MediaFile, in group: DuplicateGroup) -> Bool {
        group.files.contains { $0.url != file.url && !selected.contains($0.url) }
    }

    public mutating func setSelected(_ isSelected: Bool, _ file: MediaFile, in group: DuplicateGroup) {
        if !isSelected {
            selected.remove(file.url)
        } else if canSelect(file, in: group) {
            selected.insert(file.url)
        }
    }

    public var selectedSize: Int64 {
        groups.reduce(0) { total, group in
            total + group.fileSize * Int64(group.files.filter(isSelected).count)
        }
    }

    /// Updates the groups after files were removed.
    public mutating func forget(_ urls: Set<URL>) {
        groups = groups.compactMap { $0.without(urls) }
        selected.subtract(urls)
        selected.formIntersection(groups.flatMap { $0.files.map(\.url) })
    }
}
