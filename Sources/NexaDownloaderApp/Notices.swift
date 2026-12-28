// Notices.swift
// Messages above the download list for things the user should know or do, such
// as a playlist that stopped or a step that is left after an update.

import AppKit
import SwiftUI

struct Notice: Identifiable {
    struct Action {
        let title: String
        let run: () -> Void
    }
    /// A newer notice about the same thing replaces the older one.
    let id: String
    let text: String
    var actions: [Action] = []
}

struct NoticesView: View {
    @ObservedObject var manager: DownloadManager

    var body: some View {
        ForEach(manager.notices) { notice in
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Image(systemName: "exclamationmark.circle.fill").foregroundStyle(.orange)
                Text(notice.text).font(.callout).textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                ForEach(notice.actions, id: \.title) { action in
                    Button(action.title, action: action.run)
                }
                Button { manager.dismissNotice(notice.id) } label: { Image(systemName: "xmark") }
                    .buttonStyle(.plain)
                    .help("Dismiss")
                    .accessibilityLabel("Dismiss")
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
            .background(Color.orange.opacity(0.12))
            Divider()
        }
    }
}

/// What can be left to do by hand after an update.
enum UpdateSteps {
    private static let notes = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("NexaDownloader/update-notes.txt")

    static func show(in manager: DownloadManager) {
        // Left by install-release.sh: one note per line, as "kind|detail".
        if let text = try? String(contentsOf: notes, encoding: .utf8) {
            try? FileManager.default.removeItem(at: notes)
            for line in text.split(separator: "\n") {
                let parts = line.split(separator: "|", maxSplits: 1).map(String.init)
                guard parts.count == 2 else { continue }
                switch parts[0] {
                case "extension-reload":
                    manager.show(Notice(id: "extension-reload", text: "The browser extension was updated to \(parts[1]). Restart Chrome to use it, or click the round arrow on NexaDownloader's card at chrome://extensions. Later updates do this by themselves."))
                case "extension-skipped":
                    manager.show(Notice(id: "extension-skipped", text: "The browser extension was not updated: \(parts[1])"))
                default: break
                }
            }
        }
        // Looking into the folder also makes macOS list the app under Files & Folders again.
        guard let browser = Preferences.shared.youTubeBrowser, browser.isBlocked else { return }
        manager.show(Notice(id: "browser-access",
                            text: "macOS is keeping NexaDownloader from your \(browser.name) sign-in, so YouTube downloads can fail. This happens after an update. Turn on \(browser.name) under NexaDownloader in Files & Folders, then reopen NexaDownloader.",
                            actions: [
                                .init(title: "Open Settings") {
                                    NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_FilesAndFolders")!)
                                },
                                .init(title: "Reopen", run: reopen),
                            ]))
    }

    private static func reopen() {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/sh")
        process.arguments = ["-c", "while kill -0 \"$1\" 2>/dev/null; do /bin/sleep 0.2; done; /usr/bin/open \"$2\"", "sh",
                             String(ProcessInfo.processInfo.processIdentifier), Bundle.main.bundlePath]
        guard (try? process.run()) != nil else { return }
        NSApp.terminate(nil)
    }
}
