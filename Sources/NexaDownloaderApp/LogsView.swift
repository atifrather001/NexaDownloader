import SwiftUI
import AppKit

struct LogsView: View {
    @ObservedObject var log: DownloadLog
    @State private var selection: Set<LogEntry.ID> = []
    @State private var order = [KeyPathComparator(\LogEntry.date, order: .reverse)]

    var body: some View {
        Table(log.entries.sorted(using: order), selection: $selection, sortOrder: $order) {
            TableColumn("Date", value: \.date) { entry in
                Text(entry.date, format: .dateTime.year().month(.abbreviated).day().hour().minute()).monospacedDigit()
            }
            .width(min: 130, ideal: 165, max: 200)
            TableColumn("File name", value: \.name) { entry in
                Text(entry.name).truncationMode(.middle).help(entry.name)
            }
            .width(min: 180, ideal: 380)
            TableColumn("Size", value: \.size) { entry in
                Text(entry.formattedSize).monospacedDigit()
            }
            .width(min: 60, ideal: 80, max: 110)
            TableColumn("Location", value: \.folder) { entry in
                Text(entry.folder).truncationMode(.middle).help(entry.file.path)
            }
            .width(min: 160, ideal: 300)
        }
        .contextMenu(forSelectionType: LogEntry.ID.self) { ids in
            let chosen = log.entries.filter { ids.contains($0.id) }
            if !chosen.isEmpty {
                Button("Open") { open(chosen) { NSWorkspace.shared.open($0) } }
                Button("Show in Finder") { reveal(chosen) }
                Divider()
                Button("Copy Location") { copy(chosen.map(\.file.path)) }
                Button("Copy Source Link") { copy(chosen.map(\.source.absoluteString)) }
            }
        } primaryAction: { ids in
            reveal(log.entries.filter { ids.contains($0.id) })
        }
        .overlay {
            if log.entries.isEmpty {
                VStack(spacing: 12) {
                    Image(systemName: "list.bullet.rectangle")
                        .font(.system(size: 56))
                    Text("The log is empty.")
                    Text("Every finished download is recorded here, with its location.")
                        .font(.caption)
                }
                .foregroundStyle(.secondary)
            }
        }
    }

    private func reveal(_ entries: [LogEntry]) {
        open(entries) { _ in }
        let files = entries.map(\.file).filter { FileManager.default.fileExists(atPath: $0.path) }
        if !files.isEmpty { NSWorkspace.shared.activateFileViewerSelecting(files) }
    }

    /// Runs `action` on the files that are still there, and says which are not.
    private func open(_ entries: [LogEntry], action: (URL) -> Void) {
        var missing: [String] = []
        for entry in entries {
            if FileManager.default.fileExists(atPath: entry.file.path) { action(entry.file) } else { missing.append(entry.file.path) }
        }
        guard !missing.isEmpty else { return }
        let alert = NSAlert()
        alert.messageText = missing.count == 1 ? "The file is no longer there." : "\(missing.count) files are no longer there."
        alert.informativeText = "Moved, renamed or deleted since it was downloaded:\n" + missing.prefix(5).joined(separator: "\n")
        alert.runModal()
    }

    private func copy(_ lines: [String]) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(lines.joined(separator: "\n"), forType: .string)
    }
}

/// The buttons shown in the toolbar while the Logs tab is open.
struct LogActions: View {
    @ObservedObject var log: DownloadLog
    @State private var confirmClear = false

    var body: some View {
        Group {
            Button("Export CSV…", systemImage: "square.and.arrow.up", action: export)
                .help("Export CSV: save the whole log as a CSV file")
            Button("Clear Logs…", systemImage: "trash") { confirmClear = true }
                .help("Clear Logs: empty the log. Downloaded files are kept.")
        }
        .disabled(log.entries.isEmpty)
        .confirmationDialog("Clear the whole log?", isPresented: $confirmClear) {
            Button("Clear Logs", role: .destructive) { log.clear() }
        } message: {
            Text("This removes all \(log.entries.count) records and can't be undone. Your downloaded files are not deleted. Export the log first if you want to keep a copy.")
        }
    }

    private func export() {
        let panel = NSSavePanel()
        let day = DateFormatter()
        day.locale = Locale(identifier: "en_US_POSIX")
        day.dateFormat = "yyyy-MM-dd"
        panel.allowedContentTypes = [.commaSeparatedText]
        panel.nameFieldStringValue = "NexaDownloader log \(day.string(from: Date())).csv"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            try log.csv.write(to: url, options: .atomic)
        } catch {
            NSAlert(error: error).runModal()
        }
    }
}
