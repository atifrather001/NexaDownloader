// Playlists.swift
// YouTube playlists and channels: recognising their addresses, listing their
// videos with yt-dlp, and the qualities offered for a whole list.
// `NexaDownloader --playlist <json>` does the listing for the menu in the browser.

import Foundation

// MARK: - Model
struct PlaylistEntry: Codable, Identifiable, Hashable {
    let id: String          // YouTube's video id
    let url: URL
    let title: String
    let duration: Double?
    /// Part of a channel: "Videos", "Shorts" or "Live". Empty for a playlist.
    let section: String
}

struct PlaylistInfo: Codable {
    let title: String
    let isChannel: Bool
    let entries: [PlaylistEntry]
    /// Private, deleted and live videos, which can't be downloaded.
    let skipped: Int

    /// The parts of a channel, in YouTube's order.
    var sections: [String] {
        entries.reduce(into: []) { if !$1.section.isEmpty && !$0.contains($1.section) { $0.append($1.section) } }
    }

    func entries(in section: String?) -> [PlaylistEntry] {
        section.map { name in entries.filter { $0.section == name } } ?? entries
    }
}

/// Which playlist a download came from.
struct PlaylistMembership: Codable, Equatable {
    let id: UUID
    let title: String
    let position: Int
    let count: Int
}

struct PlaylistRequest: Equatable {
    let id = UUID()
    let url: URL
    let folder: URL
    var startAt: Date?
}

/// Each video has its own list of formats, so a playlist gets an upper limit:
/// a video that doesn't come in that quality is saved in the next lower one.
enum PlaylistQuality: String, CaseIterable, Identifiable {
    case best, p2160, p1440, p1080, p720, p480, p360, audio
    var id: String { rawValue }

    private var height: Int? { Int(rawValue.dropFirst()) }

    var label: String {
        switch self {
        case .best: return "Best available"
        case .p2160: return "Up to 2160p (4K)"
        case .audio: return "Audio only"
        default: return "Up to \(height!)p"
        }
    }

    func job(title: String, namePrefix: String) -> YtDlpJob {
        var job = YtDlpJob(playlistVideo: title, hasVideo: self != .audio,
                           format: self == .audio ? "ba[ext=m4a]/ba/b" : "bv*+ba/b")
        // "res" is the shorter side, as in the format picker. H.264 plays in QuickTime.
        if self != .audio { job.formatSort = (height.map { "res:\($0)" } ?? "res") + ",fps,vcodec:h264,aext:m4a" }
        job.namePrefix = namePrefix
        return job
    }
}

// MARK: - Addresses
enum Playlists {
    /// The address to list if `url` is a YouTube playlist or channel, or a video being played from a playlist.
    static func listURL(for url: URL) -> URL? {
        guard DownloadManager.isYouTube(url) else { return nil }
        if let list = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?
            .first(where: { $0.name == "list" })?.value, isPlaylistID(list) {
            return URL(string: "https://www.youtube.com/playlist?list=\(list)")
        }
        return channelURL(for: url)
    }

    /// True for the page of a playlist or channel, false for a video in one.
    static func isListPage(_ url: URL) -> Bool {
        guard listURL(for: url) != nil else { return false }
        return url.path == "/playlist" || channelURL(for: url) != nil
    }

    private static func isPlaylistID(_ id: String) -> Bool {
        // "RD…" lists are endless mixes made up by YouTube, except for YouTube Music's own playlists.
        if id.hasPrefix("RD") && !id.hasPrefix("RDCLAK") { return false }
        return !id.isEmpty && id.count <= 100
            && id.unicodeScalars.allSatisfy { $0.isASCII && (CharacterSet.alphanumerics.contains($0) || "-_".unicodeScalars.contains($0)) }
    }

    private static func channelURL(for url: URL) -> URL? {
        guard url.host?.lowercased() != "youtu.be" else { return nil }
        var parts = url.pathComponents.filter { $0 != "/" }
        guard let first = parts.first else { return nil }
        let length = first.hasPrefix("@") && first.count > 1 ? 1 : ["channel", "c", "user"].contains(first) ? 2 : 0
        guard length > 0, parts.count >= length else { return nil }
        // Other tabs, such as Playlists or Community, stand for the whole channel.
        let tab = parts.count > length ? parts[length] : ""
        parts = Array(parts.prefix(length)) + (["videos", "shorts", "streams"].contains(tab) ? [tab] : [])
        return parts.reduce(URL(string: "https://www.youtube.com")!) { $0.appendingPathComponent($1) }
    }

    // MARK: Listing
    static func load(_ url: URL, completion: @escaping (Result<PlaylistInfo, Error>) -> Void) -> ToolProcess? {
        guard let path = YtDlp.path else {
            completion(.failure(YtDlp.missing))
            return nil
        }
        let process = ToolProcess()
        // One request for every 100 videos or so, with a pause in between.
        let arguments = ["--flat-playlist", "-J", "--sleep-requests", "1"] + YtDlp.signInArguments(for: url)
        process.run(path, arguments + ["--", url.absoluteString]) { status, output, errors in
            let result: Result<PlaylistInfo, Error>
            if status == 0, let info = parse(output) {
                result = info.entries.isEmpty ? .failure(YtDlpError("There are no videos to download in this list.")) : .success(info)
            } else {
                result = .failure(YtDlpError(output: errors))
            }
            DispatchQueue.main.async { completion(result) }
        }
        return process
    }

    static func parse(_ data: Data) -> PlaylistInfo? {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              root["_type"] as? String == "playlist" else { return nil }
        let page = (root["webpage_url"] as? String).flatMap(URL.init(string:))
        let isChannel = page?.path != "/playlist"
        var entries: [PlaylistEntry] = [], seen: Set<String> = [], skipped = 0

        func read(_ list: [String: Any], section: String) {
            for entry in list["entries"] as? [Any] ?? [] {
                guard let entry = entry as? [String: Any] else { skipped += 1; continue }
                if entry["_type"] as? String == "playlist" {
                    // A channel comes back as one list for each of its tabs.
                    read(entry, section: sectionName(entry))
                    continue
                }
                guard entry["ie_key"] as? String == "Youtube", let id = entry["id"] as? String,
                      let url = (entry["url"] as? String).flatMap(DownloadManager.webURL) else { continue }
                let title = entry["title"] as? String ?? ""
                let live = entry["live_status"] as? String ?? ""
                guard !title.isEmpty, title != "[Private video]", title != "[Deleted video]",
                      live != "is_live", live != "is_upcoming" else { skipped += 1; continue }
                guard seen.insert(id).inserted else { continue }
                entries.append(PlaylistEntry(id: id, url: url, title: title,
                                             duration: (entry["duration"] as? NSNumber)?.doubleValue, section: section))
            }
        }
        read(root, section: isChannel ? sectionName(root) : "")
        // A channel's title says which tab it is: "Name - Videos".
        let title = isChannel ? root["channel"] as? String ?? root["title"] as? String : root["title"] as? String
        return PlaylistInfo(title: title ?? "Playlist", isChannel: isChannel, entries: entries, skipped: skipped)
    }

    private static func sectionName(_ list: [String: Any]) -> String {
        switch (list["webpage_url"] as? String)?.components(separatedBy: "/").last {
        case "shorts": return "Shorts"
        case "streams": return "Live"
        default: return "Videos"
        }
    }

    // MARK: Pace and account
    /// Pause between two videos of a playlist, in seconds. The same as yt-dlp's own "sleep" preset.
    static var pause = 10.0...20.0

    static let pace = "Videos download one at a time, with a pause of 10 to 20 seconds in between. If YouTube refuses a request, the rest are paused."

    /// Shown wherever a playlist can be started, if the user's own account is at stake.
    static var accountWarning: String? {
        Preferences.shared.youTubeBrowser.map {
            "This uses your YouTube account from \($0.name). YouTube can suspend accounts used for downloading, and a large list raises that risk. A spare account is safer."
        }
    }

    // MARK: Lists read for the browser
    /// The menu in the browser gets a token instead of the list itself, so a link can't start downloads
    /// of a list that wasn't read here first.
    private static let folder = DownloadManager.supportFolder.appendingPathComponent("playlists", isDirectory: true)

    static func keep(_ info: PlaylistInfo) throws -> String {
        let files = FileManager.default
        try files.createDirectory(at: folder, withIntermediateDirectories: true)
        for old in (try? files.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.contentModificationDateKey])) ?? [] {
            let date = try? old.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate
            if let date, date < Date().addingTimeInterval(-86_400) { try? files.removeItem(at: old) }
        }
        let token = UUID().uuidString
        try JSONEncoder().encode(info).write(to: folder.appendingPathComponent("\(token).json"), options: .atomic)
        return token
    }

    static func take(_ token: String) -> PlaylistInfo? {
        guard let id = UUID(uuidString: token) else { return nil }
        let file = folder.appendingPathComponent("\(id.uuidString).json")
        defer { try? FileManager.default.removeItem(at: file) }
        return (try? Data(contentsOf: file)).flatMap { try? JSONDecoder().decode(PlaylistInfo.self, from: $0) }
    }
}

// MARK: - Command for the browser
enum PlaylistCommand {
    private struct Input: Decodable { let url: String }
    private struct Choice: Encodable { let id: String, label: String }
    private struct Output: Encodable {
        var ok = true
        var message = ""
        var list: String?
        var title = ""
        var sections: [Choice] = []
        var qualities: [Choice] = []
        var pace = Playlists.pace
        var warning: String?
    }

    static func run(_ json: String) -> Never {
        guard let input = try? JSONDecoder().decode(Input.self, from: Data(json.utf8)),
              let url = DownloadManager.webURL(from: input.url).flatMap(Playlists.listURL) else {
            finish(Output(ok: false, message: "This page is not a playlist or channel."))
        }
        guard Preferences.shared.useYtDlp else {
            finish(Output(ok: false, message: "Turn on yt-dlp in NexaDownloader's Settings to download playlists."))
        }
        _ = Playlists.load(url) { result in
            do {
                let info = try result.get()
                func videos(_ count: Int) -> String { count == 1 ? "1 video" : "\(count) videos" }
                var sections = [Choice(id: "", label: videos(info.entries.count))]
                if info.sections.count > 1 {
                    sections = [Choice(id: "", label: "Everything · \(info.entries.count)")]
                        + info.sections.map { Choice(id: $0, label: "\($0) · \(info.entries(in: $0).count)") }
                }
                finish(Output(list: try Playlists.keep(info), title: info.title, sections: sections,
                              qualities: PlaylistQuality.allCases.map { Choice(id: $0.rawValue, label: $0.label) },
                              warning: Playlists.accountWarning))
            } catch {
                finish(Output(ok: false, message: error.localizedDescription))
            }
        }
        dispatchMain()
    }

    private static func finish(_ output: Output) -> Never {
        FileHandle.standardOutput.write((try? JSONEncoder().encode(output)) ?? Data())
        exit(0)
    }
}
