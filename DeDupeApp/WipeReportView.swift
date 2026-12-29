import AppKit
import DeDupeCore
import SwiftUI
import UniformTypeIdentifiers

/// The answer to "Is this safe to delete?"
struct WipeReportView: View {
    private struct Group: Identifiable {
        let status: WipeStatus
        let items: [WipeItem]
        var id: WipeStatus { status }
    }

    private let report: WipeReport
    private let onClose: () -> Void
    private let groups: [Group]
    @State private var saveError: String?

    init(report: WipeReport, onClose: @escaping () -> Void) {
        self.report = report
        self.onClose = onClose
        let byStatus = Dictionary(grouping: report.items, by: \.status)
        groups = WipeStatus.allCases.compactMap { status in
            byStatus[status].map { Group(status: status, items: $0) }
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header.padding()
            Divider()
            List {
                if !report.searchProblems.isEmpty {
                    Section("Places that couldn't be searched (\(report.searchProblems.count))") {
                        ForEach(report.searchProblems) { problem in
                            row(problem.url, detail: problem.detail)
                        }
                    }
                }
                ForEach(groups) { group in
                    Section {
                        ForEach(group.items) { item in
                            row(item.url, detail: detail(of: item))
                        }
                    } header: {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("\(group.status.title) (\(group.items.count))")
                            Text(group.status.explanation(for: report.scope)).font(.callout).fontWeight(.regular)
                        }
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .alert(
            "Couldn't save the report",
            isPresented: Binding(
                get: { saveError != nil },
                set: { if !$0 { saveError = nil } }
            )
        ) {
            Button("OK") {}
        } message: {
            Text(saveError ?? "")
        }
    }

    private var header: some View {
        HStack(alignment: .top, spacing: 16) {
            Image(systemName: symbol)
                .font(.system(size: 36))
                .foregroundStyle(color)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.title2).bold()
                Text(explanation).foregroundStyle(.secondary)
                Text("Checked \(report.date.formatted(date: .abbreviated, time: .shortened)): \(report.folder.path)")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
                Text("Searched: \(searched)")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
                    .help(report.searched.map(\.path).joined(separator: "\n"))
            }
            Spacer()
            Button("New Check", systemImage: "arrow.uturn.backward", action: onClose)
            Button("Save Report…", systemImage: "square.and.arrow.down", action: save)
                .disabled(report.items.isEmpty)
        }
    }

    private var searched: String {
        (report.searched.map(\.lastPathComponent) + ["remembered drives"]).joined(separator: ", ")
    }

    private var symbol: String {
        switch report.verdict {
        case .safe: "checkmark.shield.fill"
        case .notSafe: "exclamationmark.shield.fill"
        case .empty: "questionmark.folder"
        }
    }

    private var color: Color {
        switch report.verdict {
        case .safe: .green
        case .notSafe: .orange
        case .empty: .secondary
        }
    }

    private var title: String {
        switch report.verdict {
        case .safe: "Every file has a verified copy"
        case .notSafe where report.changedDuringCheck: "Files changed during the check"
        case .notSafe: report.scope == .drive ? "Don't erase this yet" : "Don't delete this yet"
        case .empty: "Nothing to check"
        }
    }

    private var explanation: String {
        switch report.verdict {
        case .safe:
            let files = "Files checked: \(report.items.count). DeDupe read each one and its copy in full."
            return report.scope == .drive
                ? "\(files) Every copy is on another disk."
                : "\(files) This covers deleting this folder, not erasing the disk it is on."
        case .notSafe where report.changedDuringCheck:
            return "Something was added, changed or removed, so this result can't be trusted. Run the check again."
        case .notSafe:
            let unverified = report.items.filter { $0.status != .verified }.count
            return "Files without a verified copy: \(unverified) of \(report.items.count)."
        case .empty:
            return "No files were found here, apart from any that macOS makes for itself."
        }
    }

    private func detail(of item: WipeItem) -> String? {
        switch item.status {
        case .verified, .notSeparate: item.detail.map { "Copy: " + $0 }
        case .noCopy, .notChecked, .lastSeen: item.detail
        }
    }

    private func row(_ url: URL, detail: String?) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(url.path).lineLimit(1).truncationMode(.middle).help(url.path)
            if let detail {
                Text(detail)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .help(detail)
            }
        }
        .contextMenu {
            Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([url]) }
        }
    }

    private func save() {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.commaSeparatedText]
        panel.nameFieldStringValue = "\(report.folder.lastPathComponent) safe to delete check"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            try Data(report.csv().utf8).write(to: url, options: .atomic)
        } catch {
            saveError = error.localizedDescription
        }
    }
}
