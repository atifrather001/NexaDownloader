// DownloadEngine.swift
// Core download engine: items, segmented multi-connection downloader,
// pause/resume, yt-dlp resolution, persistence, and native-URL handling.

import Foundation
import Combine
import SwiftUI
import AppKit

// MARK: - DownloadItem
final class DownloadItem: ObservableObject, Identifiable {
    let id: UUID
    var url: URL
    var originalURL: URL?            // pre-yt-dlp URL (for display / re-resolve)
    var suggestedFilename: String

    @Published var destinationURL: URL?
    @Published var totalBytes: Int64 = 0
    @Published var downloadedBytes: Int64 = 0
    @Published var speedBytesPerSecond: Int64 = 0

    @Published var status: Status = .queued
    @Published var error: String?
    @Published var createdAt = Date()

    var segmentCount: Int = 8
    var segments: [Segment] = []
    var segmentWorkers: [UUID: SegmentWorker] = [:]

    var resolvedMediaURL: URL?
    var isYtDlpResolved = false

    let lock = NSLock()
    var isCancelled = false
    var isPausedByUser = false

    var progress: Double {
        guard totalBytes > 0 else { return 0 }
        return Double(downloadedBytes) / Double(totalBytes)
    }

    var isComplete: Bool { status == .completed }
    var isFailed: Bool { status == .failed }
    var isActive: Bool { status == .downloading || status == .resolving || status == .merging }

    var isPausable: Bool {
        status == .downloading || status == .resolving || status == .merging || status == .queued
    }

    var isControllable: Bool {
        status == .downloading || status == .resolving || status == .merging || status == .queued || status == .paused
    }

    var displayName: String {
        if let name = destinationURL?.lastPathComponent, !name.isEmpty { return name }
        if !suggestedFilename.isEmpty { return suggestedFilename }
        return url.lastPathComponent.isEmpty ? "download" : url.lastPathComponent
    }

    var formattedSize: String {
        let total = totalBytes > 0 ? totalBytes : downloadedBytes
        return ByteCountFormatter.string(fromByteCount: total, countStyle: .file)
    }

    var formattedSpeed: String {
        return ByteCountFormatter.string(fromByteCount: speedBytesPerSecond, countStyle: .binary) + "/s"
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
        case .failed: return error.map { "Failed: \($0)" } ?? "Failed"
        case .paused: return "Paused"
        case .queued: return "Queued"
        case .resolving: return "Resolving…"
        case .merging: return "Merging segments…"
        case .downloading:
            return "\(Int(progress * 100))%"
        }
    }

    enum Status: String, Codable {
        case queued, resolving, downloading, paused, merging, completed, failed
    }

    init(id: UUID = UUID(), url: URL, suggestedFilename: String = "") {
        self.id = id
        self.url = url
        self.suggestedFilename = suggestedFilename
        if suggestedFilename.isEmpty {
            self.suggestedFilename = url.lastPathComponent.isEmpty ? "download" : url.lastPathComponent
        }
    }

    /// Convert to a persistable record.
    func record() -> DownloadRecord {
        DownloadRecord(
            id: id,
            url: url,
            originalURL: originalURL,
            suggestedFilename: suggestedFilename,
            destinationPath: destinationURL?.path,
            totalBytes: totalBytes,
            downloadedBytes: downloadedBytes,
            status: status,
            error: error,
            createdAt: createdAt,
            segmentCount: segmentCount,
            segments: segments,
            resolvedMediaURL: resolvedMediaURL,
            isYtDlpResolved: isYtDlpResolved
        )
    }

    /// Apply fields from a persisted record (runtime state is rebuilt on launch).
    func apply(record: DownloadRecord) {
        self.originalURL = record.originalURL
        self.suggestedFilename = record.suggestedFilename
        if let path = record.destinationPath {
            self.destinationURL = URL(fileURLWithPath: path)
        }
        self.totalBytes = record.totalBytes
        self.downloadedBytes = record.downloadedBytes
        self.status = record.status
        self.error = record.error
        self.createdAt = record.createdAt
        self.segmentCount = record.segmentCount
        self.segments = record.segments
        self.resolvedMediaURL = record.resolvedMediaURL
        self.isYtDlpResolved = record.isYtDlpResolved
        // Rebuild destination if missing
        if self.destinationURL == nil {
            self.destinationURL = URL(fileURLWithPath: record.suggestedFilename)
        }
    }
}

// MARK: - DownloadRecord (Codable persistence DTO)
struct DownloadRecord: Codable {
    let id: UUID
    let url: URL
    let originalURL: URL?
    let suggestedFilename: String
    let destinationPath: String?
    let totalBytes: Int64
    let downloadedBytes: Int64
    let status: DownloadItem.Status
    let error: String?
    let createdAt: Date
    let segmentCount: Int
    let segments: [Segment]
    let resolvedMediaURL: URL?
    let isYtDlpResolved: Bool
}

// MARK: - Segment
final class Segment: Identifiable, Codable {
    let id: UUID
    let index: Int
    let startByte: Int64
    let endByte: Int64
    var downloaded: Int64 = 0
    var completed: Bool = false
    var tempFileURL: URL?

    var length: Int64 { endByte - startByte + 1 }
    var progress: Double {
        guard length > 0 else { return 0 }
        return Double(downloaded) / Double(length)
    }

    init(index: Int, startByte: Int64, endByte: Int64) {
        self.id = UUID()
        self.index = index
        self.startByte = startByte
        self.endByte = endByte
    }

    enum CodingKeys: String, CodingKey { case id, index, startByte, endByte, downloaded, completed, tempFileURL }
    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encode(index, forKey: .index)
        try container.encode(startByte, forKey: .startByte)
        try container.encode(endByte, forKey: .endByte)
        try container.encode(downloaded, forKey: .downloaded)
        try container.encode(completed, forKey: .completed)
        try container.encode(tempFileURL?.path, forKey: .tempFileURL)
    }
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(UUID.self, forKey: .id)
        index = try container.decode(Int.self, forKey: .index)
        startByte = try container.decode(Int64.self, forKey: .startByte)
        endByte = try container.decode(Int64.self, forKey: .endByte)
        downloaded = try container.decode(Int64.self, forKey: .downloaded)
        completed = try container.decode(Bool.self, forKey: .completed)
        if let path = try container.decodeIfPresent(String.self, forKey: .tempFileURL) {
            tempFileURL = URL(fileURLWithPath: path)
        }
    }
}

// MARK: - Preferences
final class Preferences: ObservableObject {
    static let shared = Preferences()
    private let ud = UserDefaults.standard

    var defaultSegmentCount: Int {
        get { ud.integer(forKey: "defaultSegmentCount") == 0 ? 8 : ud.integer(forKey: "defaultSegmentCount") }
        set { ud.set(newValue, forKey: "defaultSegmentCount") }
    }
    var defaultDownloadsFolder: URL {
        get {
            if let p = ud.string(forKey: "defaultDownloadsFolder"),
               let url = URL(string: p) { return url }
            return FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first!
        }
        set { ud.set(newValue.absoluteString, forKey: "defaultDownloadsFolder") }
    }
    var useYtDlp: Bool {
        get { ud.bool(forKey: "useYtDlp") }
        set { ud.set(newValue, forKey: "useYtDlp") }
    }
    var ytDlpPath: String {
        get { ud.string(forKey: "ytDlpPath") ?? "/opt/homebrew/bin/yt-dlp" }
        set { ud.set(newValue, forKey: "ytDlpPath") }
    }
    var maxSpeedKBps: Int? {
        get { let v = ud.integer(forKey: "maxSpeedKBps"); return v == 0 ? nil : v }
        set { ud.set(newValue ?? 0, forKey: "maxSpeedKBps") }
    }
    private init() {}
}

// MARK: - DownloadManager
final class DownloadManager: ObservableObject {
    static let shared = DownloadManager()

    @Published var items: [DownloadItem] = []
    @Published var filter: DownloadFilter = .all
    /// When non-nil, the UI should present the FormatPickerView for this URL.
    @Published var formatPickerURL: URL?

    var filteredItems: [DownloadItem] {
        switch filter {
        case .all: return items
        case .active: return items.filter { $0.isActive }
        case .completed: return items.filter { $0.isComplete }
        case .failed: return items.filter { $0.isFailed }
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
        set { Preferences.shared.maxSpeedKBps = newValue }
    }

    private let downloadQueue = DispatchQueue(label: "com.nexadownloader.downloads", qos: .userInitiated)
    private let saveQueue = DispatchQueue(label: "com.nexadownloader.save")
    private var activeDownloads: [UUID: DownloadTask] = [:]
    private var speedTimer: Timer?
    private var lastByteSnapshot: [UUID: Int64] = [:]
    let fileManager = FileManager.default

    private init() {
        loadDownloads()
        startSpeedTicker()
    }

    func start() {
        downloadQueue.async { [weak self] in
            guard let self = self else { return }
            for item in self.items where item.status == .downloading || item.status == .queued {
                self.schedule(item)
            }
        }
    }

    func savePreferences() {
        Preferences.shared.objectWillChange.send()
    }

    // Called when launched via nexadownload://download?url=...
    func addFromNexaURL(_ url: URL) {
        guard let urlParam = URLComponents(url: url, resolvingAgainstBaseURL: false)?
                .queryItems?.first(where: { $0.name == "url" })?.value,
              let downloadURL = URL(string: urlParam) else { return }
        let referrer = URLComponents(url: url, resolvingAgainstBaseURL: false)?
            .queryItems?.first(where: { $0.name == "referrer" })?.value
        let title = URLComponents(url: url, resolvingAgainstBaseURL: false)?
            .queryItems?.first(where: { $0.name == "title" })?.value
        let segments = URLComponents(url: url, resolvingAgainstBaseURL: false)?
            .queryItems?.first(where: { $0.name == "segments" })?.value.flatMap(Int.init)

        // Streaming site + yt-dlp enabled → let the user pick resolution/audio/subs.
        if useYtDlp && shouldUseYtDlp(for: downloadURL) {
            let item = DownloadItem(url: downloadURL)
            if let referrer, !referrer.isEmpty { item.suggestedFilename = referrer }
            if let title, !title.isEmpty { item.suggestedFilename = title }
            item.segmentCount = segments ?? defaultSegmentCount
            item.destinationURL = destinationURL(for: item, savePath: nil)

            DispatchQueue.main.async {
                self.items.append(item)
                self.formatPickerURL = downloadURL
                self.saveDownloads()
            }
            return
        }

        downloadQueue.async { [weak self] in
            guard let self = self else { return }
            let item = DownloadItem(url: downloadURL)
            if let referrer, !referrer.isEmpty { item.suggestedFilename = referrer }
            if let title, !title.isEmpty { item.suggestedFilename = title }
            item.segmentCount = segments ?? self.defaultSegmentCount
            item.destinationURL = self.destinationURL(for: item, savePath: nil)

            DispatchQueue.main.async {
                self.items.append(item)
                self.saveDownloads()
            }
            self.schedule(item)
        }
    }

    /// yt-dlp host detection (shared with DownloadTask).
    func shouldUseYtDlp(_ url: URL) -> Bool {
        let host = url.host?.lowercased() ?? ""
        let streamingHosts = ["youtube.com", "www.youtube.com", "youtu.be",
                              "vimeo.com", "www.vimeo.com",
                              "facebook.com", "www.facebook.com",
                              "instagram.com", "www.instagram.com",
                              "tiktok.com", "www.tiktok.com",
                              "dailymotion.com", "www.dailymotion.com",
                              "twitch.tv", "www.twitch.tv"]
        return streamingHosts.contains(host)
    }

    // MARK: - Add
    func add(url: URL, savePath: String?, segmentCount: Int, completion: @escaping (Result<Void, Error>) -> Void) {
        downloadQueue.async { [weak self] in
            guard let self = self else { return }
            let item = DownloadItem(url: url)
            item.segmentCount = max(1, min(segmentCount, 32))
            item.destinationURL = self.destinationURL(for: item, savePath: savePath)

            DispatchQueue.main.async {
                self.items.append(item)
                self.saveDownloads()
            }
            self.schedule(item)
            DispatchQueue.main.async {
                completion(.success(()))
            }
        }
    }

    // MARK: - Control
    func pause(_ item: DownloadItem) {
        item.lock.lock(); item.isPausedByUser = true; item.lock.unlock()
        item.status = .paused
        cancelWorkers(for: item)
        saveDownloads()
    }

    func resume(_ item: DownloadItem) {
        item.lock.lock(); item.isPausedByUser = false; item.isCancelled = false; item.lock.unlock()
        item.status = .queued
        schedule(item)
        saveDownloads()
    }

    func cancel(_ item: DownloadItem) {
        item.lock.lock(); item.isCancelled = true; item.lock.unlock()
        cancelWorkers(for: item)
        item.status = .failed
        item.error = "Cancelled"
        saveDownloads()
    }

    func remove(_ item: DownloadItem) {
        cancel(item)
        downloadQueue.async { [weak self] in
            guard let self = self else { return }
            DispatchQueue.main.async {
                self.items.removeAll { $0.id == item.id }
                self.saveDownloads()
            }
        }
    }

    func pauseAll() {
        for item in items where item.isControllable { pause(item) }
    }

    func resumeAll() {
        for item in items where item.status == .paused { resume(item) }
    }

    // MARK: - Finder / open
    func revealInFinder(_ item: DownloadItem) {
        guard let url = item.destinationURL else { return }
        NSWorkspace.shared.activateFileViewerSelecting([url])
    }

    func openFile(_ item: DownloadItem) {
        guard let url = item.destinationURL else { return }
        NSWorkspace.shared.open(url)
    }

    // MARK: - Internal scheduling
    private func schedule(_ item: DownloadItem) {
        // Always start work off the main thread: beginDownload performs a
        // blocking HEAD probe, which must never run on the UI thread.
        downloadQueue.async { [weak self] in
            guard let self = self else { return }
            guard self.activeDownloads[item.id] == nil else { return }
            guard !item.isCancelled, !item.isPausedByUser else { return }

            let task = DownloadTask(item: item, manager: self)
            self.activeDownloads[item.id] = task
            task.run()
        }
    }

    func finish(_ task: DownloadTask, item: DownloadItem) {
        activeDownloads.removeValue(forKey: item.id)
        lastByteSnapshot.removeValue(forKey: item.id)
        downloadQueue.async { [weak self] in
            guard let self = self else { return }
            let next = self.items.first(where: { $0.status == .queued && self.activeDownloads[$0.id] == nil })
            if let next = next { self.schedule(next) }
        }
    }

    func cancelWorkers(for item: DownloadItem) {
        for (_, worker) in item.segmentWorkers { worker.cancel() }
        item.segmentWorkers.removeAll()
    }

    // MARK: - Speed ticker
    private func startSpeedTicker() {
        speedTimer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] _ in
            self?.tickSpeed()
        }
    }

    private func tickSpeed() {
        var snapshot: [UUID: Int64] = [:]
        for item in items where item.isActive {
            snapshot[item.id] = item.downloadedBytes
        }
        for (id, current) in snapshot {
            let previous = lastByteSnapshot[id] ?? 0
            let delta = max(current - previous, 0)
            if let item = items.first(where: { $0.id == id }) {
                DispatchQueue.main.async { item.speedBytesPerSecond = delta }
            }
        }
        lastByteSnapshot = snapshot
    }

    // MARK: - Destination
    func destinationURL(for item: DownloadItem, savePath: String?) -> URL {
        let folder: URL
        if let savePath, !savePath.isEmpty {
            folder = URL(fileURLWithPath: savePath)
        } else {
            folder = defaultDownloadsFolder
        }
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        var name = item.suggestedFilename
        var candidate = folder.appendingPathComponent(name)
        var counter = 1
        while FileManager.default.fileExists(atPath: candidate.path) {
            let ext = candidate.pathExtension
            let base = candidate.deletingPathExtension().lastPathComponent
            name = "\(base) (\(counter)).\(ext)"
            candidate = folder.appendingPathComponent(name)
        }
        return candidate
    }

    // MARK: - Persistence (Codable DTO)
    func saveDownloads() {
        saveQueue.async {
            do {
                let records = self.items.map { $0.record() }
                let data = try JSONEncoder().encode(records)
                let url = self.storageURL
                try data.write(to: url, options: .atomic)
            } catch {
                print("NexaDownloader: failed to save downloads: \(error)")
            }
        }
    }

    private func loadDownloads() {
        let url = storageURL
        guard FileManager.default.fileExists(atPath: url.path) else { return }
        do {
            let data = try Data(contentsOf: url)
            let records = try JSONDecoder().decode([DownloadRecord].self, from: data)
            var items: [DownloadItem] = []
            for record in records {
                let item = DownloadItem(url: record.url)
                item.apply(record: record)
                items.append(item)
            }
            DispatchQueue.main.async { self.items = items }
        } catch {
            print("NexaDownloader: failed to load downloads: \(error)")
        }
    }

    private var storageURL: URL {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
        let dir = appSupport.appendingPathComponent("com.nexadownloader", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("downloads.json")
    }
}

// MARK: - DownloadTask
final class DownloadTask {
    let item: DownloadItem
    let manager: DownloadManager

    init(item: DownloadItem, manager: DownloadManager) {
        self.item = item
        self.manager = manager
    }

    func run() {
        if manager.useYtDlp && manager.shouldUseYtDlp(for: item.url) {
            item.status = .resolving
            manager.saveDownloads()
            resolveWithYtDlp { [weak self] result in
                guard let self = self else { return }
                switch result {
                case .success(let mediaURL):
                    self.item.resolvedMediaURL = mediaURL
                    self.item.originalURL = self.item.url
                    self.item.url = mediaURL
                    self.item.isYtDlpResolved = true
                    self.beginDownload()
                case .failure:
                    self.beginDownload()
                }
            }
        } else {
            beginDownload()
        }
    }

    private func shouldUseYtDlp(_ url: URL) -> Bool {
        let host = url.host?.lowercased() ?? ""
        let streamingHosts = ["youtube.com", "www.youtube.com", "youtu.be",
                              "vimeo.com", "www.vimeo.com",
                              "facebook.com", "www.facebook.com",
                              "instagram.com", "www.instagram.com",
                              "tiktok.com", "www.tiktok.com",
                              "dailymotion.com", "www.dailymotion.com",
                              "twitch.tv", "www.twitch.tv"]
        return streamingHosts.contains(host)
    }

    private func resolveWithYtDlp(completion: @escaping (Result<URL, Error>) -> Void) {
        let path = manager.ytDlpPath
        guard FileManager.default.isExecutableFile(atPath: path) else {
            completion(.failure(NSError(domain: "NexaDownloader", code: 1,
                                        userInfo: [NSLocalizedDescriptionKey: "yt-dlp not found at \(path)"])))
            return
        }
        var args = ["-f", "bestvideo+bestaudio/best", "--get-url", item.url.absoluteString]
        let process = Process()
        process.executableURL = URL(fileURLWithPath: path)
        process.arguments = args
        var out = Data(), err = Data()
        let outPipe = Pipe(), errPipe = Pipe()
        process.standardOutput = outPipe
        process.standardError = errPipe
        outPipe.fileHandleForReading.readabilityHandler = { h in out.append(h.availableData) }
        errPipe.fileHandleForReading.readabilityHandler = { h in err.append(h.availableData) }
        process.terminationHandler = { p in
            outPipe.fileHandleForReading.readabilityHandler = nil
            errPipe.fileHandleForReading.readabilityHandler = nil
            if p.terminationStatus == 0 {
                let str = String(data: out, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                if let u = URL(string: str), u.scheme != nil {
                    completion(.success(u))
                } else {
                    completion(.failure(NSError(domain: "NexaDownloader", code: 2,
                                                userInfo: [NSLocalizedDescriptionKey: "yt-dlp returned no usable URL"])))
                }
            } else {
                let es = String(data: err, encoding: .utf8) ?? ""
                completion(.failure(NSError(domain: "NexaDownloader", code: 3,
                                            userInfo: [NSLocalizedDescriptionKey: "yt-dlp failed: \(es)"])))
            }
        }
        try? process.run()
    }

    // MARK: - Segmented download
    private func beginDownload() {
        item.status = .downloading
        manager.saveDownloads()

        var request = URLRequest(url: item.url)
        request.httpMethod = "HEAD"
        let sem = DispatchSemaphore(value: 0)
        var contentLength: Int64 = -1
        var supportsRanges = false

        URLSession.shared.dataTask(with: request) { _, response, _ in
            contentLength = response?.expectedContentLength ?? -1
            if let fields = (response as? HTTPURLResponse)?.allHeaderFields as? [String: String] {
                supportsRanges = fields["Accept-Ranges"]?.lowercased() == "bytes"
            }
            sem.signal()
        }.resume()
        sem.wait()

        if contentLength <= 0 || !supportsRanges || contentLength < Int64(item.segmentCount) {
            downloadSingle()
            return
        }

        item.totalBytes = contentLength
        let segmentSize = contentLength / Int64(item.segmentCount)
        item.segments = (0..<item.segmentCount).map { i in
            let start = Int64(i) * segmentSize
            let end = (i == item.segmentCount - 1) ? contentLength - 1 : start + segmentSize - 1
            let seg = Segment(index: i, startByte: start, endByte: end)
            let tempDir = manager.defaultDownloadsFolder.appendingPathComponent(".nexasegments/\(item.id.uuidString)", isDirectory: true)
            try? FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
            seg.tempFileURL = tempDir.appendingPathComponent("seg_\(i).part")
            return seg
        }

        item.downloadedBytes = 0
        for seg in item.segments where !item.isCancelled && !item.isPausedByUser {
            let worker = SegmentWorker(segment: seg, url: item.url, item: item, manager: manager, maxSpeedKBps: manager.maxSpeedKBps)
            item.segmentWorkers[seg.id] = worker
            worker.start { [weak self] in
                self?.segmentDidFinish($0)
            }
        }
    }

    private func segmentDidFinish(_ worker: SegmentWorker) {
        item.segmentWorkers.removeValue(forKey: worker.segment.id)
        let allDone = item.segments.allSatisfy { $0.completed }
        if allDone {
            mergeSegments()
        } else {
            let remaining = item.segments.first { !$0.completed && item.segmentWorkers[$0.id] == nil }
            if let next = remaining {
                let worker = SegmentWorker(segment: next, url: item.url, item: item, manager: manager, maxSpeedKBps: manager.maxSpeedKBps)
                item.segmentWorkers[next.id] = worker
                worker.start { [weak self] in self?.segmentDidFinish($0) }
            }
        }
    }

    private func downloadSingle() {
        var request = URLRequest(url: item.url)
        let task = URLSession.shared.dataTask(with: request) { [weak self] data, response, error in
            guard let self = self else { return }
            if let error = error {
                self.fail(error: error)
                return
            }
            guard let data = data, let url = response?.url else {
                self.fail(error: NSError(domain: "NexaDownloader", code: 4,
                                         userInfo: [NSLocalizedDescriptionKey: "No data"]))
                return
            }
            self.item.destinationURL = self.manager.destinationURL(for: self.item, savePath: nil)
            do {
                try self.manager.fileManager.createDirectory(at: self.item.destinationURL!.deletingLastPathComponent(),
                                                             withIntermediateDirectories: true)
                try data.write(to: self.item.destinationURL!)
                self.item.totalBytes = Int64(data.count)
                self.item.downloadedBytes = Int64(data.count)
                self.item.status = .completed
                self.item.resolvedMediaURL = url
                self.manager.saveDownloads()
                self.manager.finish(self, item: self.item)
            } catch {
                self.fail(error: error)
            }
        }
        task.resume()
    }

    private func mergeSegments() {
        item.status = .merging
        manager.saveDownloads()
        guard let dest = item.destinationURL else { fail(error: NSError(domain: "NexaDownloader", code: 5,
                                          userInfo: [NSLocalizedDescriptionKey: "No destination"])); return }
        do {
            try FileManager.default.createDirectory(at: dest.deletingLastPathComponent(), withIntermediateDirectories: true)
            let out = try FileHandle(forWritingTo: dest)
            out.seekToEndOfFile()
            for seg in item.segments.sorted(by: { $0.index < $1.index }) {
                guard let tmp = seg.tempFileURL, FileManager.default.fileExists(atPath: tmp.path) else { continue }
                let inHandle = try FileHandle(forReadingFrom: tmp)
                while true {
                    let chunk = inHandle.readData(ofLength: 65536)
                    if chunk.isEmpty { break }
                    out.write(chunk)
                }
                inHandle.closeFile()
                try? FileManager.default.removeItem(at: tmp)
            }
            out.closeFile()
            item.downloadedBytes = item.totalBytes
            item.status = .completed
            manager.saveDownloads()
            let segDir = manager.defaultDownloadsFolder.appendingPathComponent(".nexasegments/\(item.id.uuidString)")
            try? FileManager.default.removeItem(at: segDir)
            manager.finish(self, item: item)
        } catch {
            fail(error: error)
        }
    }

    private func fail(error: Error) {
        item.status = .failed
        item.error = error.localizedDescription
        manager.saveDownloads()
        manager.cancelWorkers(for: item)
        manager.finish(self, item: item)
    }
}

// MARK: - SegmentWorker
final class SegmentWorker {
    let segment: Segment
    let url: URL
    let item: DownloadItem
    let manager: DownloadManager
    let maxSpeedKBps: Int?

    private var task: URLSessionDataTask?
    private var isCancelled = false

    init(segment: Segment, url: URL, item: DownloadItem, manager: DownloadManager, maxSpeedKBps: Int?) {
        self.segment = segment
        self.url = url
        self.item = item
        self.manager = manager
        self.maxSpeedKBps = maxSpeedKBps
    }

    func start(completion: @escaping (SegmentWorker) -> Void) {
        var request = URLRequest(url: url)
        request.setValue("bytes=\(segment.startByte)-\(segment.endByte)", forHTTPHeaderField: "Range")
        request.setValue("NexaDownloader/1.0", forHTTPHeaderField: "User-Agent")
        task = URLSession.shared.dataTask(with: request) { [weak self] data, response, error in
            guard let self = self else { return }
            if self.isCancelled { completion(self); return }
            if let error = error {
                self.item.lock.lock(); self.item.isPausedByUser = false; self.item.lock.unlock()
                completion(self)
                return
            }
            guard let data = data else { completion(self); return }
            do {
                try data.write(to: self.segment.tempFileURL!)
                self.segment.downloaded = Int64(data.count)
                self.segment.completed = true
                self.updateItemProgress()
            } catch {
                // leave incomplete so it can be retried
            }
            completion(self)
        }
        task?.resume()
    }

    func cancel() {
        isCancelled = true
        task?.cancel()
    }

    private func updateItemProgress() {
        var total: Int64 = 0
        for seg in item.segments { total += seg.downloaded }
        item.lock.lock()
        item.downloadedBytes = total
        item.lock.unlock()
    }
}

// MARK: - DownloadFilter
enum DownloadFilter: String, CaseIterable, Identifiable, Hashable {
    case all, active, completed, failed
    var id: String { rawValue }
}
