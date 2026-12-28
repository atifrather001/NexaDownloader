// BrowserRequests.swift
// What the browser extension can ask for. Used by the native messaging host
// (Chrome, Edge, Brave) and by the app itself (Safari, see SafariBridge.swift):
//   formats   list the qualities of a video page
//   download  start a download in the app (nexadownload://download?…)
//   list      read a playlist or channel; answers with a token for "playlist"
//   playlist  download the videos of that list (nexadownload://playlist?…)
//   status    progress of a download, from the app's saved list
//   cancel    cancel a download
//   reveal    show a finished file in Finder

import Foundation

public typealias Message = [String: Any]

public func failure(_ message: String) -> Message { ["ok": false, "message": message] }

/// NexaDownloader.app, which this program is part of.
let appURL: URL? = {
    let app = Bundle.main.executableURL?.resolvingSymlinksInPath()
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    return app?.pathExtension == "app" ? app : nil
}()

/// Runs a program and returns its output. Its output must never go to our own
/// stdout: that is the channel to the browser.
func run(_ path: String, _ arguments: [String]) -> (status: Int32, output: Data)? {
    let process = Process(), pipe = Pipe()
    process.executableURL = URL(fileURLWithPath: path)
    process.arguments = arguments
    process.standardInput = FileHandle.nullDevice
    process.standardOutput = pipe
    guard (try? process.run()) != nil else { return nil }
    let output = pipe.fileHandleForReading.readDataToEndOfFile()
    process.waitUntilExit()
    return (process.terminationStatus, output)
}

func isWebURL(_ value: Any?) -> Bool {
    guard let string = value as? String, let url = URL(string: string) else { return false }
    return ["http", "https"].contains(url.scheme?.lowercased() ?? "")
}

/// Sends a nexadownload:// link to the app without bringing it to the front.
func openInApp(_ action: String, _ fields: Message) -> Bool {
    var components = URLComponents()
    components.scheme = "nexadownload"
    components.host = action
    components.queryItems = fields.sorted { $0.key < $1.key }.compactMap { key, value in
        switch value {
        case let string as String: return URLQueryItem(name: key, value: string)
        case let number as NSNumber:
            let isBool = CFGetTypeID(number) == CFBooleanGetTypeID()
            return URLQueryItem(name: key, value: isBool ? (number.boolValue ? "true" : "false") : number.stringValue)
        default: return nil
        }
    }
    guard let url = components.url else { return false }
    var arguments = ["-g", "-j"]
    if let appURL { arguments += ["-a", appURL.path] }
    return run("/usr/bin/open", arguments + [url.absoluteString])?.status == 0
}

func savedDownload(_ id: Any?) -> Message? {
    guard let id = id as? String else { return nil }
    func find(in name: String) -> Message? {
        let file = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("com.nexadownloader/\(name)")
        guard let data = try? Data(contentsOf: file),
              let list = try? JSONSerialization.jsonObject(with: data) as? [Message] else { return nil }
        return list.first { ($0["id"] as? String)?.caseInsensitiveCompare(id) == .orderedSame }
    }
    if let item = find(in: "downloads.json") { return item }
    // Finished and cleared from the list, but still in the log.
    return find(in: "log.json").map { ["status": "completed", "destinationURL": $0["file"] ?? ""] }
}

/// Asks the app's program, without showing the app, and returns its JSON answer.
func ask(_ option: String, _ message: Message) -> Message? {
    guard let app = appURL?.appendingPathComponent("Contents/MacOS/NexaDownloader").path,
          let json = try? JSONSerialization.data(withJSONObject: message),
          let result = run(app, [option, String(decoding: json, as: UTF8.self)]) else { return nil }
    return try? JSONSerialization.jsonObject(with: result.output) as? Message
}

/// The app deletes a list once it has added the videos.
func waitUntilTaken(_ token: String) -> Bool {
    let file = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("com.nexadownloader/playlists/\(token).json")
    for _ in 0..<80 {
        if !FileManager.default.fileExists(atPath: file.path) { return true }
        Thread.sleep(forTimeInterval: 0.1)
    }
    return false
}

/// Carries out one request from the extension and returns the answer.
public func answer(_ message: Message) -> Message {
    switch message["action"] as? String {
    case "formats":
        guard isWebURL(message["url"]) else { return failure("Missing or invalid url") }
        return ask("--formats", message) ?? failure("Could not read the video's formats.")
    case "list":
        guard isWebURL(message["url"]) else { return failure("Missing or invalid url") }
        return ask("--playlist", message) ?? failure("Could not read the list of videos.")
    case "playlist":
        guard let token = message["list"] as? String, UUID(uuidString: token) != nil else { return failure("Missing list") }
        guard openInApp("playlist", message.filter { $0.key != "action" }), waitUntilTaken(token) else {
            return failure("NexaDownloader did not add the videos. Open the app and try again.")
        }
        return ["ok": true]
    case "download":
        guard isWebURL(message["url"]) else { return failure("Missing or invalid url") }
        if openInApp("download", message.filter { $0.key != "action" }) {
            return ["ok": true, "id": message["id"] ?? ""]
        } else {
            return failure("Could not open NexaDownloader. Is it installed in Applications?")
        }
    case "status":
        guard let item = savedDownload(message["id"]) else { return ["ok": true, "status": "unknown"] }
        var status: Message = ["ok": true]
        for key in ["status", "error", "filename", "downloadedBytes", "totalBytes"] { status[key] = item[key] }
        if let url = (item["destinationURL"] as? String).flatMap(URL.init(string:)) {
            status["filename"] = url.lastPathComponent
        }
        return status
    case "cancel":
        return ["ok": openInApp("cancel", ["id": message["id"] ?? ""])]
    case "reveal":
        guard let url = (savedDownload(message["id"])?["destinationURL"] as? String).flatMap(URL.init(string:)),
              run("/usr/bin/open", ["-R", url.path])?.status == 0 else { return failure("The file is no longer there.") }
        return ["ok": true]
    default:
        return failure("Unknown action")
    }
}
