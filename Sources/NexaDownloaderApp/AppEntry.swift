import SwiftUI
import AppKit

@main
enum Main {
    static func main() {
        let arguments = CommandLine.arguments
        if arguments.count == 3, arguments[1] == "--formats" { FormatsCommand.run(arguments[2]) }
        if arguments.count == 3, arguments[1] == "--playlist" { PlaylistCommand.run(arguments[2]) }
        NexaDownloaderApp.main()
    }
}

struct NexaDownloaderApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) var appDelegate
    @Environment(\.openWindow) private var openWindow

    /// Opens a sheet from the menu bar, also when the window is closed.
    private func show(_ sheet: ActiveSheet) {
        openWindow(id: "main")
        DownloadManager.shared.sheet = sheet
    }

    var body: some Scene {
        // A single window: with WindowGroup, every link from the browser could open another one.
        Window("NexaDownloader", id: "main") {
            ContentView()
        }
        .defaultSize(width: 1200, height: 700)
        .commands {
            CommandGroup(replacing: .appInfo) {
                Button("About NexaDownloader") { show(.about) }
                Button("Check for Updates…") {
                    openWindow(id: "main")
                    Updater.shared.checkInAbout()
                }
            }
            CommandGroup(replacing: .appSettings) {
                Button("Settings…") { show(.settings) }
                    .keyboardShortcut(",", modifiers: [.command])
            }
            CommandGroup(replacing: .newItem) { }
            CommandMenu("Download") {
                Button("Add Download…") { DownloadManager.shared.sheet = .add }
                    .keyboardShortcut("n", modifiers: [.command])
                Divider()
                Button("Pause All") { DownloadManager.shared.pauseAll() }
                Button("Resume All") { DownloadManager.shared.resumeAll() }
                Button("Clear Completed") { DownloadManager.shared.clearCompleted() }
                Divider()
                Button("Show Logs") {
                    openWindow(id: "main")
                    DownloadManager.shared.filter = .logs
                }
                .keyboardShortcut("l", modifiers: [.command])
            }
        }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        DownloadManager.shared.start()
        SafariBridge.shared.start()
        // Let the app quit while a sheet such as the format picker is open.
        NotificationCenter.default.addObserver(forName: NSWindow.willBeginSheetNotification, object: nil, queue: .main) { note in
            let window = note.object as? NSWindow
            DispatchQueue.main.async { window?.sheets.forEach { $0.preventsApplicationTerminationWhenModal = false } }
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        DownloadManager.shared.shutdown()
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        return false
    }

    func application(_ application: NSApplication, open urls: [URL]) {
        for url in urls where url.scheme == "nexadownload" {
            DownloadManager.shared.addFromNexaURL(url)
        }
        // Downloads started from the menu in the browser stay in the background.
        guard DownloadManager.shared.sheet != nil else { return }
        // Bring the window back if it was closed or minimized.
        if let window = application.windows.first(where: { $0.identifier?.rawValue.hasPrefix("main") == true }) {
            window.makeKeyAndOrderFront(nil)
        }
        application.activate(ignoringOtherApps: true)
    }
}
