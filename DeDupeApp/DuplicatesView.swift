import AppKit
import DeDupeCore
import QuickLook
import QuickLookThumbnailing
import SwiftUI

/// Where the user reviews duplicates and chooses what goes to the Trash.
struct DuplicatesView: View {
    let model: ScanModel
    @State private var isConfirming = false
    @State private var previewURL: URL?

    init(model: ScanModel) { self.model = model }

    private var selection: RemovalSelection { model.selection }

    var body: some View {
        VStack(spacing: 0) {
            if let report = model.removalReport {
                ReportBanner(report: report) { model.dismissReport() }
            }
            if selection.groups.isEmpty {
                ContentUnavailableView(
                    "No exact duplicates", systemImage: "checkmark.circle",
                    description: Text("Every photo and video that could be compared is different.")
                )
            } else {
                ScrollView {
                    LazyVStack(spacing: 12) {
                        ForEach(selection.groups) { group in
                            GroupCard(model: model, group: group) { previewURL = $0 }
                        }
                    }
                    .padding()
                }
                Divider()
                actionBar
            }
        }
        .quickLookPreview($previewURL)
        .confirmationDialog(
            "Move the selected files to the Trash?", isPresented: $isConfirming
        ) {
            Button("Move to Trash", role: .destructive) { model.moveSelectedToTrash() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text(
                "Files: \(selection.selected.count). At least one identical copy of each stays where it is. You can put files back until you empty the Trash."
            )
        }
    }

    private var actionBar: some View {
        HStack(spacing: 12) {
            if let handled = model.removalProgress {
                ProgressView().controlSize(.small)
                Text("Moving to the Trash: \(handled) of \(selection.selected.count)")
                    .monospacedDigit()
                Spacer()
            } else {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Selected: \(selection.selected.count)  •  \(size(selection.selectedSize))")
                        .monospacedDigit()
                    Text("Space is freed when you empty the Trash. Copies made in Finder may free less.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button("Clear Selection") { model.clearSelection() }
                    .disabled(selection.selected.isEmpty)
                Button("Select Suggested") { model.selectSuggested() }
                Button("Move to Trash…", systemImage: "trash") { isConfirming = true }
                    .buttonStyle(.borderedProminent)
                    .disabled(selection.selected.isEmpty)
            }
        }
        .padding()
    }
}

private struct GroupCard: View {
    let model: ScanModel
    let group: DuplicateGroup
    let onPreview: (URL) -> Void

    var body: some View {
        HStack(alignment: .top, spacing: 16) {
            Button {
                onPreview(group.suggestedKeeper.url)
            } label: {
                Thumbnail(url: group.suggestedKeeper.url)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Preview \(group.suggestedKeeper.name)")
            .help("Preview")

            VStack(alignment: .leading, spacing: 8) {
                Text("\(group.files.count) identical files, \(size(group.fileSize)) each")
                    .font(.headline)
                ForEach(group.files) { file in
                    FileRow(model: model, group: group, file: file)
                }
                Text("Suggested to keep: \(group.suggestedKeeper.name). \(group.reason)")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding()
        .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 10))
    }
}

private struct FileRow: View {
    let model: ScanModel
    let group: DuplicateGroup
    let file: MediaFile

    private var isSelected: Bool { model.selection.isSelected(file) }
    private var canChange: Bool {
        !model.isBusy && (isSelected || model.selection.canSelect(file, in: group))
    }

    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            Toggle(
                isOn: Binding(
                    get: { isSelected },
                    set: { model.setSelected($0, file, in: group) }
                )
            ) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(file.name)
                    Text(file.folderPath)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .help(file.folderPath)
                    if group.linkedFiles.contains(file.url) {
                        Label("Belongs with another file of the same name", systemImage: "link")
                            .font(.callout)
                            .foregroundStyle(.orange)
                    }
                }
            }
            .toggleStyle(.checkbox)
            .disabled(!canChange)
            .help(canChange ? "Move this file to the Trash" : "At least one copy has to stay")
            Spacer()
            Label(
                isSelected ? "Trash" : "Keep",
                systemImage: isSelected ? "trash" : "checkmark.circle.fill"
            )
            .foregroundStyle(isSelected ? Color.secondary : Color.green)
        }
        .contextMenu {
            Button("Show in Finder") {
                NSWorkspace.shared.activateFileViewerSelecting([file.url])
            }
        }
    }
}

private struct Thumbnail: View {
    private static let side: CGFloat = 96

    let url: URL
    @Environment(\.displayScale) private var displayScale
    @State private var image: NSImage?

    init(url: URL) { self.url = url }

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 6).fill(.quaternary)
            if let image {
                Image(nsImage: image).resizable().scaledToFit()
            } else {
                Image(systemName: "photo").foregroundStyle(.secondary)
            }
        }
        .frame(width: Self.side, height: Self.side)
        .clipShape(RoundedRectangle(cornerRadius: 6))
        .task(id: url) {
            let request = QLThumbnailGenerator.Request(
                fileAt: url, size: CGSize(width: Self.side, height: Self.side),
                scale: displayScale, representationTypes: .thumbnail)
            image = try? await QLThumbnailGenerator.shared
                .generateBestRepresentation(for: request).nsImage
        }
    }
}

/// Says what happened after files were moved to the Trash.
private struct ReportBanner: View {
    let report: RemovalReport
    let onClose: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Label(
                    "Moved to the Trash: \(report.trashed.count)  •  \(size(report.trashedSize))",
                    systemImage: "trash"
                )
                .font(.headline)
                Spacer()
                Button("Close", systemImage: "xmark", action: onClose)
                    .labelStyle(.iconOnly)
                    .buttonStyle(.borderless)
            }
            if report.wasStopped {
                Text("You stopped before every selected file was moved.")
            }
            if !report.skipped.isEmpty {
                DisclosureGroup("Left in place: \(report.skipped.count)") {
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 6) {
                            ForEach(report.skipped) { item in
                                VStack(alignment: .leading) {
                                    Text(item.file.url.path).textSelection(.enabled)
                                    Text(item.message).foregroundStyle(.secondary)
                                }
                                .font(.callout)
                            }
                        }
                    }
                    .frame(maxHeight: 140)
                }
            }
        }
        .padding()
        .background(Color.primary.opacity(0.06))
    }
}

private func size(_ bytes: Int64) -> String {
    bytes.formatted(.byteCount(style: .file))
}
