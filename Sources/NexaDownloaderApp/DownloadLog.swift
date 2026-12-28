// DownloadLog.swift
// A lasting record of every finished download and where it was saved. It is kept
// apart from the download list, so clearing the list leaves the log alone.
// Used on the main thread only.

import Foundation

struct LogEntry: Codable, Identifiable, Equatable {
    let id: UUID            // the download's id
    let date: Date
    let name: String
    let size: Int64
    let file: URL
    let source: URL

    var folder: String { file.deletingLastPathComponent().path }
    var formattedSize: String { ByteCountFormatter.string(fromByteCount: size, countStyle: .file) }
}

final class DownloadLog: ObservableObject {
    @Published private(set) var entries: [LogEntry] = []

    private let fileURL: URL
    private let saveQueue: DispatchQueue

    /// `existing` is the download list. Its finished downloads start the log off
    /// the first time, when there is no log file yet.
    init(fileURL: URL, saveQueue: DispatchQueue, existing: [DownloadItem]) {
        self.fileURL = fileURL
        self.saveQueue = saveQueue
        guard let data = try? Data(contentsOf: fileURL) else {
            entries = existing.compactMap { Self.entry(for: $0, date: $0.createdAt) }
            save()
            return
        }
        do {
            entries = try JSONDecoder().decode([LogEntry].self, from: data)
        } catch {
            NSLog("NexaDownloader: failed to load the log: \(error)")
            // Keep the unreadable log instead of overwriting it on the next save.
            let backup = fileURL.appendingPathExtension("unreadable")
            try? FileManager.default.removeItem(at: backup)
            try? FileManager.default.moveItem(at: fileURL, to: backup)
        }
    }

    func add(_ item: DownloadItem) {
        guard let entry = Self.entry(for: item, date: Date()) else { return }
        entries.append(entry)
        save()
    }

    /// Forgets the records. The downloaded files are not touched.
    func clear() {
        entries = []
        save()
    }

    private static func entry(for item: DownloadItem, date: Date) -> LogEntry? {
        guard item.isComplete, let file = item.destinationURL else { return nil }
        return LogEntry(id: item.id, date: date, name: file.lastPathComponent,
                        size: item.totalBytes, file: file, source: item.url)
    }

    private func save() {
        let entries = entries, url = fileURL
        saveQueue.async {
            do {
                try JSONEncoder().encode(entries).write(to: url, options: .atomic)
            } catch {
                NSLog("NexaDownloader: failed to save the log: \(error)")
            }
        }
    }

    // MARK: CSV
    /// The log as a CSV file that Numbers and Excel open correctly, newest first.
    var csv: Data {
        let dates = DateFormatter()
        dates.locale = Locale(identifier: "en_US_POSIX")
        dates.dateFormat = "yyyy-MM-dd HH:mm:ss"
        var rows = [["Date", "File name", "Size (bytes)", "Location", "Source link"]]
        for entry in entries.sorted(by: { $0.date > $1.date }) {
            rows.append([dates.string(from: entry.date), Self.plainText(entry.name), String(entry.size),
                         entry.file.path, entry.source.absoluteString])
        }
        let text = rows.map { $0.map(Self.quoted).joined(separator: ",") + "\r\n" }.joined()
        return Data(("\u{FEFF}" + text).utf8)   // the mark tells Excel the text is UTF-8
    }

    private static func quoted(_ field: String) -> String {
        "\"" + field.replacingOccurrences(of: "\"", with: "\"\"") + "\""
    }

    /// File names come from websites. A spreadsheet would run one that starts like a formula.
    private static func plainText(_ field: String) -> String {
        field.first.map { "=+-@".contains($0) } == true ? "'" + field : field
    }
}
