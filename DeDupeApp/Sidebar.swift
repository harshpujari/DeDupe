import DeDupeCore
import SwiftUI

struct Sidebar: View {
    @Bindable var model: ScanModel
    let onAdd: () -> Void

    init(model: ScanModel, onAdd: @escaping () -> Void) {
        self.model = model
        self.onAdd = onAdd
    }

    var body: some View {
        List(selection: page) {
            Section("Tools") {
                Label("Duplicates", systemImage: "square.on.square")
                    .tag(ScanModel.Page.duplicates)
                Label("Safe to Delete?", systemImage: "checkmark.shield")
                    .tag(ScanModel.Page.safeToDelete)
            }
            Section("Folders and drives") {
                ForEach(model.folders, id: \.self) { folder in
                    Label(folder.lastPathComponent, systemImage: "folder")
                        .truncationMode(.middle)
                        .help(folder.path)
                        .contextMenu {
                            Button("Remove from List") { model.removeFolder(folder) }
                                .disabled(model.isBusy)
                        }
                        .tag(ScanModel.Page.folder(folder))
                }
                ForEach(model.disconnectedFolders) { folder in
                    Label {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(folder.name).truncationMode(.middle)
                            Text("Not available").font(.caption)
                        }
                    } icon: {
                        Image(systemName: "folder.badge.questionmark")
                    }
                    .foregroundStyle(.secondary)
                    .help(folder.path)
                    .contextMenu {
                        Button("Remove from List") { model.removeDisconnectedFolder(folder) }
                            .disabled(model.isBusy)
                    }
                    .tag(ScanModel.Page.disconnectedFolder(folder.id))
                }
                Button("Add Folders…", systemImage: "plus", action: onAdd)
                    .buttonStyle(.borderless)
                    .keyboardShortcut("o")
                    .disabled(model.isBusy)
            }
            if !model.rememberedDrives.isEmpty {
                Section("Remembered drives") {
                    ForEach(model.rememberedDrives) { drive in
                        row(for: drive).tag(ScanModel.Page.drive(drive.id))
                    }
                }
            }
        }
        .safeAreaInset(edge: .bottom) {
            VStack(alignment: .leading, spacing: 10) {
                if let error = model.folderListError {
                    Label(error, systemImage: "exclamationmark.triangle")
                        .font(.callout)
                        .foregroundStyle(.orange)
                }
                if let error = model.catalogueError {
                    Label("Drives can't be fully remembered: \(error)", systemImage: "exclamationmark.triangle")
                        .font(.callout)
                        .foregroundStyle(.orange)
                }
                Toggle("Remember external drives", isOn: $model.remembersExternalDrives)
                    .toggleStyle(.checkbox)
                    .disabled(model.isBusy)
                    .help(
                        "Reads every photo and video on external drives, so DeDupe can recognise copies after you unplug them. The first scan takes longer."
                    )
            }
            .padding()
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    /// A list can have no selection, but the window always shows a page.
    private var page: Binding<ScanModel.Page?> {
        Binding(get: { model.page }, set: { if let page = $0 { model.page = page } })
    }

    private func row(for drive: RememberedDrive) -> some View {
        Label {
            VStack(alignment: .leading, spacing: 2) {
                Text(drive.name)
                Text(status(of: drive)).font(.caption).foregroundStyle(.secondary)
            }
        } icon: {
            Image(systemName: drive.isExternal ? "externaldrive" : "internaldrive")
        }
    }

    private func status(of drive: RememberedDrive) -> String {
        if model.connectedDrives.contains(drive.id) { return "Connected" }
        return "Last seen \(drive.lastSeen.formatted(date: .abbreviated, time: .omitted))"
    }
}
