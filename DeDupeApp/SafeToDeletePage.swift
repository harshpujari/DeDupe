import DeDupeCore
import SwiftUI

/// Asks what the user wants to delete and where the copies might be, then shows the answer.
struct SafeToDeletePage: View {
    let model: ScanModel
    let onChooseFolder: () -> Void
    let onAddPlace: () -> Void

    var body: some View {
        if case .check(let stage) = model.activity {
            WorkView(stage: stage)
        } else if let report = model.checkReport {
            WipeReportView(report: report) { model.clearCheck() }
        } else {
            setup
        }
    }

    private var setup: some View {
        Form {
            Section {
                Text("Safe to delete?").font(.title2).bold()
                Text(
                    "DeDupe looks for an identical copy of every photo and video before you delete a folder or erase a drive. It only reads, and never deletes anything here."
                )
                .foregroundStyle(.secondary)
            }

            Section("1. What do you want to delete?") {
                Picker("Folder or drive", selection: folderToCheck) {
                    Text("Not chosen").tag(URL?.none)
                    ForEach(model.folders, id: \.self) { folder in
                        Text(folder.lastPathComponent).tag(URL?.some(folder))
                    }
                }
                if let folder = model.folderToCheck {
                    Text(folder.path).font(.callout).foregroundStyle(.secondary)
                }
                Button("Choose Another…", action: onChooseFolder)
            }

            Section {
                ForEach(model.possiblePlaces, id: \.self) { place in
                    Toggle(
                        isOn: Binding(
                            get: { !model.placesNotToSearch.contains(place) },
                            set: { model.setSearches($0, place) }
                        )
                    ) {
                        Text(place.lastPathComponent)
                        Text(place.path)
                    }
                    .toggleStyle(.checkbox)
                }
                Button("Add Backup Folder…", action: onAddPlace)
                if !model.rememberedDrives.isEmpty {
                    Text("Drives that DeDupe remembers are always included. This takes no extra time.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
            } header: {
                Text("2. Where might the copies be?")
                Text("Pick your backup folder. Only the places you tick are searched, not your whole Mac.")
            }

            Section {
                Button("Check", systemImage: "checkmark.shield") { model.startCheck() }
                    .buttonStyle(.borderedProminent)
                    .disabled(!model.canCheck)
                    .keyboardShortcut(.defaultAction)
            }
        }
        .formStyle(.grouped)
        .disabled(model.isBusy)
    }

    private var folderToCheck: Binding<URL?> {
        Binding(get: { model.folderToCheck }, set: { model.prepareCheck(of: $0) })
    }
}
