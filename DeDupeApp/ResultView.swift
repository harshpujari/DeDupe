import AppKit
import DeDupeCore
import SwiftUI

struct ResultView: View {
    private enum Tab { case duplicates, found, skipped }

    let model: ScanModel
    let offlineCopies: [URL: [RememberedCopy]]
    let unidentifiedDrives: [String]
    let result: ScanResult
    @State private var tab = Tab.duplicates

    init(model: ScanModel, result: DuplicateScanResult) {
        self.model = model
        self.result = result.scan
        offlineCopies = result.offlineCopies
        unidentifiedDrives = result.unidentifiedDrives
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text(summary).font(.headline)
                    Spacer()
                    Button("Start Over", systemImage: "arrow.uturn.backward") { model.clearScan() }
                        .disabled(model.isBusy)
                        .help("Close this result. No files are changed.")
                }
                if model.isScanOutdated {
                    Label("The list of folders changed after this scan. Scan again to update the result.", systemImage: "info.circle")
                        .foregroundStyle(.secondary)
                }
                if result.otherFileCount > 0 {
                    Text("Files that aren't photos or videos: \(result.otherFileCount)")
                        .foregroundStyle(.secondary)
                }
                if !result.isComplete {
                    Label(
                        "Some folders couldn't be read, so photos may be missing. See Skipped.",
                        systemImage: "exclamationmark.triangle"
                    )
                    .foregroundStyle(.orange)
                }
                if !unidentifiedDrives.isEmpty {
                    Text(
                        "These drives have no identifier, so they can't be remembered: \(unidentifiedDrives.joined(separator: ", "))"
                    )
                    .foregroundStyle(.secondary)
                }
                Picker("Show", selection: $tab) {
                    Text("Duplicates (\(model.selection.groups.count))").tag(Tab.duplicates)
                    Text("All files (\(result.files.count))").tag(Tab.found)
                    Text("Skipped (\(result.skipped.count))").tag(Tab.skipped)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .fixedSize()
            }
            .padding()

            switch tab {
            case .duplicates: DuplicatesView(model: model)
            case .found: FoundTable(files: result.files, offlineCopies: offlineCopies)
            case .skipped: SkippedList(items: result.skipped)
            }
        }
        // Keeps the summary at the top when there is little to show below it.
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private var summary: String {
        let photos = result.files.filter { $0.kind == .photo }.count
        let videos = result.files.count - photos
        let size = result.totalSize.formatted(.byteCount(style: .file))
        return "Photos: \(photos.formatted())  •  Videos: \(videos.formatted())  •  \(size)"
    }
}

private struct FoundTable: View {
    let files: [MediaFile]
    let offlineCopies: [URL: [RememberedCopy]]
    @State private var selection: Set<URL> = []
    @State private var sortOrder = [KeyPathComparator(\MediaFile.name)]
    @State private var sortedFiles: [MediaFile] = []

    init(files: [MediaFile], offlineCopies: [URL: [RememberedCopy]]) {
        self.files = files
        self.offlineCopies = offlineCopies
    }

    var body: some View {
        Table(sortedFiles, selection: $selection, sortOrder: $sortOrder) {
            TableColumn("Name", value: \.name) { file in
                Label(file.name, systemImage: file.kind == .photo ? "photo" : "video")
            }
            TableColumn("Size", value: \.size) { file in
                Text(file.size.formatted(.byteCount(style: .file))).monospacedDigit()
            }
            .width(min: 60, ideal: 80)
            TableColumn("Modified", value: \.modified) { file in
                Text(file.modified.formatted(date: .abbreviated, time: .shortened))
            }
            .width(min: 100, ideal: 150)
            TableColumn("Folder", value: \.folderPath) { file in
                Text(file.folderPath).truncationMode(.middle).help(file.folderPath)
            }
            TableColumn("Also on (unplugged)") { file in
                Text(driveNames(for: file)).help(copyLocations(for: file))
            }
        }
        .contextMenu(forSelectionType: URL.self) { urls in
            Button("Show in Finder") { showInFinder(urls) }
                .disabled(urls.isEmpty)
        } primaryAction: { urls in
            showInFinder(urls)
        }
        .onAppear { sortedFiles = files.sorted(using: sortOrder) }
        .onChange(of: files) { sortedFiles = files.sorted(using: sortOrder) }
        .onChange(of: sortOrder) { sortedFiles = files.sorted(using: sortOrder) }
        .overlay {
            if files.isEmpty {
                ContentUnavailableView(
                    "No photos or videos found", systemImage: "photo",
                    description: Text("Check the Skipped tab, or choose another folder."))
            }
        }
    }

    private func driveNames(for file: MediaFile) -> String {
        let names = Set((offlineCopies[file.url] ?? []).map(\.driveName))
        return names.sorted().joined(separator: ", ")
    }

    private func copyLocations(for file: MediaFile) -> String {
        (offlineCopies[file.url] ?? []).map { "\($0.driveName): \($0.path)" }
            .joined(separator: "\n")
    }

    private func showInFinder(_ urls: Set<URL>) {
        NSWorkspace.shared.activateFileViewerSelecting(Array(urls))
    }
}

private struct SkippedList: View {
    private struct Group: Identifiable {
        let reason: SkipReason
        let items: [SkippedItem]
        var id: SkipReason { reason }
    }

    private let groups: [Group]

    init(items: [SkippedItem]) {
        let byReason = Dictionary(grouping: items, by: \.reason)
        groups = SkipReason.allCases.compactMap { reason in
            byReason[reason].map { Group(reason: reason, items: $0) }
        }
    }

    var body: some View {
        List {
            ForEach(groups) { group in
                Section {
                    ForEach(group.items) { item in
                        VStack(alignment: .leading, spacing: 2) {
                            Label(
                                item.url.path,
                                systemImage: item.isFolder ? "folder" : "doc"
                            )
                            .lineLimit(1)
                            .truncationMode(.middle)
                            .help(item.url.path)
                            if let detail = item.detail {
                                Text(detail).font(.callout).foregroundStyle(.secondary)
                            }
                        }
                    }
                } header: {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("\(group.reason.title) (\(group.items.count))")
                        Text(group.reason.explanation)
                            .font(.callout)
                            .fontWeight(.regular)
                    }
                }
            }
        }
        .overlay {
            if groups.isEmpty {
                ContentUnavailableView("Nothing was skipped", systemImage: "checkmark.circle")
            }
        }
    }
}
