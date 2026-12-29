// HTTPTransfer.swift
// Segmented HTTP download. Every segment writes straight into its own range of
// one partial file next to the destination, so nothing is held in memory and
// there is no merge step; the file is renamed when the last byte arrives.

import Foundation

/// A byte range of the file and how much of it is on disk. `endByte` is -1 when
/// the server did not say how long the file is.
struct Segment: Codable {
    let startByte: Int64
    let endByte: Int64
    var downloaded: Int64 = 0

    var length: Int64 { endByte < 0 ? -1 : endByte - startByte + 1 }
    var isComplete: Bool { endByte >= 0 && downloaded >= length }
}

// MARK: - RateLimiter
/// One speed limit shared by all direct downloads.
final class RateLimiter {
    static let shared = RateLimiter()
    private let lock = NSLock()
    private var bytesPerSecond: Double = 0
    private var nextFree = Date.distantPast

    func setLimit(kbps: Int?) {
        lock.lock(); defer { lock.unlock() }
        bytesPerSecond = Double(kbps ?? 0) * 1000
        nextFree = .distantPast
    }

    /// Books `count` bytes and returns how long the caller has to wait for them.
    func reserve(_ count: Int) -> TimeInterval {
        lock.lock(); defer { lock.unlock() }
        guard bytesPerSecond > 0 else { return 0 }
        let start = max(nextFree, Date())
        nextFree = start.addingTimeInterval(Double(count) / bytesPerSecond)
        return nextFree.timeIntervalSinceNow
    }
}

// MARK: - HTTPTransfer
final class HTTPTransfer: NSObject, Transfer, URLSessionDataDelegate {
    private let url: URL
    private let referrer: String?
    private let title: String?
    private let folder: URL
    private let segmentCount: Int
    private let itemID: UUID
    private let handler: (TransferEvent) -> Void

    // Everything below is used on `queue` only (stop() drains it first).
    private let queue: OperationQueue = {
        let q = OperationQueue()
        q.maxConcurrentOperationCount = 1
        q.qualityOfService = .userInitiated
        return q
    }()
    private var session: URLSession!
    private var segments: [Segment]
    private var partURL: URL?
    private var validator: String?
    private var filename: String
    private var file: FileHandle?
    private var probe: URLSessionDataTask?
    private var running: [Int: Int] = [:]      // task identifier -> segment index
    private var parked: [Int] = []             // segments refused while others were running
    private var attempts: [Int: Int] = [:]
    private var restarts = 0
    private var supportsRanges = false
    private var lastReport = Date.distantPast
    private var ended = false

    private let stopLock = NSLock()
    private var _stopped = false
    private var stopped: Bool { stopLock.lock(); defer { stopLock.unlock() }; return _stopped }

    init(item: DownloadItem, handler: @escaping (TransferEvent) -> Void) {
        url = item.url
        referrer = item.referrer
        title = item.title
        folder = item.folder
        segmentCount = item.segmentCount
        itemID = item.id
        segments = item.segments
        partURL = item.partURL
        validator = item.validator
        filename = item.filename
        self.handler = handler
        super.init()
        let config = URLSessionConfiguration.ephemeral
        config.httpMaximumConnectionsPerHost = 32
        config.timeoutIntervalForRequest = 60
        config.urlCache = nil
        session = URLSession(configuration: config, delegate: self, delegateQueue: queue)
    }

    func start() {
        queue.addOperation { [self] in
            // Resume only when the server gave us something to prove the file is unchanged.
            if let part = partURL, validator != nil, !segments.isEmpty,
               segments.allSatisfy({ $0.endByte >= 0 }),
               FileManager.default.fileExists(atPath: part.path),
               let handle = try? FileHandle(forUpdating: part) {
                file = handle
                supportsRanges = true
                emit(.started(filename: filename, total: total, partURL: part, validator: validator))
                report(force: true)
                startPendingSegments()
            } else {
                startProbe(ranged: true)
            }
        }
    }

    func stop() -> [Segment] {
        stopLock.lock(); _stopped = true; stopLock.unlock()
        session.invalidateAndCancel()
        queue.waitUntilAllOperationsAreFinished()
        try? file?.close()
        file = nil
        return segments
    }

    // MARK: Requests
    private func makeRequest() -> URLRequest {
        var request = URLRequest(url: url)
        request.setValue("NexaDownloader/1.0", forHTTPHeaderField: "User-Agent")
        // Byte ranges only make sense on the uncompressed file.
        request.setValue("identity", forHTTPHeaderField: "Accept-Encoding")
        if let referrer { request.setValue(referrer, forHTTPHeaderField: "Referer") }
        return request
    }

    /// Ask for the first byte. "206" tells us the size and that ranges work; "200"
    /// means they don't, and that same response is then used as the download.
    /// (A HEAD request is not used because many servers reject or misreport it.)
    private func startProbe(ranged: Bool) {
        discardPart()
        var request = makeRequest()
        if ranged { request.setValue("bytes=0-0", forHTTPHeaderField: "Range") }
        let task = session.dataTask(with: request)
        probe = task
        task.resume()
    }

    private func startPendingSegments() {
        for index in segments.indices where !segments[index].isComplete { startSegment(index) }
        finishIfDone()
    }

    private func startSegment(_ index: Int) {
        guard !stopped, !ended else { return }
        let segment = segments[index]
        var request = makeRequest()
        request.setValue("bytes=\(segment.startByte + segment.downloaded)-\(segment.endByte)", forHTTPHeaderField: "Range")
        if let validator { request.setValue(validator, forHTTPHeaderField: "If-Range") }
        let task = session.dataTask(with: request)
        running[task.taskIdentifier] = index
        task.resume()
    }

    // MARK: URLSession delegate
    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive response: URLResponse,
                    completionHandler: @escaping (URLSession.ResponseDisposition) -> Void) {
        guard !stopped, !ended, let http = response as? HTTPURLResponse else { return completionHandler(.cancel) }
        if dataTask === probe {
            completionHandler(handleProbe(http, task: dataTask) ? .allow : .cancel)
        } else if let index = running[dataTask.taskIdentifier] {
            completionHandler(handleSegment(http, task: dataTask, index: index) ? .allow : .cancel)
        } else {
            completionHandler(.cancel)
        }
    }

    /// Returns true when this response is itself the download.
    private func handleProbe(_ http: HTTPURLResponse, task: URLSessionDataTask) -> Bool {
        let wasRanged = task.originalRequest?.value(forHTTPHeaderField: "Range") != nil
        probe = nil
        // Saving the page around a video as "video.html" is never what was meant.
        if (200..<300).contains(http.statusCode), http.mimeType == "text/html" || http.mimeType == "application/xhtml+xml",
           !["html", "htm", "xhtml"].contains(url.pathExtension.lowercased()) {
            ended = true
            emit(.webPage)
            return false
        }
        switch http.statusCode {
        case 206:
            guard let size = Self.contentRange(http)?.total, size > 0 else {
                startProbe(ranged: false)
                return false
            }
            supportsRanges = true
            // Don't open many connections for small files.
            let count = Int64(max(1, min(Int64(segmentCount), size / 262_144)))
            let step = size / count
            segments = (0..<count).map {
                Segment(startByte: $0 * step, endByte: $0 == count - 1 ? size - 1 : ($0 + 1) * step - 1)
            }
            guard openPart(for: http, size: size) else { return false }
            startPendingSegments()
            return false
        case 200..<300:
            supportsRanges = false
            let encoded = http.value(forHTTPHeaderField: "Content-Encoding").map { $0.lowercased() != "identity" } ?? false
            let size = encoded ? -1 : http.expectedContentLength
            segments = [Segment(startByte: 0, endByte: size > 0 ? size - 1 : -1)]
            guard openPart(for: http, size: size) else { return false }
            running[task.taskIdentifier] = 0
            return true
        case 416 where wasRanged: // empty file
            startProbe(ranged: false)
            return false
        default:
            fail(Self.message(forStatus: http.statusCode))
            return false
        }
    }

    private func handleSegment(_ http: HTTPURLResponse, task: URLSessionDataTask, index: Int) -> Bool {
        let offset = segments[index].startByte + segments[index].downloaded
        if http.statusCode == 206, Self.contentRange(http)?.start == offset { return true }

        running[task.taskIdentifier] = nil
        switch http.statusCode {
        case 200..<300, 416:
            // The file changed on the server since we started.
            restart(or: "The file changed on the server while downloading.")
        case 403, 429, 500..<600:
            if running.isEmpty {
                retry(index, message: Self.message(forStatus: http.statusCode))
            } else {
                parked.append(index) // too many connections: wait for one to finish
            }
        default:
            fail(Self.message(forStatus: http.statusCode))
        }
        return false
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        guard !stopped, !ended, let index = running[dataTask.taskIdentifier] else { return }
        var data = data
        let segment = segments[index]
        if segment.endByte >= 0 { data = data.prefix(Int(min(Int64(data.count), segment.length - segment.downloaded))) }
        guard !data.isEmpty else { return }
        do {
            try file?.seek(toOffset: UInt64(segment.startByte + segment.downloaded))
            try file?.write(contentsOf: data)
        } catch {
            return fail("Could not write the file: \(error.localizedDescription)")
        }
        segments[index].downloaded += Int64(data.count)
        attempts[index] = 0
        report(force: false)

        // Holding up the delegate queue slows the connections down to the limit.
        var wait = RateLimiter.shared.reserve(data.count)
        while wait > 0 && !stopped {
            Thread.sleep(forTimeInterval: min(wait, 0.05))
            wait -= 0.05
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        guard !stopped, !ended else { return }
        if task === probe {
            probe = nil
            return fail(error?.localizedDescription ?? "The server did not respond.")
        }
        guard let index = running.removeValue(forKey: task.taskIdentifier) else { return }

        if segments[index].endByte < 0 && error == nil { // unknown length: end of stream is the end
            let segment = segments[index]
            guard segment.downloaded > 0 else { return finish() }
            segments[index] = Segment(startByte: 0, endByte: segment.downloaded - 1, downloaded: segment.downloaded)
        }
        if segments[index].isComplete {
            if !parked.isEmpty { startSegment(parked.removeFirst()) }
            finishIfDone()
        } else if supportsRanges {
            retry(index, message: error?.localizedDescription ?? "The connection was closed early.")
        } else {
            restart(or: error?.localizedDescription ?? "The connection was closed early.")
        }
    }

    // MARK: Recovery
    private func retry(_ index: Int, message: String) {
        let attempt = (attempts[index] ?? 0) + 1
        attempts[index] = attempt
        guard attempt <= 5 else { return fail(message) }
        let generation = restarts
        DispatchQueue.global().asyncAfter(deadline: .now() + pow(2, Double(attempt - 1))) { [weak self] in
            guard let self, !self.stopped else { return }
            self.queue.addOperation {
                if generation == self.restarts { self.startSegment(index) }
            }
        }
    }

    private func restart(or message: String) {
        restarts += 1
        guard restarts <= 2 else { return fail(message) }
        let old = running.keys
        running = [:]
        parked = []
        attempts = [:]
        session.getAllTasks { tasks in tasks.filter { old.contains($0.taskIdentifier) }.forEach { $0.cancel() } }
        startProbe(ranged: true)
    }

    // MARK: Files
    private func openPart(for http: HTTPURLResponse, size: Int64) -> Bool {
        filename = chooseFilename(http)
        validator = Self.validator(http)
        let part = folder.appendingPathComponent("\(filename).\(itemID.uuidString.prefix(8)).nexapart")
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            guard FileManager.default.createFile(atPath: part.path, contents: nil) else {
                throw CocoaError(.fileWriteNoPermission)
            }
            file = try FileHandle(forUpdating: part)
            if size > 0 { try file?.truncate(atOffset: UInt64(size)) }
        } catch {
            fail("Could not write to \(folder.path): \(error.localizedDescription)")
            return false
        }
        partURL = part
        emit(.started(filename: filename, total: max(size, 0), partURL: part, validator: validator))
        return true
    }

    private func discardPart() {
        try? file?.close()
        file = nil
        if let partURL { try? FileManager.default.removeItem(at: partURL) }
        partURL = nil
        segments = []
    }

    private func finishIfDone() {
        if !ended, !segments.isEmpty, segments.allSatisfy(\.isComplete) { finish() }
    }

    private func finish() {
        guard let partURL else { return fail("The downloaded file is missing.") }
        ended = true
        do {
            try file?.close()
            file = nil
            let destination = uniqueDestination(folder: folder, filename: filename)
            try FileManager.default.moveItem(at: partURL, to: destination)
            emit(.finished(destination, isNew: true))
        } catch {
            emit(.failed("Could not save the file: \(error.localizedDescription)"))
        }
        session.finishTasksAndInvalidate()
    }

    private func fail(_ message: String) {
        guard !ended else { return }
        ended = true
        report(force: true)
        emit(.failed(message))
    }

    // MARK: Reporting
    private var total: Int64 { segments.last.map { $0.endByte + 1 } ?? 0 }

    private func report(force: Bool) {
        guard force || Date().timeIntervalSince(lastReport) >= 0.2 else { return }
        lastReport = Date()
        emit(.progress(downloaded: segments.reduce(0) { $0 + $1.downloaded }, total: total, segments: segments))
    }

    private func emit(_ event: TransferEvent) {
        DispatchQueue.main.async { [handler] in handler(event) }
    }

    // MARK: Response parsing
    private func chooseFilename(_ http: HTTPURLResponse) -> String {
        let name = sanitizedFilename(http.suggestedFilename ?? url.lastPathComponent)
        guard let title, !title.isEmpty else { return name }
        let ext = (name as NSString).pathExtension
        return sanitizedFilename(ext.isEmpty ? title : "\(title).\(ext)")
    }

    private static func validator(_ http: HTTPURLResponse) -> String? {
        if let etag = http.value(forHTTPHeaderField: "ETag"), !etag.hasPrefix("W/") { return etag }
        return http.value(forHTTPHeaderField: "Last-Modified")
    }

    /// Parses "bytes 0-0/1234".
    private static func contentRange(_ http: HTTPURLResponse) -> (start: Int64, total: Int64?)? {
        guard let value = http.value(forHTTPHeaderField: "Content-Range") else { return nil }
        let numbers = value.split(whereSeparator: { " -/".contains($0) }).map(String.init)
        guard numbers.count == 4, let start = Int64(numbers[1]) else { return nil }
        return (start, Int64(numbers[3]))
    }

    private static func message(forStatus status: Int) -> String {
        switch status {
        case 401, 403: return "The server refused access (HTTP \(status)). The file may need you to be signed in."
        case 404, 410: return "The file was not found on the server (HTTP \(status))."
        default: return "The server returned an error (HTTP \(status))."
        }
    }
}
