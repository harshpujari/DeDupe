import AppKit
import DeDupeCore
import SwiftUI

/// What the user can do with one folder in the list.
struct FolderPage: View {
    let model: ScanModel
    let folder: URL

    var body: some View {
        ContentUnavailableView {
            Label(folder.lastPathComponent, systemImage: "folder")
        } description: {
            Text(folder.path).textSelection(.enabled)
        } actions: {
            Button("Check If Safe to Delete…") { model.prepareCheck(of: folder) }
                .disabled(model.isBusy)
            Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([folder]) }
            Button("Remove from List") { model.removeFolder(folder) }
                .disabled(model.isBusy)
                .help("The folder itself is not changed.")
        }
    }
}

/// Explains why a folder in the list can't be used now.
struct DisconnectedFolderPage: View {
    let model: ScanModel
    let folder: SavedFolder

    var body: some View {
        ContentUnavailableView {
            Label("“\(folder.name)” isn't available", systemImage: "externaldrive.badge.xmark")
        } description: {
            Text("Plug in its drive and it comes back by itself. If the folder was deleted, remove it from the list.")
            Text(folder.path).textSelection(.enabled)
        } actions: {
            Button("Try Again") { model.drivesChanged() }
            Button("Remove from List") { model.removeDisconnectedFolder(folder) }
        }
        .disabled(model.isBusy)
    }
}

/// What DeDupe knows about a drive it has scanned.
struct DrivePage: View {
    let model: ScanModel
    let drive: RememberedDrive
    @State private var isConfirming = false

    init(model: ScanModel, drive: RememberedDrive) {
        self.model = model
        self.drive = drive
    }

    var body: some View {
        ContentUnavailableView {
            Label(drive.name, systemImage: drive.isExternal ? "externaldrive" : "internaldrive")
        } description: {
            Text("Last scanned \(drive.lastSeen.formatted(date: .abbreviated, time: .shortened))")
            Text("Photos and videos remembered: \(drive.fileCount)")
            Text("Can be recognised as copies: \(drive.knownFileCount)")
        } actions: {
            Button("Forget Drive…") { isConfirming = true }.disabled(model.isBusy)
        }
        .confirmationDialog("Forget “\(drive.name)”?", isPresented: $isConfirming) {
            Button("Forget Drive", role: .destructive) { model.forgetDrive(drive) }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("DeDupe will no longer know what is on this drive. The drive itself is not changed.")
        }
    }
}
