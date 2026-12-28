// SafariWebExtensionHandler.swift
// The native half of the Safari extension. Passes each request from the
// extension's background script to NexaDownloader.app and returns its answer.

import AppKit
import SafariServices

@objc(SafariWebExtensionHandler)
final class SafariWebExtensionHandler: NSObject, NSExtensionRequestHandling {
    private static let portName = "com.nexadownloader.app.safari" as CFString

    func beginRequest(with context: NSExtensionContext) {
        let item = context.inputItems.first as? NSExtensionItem
        let request = item?.userInfo?[SFExtensionMessageKey] as? [String: Any] ?? [:]
        DispatchQueue.global(qos: .userInitiated).async {
            let response = NSExtensionItem()
            response.userInfo = [SFExtensionMessageKey: Self.answer(request)]
            context.completeRequest(returningItems: [response])
        }
    }

    private static func answer(_ request: [String: Any]) -> [String: Any] {
        guard let json = try? JSONSerialization.data(withJSONObject: request) else { return failure("Invalid message") }
        var port = CFMessagePortCreateRemote(nil, portName)
        if port == nil {
            // Asking for progress must not reopen an app the user has just quit.
            if request["action"] as? String == "status" { return ["ok": true, "status": "paused"] }
            openApp()
            for _ in 0..<50 where port == nil {
                Thread.sleep(forTimeInterval: 0.2)
                port = CFMessagePortCreateRemote(nil, portName)
            }
        }
        guard let port else { return failure("Could not open NexaDownloader. Open the app and try again.") }
        var reply: Unmanaged<CFData>?
        let status = CFMessagePortSendRequest(port, 0, json as CFData, 10, 20, CFRunLoopMode.defaultMode.rawValue, &reply)
        guard status == kCFMessagePortSuccess, let data = reply?.takeRetainedValue() as Data?,
              let response = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return failure("NexaDownloader did not answer. Try again.")
        }
        return response
    }

    /// Starts the app this extension is part of, in the background.
    private static func openApp() {
        let app = Bundle.main.bundleURL.deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = false
        configuration.hides = true
        NSWorkspace.shared.openApplication(at: app, configuration: configuration)
    }

    private static func failure(_ message: String) -> [String: Any] { ["ok": false, "message": message] }
}
