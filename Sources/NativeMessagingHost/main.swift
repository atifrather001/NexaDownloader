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
    let segments: Int?
}

struct NativeResponse: Encodable {
    let ok: Bool
    let message: String
}

func readExactly(_ handle: FileHandle, count: Int) -> Data? {
    var data = Data()
    while data.count < count {
        let chunk = handle.availableData
        if chunk.isEmpty {
            return data.count == count ? data : nil
        }
        data.append(chunk)
    }
    return data
}

func readMessage(from handle: FileHandle) -> Data? {
    guard let lenData = readExactly(handle, count: 4), lenData.count == 4 else { return nil }
    var length: UInt32 = 0
    withUnsafeMutablePointer(to: &length) { ptr in
        (0..<4).forEach { ptr.pointee = (ptr.pointee << 8) | UInt32(lenData[$0]) }
    }
    guard let msg = readExactly(handle, count: Int(length)), msg.count == Int(length) else { return nil }
    return msg
}

func writeMessage(_ data: Data, to handle: FileHandle) {
    var length = UInt32(data.count).bigEndian
    let lenBytes = Data(bytes: &length, count: 4)
    handle.write(lenBytes)
    handle.write(data)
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
    guard let urlString = msg.url, let url = URL(string: urlString) else {
        sendResponse(false, "Missing or invalid url", to: handle)
        return
    }

    var components = URLComponents()
    components.scheme = kScheme
    components.path = "/download"
    var items: [URLQueryItem] = [URLQueryItem(name: "url", value: urlString)]
    if let referrer = msg.referrer { items.append(URLQueryItem(name: "referrer", value: referrer)) }
    if let title = msg.title { items.append(URLQueryItem(name: "title", value: title)) }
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
    do {
        try task.run()
        sendResponse(true, "Sent to NexaDownloader", to: handle)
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
