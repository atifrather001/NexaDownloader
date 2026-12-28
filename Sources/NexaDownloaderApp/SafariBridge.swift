// SafariBridge.swift
// Answers the Safari extension. Safari runs its extension in a sandbox, where it
// can't run yt-dlp or read the download list, so it passes each request to the
// app over a local message port (see SafariExtension/SafariWebExtensionHandler.swift).

import Foundation
import BrowserRequests

final class SafariBridge {
    static let shared = SafariBridge()

    private let queue = DispatchQueue(label: "com.nexadownloader.safari")
    private var port: CFMessagePort?
    /// Formats and playlists being read, by the token of the menu that asked. nil until ready.
    private var formats: [String: Message?] = [:]

    func start() {
        port = CFMessagePortCreateLocal(nil, "com.nexadownloader.app.safari" as CFString, { _, _, data, _ in
            let request = data.flatMap { try? JSONSerialization.jsonObject(with: $0 as Data) as? Message }
            let response = request.map(SafariBridge.shared.respond) ?? failure("Invalid message")
            guard let json = try? JSONSerialization.data(withJSONObject: response) else { return nil }
            return Unmanaged.passRetained(json as CFData)
        }, nil, nil)
        if let port { CFMessagePortSetDispatchQueue(port, queue) }
    }

    /// Runs on `queue`, one request at a time, so nothing here may take long.
    private func respond(to request: Message) -> Message {
        guard ["formats", "list"].contains(request["action"] as? String), let token = request["token"] as? String else {
            return answer(request)
        }
        guard let known = formats[token] else {
            formats[token] = .some(nil)
            DispatchQueue.global(qos: .userInitiated).async {
                let result = answer(request)
                self.queue.async {
                    self.formats[token] = result
                    // In case the menu was closed and nobody asks for it.
                    self.queue.asyncAfter(deadline: .now() + 60) { self.formats[token] = nil }
                }
            }
            return ["pending": true]
        }
        guard let result = known else { return ["pending": true] }
        formats[token] = nil
        return result
    }
}
