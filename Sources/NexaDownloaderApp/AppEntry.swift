import SwiftUI
import AppKit
import Combine

@main
struct NexaDownloaderApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) var appDelegate
    @StateObject private var addCoordinator = AddDownloadSheetCoordinator.shared

    var body: some Scene {
        WindowGroup {
            ContentView()
                .frame(minWidth: 900, idealWidth: 1100, minHeight: 600, idealHeight: 700)
                .sheet(isPresented: $addCoordinator.isPresenting) {
                    AddDownloadView()
                }
        }
        .windowStyle(.titleBar)
        .commands {
            CommandGroup(replacing: .newItem) { }
            CommandMenu("Download") {
                Button("Add Download…") {
                    AppDelegate.shared.showAddDownload()
                }
                .keyboardShortcut("n", modifiers: [.command])
                Divider()
                Button("Pause All") {
                    DownloadManager.shared.pauseAll()
                }
                Button("Resume All") {
                    DownloadManager.shared.resumeAll()
                }
            }
        }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    static let shared = AppDelegate()

    func applicationDidFinishLaunching(_ notification: Notification) {
        // Ensure only one window and keep the dock icon
        if let window = NSApplication.shared.windows.first {
            window.title = "NexaDownloader"
            window.setContentSize(NSSize(width: 1100, height: 700))
            window.center()
        }
        DownloadManager.shared.start()
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        return false
    }

    func application(_ application: NSApplication, open urls: [URL]) {
        for url in urls where url.scheme == "nexadownload" {
            DownloadManager.shared.addFromNexaURL(url)
            NSApplication.shared.activate(ignoringOtherApps: true)
        }
    }

    func showAddDownload() {
        DispatchQueue.main.async {
            AddDownloadSheetCoordinator.shared.present()
        }
    }
}

// Simple shared coordinator so the menu bar / app delegate can trigger the add sheet.
final class AddDownloadSheetCoordinator: ObservableObject {
    static let shared = AddDownloadSheetCoordinator()
    @Published var isPresenting = false

    func present() {
        isPresenting = true
    }
}
