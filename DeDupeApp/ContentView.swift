import AppKit
import DeDupeCore
import SwiftUI
import UniformTypeIdentifiers

struct ContentView: View {
    /// Why the user is choosing folders.
    private enum Choice { case toList, toCheck, toSearch }

    let model: ScanModel
    @State private var choice = Choice.toList
    @State private var isChoosing = false
    @State private var chooserError: String?

    init(model: ScanModel) { self.model = model }

    var body: some View {
        NavigationSplitView {
            Sidebar(model: model) { choose(.toList) }
                .navigationSplitViewColumnWidth(min: 230, ideal: 280)
        } detail: {
            page
        }
        .toolbar {
            if model.isBusy {
                Button("Stop", systemImage: "stop.fill") { model.stop() }
                    .labelStyle(.titleAndIcon)
                    .help("Stop what DeDupe is doing now")
            } else {
                Button("Scan", systemImage: "magnifyingglass") { model.startScan() }
                    .labelStyle(.titleAndIcon)
                    .disabled(!model.canScan)
                    .keyboardShortcut("r")
                    .help("Look for duplicates in the folders in the list")
            }
        }
        .fileImporter(
            isPresented: $isChoosing,
            allowedContentTypes: [.folder, .volume],
            allowsMultipleSelection: choice != .toCheck
        ) { result in
            switch result {
            case .success(let urls):
                model.addFolders(urls)
                if choice == .toCheck, let folder = urls.first { model.prepareCheck(of: folder) }
                if choice == .toSearch { urls.forEach { model.setSearches(true, $0) } }
            case .failure(let error):
                chooserError = error.localizedDescription
            }
        }
        .alert(
            "Couldn't add the folder",
            isPresented: Binding(
                get: { chooserError != nil },
                set: { if !$0 { chooserError = nil } }
            )
        ) {
            Button("OK") {}
        } message: {
            Text(chooserError ?? "")
        }
        .onReceive(driveChanges(NSWorkspace.didMountNotification)) { _ in model.drivesChanged() }
        .onReceive(driveChanges(NSWorkspace.didUnmountNotification)) { _ in model.drivesChanged() }
    }

    private func choose(_ choice: Choice) {
        self.choice = choice
        isChoosing = true
    }

    private func driveChanges(_ name: Notification.Name) -> NotificationCenter.Publisher {
        NSWorkspace.shared.notificationCenter.publisher(for: name)
    }

    @ViewBuilder private var page: some View {
        switch model.page {
        case .duplicates:
            DuplicatesPage(model: model) { choose(.toList) }
        case .safeToDelete:
            SafeToDeletePage(
                model: model,
                onChooseFolder: { choose(.toCheck) },
                onAddPlace: { choose(.toSearch) }
            )
        case .folder(let folder):
            FolderPage(model: model, folder: folder)
        case .disconnectedFolder(let id):
            if let folder = model.disconnectedFolders.first(where: { $0.id == id }) {
                DisconnectedFolderPage(model: model, folder: folder)
            }
        case .drive(let id):
            if let drive = model.rememberedDrives.first(where: { $0.id == id }) {
                DrivePage(model: model, drive: drive)
            }
        }
    }
}

/// Finding duplicates: the start, the progress, then the result.
private struct DuplicatesPage: View {
    let model: ScanModel
    let onAddFolders: () -> Void

    var body: some View {
        if case .scan(let stage) = model.activity {
            WorkView(stage: stage)
        } else if let result = model.scanResult {
            ResultView(model: model, result: result)
        } else if model.folders.isEmpty {
            ContentUnavailableView {
                Label("Choose folders to scan", systemImage: "photo.on.rectangle.angled")
            } description: {
                Text("DeDupe looks for duplicate photos and videos in the folders and drives you pick.")
            } actions: {
                Button("Choose Folders…", action: onAddFolders)
            }
        } else {
            ContentUnavailableView {
                Label("Ready to scan", systemImage: "magnifyingglass")
            } description: {
                Text("Scanning only reads. Nothing is moved until you review and confirm.")
            } actions: {
                Button("Scan") { model.startScan() }.disabled(!model.canScan)
            }
        }
    }
}

/// Shows what is happening during a scan or check.
struct WorkView: View {
    let stage: WorkStage?

    var body: some View {
        VStack(spacing: 12) {
            switch stage {
            case nil:
                ProgressView()
            case .scanning(let progress):
                ProgressView()
                Text("\(progress.filesFound) photos and videos found").monospacedDigit()
                Text(progress.currentFolder)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            case .comparing(let progress):
                reading("Comparing files that could be identical", progress)
            case .remembering(let progress):
                reading("Reading files so they can be recognised later", progress)
            }
        }
        .padding()
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    @ViewBuilder private func reading(_ title: String, _ progress: MatchProgress) -> some View {
        ProgressView(value: progress.fraction).frame(maxWidth: 320)
        Text(title)
        Text("\(size(progress.bytesRead)) of \(size(progress.totalBytes))")
            .font(.callout)
            .monospacedDigit()
            .foregroundStyle(.secondary)
    }
}

/// A file size as Finder would show it.
func size(_ bytes: Int64) -> String {
    bytes.formatted(.byteCount(style: .file))
}
