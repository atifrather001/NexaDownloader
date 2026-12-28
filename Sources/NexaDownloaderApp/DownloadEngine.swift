// DownloadEngine.swift
// Download list state: items, persistence, preferences, and starting/stopping
// transfers. The transfers themselves live in HTTPTransfer.swift (segmented
// direct downloads) and YtDlp.swift (streaming sites).
//
// Threading: DownloadManager and DownloadItem are used on the main thread only.
// Transfers work in the background and report back through main-thread events.

import Foundation
import Combine
import SwiftUI
import AppKit

// MARK: - DownloadItem
final class DownloadItem: ObservableObject, Identifiable {
    let id: UUID
    let url: URL
    let createdAt: Date
    var referrer: String?
    /// Page title, used to name videos whose URL has no useful file name.
    var title: String?
    var folder: URL
    var segmentCount: Int
    /// Set for streaming-site downloads, which yt-dlp performs.
    var ytDlpJob: YtDlpJob?

    @Published var filename: String
    @Published var destinationURL: URL?
    @Published var totalBytes: Int64 = 0
    @Published var downloadedBytes: Int64 = 0
    @Published var speedBytesPerSecond: Int64 = 0
    @Published var status: Status = .queued
    @Published var error: String?

    // Resume state for direct downloads.
    var segments: [Segment] = []
    var partURL: URL?
    var validator: String?

    enum Status: String, Codable {
        case queued, resolving, downloading, paused, merging, completed, failed
    }

    init(id: UUID = UUID(), url: URL, folder: URL, segmentCount: Int, createdAt: Date = Date()) {
        self.id = id
        self.url = url
        self.folder = folder
        self.segmentCount = max(1, min(segmentCount, 32))
        self.createdAt = createdAt
        self.filename = sanitizedFilename(url.lastPathComponent)
    }

    var progress: Double {
        if status == .completed { return 1 }
        guard totalBytes > 0 else { return 0 }
        return min(Double(downloadedBytes) / Double(totalBytes), 1)
    }

    var isComplete: Bool { status == .completed }
    var isFailed: Bool { status == .failed }
    var isActive: Bool { [.queued, .resolving, .downloading, .merging].contains(status) }
    var isPausable: Bool { isActive }
    var isControllable: Bool { isActive || status == .paused }
    var canResume: Bool { status == .paused || status == .failed }
    /// Cancelling deletes what was downloaded, so there is nothing to resume from.
    var isCancelled: Bool { isFailed && error == Self.cancelled }
    static let cancelled = "Cancelled"

    var displayName: String { destinationURL?.lastPathComponent ?? filename }

    var formattedSize: String {
        ByteCountFormatter.string(fromByteCount: totalBytes > 0 ? totalBytes : downloadedBytes, countStyle: .file)
    }

    var formattedSpeed: String {
        ByteCountFormatter.string(fromByteCount: speedBytesPerSecond, countStyle: .file) + "/s"
    }

    var iconName: String {
        switch status {
        case .completed: return "checkmark.circle.fill"
        case .failed: return "exclamationmark.circle.fill"
        case .paused: return "pause.circle.fill"
        case .queued: return "clock"
        case .resolving: return "magnifyingglass"
        case .merging: return "arrow.triangle.merge"
        case .downloading: return "arrow.down.circle"
        }
    }

    var statusColor: Color {
        switch status {
        case .completed: return .green
        case .failed: return .red
        case .paused: return .orange
        case .queued: return .secondary
        case .resolving, .merging: return .blue
        case .downloading: return .teal
        }
    }

    var statusLabel: String {
        switch status {
        case .completed: return "Completed"
        case .failed: return isCancelled ? Self.cancelled : error.map { "Failed: \($0)" } ?? "Failed"
        case .paused: return "Paused"
        case .queued: return "Queued"
        case .resolving: return "Connecting…"
        case .merging: return "Finishing…"
        case .downloading: return totalBytes > 0 ? "\(Int(progress * 100))%" : "Downloading…"
        }
    }

    // MARK: Persistence
    func record() -> DownloadRecord {
        DownloadRecord(id: id, url: url, createdAt: createdAt, referrer: referrer, title: title,
                       folder: folder, segmentCount: segmentCount, ytDlpJob: ytDlpJob,
                       filename: filename, destinationURL: destinationURL,
                       totalBytes: totalBytes, downloadedBytes: downloadedBytes,
                       status: status, error: error,
                       segments: segments, partURL: partURL, validator: validator)
    }

    convenience init(record r: DownloadRecord) {
        self.init(id: r.id, url: r.url, folder: r.folder, segmentCount: r.segmentCount, createdAt: r.createdAt)
        referrer = r.referrer
        title = r.title
        ytDlpJob = r.ytDlpJob
        filename = r.filename
        destinationURL = r.destinationURL
        totalBytes = r.totalBytes
        downloadedBytes = r.downloadedBytes
        status = r.status
        error = r.error
        segments = r.segments
        partURL = r.partURL
        validator = r.validator
    }
}

struct DownloadRecord: Codable {
    let id: UUID
    let url: URL
    let createdAt: Date
    let referrer: String?
    let title: String?
    let folder: URL
    let segmentCount: Int
    let ytDlpJob: YtDlpJob?
    let filename: String
    let destinationURL: URL?
    let totalBytes: Int64
    let downloadedBytes: Int64
    let status: DownloadItem.Status
    let error: String?
    let segments: [Segment]
    let partURL: URL?
    let validator: String?
}

// MARK: - Transfers
/// Events a transfer sends to the manager, always on the main thread.
enum TransferEvent {
    case started(filename: String, total: Int64, partURL: URL?, validator: String?)
    case progress(downloaded: Int64, total: Int64, segments: [Segment])
    case finishing
    case finished(URL)
    case failed(String)
    /// The link led to a web page instead of a file.
    case webPage
}

protocol Transfer: AnyObject {
    func start()
    /// Stops all work and returns once nothing more will be written.
    /// Returns the final segment state so the download can be resumed.
    func stop() -> [Segment]
}

// MARK: - File names
func sanitizedFilename(_ name: String) -> String {
    let bad = CharacterSet(charactersIn: "/:\\").union(.controlCharacters).union(.newlines)
    var s = name.components(separatedBy: bad).joined(separator: "_")
        .trimmingCharacters(in: .whitespaces)
    while s.hasPrefix(".") { s.removeFirst() }
    if s.isEmpty { return "download" }
    // Leave room for " (n)" and the temporary-file suffix within the 255-byte limit.
    let ext = (s as NSString).pathExtension
    var base = (s as NSString).deletingPathExtension
    guard s.utf8.count > 200, ext.utf8.count < 20 else { return s.utf8.count > 200 ? String(s.prefix(50)) : s }
    while base.utf8.count > 180 { base.removeLast() }
    return ext.isEmpty ? base : "\(base).\(ext)"
}

/// A path in `folder` that does not exist yet: "name.ext", "name (1).ext", …
func uniqueDestination(folder: URL, filename: String) -> URL {
    let ext = (filename as NSString).pathExtension
    let base = (filename as NSString).deletingPathExtension
    var candidate = folder.appendingPathComponent(filename)
    var counter = 1
    while FileManager.default.fileExists(atPath: candidate.path) {
        candidate = folder.appendingPathComponent(ext.isEmpty ? "\(base) (\(counter))" : "\(base) (\(counter)).\(ext)")
        counter += 1
    }
    return candidate
}

// MARK: - Preferences
final class Preferences {
    static let shared = Preferences()
    private let ud = UserDefaults.standard

    var defaultSegmentCount: Int {
        get { ud.integer(forKey: "defaultSegmentCount") == 0 ? 8 : ud.integer(forKey: "defaultSegmentCount") }
        set { ud.set(newValue, forKey: "defaultSegmentCount") }
    }
    var defaultDownloadsFolder: URL {
        get {
            if let p = ud.string(forKey: "defaultDownloadsFolder"), let url = URL(string: p), url.isFileURL { return url }
            return FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first!
        }
        set { ud.set(newValue.absoluteString, forKey: "defaultDownloadsFolder") }
    }
    /// On unless the user turned it off: without yt-dlp a video page would be saved as HTML.
    var useYtDlp: Bool {
        get { ud.object(forKey: "useYtDlp") as? Bool ?? true }
        set { ud.set(newValue, forKey: "useYtDlp") }
    }
    /// The chosen yt-dlp if it exists, otherwise wherever it is installed.
    var ytDlpPath: String {
        get {
            if let p = ud.string(forKey: "ytDlpPath"), FileManager.default.isExecutableFile(atPath: p) { return p }
            return Tools.find("yt-dlp") ?? "/opt/homebrew/bin/yt-dlp"
        }
        set { ud.set(newValue, forKey: "ytDlpPath") }
    }
    /// Browser whose YouTube sign-in yt-dlp may use. nil (the default) means no cookies are read.
    var youTubeBrowser: CookieBrowser? {
        get { ud.string(forKey: "youTubeBrowser").flatMap(CookieBrowser.init) }
        set { ud.set(newValue?.rawValue, forKey: "youTubeBrowser") }
    }
    var maxSpeedKBps: Int? {
        get { let v = ud.integer(forKey: "maxSpeedKBps"); return v <= 0 ? nil : v }
        set { ud.set(newValue ?? 0, forKey: "maxSpeedKBps") }
    }
    private init() {}
}

// MARK: - Sheets
struct FormatRequest: Equatable {
    let id = UUID()
    let url: URL
    let folder: URL
    var referrer: String?
    var title: String?
    /// The stream the page was playing, used when yt-dlp can't handle the page.
    var media: URL?
}

/// The one sheet the main window can show. A single source of truth, so a link
/// arriving from the browser replaces an open sheet instead of being dropped.
enum ActiveSheet: Identifiable, Equatable {
    case add, settings, about
    case formats(FormatRequest)

    var id: String {
        switch self {
        case .add: return "add"
        case .settings: return "settings"
        case .about: return "about"
        case .formats(let r): return r.id.uuidString
        }
    }
}

// MARK: - DownloadManager
final class DownloadManager: ObservableObject {
    static let shared = DownloadManager()

    @Published var items: [DownloadItem] = []
    @Published var filter: DownloadFilter = .all
    @Published var sheet: ActiveSheet?

    var filteredItems: [DownloadItem] {
        switch filter {
        case .all: return items
        case .active: return items.filter { $0.isActive }
        case .completed: return items.filter { $0.isComplete }
        case .failed: return items.filter { $0.isFailed }
        case .logs: return []
        }
    }

    var defaultSegmentCount: Int {
        get { Preferences.shared.defaultSegmentCount }
        set { Preferences.shared.defaultSegmentCount = newValue }
    }
    var defaultDownloadsFolder: URL {
        get { Preferences.shared.defaultDownloadsFolder }
        set { Preferences.shared.defaultDownloadsFolder = newValue }
    }
    var useYtDlp: Bool {
        get { Preferences.shared.useYtDlp }
        set { Preferences.shared.useYtDlp = newValue }
    }
    var ytDlpPath: String {
        get { Preferences.shared.ytDlpPath }
        set { Preferences.shared.ytDlpPath = newValue }
    }
    var maxSpeedKBps: Int? {
        get { Preferences.shared.maxSpeedKBps }
        set {
            Preferences.shared.maxSpeedKBps = newValue
            RateLimiter.shared.setLimit(kbps: newValue)
        }
    }

    /// Every finished download, kept when the list is cleared.
    private(set) lazy var log = DownloadLog(fileURL: supportFolder.appendingPathComponent("log.json"),
                                            saveQueue: saveQueue, existing: items)

    /// Downloads that must not open the format picker if they turn out to be a web page:
    /// those followed by the menu in the browser, and those resumed together.
    private var withoutPicker: Set<UUID> = []
    private var transfers: [UUID: Transfer] = [:]
    private let saveQueue = DispatchQueue(label: "com.nexadownloader.save")
    private var ticker: Timer?
    private var lastBytes: [UUID: Int64] = [:]

    private init() {
        RateLimiter.shared.setLimit(kbps: Preferences.shared.maxSpeedKBps)
        loadDownloads()
        _ = log
        let timer = Timer(timeInterval: 1, repeats: true) { [weak self] _ in self?.tick() }
        RunLoop.main.add(timer, forMode: .common)
        ticker = timer
    }

    /// Continue whatever was in progress when the app last quit.
    func start() {
        for item in items where item.isActive { begin(item) }
    }

    /// Called when the app quits. Active items keep their status so they resume next launch.
    func shutdown() {
        for item in items { stopTransfer(for: item) }
        saveDownloads()
        saveQueue.sync {}
    }

    // MARK: - Adding downloads
    /// nexadownload://cancel?id=…, or
    /// nexadownload://download?url=…&kind=link|video|page&media=…&title=…&referrer=…&segments=…
    func addFromNexaURL(_ nexaURL: URL) {
        let query = URLComponents(url: nexaURL, resolvingAgainstBaseURL: false)?.queryItems ?? []
        func value(_ name: String) -> String? {
            query.first { $0.name == name }?.value.flatMap { $0.isEmpty ? nil : $0 }
        }
        let id = value("id").flatMap(UUID.init)
        if nexaURL.host == "cancel" {
            if let item = items.first(where: { $0.id == id }) { cancel(item) }
            return
        }
        guard let string = value("url"), let url = Self.webURL(from: string) else { return }
        if let id, items.contains(where: { $0.id == id }) { return }
        let kind = value("kind")
        // Formats already chosen in the browser.
        if let format = value("format") {
            guard let job = YtDlpJob(format: format, suffix: value("suffix") ?? "video",
                                     title: value("title") ?? "video", fixedTitle: value("fixedTitle"),
                                     subtitle: value("subtitle"), hasVideo: value("hasVideo") != "false",
                                     expectedBytes: value("size").flatMap(Int64.init),
                                     referrer: value("referrer")) else { return }
            add(url: url, folder: defaultDownloadsFolder, job: job, id: id)
            return
        }
        add(url: url, folder: defaultDownloadsFolder,
            segmentCount: value("segments").flatMap(Int.init) ?? defaultSegmentCount,
            referrer: value("referrer"),
            title: kind == "link" ? nil : value("title"),
            isVideoPage: kind == "page",
            media: value("media").flatMap(Self.webURL), id: id)
    }

    /// Direct links start immediately; video pages open the format picker first.
    func add(url: URL, folder: URL, segmentCount: Int, referrer: String? = nil,
             title: String? = nil, isVideoPage: Bool = false, media: URL? = nil, id: UUID? = nil) {
        if isVideoPage || Self.isStreamingPage(url) {
            if useYtDlp {
                sheet = .formats(FormatRequest(url: url, folder: folder, referrer: referrer,
                                               title: title, media: media))
            } else {
                let item = DownloadItem(url: url, folder: folder, segmentCount: segmentCount)
                item.status = .failed
                item.error = "This is a video page. Turn on yt-dlp in Settings to download it."
                items.append(item)
                saveDownloads()
            }
            return
        }
        let item = DownloadItem(id: id ?? UUID(), url: url, folder: folder, segmentCount: segmentCount)
        item.referrer = referrer
        item.title = title
        if id != nil { withoutPicker.insert(item.id) }
        items.append(item)
        begin(item)
    }

    /// Start a streaming-site download with the formats the user chose.
    func add(url: URL, folder: URL, job: YtDlpJob, id: UUID? = nil) {
        let item = DownloadItem(id: id ?? UUID(), url: url, folder: folder, segmentCount: 1)
        item.ytDlpJob = job
        item.filename = sanitizedFilename(job.title)
        items.append(item)
        begin(item)
    }

    static func webURL(from string: String) -> URL? {
        guard let url = URL(string: string.trimmingCharacters(in: .whitespacesAndNewlines)),
              let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https",
              url.host?.isEmpty == false else { return nil }
        return url
    }

    static func isYouTube(_ url: URL) -> Bool {
        let host = url.host?.lowercased() ?? ""
        return host == "youtu.be" || host == "youtube.com" || host.hasSuffix(".youtube.com")
    }

    static func isStreamingPage(_ url: URL) -> Bool {
        let host = url.host?.lowercased() ?? ""
        return ["youtube.com", "youtu.be", "vimeo.com", "facebook.com", "instagram.com",
                "tiktok.com", "dailymotion.com", "twitch.tv"]
            .contains { host == $0 || host == "www.\($0)" || host == "m.\($0)" || host == "music.\($0)" }
    }

    // MARK: - Control
    func pause(_ item: DownloadItem) {
        guard item.isPausable else { return }
        stopTransfer(for: item)
        setStatus(.paused, for: item)
    }

    /// Continue a paused or failed download from where it stopped.
    func resume(_ item: DownloadItem) {
        guard item.canResume else { return }
        withoutPicker.remove(item.id)
        begin(item)
    }

    func cancel(_ item: DownloadItem) {
        guard item.isControllable else { return }
        stopTransfer(for: item)
        discardPartialData(for: item)
        item.error = DownloadItem.cancelled
        setStatus(.failed, for: item)
    }

    func remove(_ item: DownloadItem) {
        stopTransfer(for: item)
        if !item.isComplete { discardPartialData(for: item) }
        items.removeAll { $0.id == item.id }
        saveDownloads()
    }

    func pauseAll() { items.forEach(pause) }

    /// Paused and failed downloads, but not those the user cancelled.
    var resumableItems: [DownloadItem] { items.filter { $0.canResume && !$0.isCancelled } }

    func resumeAll() {
        for item in resumableItems {
            withoutPicker.insert(item.id)
            begin(item)
        }
    }

    var hasCompleted: Bool { items.contains { $0.isComplete } }

    /// Takes finished downloads off the list. The files and the log are kept.
    func clearCompleted() {
        items.removeAll { $0.isComplete }
        saveDownloads()
    }

    /// What Clear All takes off the list: everything that isn't running right now.
    var clearableItems: [DownloadItem] { items.filter { !$0.isActive } }

    /// Takes `chosen` off the list, with the partial files of unfinished ones. Any that have
    /// started again since they were chosen are left alone. Finished files and the log are kept.
    func clear(_ chosen: [DownloadItem]) {
        let ids = Set(chosen.filter { !$0.isActive }.map(\.id))
        for item in items where ids.contains(item.id) && !item.isComplete { discardPartialData(for: item) }
        items.removeAll { ids.contains($0.id) }
        saveDownloads()
    }

    func revealInFinder(_ item: DownloadItem) {
        guard let url = item.destinationURL else { return }
        NSWorkspace.shared.activateFileViewerSelecting([url])
    }

    func openFile(_ item: DownloadItem) {
        guard let url = item.destinationURL else { return }
        NSWorkspace.shared.open(url)
    }

    // MARK: - Running transfers
    private func begin(_ item: DownloadItem) {
        guard transfers[item.id] == nil else { return }
        item.error = nil
        item.destinationURL = nil

        // Weak box so the handler can recognise events from a transfer that was replaced.
        final class Box { weak var transfer: Transfer? }
        let box = Box()
        let handler: (TransferEvent) -> Void = { [weak self, weak item] event in
            guard let self, let item, let transfer = box.transfer,
                  self.transfers[item.id] === transfer else { return }
            self.handle(event, for: item)
        }
        let transfer: Transfer
        if let job = item.ytDlpJob {
            transfer = YtDlpTransfer(url: item.url, job: job, folder: item.folder,
                                     tempFolder: ytDlpTempFolder(for: item),
                                     maxSpeedKBps: maxSpeedKBps, handler: handler)
        } else {
            transfer = HTTPTransfer(item: item, handler: handler)
        }
        box.transfer = transfer
        transfers[item.id] = transfer
        setStatus(.resolving, for: item)
        transfer.start()
    }

    private func handle(_ event: TransferEvent, for item: DownloadItem) {
        switch event {
        case .started(let filename, let total, let partURL, let validator):
            item.filename = filename
            item.totalBytes = total
            item.partURL = partURL
            item.validator = validator
            setStatus(.downloading, for: item)
        case .progress(let downloaded, let total, let segments):
            item.downloadedBytes = downloaded
            item.totalBytes = total
            item.segments = segments
            if item.status != .downloading { setStatus(.downloading, for: item) }
        case .finishing:
            setStatus(.merging, for: item)
        case .finished(let url):
            transfers[item.id] = nil
            item.destinationURL = url
            item.partURL = nil
            item.segments = []
            let size = (try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? NSNumber)?.int64Value
            if let size { item.totalBytes = size; item.downloadedBytes = size }
            if item.ytDlpJob != nil { try? FileManager.default.removeItem(at: ytDlpTempFolder(for: item)) }
            item.status = .completed
            log.add(item)
            setStatus(.completed, for: item)
        case .webPage:
            stopTransfer(for: item)
            if useYtDlp && !withoutPicker.contains(item.id) {
                // Look for the video on that page instead.
                items.removeAll { $0.id == item.id }
                saveDownloads()
                sheet = .formats(FormatRequest(url: item.url, folder: item.folder, referrer: item.referrer))
                NSApplication.shared.activate(ignoringOtherApps: true)
            } else {
                // The extension recognises this text and shows the page's formats.
                item.error = "This link is a web page, not a file."
                setStatus(.failed, for: item)
            }
        case .failed(let message):
            stopTransfer(for: item)
            item.error = message
            setStatus(.failed, for: item)
        }
    }

    private func stopTransfer(for item: DownloadItem) {
        guard let transfer = transfers.removeValue(forKey: item.id) else { return }
        let segments = transfer.stop()
        item.segments = segments
        item.speedBytesPerSecond = 0
        if !segments.isEmpty { item.downloadedBytes = segments.reduce(0) { $0 + $1.downloaded } }
    }

    private func discardPartialData(for item: DownloadItem) {
        if let part = item.partURL { try? FileManager.default.removeItem(at: part) }
        if item.ytDlpJob != nil { try? FileManager.default.removeItem(at: ytDlpTempFolder(for: item)) }
        item.partURL = nil
        item.segments = []
        item.validator = nil
        item.downloadedBytes = 0
    }

    private func setStatus(_ status: DownloadItem.Status, for item: DownloadItem) {
        objectWillChange.send() // the filtered list depends on item status
        item.status = status
        if !item.isActive { item.speedBytesPerSecond = 0 }
        saveDownloads()
    }

    private func tick() {
        var current: [UUID: Int64] = [:]
        for item in items where item.isActive {
            current[item.id] = item.downloadedBytes
            let delta = max(item.downloadedBytes - (lastBytes[item.id] ?? item.downloadedBytes), 0)
            if item.speedBytesPerSecond != delta { item.speedBytesPerSecond = delta }
        }
        lastBytes = current
        // The menu in the browser reads progress from the saved list.
        if !current.isEmpty { saveDownloads() }
    }

    // MARK: - Persistence
    private func ytDlpTempFolder(for item: DownloadItem) -> URL {
        supportFolder.appendingPathComponent("partial/\(item.id.uuidString)", isDirectory: true)
    }

    private let supportFolder: URL = {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
            .appendingPathComponent("com.nexadownloader", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }()

    private var storageURL: URL { supportFolder.appendingPathComponent("downloads.json") }

    func saveDownloads() {
        let records = items.map { $0.record() }
        let url = storageURL
        saveQueue.async {
            do {
                try JSONEncoder().encode(records).write(to: url, options: .atomic)
            } catch {
                NSLog("NexaDownloader: failed to save downloads: \(error)")
            }
        }
    }

    private func loadDownloads() {
        guard let data = try? Data(contentsOf: storageURL) else { return }
        do {
            items = try JSONDecoder().decode([DownloadRecord].self, from: data).map(DownloadItem.init(record:))
        } catch {
            NSLog("NexaDownloader: failed to load downloads: \(error)")
            // Keep the unreadable list instead of overwriting it on the next save.
            let backup = storageURL.appendingPathExtension("unreadable")
            try? FileManager.default.removeItem(at: backup)
            try? FileManager.default.moveItem(at: storageURL, to: backup)
        }
    }
}

// MARK: - DownloadFilter
enum DownloadFilter: String, CaseIterable, Identifiable, Hashable {
    case all, active, completed, failed, logs
    var id: String { rawValue }
}
