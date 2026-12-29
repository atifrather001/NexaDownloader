// BrowserSetup.swift
// Connects the browser extension to the app each time the app opens, so copying
// NexaDownloader.app into Applications is all an install needs. It does what
// install-release.sh and register-host.sh do in Terminal:
//   1. keeps a copy of the extension in Application Support, for Load unpacked
//   2. registers the native messaging host for Chrome, Edge and Brave

import AppKit
import Foundation

enum BrowserSetup {
    private struct Browser {
        let name: String
        /// Its folder in Application Support.
        let folder: String
    }
    private static let browsers = [
        Browser(name: "Chrome", folder: "Google/Chrome"),
        Browser(name: "Edge", folder: "Microsoft Edge"),
        Browser(name: "Brave", folder: "BraveSoftware/Brave-Browser"),
    ]
    /// Fixed by "key" in extension/manifest.json. Also in register-host.sh.
    private static let extensionOrigin = "chrome-extension://lkiicgefiefddgpmeceijfagjfaiekfc/"
    private static let hostName = "com.nexadownloader.host"

    private static let files = FileManager.default
    private static let support = files.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
    /// Where the browsers load the extension from.
    static let extensionFolder = support.appendingPathComponent("NexaDownloader/extension", isDirectory: true)

    static func run(in manager: DownloadManager) {
        // Opened from the disk image, Downloads or a build folder, the app can
        // move or disappear, and the browsers would look for it there.
        guard isInstalled(Bundle.main.bundleURL) else { return }
        DispatchQueue.global(qos: .utility).async {
            let copied = updateExtension()
            let results = browsers.compactMap { browser in register(browser).map { (browser.name, $0) } }
            let notices = notices(copied: copied, connected: results.filter(\.1).map(\.0), failed: results.filter { !$0.1 }.map(\.0))
            DispatchQueue.main.async { notices.forEach(manager.show) }
        }
    }

    static var hasExtensionFolder: Bool { files.fileExists(atPath: extensionFolder.path) }

    static func showExtensionFolder() {
        NSWorkspace.shared.activateFileViewerSelecting([extensionFolder])
    }

    private static func isInstalled(_ app: URL) -> Bool {
        let folder = app.resolvingSymlinksInPath().deletingLastPathComponent().path
        return folder == "/Applications" || folder == files.homeDirectoryForCurrentUser.appendingPathComponent("Applications").path
    }

    // MARK: - The extension's files

    private enum Copied: Equatable {
        case unchanged, first, updated(from: String), failed
    }

    private static func updateExtension() -> Copied {
        guard let source = Bundle.main.url(forResource: "extension", withExtension: nil) else { return .failed }
        if files.contentsEqual(atPath: source.path, andPath: extensionFolder.path) { return .unchanged }
        let isFirst = !files.fileExists(atPath: extensionFolder.path)
        let old = version(of: extensionFolder)
        let new = extensionFolder.deletingLastPathComponent().appendingPathComponent("extension-\(UUID().uuidString)", isDirectory: true)
        defer { try? files.removeItem(at: new) }
        do {
            try files.createDirectory(at: extensionFolder.deletingLastPathComponent(), withIntermediateDirectories: true)
            try files.copyItem(at: source, to: new)
            // In one step, so a browser never loads half of it.
            if isFirst {
                try files.moveItem(at: new, to: extensionFolder)
            } else {
                _ = try files.replaceItemAt(extensionFolder, withItemAt: new)
            }
            return isFirst ? .first : .updated(from: old)
        } catch {
            return .failed
        }
    }

    private static func version(of folder: URL) -> String {
        guard let data = try? Data(contentsOf: folder.appendingPathComponent("manifest.json")),
              let manifest = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return "" }
        return manifest["version"] as? String ?? ""
    }

    // MARK: - The native messaging host

    /// nil if the browser isn't there, otherwise whether it is connected now.
    private static func register(_ browser: Browser) -> Bool? {
        let folder = support.appendingPathComponent(browser.folder, isDirectory: true)
        guard files.fileExists(atPath: folder.path) else { return nil }
        let hosts = folder.appendingPathComponent("NativeMessagingHosts", isDirectory: true)
        let file = hosts.appendingPathComponent("\(hostName).json")
        let old = (try? Data(contentsOf: file)).flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }

        // Keep the IDs that register-host.sh found or was given with --fix-origin.
        var origins = (old?["allowed_origins"] as? [String] ?? []).filter(isExtensionOrigin)
        if !origins.contains(extensionOrigin) { origins.append(extensionOrigin) }
        let host: [String: Any] = [
            "name": hostName,
            "description": "NexaDownloader native messaging host for macOS",
            "path": Bundle.main.bundleURL.appendingPathComponent("Contents/MacOS/NexaDownloaderHost").path,
            "type": "stdio",
            "allowed_origins": origins,
        ]
        if let old, NSDictionary(dictionary: old).isEqual(to: host) { return true }
        do {
            try files.createDirectory(at: hosts, withIntermediateDirectories: true)
            let data = try JSONSerialization.data(withJSONObject: host, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
            try data.write(to: file, options: .atomic)
            return true
        } catch {
            return false
        }
    }

    private static func isExtensionOrigin(_ origin: String) -> Bool {
        origin.range(of: "^chrome-extension://[a-p]{32}/$", options: .regularExpression) != nil
    }

    // MARK: - What to tell the user

    private static func notices(copied: Copied, connected: [String], failed: [String]) -> [Notice] {
        var notices: [Notice] = []
        let showFolder = Notice.Action(title: "Show Folder", run: showExtensionFolder)
        switch copied {
        case .first where !connected.isEmpty:
            notices.append(Notice(id: "extension-load",
                                  text: "One step left for the Nexa button in \(connected.joined(separator: ", ")): open the browser's extensions page, turn on Developer mode, click Load unpacked and choose the extension folder.",
                                  actions: [showFolder]))
        case .updated(let old) where old.range(of: "^1\\.[0-7]$", options: .regularExpression) != nil:
            // Before 1.8 the extension didn't notice that its files had been replaced.
            notices.append(Notice(id: "extension-reload",
                                  text: "The browser extension was updated. Restart your browser to use it. Later updates do this by themselves."))
        case .failed where !connected.isEmpty:
            notices.append(Notice(id: "extension-copy", text: "The browser extension couldn't be put in place. Reopen NexaDownloader to try again."))
        default: break
        }
        if !failed.isEmpty {
            notices.append(Notice(id: "browser-connect",
                                  text: "macOS kept NexaDownloader from connecting to \(failed.joined(separator: ", ")), so the Nexa button won't work there. Allow it under Files & Folders, then reopen NexaDownloader.",
                                  actions: [.init(title: "Open Settings") {
                                      NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_FilesAndFolders")!)
                                  }]))
        }
        return notices
    }
}
