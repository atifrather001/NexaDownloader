// NativeMessagingHost.swift
// Bridge between the Chrome/Edge extension and NexaDownloader.
// Reads length-prefixed JSON messages from stdin, writes responses to stdout.
// On a download request it launches NexaDownloader via a custom URL scheme
// (nexadownload://download?url=...).

import Foundation

let kScheme = "nexadownload"

struct NativeMessage: Decodable {
    let action: String
    let url: String?
    let referrer: String?
    let title: String?
    let kind: String?      // "link", "video" or "page"
    let media: String?     // stream seen on a "page"
    let segments: Int?
}

struct NativeResponse: Encodable {
    let ok: Bool
    let message: String
}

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

func sendResponse(_ ok: Bool, _ message: String, to handle: FileHandle) {
    let resp = NativeResponse(ok: ok, message: message)
    if let json = try? JSONEncoder().encode(resp) {
        writeMessage(json, to: handle)
    }
}

func handleMessage(_ data: Data, to handle: FileHandle) {
    guard let msg = try? JSONDecoder().decode(NativeMessage.self, from: data) else {
        sendResponse(false, "Invalid message", to: handle)
        return
    }
    guard let urlString = msg.url, let url = URL(string: urlString),
          ["http", "https"].contains(url.scheme?.lowercased() ?? "") else {
        sendResponse(false, "Missing or invalid url", to: handle)
        return
    }

    var components = URLComponents()
    components.scheme = kScheme
    components.host = "download"
    var items: [URLQueryItem] = [URLQueryItem(name: "url", value: urlString)]
    if let referrer = msg.referrer { items.append(URLQueryItem(name: "referrer", value: referrer)) }
    if let title = msg.title { items.append(URLQueryItem(name: "title", value: title)) }
    if let kind = msg.kind { items.append(URLQueryItem(name: "kind", value: kind)) }
    if let media = msg.media { items.append(URLQueryItem(name: "media", value: media)) }
    if let segments = msg.segments { items.append(URLQueryItem(name: "segments", value: String(segments))) }
    components.queryItems = items

    guard let nexaURL = components.url else {
        sendResponse(false, "Failed to build nexadownload URL", to: handle)
        return
    }

    // Launch / bring forward NexaDownloader so it handles the URL.
    let task = Process()
    task.executableURL = URL(fileURLWithPath: "/usr/bin/open")
    task.arguments = [nexaURL.absoluteString]
    // This program lives inside NexaDownloader.app; open the link with that copy.
    if let app = Bundle.main.executableURL?.resolvingSymlinksInPath()
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent(),
       app.pathExtension == "app" {
        task.arguments = ["-a", app.path, nexaURL.absoluteString]
    }
    // `open` must not write to stdout: that is the channel to the browser.
    task.standardOutput = FileHandle.nullDevice
    do {
        try task.run()
        task.waitUntilExit()
        if task.terminationStatus == 0 {
            sendResponse(true, "Sent to NexaDownloader", to: handle)
        } else {
            sendResponse(false, "Could not open NexaDownloader. Is it installed in Applications?", to: handle)
        }
    } catch {
        sendResponse(false, "Failed to launch NexaDownloader: \(error.localizedDescription)", to: handle)
    }
}

let stdin = FileHandle.standardInput
let stdout = FileHandle.standardOutput

// Keep the process alive reading messages until stdin closes.
while true {
    guard let msg = readMessage(from: stdin) else { break }
    handleMessage(msg, to: stdout)
}
