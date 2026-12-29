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
    /// Set for videos of a playlist, which take turns instead of all running at once.
    var playlist: PlaylistMembership?

    /// When a scheduled download starts.
    @Published var startAt: Date?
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

    /// The finished download, while it is being converted (see Plex.swift).
    var convertingFile: URL?
    /// What the app is doing with it, and how far it is.
    @Published var conversion: (label: String, progress: Double?)?
    /// What was done to the finished file, or why nothing was.
    @Published var note: String?

    enum Status: String, Codable {
        case scheduled, queued, resolving, downloading, paused, merging, completed, failed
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
        if status == .merging, let conversion { return conversion.progress ?? 0 }
        guard totalBytes > 0 else { return 0 }
        return min(Double(downloadedBytes) / Double(totalBytes), 1)
    }

    var isComplete: Bool { status == .completed }
    var isFailed: Bool { status == .failed }
    var isActive: Bool { [.queued, .resolving, .downloading, .merging].contains(status) }
    var isPausable: Bool { isActive }
    var isScheduled: Bool { status == .scheduled }
    var isControllable: Bool { isActive || status == .paused || isScheduled }
    /// Can be started by hand: a scheduled download starts now instead.
    var canResume: Bool { status == .paused || status == .failed || isScheduled }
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
        case .scheduled: return "calendar.badge.clock"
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
        case .scheduled: return .purple
        case .resolving, .merging: return .blue
        case .downloading: return .teal
        }
    }

    var statusLabel: String {
        switch status {
        case .completed: return "Completed"
        case .failed: return isCancelled ? Self.cancelled : error.map { "Failed: \($0)" } ?? "Failed"
        case .paused: return error.map { "Paused: \($0)" } ?? "Paused"
        case .queued: return playlist == nil ? "Queued" : "Waiting for its turn"
        case .scheduled: return startAt.map { "Starts \(Schedule.text($0))" } ?? "Scheduled"
        case .resolving: return "Connecting…"
        case .merging:
            guard let conversion else { return "Finishing…" }
            return "\(conversion.label)…" + (conversion.progress.map { " \(Int($0 * 100))%" } ?? "")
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
                       segments: segments, partURL: partURL, validator: validator,
                       playlist: playlist, startAt: startAt, convertingFile: convertingFile, note: note)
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
        playlist = r.playlist
        startAt = r.startAt
        convertingFile = r.convertingFile
        note = r.note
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
    // Since 1.5; missing in older lists.
    let playlist: PlaylistMembership?
    let startAt: Date?
    // Since 1.6.
    let convertingFile: URL?
    let note: String?
}

// MARK: - Transfers
/// Events a transfer sends to the manager, always on the main thread.
enum TransferEvent {
    case started(filename: String, total: Int64, partURL: URL?, validator: String?)
    case progress(downloaded: Int64, total: Int64, segments: [Segment])
    case finishing
    /// `isNew` is false if the file was already in the folder.
    case finished(URL, isNew: Bool)
    /// Work on the finished file, and how far it is if that is known.
    case processing(String, Double?)
    case processed(URL, note: String?)
    /// `affectsAll`: other downloads from this site would fail in the same way right now.
    case failed(String, affectsAll: Bool = false)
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
    var missedSchedule: Schedule.Missed {
        get { ud.string(forKey: "missedSchedule").flatMap(Schedule.Missed.init) ?? .start }
        set { ud.set(newValue.rawValue, forKey: "missedSchedule") }
    }
    var keepAwakeForSchedule: Bool {
        get { ud.object(forKey: "keepAwakeForSchedule") as? Bool ?? true }
        set { ud.set(newValue, forKey: "keepAwakeForSchedule") }
    }
    var plexDirectPlay: Bool {
        get { ud.bool(forKey: "plexDirectPlay") }
        set { ud.set(newValue, forKey: "plexDirectPlay") }
    }
    var boostVolume: Bool {
        get { ud.bool(forKey: "boostVolume") }
        set { ud.set(newValue, forKey: "boostVolume") }
    }
    /// In dB. Without distortion: see the limiter in Plex.swift.
    var volumeGain: Double {
        get {
            let gain = ud.double(forKey: "volumeGain")
            return VideoOptions.gainRange.contains(gain) ? gain : 3
        }
        set { ud.set(newValue, forKey: "volumeGain") }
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
    var startAt: Date?
}

/// The one sheet the main window can show. A single source of truth, so a link
/// arriving from the browser replaces an open sheet instead of being dropped.
enum ActiveSheet: Identifiable, Equatable {
    case add, settings, about
    case formats(FormatRequest)
    case playlist(PlaylistRequest)
    case schedule(DownloadItem)

    static func == (a: ActiveSheet, b: ActiveSheet) -> Bool { a.id == b.id }

    var id: String {
        switch self {
        case .add: return "add"
        case .settings: return "settings"
        case .about: return "about"
        case .formats(let r): return r.id.uuidString
        case .playlist(let r): return r.id.uuidString
        case .schedule(let item): return "schedule-\(item.id)"
        }
    }
}

// MARK: - DownloadManager
final class DownloadManager: ObservableObject {
    static let shared = DownloadManager()

    @Published var items: [DownloadItem] = []
    @Published var filter: DownloadFilter = .all
    @Published var sheet: ActiveSheet?
    @Published private(set) var notices: [Notice] = []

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
    private(set) lazy var log = DownloadLog(fileURL: Self.supportFolder.appendingPathComponent("log.json"),
                                            saveQueue: saveQueue, existing: items)

    /// Downloads that must not open the format picker if they turn out to be a web page:
    /// those followed by the menu in the browser, and those resumed together.
    private var withoutPicker: Set<UUID> = []
    private var transfers: [UUID: Transfer] = [:]
    private let saveQueue = DispatchQueue(label: "com.nexadownloader.save")
    private var ticker: Timer?
    private var lastBytes: [UUID: Int64] = [:]
    private var ticks = 0
    private var saveIsPending = false
    /// Videos of playlists: no next one starts before this, and how many failed in a row.
    private var nextTurn = Date.distantPast
    private var failuresInARow = 0
    private var activity: (token: NSObjectProtocol, options: ProcessInfo.ActivityOptions)?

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
        for item in items where item.isActive { startOrQueue(item) }
        UpdateSteps.show(in: self)
    }

    /// Called when the app quits. Active items keep their status so they resume next launch.
    func shutdown() {
        for item in items { stopTransfer(for: item) }
        saveNow()
        saveQueue.sync {}
    }

    // MARK: - Adding downloads
    /// nexadownload://cancel?id=…,
    /// nexadownload://playlist?list=…&section=…&quality=…&startAt=…, or
    /// nexadownload://download?url=…&kind=link|video|page&media=…&title=…&referrer=…&segments=…&startAt=…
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
        let startAt = value("startAt").flatMap(TimeInterval.init).map(Date.init(timeIntervalSince1970:))
        if nexaURL.host == "playlist" {
            guard let info = value("list").flatMap(Playlists.take) else { return }
            add(info, entries: info.entries(in: value("section")),
                quality: value("quality").flatMap(PlaylistQuality.init) ?? .p1080,
                folder: defaultDownloadsFolder, startAt: startAt)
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
            add(url: url, folder: defaultDownloadsFolder, job: job, id: id, startAt: startAt)
            return
        }
        add(url: url, folder: defaultDownloadsFolder,
            segmentCount: value("segments").flatMap(Int.init) ?? defaultSegmentCount,
            referrer: value("referrer"),
            title: kind == "link" ? nil : value("title"),
            isVideoPage: kind == "page",
            media: value("media").flatMap(Self.webURL), id: id, startAt: startAt)
    }

    /// Direct links start immediately; video pages open the format picker first.
    func add(url: URL, folder: URL, segmentCount: Int, referrer: String? = nil,
             title: String? = nil, isVideoPage: Bool = false, media: URL? = nil, id: UUID? = nil, startAt: Date? = nil) {
        if useYtDlp, Playlists.isListPage(url), let list = Playlists.listURL(for: url) {
            sheet = .playlist(PlaylistRequest(url: list, folder: folder, startAt: startAt))
            return
        }
        if isVideoPage || Self.isStreamingPage(url) {
            if useYtDlp {
                sheet = .formats(FormatRequest(url: url, folder: folder, referrer: referrer,
                                               title: title, media: media, startAt: startAt))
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
        // Nobody may be there to choose a format at a scheduled time.
        if id != nil || startAt != nil { withoutPicker.insert(item.id) }
        items.append(item)
        startOrSchedule(item, at: startAt)
    }

    /// Start a streaming-site download with the formats the user chose.
    func add(url: URL, folder: URL, job: YtDlpJob, id: UUID? = nil, startAt: Date? = nil) {
        let item = DownloadItem(id: id ?? UUID(), url: url, folder: folder, segmentCount: 1)
        item.ytDlpJob = job
        item.filename = sanitizedFilename(job.title)
        items.append(item)
        startOrSchedule(item, at: startAt)
    }

    /// Queue videos of a playlist or channel, in a folder named after it.
    func add(_ info: PlaylistInfo, entries: [PlaylistEntry], quality: PlaylistQuality, folder: URL, startAt: Date? = nil) {
        let listFolder = folder.appendingPathComponent(sanitizedFilename(info.title), isDirectory: true)
        let waiting = Set(items.filter { $0.isActive || $0.isScheduled }.filter { $0.folder == listFolder }.map(\.url))
        let new = entries.filter { !waiting.contains($0.url) }
        let id = UUID()
        let positions = Dictionary(uniqueKeysWithValues: info.entries.enumerated().map { ($1.id, $0 + 1) })
        let digits = max(2, String(info.entries.count).count)
        for (index, entry) in new.enumerated() {
            let item = DownloadItem(url: entry.url, folder: listFolder, segmentCount: 1)
            // A channel lists its newest video first, so numbers would change with every upload.
            let prefix = info.isChannel ? "" : String(format: "%0\(digits)d - ", positions[entry.id] ?? index + 1)
            item.ytDlpJob = quality.job(title: entry.title, namePrefix: prefix)
            item.filename = prefix + sanitizedFilename(entry.title)
            item.playlist = PlaylistMembership(id: id, title: info.title, position: index + 1, count: new.count)
            items.append(item)
            startOrSchedule(item, at: startAt)
        }
    }

    private func startOrSchedule(_ item: DownloadItem, at date: Date?) {
        if let date, date > Date() { schedule([item], at: date) } else { startOrQueue(item) }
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
        item.error = nil
        setStatus(.paused, for: item)
    }

    /// Start later, continuing from what has already been downloaded.
    func schedule(_ chosen: [DownloadItem], at date: Date) {
        for item in chosen where !item.isComplete {
            stopTransfer(for: item)
            item.error = nil
            item.startAt = date
            setStatus(.scheduled, for: item)
        }
    }

    /// The videos still to be downloaded from the playlist `item` belongs to.
    func unfinishedItems(inPlaylistOf item: DownloadItem) -> [DownloadItem] {
        guard let playlist = item.playlist else { return [] }
        return items.filter { $0.playlist?.id == playlist.id && !$0.isComplete && !$0.isCancelled }
    }

    /// Continue a paused or failed download from where it stopped.
    func resume(_ item: DownloadItem) {
        guard item.canResume else { return }
        withoutPicker.remove(item.id)
        startOrQueue(item)
    }

    func cancel(_ item: DownloadItem) {
        guard item.isControllable else { return }
        stopTransfer(for: item)
        if keepUnconverted(item) { return }
        discardPartialData(for: item)
        item.startAt = nil
        item.error = DownloadItem.cancelled
        setStatus(.failed, for: item)
    }

    func remove(_ item: DownloadItem) {
        stopTransfer(for: item)
        if !item.isComplete, !keepUnconverted(item) { discardPartialData(for: item) }
        items.removeAll { $0.id == item.id }
        saveDownloads()
    }

    func pauseAll() { items.forEach(pause) }

    /// Paused and failed downloads, but not those the user cancelled or set for later.
    var resumableItems: [DownloadItem] { items.filter { $0.canResume && !$0.isCancelled && !$0.isScheduled } }

    func resumeAll() {
        for item in resumableItems {
            withoutPicker.insert(item.id)
            startOrQueue(item)
        }
    }

    var hasCompleted: Bool { items.contains { $0.isComplete } }

    /// Takes finished downloads off the list. The files and the log are kept.
    func clearCompleted() {
        items.removeAll { $0.isComplete }
        saveDownloads()
    }

    /// What Clear All takes off the list: everything that isn't running right now.
    var clearableItems: [DownloadItem] { items.filter { !isRunning($0) } }

    /// False for videos of a playlist that are waiting for their turn.
    func isRunning(_ item: DownloadItem) -> Bool { transfers[item.id] != nil }

    /// Takes `chosen` off the list, with the partial files of unfinished ones. Any that have
    /// started again since they were chosen are left alone. Finished files and the log are kept.
    func clear(_ chosen: [DownloadItem]) {
        let ids = Set(chosen.filter { !isRunning($0) }.map(\.id))
        for item in items where ids.contains(item.id) && !item.isComplete && !keepUnconverted(item) { discardPartialData(for: item) }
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

    // MARK: - Notices
    func show(_ notice: Notice) {
        dismissNotice(notice.id)
        notices.append(notice)
    }

    func dismissNotice(_ id: String) { notices.removeAll { $0.id == id } }

    // MARK: - Taking turns
    /// Videos of a playlist wait for their turn; anything else starts at once.
    private func startOrQueue(_ item: DownloadItem) {
        guard item.playlist != nil else { return begin(item) }
        guard transfers[item.id] == nil else { return }
        item.error = nil
        item.startAt = nil
        setStatus(.queued, for: item)
        dismissNotice("playlist")
    }

    private func startNextInPlaylist() {
        guard Date() >= nextTurn, let next = items.first(where: { $0.playlist != nil && $0.status == .queued }),
              !items.contains(where: { $0.playlist != nil && transfers[$0.id] != nil }) else { return }
        begin(next)
    }

    /// Leaves the rest of the playlists for later, so that one problem isn't repeated for every video.
    private func pausePlaylists(because reason: String) {
        failuresInARow = 0
        for item in items where item.playlist != nil && item.status == .queued { setStatus(.paused, for: item) }
        show(Notice(id: "playlist", text: "Playlist downloads are paused. \(reason)", actions: [
            .init(title: "Resume") { [weak self] in
                guard let self else { return }
                dismissNotice("playlist")
                for item in resumableItems where item.playlist != nil && item.status == .paused { startOrQueue(item) }
            },
        ]))
    }

    // MARK: - Scheduled starts
    private func startScheduled() {
        let now = Date()
        let due = items.filter { $0.isScheduled && ($0.startAt ?? now) <= now }
        guard !due.isEmpty else { return }
        let missed = due.filter { now.timeIntervalSince($0.startAt ?? now) > Schedule.tolerance }
        let waits = Preferences.shared.missedSchedule == .wait
        if let time = missed.compactMap(\.startAt).min() {
            let what = missed.count == 1 ? "1 download" : "\(missed.count) downloads"
            show(Notice(id: "missed", text: "\(what) set for \(Schedule.text(time)) didn't start on time, because NexaDownloader was closed or the Mac was asleep. "
                        + (waits ? "Click Resume when you want to continue." : "Started now instead.")))
        }
        for item in due {
            if waits, missed.contains(where: { $0 === item }) {
                item.startAt = nil
                setStatus(.paused, for: item)
            } else {
                startOrQueue(item)
            }
        }
    }

    /// Keeps the Mac from going to sleep by itself during downloads and, if the user wants, until a scheduled one.
    private func updateActivity() {
        let scheduled = items.contains { $0.isScheduled }
        let options: ProcessInfo.ActivityOptions?
        if items.contains(where: { $0.isActive }) || (scheduled && Preferences.shared.keepAwakeForSchedule) {
            options = .userInitiated
        } else {
            options = scheduled ? .userInitiatedAllowingIdleSystemSleep : nil   // still keeps the timer on time
        }
        guard activity?.options != options else { return }
        if let activity { ProcessInfo.processInfo.endActivity(activity.token) }
        activity = options.map {
            (ProcessInfo.processInfo.beginActivity(options: $0, reason: "Downloads are running or scheduled"), $0)
        }
    }

    // MARK: - Running transfers
    private func begin(_ item: DownloadItem) {
        guard transfers[item.id] == nil else { return }
        item.error = nil
        item.startAt = nil
        item.destinationURL = nil
        item.note = nil

        // Tagged files have another name than yt-dlp would look for.
        if item.convertingFile == nil, let file = taggedFile(for: item) { return complete(item, file: file) }

        // Weak box so the handler can recognise events from a transfer that was replaced.
        final class Box { weak var transfer: Transfer? }
        let box = Box()
        let handler: (TransferEvent) -> Void = { [weak self, weak item] event in
            guard let self, let item, let transfer = box.transfer,
                  self.transfers[item.id] === transfer else { return }
            self.handle(event, for: item)
        }
        let transfer: Transfer
        if let file = item.convertingFile {
            // If both were switched off in the meantime, the file is only looked at.
            transfer = VideoTransfer(file: file, options: .current ?? VideoOptions(plex: false, gain: 0), handler: handler)
        } else if let job = item.ytDlpJob {
            transfer = YtDlpTransfer(url: item.url, job: job, folder: item.folder,
                                     tempFolder: ytDlpTempFolder(for: item),
                                     maxSpeedKBps: maxSpeedKBps, handler: handler)
        } else {
            transfer = HTTPTransfer(item: item, handler: handler)
        }
        box.transfer = transfer
        transfers[item.id] = transfer
        setStatus(item.convertingFile == nil ? .resolving : .merging, for: item)
        transfer.start()
    }

    /// The video of a playlist that was downloaded and tagged for Plex before, if it is still there.
    private func taggedFile(for item: DownloadItem) -> URL? {
        guard item.playlist != nil, let job = item.ytDlpJob, job.hasVideo else { return nil }
        return log.entries.last {
            $0.source == item.url && $0.folder == item.folder.path
                && $0.file.deletingPathExtension().lastPathComponent.hasSuffix(VideoOptions.tag)
                && FileManager.default.fileExists(atPath: $0.file.path)
        }?.file
    }

    private func complete(_ item: DownloadItem, file: URL) {
        item.destinationURL = file
        item.convertingFile = nil
        item.conversion = nil
        item.partURL = nil
        item.segments = []
        let size = (try? FileManager.default.attributesOfItem(atPath: file.path)[.size] as? NSNumber)?.int64Value
        if let size { item.totalBytes = size; item.downloadedBytes = size }
        item.status = .completed
        log.add(item)
        setStatus(.completed, for: item)
    }

    /// Cancelling during the conversion only skips that: the download itself was finished.
    private func keepUnconverted(_ item: DownloadItem) -> Bool {
        guard let file = item.convertingFile, FileManager.default.fileExists(atPath: file.path) else { return false }
        item.error = nil
        item.startAt = nil
        item.note = "Kept as downloaded"
        complete(item, file: file)
        return true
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
        case .finished(let url, let isNew):
            transfers[item.id] = nil
            if item.playlist != nil { endTurn(); failuresInARow = 0 }
            if item.ytDlpJob != nil { try? FileManager.default.removeItem(at: ytDlpTempFolder(for: item)) }
            // A file that was already there has had its turn, and would get louder every time.
            guard isNew, VideoOptions.current != nil, VideoOptions.isVideo(url) else { return complete(item, file: url) }
            item.filename = url.lastPathComponent
            item.partURL = nil
            item.segments = []
            item.convertingFile = url
            begin(item)
        case .processing(let label, let progress):
            item.conversion = (label, progress)
        case .processed(let url, let note):
            transfers[item.id] = nil
            item.note = note
            complete(item, file: url)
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
        case .failed(let message, let affectsAll):
            stopTransfer(for: item)
            item.convertingFile = nil   // it is gone, so Resume downloads it again
            item.error = message
            if item.playlist != nil && affectsAll {
                setStatus(.paused, for: item)   // nothing is wrong with this video, so keep it with the others
                pausePlaylists(because: message)
                return
            }
            setStatus(.failed, for: item)
            guard item.playlist != nil else { return }
            failuresInARow += 1
            if failuresInARow >= 4 { pausePlaylists(because: "\(failuresInARow) videos in a row failed. The last one said: \(message)") }
        }
    }

    private func endTurn() { nextTurn = Date().addingTimeInterval(.random(in: Playlists.pause)) }

    private func stopTransfer(for item: DownloadItem) {
        guard let transfer = transfers.removeValue(forKey: item.id) else { return }
        if item.playlist != nil { endTurn() }
        let segments = transfer.stop()
        item.segments = segments
        item.speedBytesPerSecond = 0
        item.conversion = nil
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
        startScheduled()
        startNextInPlaylist()
        updateActivity()
        // The menu in the browser reads progress from the saved list. A very long list is saved less often.
        ticks += 1
        if !transfers.isEmpty, ticks % (1 + items.count / 200) == 0 { saveDownloads() }
    }

    // MARK: - Persistence
    private func ytDlpTempFolder(for item: DownloadItem) -> URL {
        Self.supportFolder.appendingPathComponent("partial/\(item.id.uuidString)", isDirectory: true)
    }

    static let supportFolder: URL = {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
            .appendingPathComponent("com.nexadownloader", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }()

    private var storageURL: URL { Self.supportFolder.appendingPathComponent("downloads.json") }

    /// Saves once for all the changes made in this turn of the main thread.
    func saveDownloads() {
        guard !saveIsPending else { return }
        saveIsPending = true
        DispatchQueue.main.async { [self] in if saveIsPending { saveNow() } }
    }

    private func saveNow() {
        saveIsPending = false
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
