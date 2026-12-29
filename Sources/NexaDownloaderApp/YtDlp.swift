// YtDlp.swift
// Streaming-site support through the yt-dlp command-line tool: finding the
// tools, listing formats, and running a download with progress.

import Foundation
import AppKit

// MARK: - Tools
enum Tools {
    /// Apps opened from Finder get a minimal PATH, so look where Homebrew,
    /// MacPorts, pip and the official installers put things.
    static let searchPath: [String] = {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        return ["/opt/homebrew/bin", "/usr/local/bin", "/opt/local/bin",
                "\(home)/.local/bin", "\(home)/.deno/bin", "/usr/bin", "/bin", "/usr/sbin", "/sbin"]
    }()

    static func find(_ name: String) -> String? {
        searchPath.map { "\($0)/\(name)" }.first { FileManager.default.isExecutableFile(atPath: $0) }
    }

    static var environment: [String: String] {
        var env = ProcessInfo.processInfo.environment
        env["PATH"] = searchPath.joined(separator: ":")
        env["PYTHONIOENCODING"] = "utf-8"
        env["LC_ALL"] = "en_US.UTF-8"
        return env
    }
}

/// Runs a command-line tool, reading both output pipes to the end so that
/// neither can fill up and nothing is cut off. Callbacks run on a background queue.
final class ToolProcess {
    private let process = Process()

    func run(_ path: String, _ arguments: [String], onLine: ((String) -> Void)? = nil,
             completion: @escaping (_ status: Int32, _ output: Data, _ errors: String) -> Void) {
        let out = Pipe(), err = Pipe()
        process.executableURL = URL(fileURLWithPath: path)
        process.arguments = arguments
        process.environment = Tools.environment
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = out
        process.standardError = err
        do {
            try process.run()
        } catch {
            return completion(-1, Data(), error.localizedDescription)
        }

        var output = Data(), errors = Data()
        let group = DispatchGroup()
        DispatchQueue.global(qos: .userInitiated).async(group: group) {
            var pending = Data()
            while true {
                let chunk = out.fileHandleForReading.availableData
                if chunk.isEmpty { break }
                guard let onLine else { output.append(chunk); continue }
                pending.append(chunk)
                while let end = pending.firstIndex(of: 0x0A) {
                    onLine(String(decoding: pending[pending.startIndex..<end], as: UTF8.self))
                    pending = Data(pending[pending.index(after: end)...])
                }
            }
        }
        DispatchQueue.global(qos: .userInitiated).async(group: group) {
            errors = err.fileHandleForReading.readDataToEndOfFile()
        }
        group.notify(queue: .global(qos: .userInitiated)) { [self] in
            process.waitUntilExit()
            completion(process.terminationStatus, output, String(decoding: errors, as: UTF8.self))
        }
    }

    /// Ends the tool at once. For work whose unfinished output is thrown away.
    func kill() {
        guard process.isRunning else { return }
        Darwin.kill(process.processIdentifier, SIGKILL)
        process.waitUntilExit()
    }

    /// Asks the tool to stop (like Ctrl-C) and waits until it has.
    func stop() {
        guard process.isRunning else { return }
        process.interrupt()
        let deadline = Date().addingTimeInterval(3)
        while process.isRunning && Date() < deadline { Thread.sleep(forTimeInterval: 0.02) }
        if process.isRunning { process.terminate() }
    }
}

// MARK: - Model
struct FormatOption: Identifiable, Hashable {
    enum Kind { case video, audio, subtitle }
    let id: String          // yt-dlp format id, or the subtitle language code
    let kind: Kind
    let label: String
    let note: String
    let filesize: Int64?
    var height: Int? = nil
    /// The video format already contains sound.
    var includesAudio = false
}

struct MediaInfo {
    let title: String
    let video: [FormatOption]      // best first
    let audio: [FormatOption]      // best first
    let subtitles: [FormatOption]
}

struct YtDlpJob: Codable {
    let title: String
    let formatSelector: String
    let filenameSuffix: String     // e.g. "1080p"
    let subtitleLanguage: String?
    let hasVideo: Bool
    let expectedBytes: Int64?
    let referrer: String?
    /// Name to use instead of yt-dlp's, which for a bare stream is just "master" or "index".
    let fixedTitle: String?
    /// How yt-dlp ranks the formats, for playlists, where they aren't chosen one by one.
    var formatSort: String?
    /// Set for videos of a playlist, which are named "01 - Title" instead of "Title (1080p)".
    var namePrefix: String?

    init(playlistVideo title: String, hasVideo: Bool, format: String) {
        self.title = title
        self.hasVideo = hasVideo
        formatSelector = format
        filenameSuffix = ""
        subtitleLanguage = nil
        expectedBytes = nil
        referrer = nil
        fixedTitle = nil
    }

    /// A job chosen in the browser's menu. The values arrive in a URL that any
    /// program could open, so they must not look like command-line options.
    init?(format: String, suffix: String, title: String, fixedTitle: String?, subtitle: String?,
          hasVideo: Bool, expectedBytes: Int64?, referrer: String?) {
        func isSafe(_ s: String) -> Bool { !s.isEmpty && s.count <= 200 && !s.hasPrefix("-") }
        guard isSafe(format), isSafe(suffix), subtitle.map(isSafe) ?? true else { return nil }
        formatSelector = format
        filenameSuffix = suffix
        self.title = title
        self.fixedTitle = fixedTitle
        subtitleLanguage = subtitle
        self.hasVideo = hasVideo
        self.expectedBytes = expectedBytes
        self.referrer = referrer
    }

    init(info: MediaInfo, video: FormatOption?, audio: FormatOption?, subtitle: FormatOption?,
         referrer: String? = nil, fixedTitle: String? = nil) {
        self.referrer = referrer
        self.fixedTitle = fixedTitle
        title = fixedTitle ?? info.title
        subtitleLanguage = subtitle?.id
        hasVideo = video != nil
        filenameSuffix = video?.label.components(separatedBy: " ").first ?? "audio"
        if let video {
            let addsAudio = !video.includesAudio && audio != nil
            formatSelector = addsAudio ? "\(video.id)+\(audio!.id)" : video.id
            let sizes = addsAudio ? [video.filesize, audio!.filesize] : [video.filesize]
            expectedBytes = sizes.contains(nil) ? nil : sizes.compactMap { $0 }.reduce(0, +)
        } else {
            formatSelector = audio?.id ?? "bestaudio/best"
            expectedBytes = audio?.filesize
        }
    }
}

struct YtDlpError: LocalizedError {
    let errorDescription: String?
    /// The next download would fail in the same way, so a playlist should stop here.
    let affectsAll: Bool

    init(_ message: String, affectsAll: Bool = false) {
        errorDescription = message
        self.affectsAll = affectsAll
    }

    private static let generalProblems = ["not a bot", "HTTP Error 429", "Too Many Requests", "rate-limited", "try again later",
                                          "cookies database", "Failed to decrypt", "Failed to resolve", "Network is unreachable",
                                          "No space left on device"]

    /// yt-dlp's own "ERROR:" lines, without the advice about command-line options.
    init(output: String) {
        let lines = output.components(separatedBy: .newlines)
        let line = lines.last { $0.hasPrefix("ERROR:") } ?? lines.last { !$0.isEmpty } ?? "yt-dlp failed."
        let affectsAll = Self.generalProblems.contains { line.localizedCaseInsensitiveContains($0) }
        var message = line.replacingOccurrences(of: "ERROR: ", with: "")
        for marker in [" Use --cookies", " See  https", "; please report"] {
            if let range = message.range(of: marker) { message = String(message[..<range.lowerBound]) }
        }
        if message.contains("not a bot") {
            if let browser = Preferences.shared.youTubeBrowser {
                message = "YouTube refused the request even with your \(browser.name) sign-in. Check that you are signed in to YouTube there, then try again later."
            } else {
                message = "YouTube is refusing requests from this network and asked for a sign-in. Try again later, or choose a browser under YouTube sign-in in Settings."
            }
        }
        if let browser = Preferences.shared.youTubeBrowser, Self.isBlockedCookieFolder(message) {
            message = "macOS is blocking NexaDownloader from reading your \(browser.name) sign-in. In System Settings > Privacy & Security > Files & Folders, turn on \(browser.name) under NexaDownloader. Then quit and reopen NexaDownloader."
        }
        self.init(message, affectsAll: affectsAll)
    }

    /// macOS 27 keeps other apps out of the browsers' folders, and yt-dlp reports that as
    /// `could not find chrome cookies database in "<folder>"`. True if the folder is there but refused.
    private static func isBlockedCookieFolder(_ message: String) -> Bool {
        guard message.contains("cookies database in") else { return false }
        let parts = message.components(separatedBy: "\"")
        guard parts.count >= 3 else { return false }
        return isBlockedFolder(parts[1])
    }

    static func isBlockedFolder(_ path: String) -> Bool {
        if let folder = opendir(path) {
            closedir(folder)
            return false
        }
        return errno == EPERM || errno == EACCES
    }
}

// MARK: - Browser sign-in
/// Browsers yt-dlp can read cookies from; raw values are its names for them.
enum CookieBrowser: String, CaseIterable, Identifiable {
    case chrome, brave, edge, firefox, safari
    var id: String { rawValue }

    var name: String {
        switch self {
        case .chrome: return "Google Chrome"
        case .brave: return "Brave"
        case .edge: return "Microsoft Edge"
        case .firefox: return "Firefox"
        case .safari: return "Safari"
        }
    }

    private var bundleID: String {
        switch self {
        case .chrome: return "com.google.Chrome"
        case .brave: return "com.brave.Browser"
        case .edge: return "com.microsoft.edgemac"
        case .firefox: return "org.mozilla.firefox"
        case .safari: return "com.apple.Safari"
        }
    }

    /// macOS 27 refuses access to this browser's folder until the user allows it.
    var isBlocked: Bool {
        let folder: String
        switch self {
        case .chrome: folder = "Google/Chrome"
        case .brave: folder = "BraveSoftware/Brave-Browser"
        case .edge: folder = "Microsoft Edge"
        case .firefox: folder = "Firefox/Profiles"
        case .safari: return false   // a different permission, which yt-dlp's message explains
        }
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return YtDlpError.isBlockedFolder(support.appendingPathComponent(folder).path)
    }

    static var installed: [CookieBrowser] {
        allCases.filter { NSWorkspace.shared.urlForApplication(withBundleIdentifier: $0.bundleID) != nil }
    }
}

// MARK: - YtDlp
enum YtDlp {
    static let missing = YtDlpError("yt-dlp is not installed. In Terminal, run: brew install yt-dlp ffmpeg", affectsAll: true)

    static var path: String? {
        let path = Preferences.shared.ytDlpPath
        return FileManager.default.isExecutableFile(atPath: path) ? path : nil
    }

    static func commonArguments(for url: URL) -> [String] {
        ["--no-playlist", "--playlist-items", "1"] + signInArguments(for: url)
    }

    static func signInArguments(for url: URL) -> [String] {
        var args: [String] = []
        // The sign-in is used for YouTube only, and only if the user chose a browser.
        if DownloadManager.isYouTube(url), let browser = Preferences.shared.youTubeBrowser {
            args += ["--cookies-from-browser", browser.rawValue]
            // Signed-in YouTube needs a JavaScript runtime. yt-dlp finds deno by itself; Node must be named.
            if Tools.find("deno") == nil, let node = Tools.find("node") {
                args += ["--js-runtimes", "node:\(node)"]
            }
        }
        return args
    }

    static func refererArguments(_ referrer: String?) -> [String] {
        referrer.map { ["--add-headers", "Referer:\($0)"] } ?? []
    }

    static func loadInfo(for url: URL, referrer: String? = nil, completion: @escaping (Result<MediaInfo, Error>) -> Void) -> ToolProcess? {
        guard let path else {
            completion(.failure(missing))
            return nil
        }
        let process = ToolProcess()
        process.run(path, ["-J"] + commonArguments(for: url) + refererArguments(referrer) + ["--", url.absoluteString]) { status, output, errors in
            let result: Result<MediaInfo, Error>
            if status == 0, let info = parse(output) {
                result = info.video.isEmpty && info.audio.isEmpty
                    ? .failure(YtDlpError("No downloadable video or audio was found on this page.")) : .success(info)
            } else {
                result = .failure(YtDlpError(output: errors))
            }
            DispatchQueue.main.async { completion(result) }
        }
        return process
    }

    static func parse(_ data: Data) -> MediaInfo? {
        guard var root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        // Posts on some sites come back as a list with one video in it.
        if root["formats"] == nil, let first = (root["entries"] as? [[String: Any]])?.first { root = first }
        let formats = root["formats"] as? [[String: Any]] ?? []

        func codec(_ format: [String: Any], _ key: String) -> String? { format[key] as? String }
        func size(_ format: [String: Any]) -> Int64? {
            ((format["filesize"] ?? NSNull()) as? NSNumber ?? format["filesize_approx"] as? NSNumber)?.int64Value
        }

        // yt-dlp lists formats worst to best. Keep one per resolution and frame
        // rate, preferring H.264 because QuickTime and Photos can play it.
        var videoByKey: [String: (option: FormatOption, h264: Bool)] = [:]
        var audio: [(option: FormatOption, rate: Double, m4a: Bool)] = []
        for format in formats {
            guard let id = format["format_id"] as? String, format["ext"] as? String != "mhtml" else { continue }
            let ext = format["ext"] as? String ?? ""
            let vcodec = codec(format, "vcodec"), acodec = codec(format, "acodec")
            // "1080p" means the shorter side, which for upright videos is the width.
            let height = [format["width"], format["height"]].compactMap { ($0 as? NSNumber)?.intValue }.min()

            if vcodec == "none" {
                guard acodec != "none", !id.hasSuffix("-drc") else { continue }
                let rate = (format["abr"] as? NSNumber ?? format["tbr"] as? NSNumber)?.doubleValue ?? 0
                let language = (format["language"] as? String).map { " · \($0)" } ?? ""
                audio.append((FormatOption(id: id, kind: .audio,
                                           label: rate > 0 ? "\(Int(rate.rounded())) kbps" : "Audio",
                                           note: ext + language, filesize: size(format)), rate, ext == "m4a"))
            } else {
                let fps = (format["fps"] as? NSNumber)?.doubleValue ?? 0
                let name = height.map { "\($0)p" + (fps > 31 ? "\(Int(fps.rounded()))" : "") } ?? "Video"
                let h264 = vcodec?.hasPrefix("avc1") ?? (ext == "mp4")
                if let existing = videoByKey[name], existing.h264, !h264 { continue }
                videoByKey[name] = (FormatOption(id: id, kind: .video, label: name,
                                                 note: h264 ? "\(ext) · H.264" : ext,
                                                 filesize: size(format), height: height,
                                                 includesAudio: acodec != "none"), h264)
            }
        }
        let video = videoByKey.values.map(\.option).sorted {
            ($0.height ?? 0, $0.label) > ($1.height ?? 0, $1.label)
        }
        // m4a first so it pairs with H.264 in an mp4 file.
        audio.sort { $0.m4a != $1.m4a ? $0.m4a : $0.rate > $1.rate }

        func tracks(_ key: String) -> [String: [[String: Any]]] {
            (root[key] as? [String: [[String: Any]]] ?? [:]).filter { $0.key != "live_chat" }
        }
        let written = tracks("subtitles")
        // Sites offer automatic captions machine-translated to 100+ languages; keep the original ones.
        let automatic = tracks("automatic_captions").filter {
            written[$0.key] == nil && ($0.key == "en" || $0.key.hasSuffix("-orig"))
        }
        func option(_ language: String, _ entries: [[String: Any]], note: String) -> FormatOption {
            let name = entries.first?["name"] as? String
                ?? Locale(identifier: "en").localizedString(forIdentifier: language) ?? language
            return FormatOption(id: language, kind: .subtitle, label: name, note: note, filesize: nil)
        }
        let subtitles = written.map { option($0.key, $0.value, note: "srt") }.sorted { $0.label < $1.label }
            + automatic.map { option($0.key, $0.value, note: "srt · automatic captions") }.sorted { $0.label < $1.label }

        return MediaInfo(title: root["title"] as? String ?? "video",
                         video: video, audio: audio.map(\.option), subtitles: subtitles)
    }
}

// MARK: - YtDlpTransfer
final class YtDlpTransfer: Transfer {
    private let url: URL
    private let job: YtDlpJob
    private let folder: URL
    private let tempFolder: URL
    private let maxSpeedKBps: Int?
    private let handler: (TransferEvent) -> Void
    private let process = ToolProcess()

    // Used only while reading the tool's output, one line at a time.
    private var finishedBytes: Int64 = 0   // streams already done (video before audio)
    private var current: Int64 = 0
    private var currentTotal: Int64 = 0
    private var lastReport = Date.distantPast
    private var resultPath: String?
    private var hasDownloaded = false
    private var startedAt = Date()

    init(url: URL, job: YtDlpJob, folder: URL, tempFolder: URL, maxSpeedKBps: Int?,
         handler: @escaping (TransferEvent) -> Void) {
        self.url = url
        self.job = job
        self.folder = folder
        self.tempFolder = tempFolder
        self.maxSpeedKBps = maxSpeedKBps
        self.handler = handler
    }

    func start() {
        startedAt = Date()
        guard let path = YtDlp.path else { return emit(.failed(YtDlp.missing.localizedDescription, affectsAll: true)) }
        guard !job.formatSelector.contains("+") || Tools.find("ffmpeg") != nil else {
            return emit(.failed("ffmpeg is needed to join video and sound. In Terminal, run: brew install ffmpeg", affectsAll: true))
        }
        var args = YtDlp.commonArguments(for: url) + YtDlp.refererArguments(job.referrer)
        // "%" is special in yt-dlp's file name template.
        func literal(_ s: String) -> String { sanitizedFilename(s).replacingOccurrences(of: "%", with: "%%") }
        let name = job.fixedTitle.map(literal) ?? "%(title).150B"
        let fileName: String
        if let prefix = job.namePrefix {
            fileName = "\(prefix.replacingOccurrences(of: "%", with: "%%"))\(name).%(ext)s"
            args += ["--sleep-requests", "0.75"]   // part of a playlist: go easy on the site
        } else {
            fileName = "\(name) (\(literal(job.filenameSuffix))).%(ext)s"
        }
        if let sort = job.formatSort { args += ["-S", sort] }
        args += ["-f", job.formatSelector, "--merge-output-format", "mp4/mkv"]
        if let language = job.subtitleLanguage {
            args += ["--write-subs", "--write-auto-subs", "--sub-langs", language, "--convert-subs", "srt"]
            if job.hasVideo { args.append("--embed-subs") }
        }
        if let maxSpeedKBps { args += ["--limit-rate", "\(maxSpeedKBps)K"] }
        args += ["-P", "home:\(folder.path)", "-P", "temp:\(tempFolder.path)",
                 "-o", fileName,
                 "--quiet", "--progress", "--newline",
                 "--progress-template",
                 "download:NEXA|%(progress.downloaded_bytes)s|%(progress.total_bytes)s|%(progress.total_bytes_estimate)s",
                 "--progress-template", "postprocess:NEXAPP",
                 "--print", "after_move:NEXAFILE|%(filepath)s",
                 "--", url.absoluteString]
        process.run(path, args, onLine: { [weak self] in self?.handle(line: $0) }) { [self] status, _, errors in
            if status == 0, let resultPath, FileManager.default.fileExists(atPath: resultPath) {
                emit(.finished(URL(fileURLWithPath: resultPath), isNew: hasDownloaded || changed(resultPath)))
            } else {
                let error = YtDlpError(output: errors)
                emit(.failed(error.localizedDescription, affectsAll: error.affectsAll))
            }
        }
    }

    func stop() -> [Segment] {
        process.stop()
        return []
    }

    /// yt-dlp also succeeds if the file was there before, and then leaves it alone.
    private func changed(_ path: String) -> Bool {
        var info = stat()
        guard stat(path, &info) == 0 else { return true }
        return TimeInterval(info.st_ctimespec.tv_sec) >= startedAt.timeIntervalSince1970 - 2
    }

    private func handle(line: String) {
        if line.hasPrefix("NEXAFILE|") {
            resultPath = String(line.dropFirst("NEXAFILE|".count))
        } else if line.contains("NEXAPP") {
            emit(.finishing)
        } else if let range = line.range(of: "NEXA|") {
            let fields = line[range.upperBound...].split(separator: "|").map { Double($0).map { Int64($0) } }
            guard fields.count == 3, let downloaded = fields[0] else { return }
            hasDownloaded = true
            if downloaded < current { finishedBytes += current } // the next stream started
            current = downloaded
            currentTotal = fields[1] ?? fields[2] ?? 0
            let total = max(job.expectedBytes ?? 0, finishedBytes + currentTotal)
            guard Date().timeIntervalSince(lastReport) >= 0.2 || current == currentTotal else { return }
            lastReport = Date()
            emit(.progress(downloaded: finishedBytes + current, total: total, segments: []))
        }
    }

    private func emit(_ event: TransferEvent) {
        DispatchQueue.main.async { [handler] in handler(event) }
    }
}
