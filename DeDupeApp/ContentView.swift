import SwiftUI

struct ContentView: View {
    let model: ScanModel
    @State private var isChoosingFolders = false
    @State private var chooserError: String?

    init(model: ScanModel) { self.model = model }

    var body: some View {
        NavigationSplitView {
            FolderList(model: model) { isChoosingFolders = true }
                .navigationSplitViewColumnWidth(min: 220, ideal: 270)
        } detail: {
            detail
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
                    .help("Scan the chosen folders")
            }
        }
        .fileImporter(
            isPresented: $isChoosingFolders,
            allowedContentTypes: [.folder],
            allowsMultipleSelection: true
        ) { result in
            switch result {
            case .success(let urls): model.addFolders(urls)
            case .failure(let error): chooserError = error.localizedDescription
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
    }

    @ViewBuilder private var detail: some View {
        switch model.phase {
        case .ready where model.folders.isEmpty:
            ContentUnavailableView {
                Label("Choose folders to scan", systemImage: "photo.on.rectangle.angled")
            } description: {
                Text("DeDupe looks for duplicate photos and videos in the folders and drives you pick.")
            } actions: {
                Button("Choose Folders…") { isChoosingFolders = true }
            }
        case .ready:
            ContentUnavailableView {
                Label("Ready to scan", systemImage: "magnifyingglass")
            } description: {
                Text("Scanning only reads. Nothing is moved until you review and confirm.")
            } actions: {
                Button("Scan") { model.startScan() }
            }
        case .scanning(let progress):
            VStack(spacing: 12) {
                ProgressView()
                Text("\(progress?.filesFound ?? 0) photos and videos found")
                    .monospacedDigit()
                Text(progress?.currentFolder ?? " ")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            .padding()
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        case .comparing(let progress):
            VStack(spacing: 12) {
                ProgressView(value: progress.fraction)
                    .frame(maxWidth: 320)
                Text("Comparing files that could be duplicates")
                Text("\(size(progress.bytesRead)) of \(size(progress.totalBytes))")
                    .font(.callout)
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
            }
            .padding()
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        case .finished(let result):
            ResultView(model: model, result: result)
        }
    }

    private func size(_ bytes: Int64) -> String {
        bytes.formatted(.byteCount(style: .file))
    }
}

private struct FolderList: View {
    let model: ScanModel
    let onAdd: () -> Void

    var body: some View {
        List {
            Section("Folders and drives") {
                ForEach(model.folders, id: \.self) { folder in
                    HStack {
                        Label(folder.lastPathComponent, systemImage: "folder")
                            .help(folder.path)
                        Spacer()
                        Button {
                            model.removeFolder(folder)
                        } label: {
                            Image(systemName: "minus.circle")
                        }
                        .buttonStyle(.borderless)
                        .accessibilityLabel("Remove \(folder.lastPathComponent) from the list")
                        .help("Remove from this list. The folder itself is not changed.")
                    }
                }
            }
        }
        .safeAreaInset(edge: .bottom) {
            Button("Add Folders…", systemImage: "plus", action: onAdd)
                .keyboardShortcut("o")
                .padding()
        }
        .disabled(model.isBusy)
    }
}
