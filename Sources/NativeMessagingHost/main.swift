// NativeMessagingHost
// Bridge between the browser extension and NexaDownloader. Reads length-prefixed
// JSON messages from stdin and answers each one, in order, on stdout:
//   formats   list the qualities of a video page
//   download  start a download in the app (nexadownload://download?…)
//   status    progress of a download, from the app's saved list
//   cancel    cancel a download
//   reveal    show a finished file in Finder

import Foundation

typealias Message = [String: Any]

func readExactly(_ handle: FileHandle, count: Int) -> Data? {
    var data = Data()
    while data.count < count {
        // read(upToCount:) never takes more than asked for; availableData would
        // swallow the message body together with the length prefix.
        guard let chunk = try? handle.read(upToCount: count - data.count), !chunk.isEmpty else { return nil }
        data.append(chunk)
    }
    return data
}

// The browser sends and expects a 32-bit length in native byte order
// (little-endian on both Intel and Apple Silicon).
func readMessage(from handle: FileHandle) -> Data? {
    guard let prefix = readExactly(handle, count: 4) else { return nil }
    let length = prefix.reversed().reduce(UInt32(0)) { ($0 << 8) | UInt32($1) }
    guard length > 0, length <= 1_048_576 else { return nil }
    return readExactly(handle, count: Int(length))
}

func writeMessage(_ data: Data, to handle: FileHandle) {
    var length = UInt32(data.count).littleEndian
    handle.write(Data(bytes: &length, count: 4) + data)
}

func reply(_ message: Message) {
    if let json = try? JSONSerialization.data(withJSONObject: message) {
        writeMessage(json, to: FileHandle.standardOutput)
    }
}

func fail(_ message: String) { reply(["ok": false, "message": message]) }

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
    let file = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("com.nexadownloader/downloads.json")
    guard let data = try? Data(contentsOf: file),
          let list = try? JSONSerialization.jsonObject(with: data) as? [Message] else { return nil }
    return list.first { ($0["id"] as? String)?.caseInsensitiveCompare(id) == .orderedSame }
}

func handle(_ message: Message) {
    switch message["action"] as? String {
    case "formats":
        guard isWebURL(message["url"]) else { return fail("Missing or invalid url") }
        guard let app = appURL?.appendingPathComponent("Contents/MacOS/NexaDownloader").path,
              let json = try? JSONSerialization.data(withJSONObject: message),
              let result = run(app, ["--formats", String(decoding: json, as: UTF8.self)]),
              let formats = try? JSONSerialization.jsonObject(with: result.output) as? Message else {
            return fail("Could not read the video's formats.")
        }
        reply(formats)
    case "download":
        guard isWebURL(message["url"]) else { return fail("Missing or invalid url") }
        if openInApp("download", message.filter { $0.key != "action" }) {
            reply(["ok": true, "id": message["id"] ?? ""])
        } else {
            fail("Could not open NexaDownloader. Is it installed in Applications?")
        }
    case "status":
        guard let item = savedDownload(message["id"]) else { return reply(["ok": true, "status": "unknown"]) }
        var status: Message = ["ok": true]
        for key in ["status", "error", "filename", "downloadedBytes", "totalBytes"] { status[key] = item[key] }
        if let url = (item["destinationURL"] as? String).flatMap(URL.init(string:)) {
            status["filename"] = url.lastPathComponent
        }
        reply(status)
    case "cancel":
        reply(["ok": openInApp("cancel", ["id": message["id"] ?? ""])])
    case "reveal":
        guard let url = (savedDownload(message["id"])?["destinationURL"] as? String).flatMap(URL.init(string:)),
              run("/usr/bin/open", ["-R", url.path])?.status == 0 else { return fail("The file is no longer there.") }
        reply(["ok": true])
    default:
        fail("Unknown action")
    }
}

// Answer messages until the browser closes the channel.
while let data = readMessage(from: FileHandle.standardInput) {
    if let message = try? JSONSerialization.jsonObject(with: data) as? Message {
        handle(message)
    } else {
        fail("Invalid message")
    }
}
