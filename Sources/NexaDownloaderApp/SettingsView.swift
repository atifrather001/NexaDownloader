import SwiftUI
import AppKit

struct SettingsView: View {
    @Environment(\.dismiss) private var dismiss
    @StateObject private var manager = DownloadManager.shared
    @State private var maxConnections = 8
    @State private var defaultFolder = ""
    @State private var useYtDlp = false
    @State private var ytDlpPath = ""
    @State private var youTubeBrowser: CookieBrowser?
    @State private var maxSpeed = "" // KB/s, empty = unlimited

    var body: some View {
        VStack(spacing: 20) {
            Text("Settings").font(.title2).bold()
            Divider()

            VStack(alignment: .leading, spacing: 12) {
                settingsSection(title: "Downloads") {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            Text("Default connections").font(.caption).foregroundStyle(.secondary)
                            Spacer()
                            Stepper(value: $maxConnections, in: 1...32) {
                                Text("\(maxConnections)")
                            }
                            .frame(width: 120)
                        }
                        Text("Default number of parallel segments per download.")
                            .font(.caption2).foregroundStyle(.secondary)

                        HStack {
                            Text("Max speed").font(.caption).foregroundStyle(.secondary)
                            Spacer()
                            TextField("KB/s (empty = unlimited)", text: $maxSpeed)
                                .textFieldStyle(.roundedBorder)
                                .frame(width: 160)
                        }
                        Text("Leave blank for no speed limit.")
                            .font(.caption2).foregroundStyle(.secondary)
                    }
                }

                settingsSection(title: "Save Location") {
                    HStack {
                        TextField("/Users/you/Downloads", text: $defaultFolder)
                            .textFieldStyle(.roundedBorder)
                        Button("Choose…") {
                            let panel = NSOpenPanel()
                            panel.canChooseFiles = false
                            panel.canChooseDirectories = true
                            if panel.runModal() == .OK {
                                defaultFolder = panel.url?.path ?? ""
                            }
                        }
                    }
                    Text("Downloads are saved here by default.")
                        .font(.caption2).foregroundStyle(.secondary)
                }

                settingsSection(title: "YouTube & Sites (yt-dlp)") {
                    Toggle("Use yt-dlp for streaming sites", isOn: $useYtDlp)
                    HStack {
                        TextField("/opt/homebrew/bin/yt-dlp", text: $ytDlpPath)
                            .textFieldStyle(.roundedBorder)
                        Button("Choose…") {
                            let panel = NSOpenPanel()
                            panel.canChooseFiles = true
                            panel.canChooseDirectories = false
                            if panel.runModal() == .OK {
                                ytDlpPath = panel.url?.path ?? ""
                            }
                        }
                    }
                    .disabled(!useYtDlp)
                    Text("When enabled, NexaDownloader uses yt-dlp to download from YouTube and other streaming sites, and asks which quality you want.")
                        .font(.caption2).foregroundStyle(.secondary)

                    Picker("YouTube sign-in", selection: $youTubeBrowser) {
                        Text("Off").tag(CookieBrowser?.none)
                        ForEach(CookieBrowser.installed) { Text("From \($0.name)").tag(CookieBrowser?.some($0)) }
                    }
                    .disabled(!useYtDlp)
                    Text("Reads that browser's cookies so YouTube downloads use the account signed in there. YouTube can suspend accounts used this way, so a spare account is safer. macOS may ask for your password.")
                        .font(.caption2).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            HStack {
                Spacer()
                Button("Cancel") { dismiss() }
                Button("Save") {
                    saveSettings()
                    dismiss()
                }
                .buttonStyle(.borderedProminent)
            }
        }
        .padding(24)
        .frame(width: 620)
        .fixedSize(horizontal: false, vertical: true)
        .onAppear {
            maxConnections = manager.defaultSegmentCount
            defaultFolder = manager.defaultDownloadsFolder.path
            useYtDlp = manager.useYtDlp
            ytDlpPath = manager.ytDlpPath
            youTubeBrowser = Preferences.shared.youTubeBrowser
            maxSpeed = manager.maxSpeedKBps == nil ? "" : "\(manager.maxSpeedKBps!)"
        }
    }

    @ViewBuilder
    func settingsSection<Content: View>(title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title).font(.headline)
            content()
        }
    }

    private func saveSettings() {
        manager.defaultSegmentCount = maxConnections
        manager.defaultDownloadsFolder = URL(fileURLWithPath: defaultFolder.isEmpty ? FileManager.default.homeDirectoryForCurrentUser.path : defaultFolder)
        manager.useYtDlp = useYtDlp
        manager.ytDlpPath = ytDlpPath
        Preferences.shared.youTubeBrowser = youTubeBrowser
        manager.maxSpeedKBps = maxSpeed.isEmpty ? nil : Int(maxSpeed)
    }
}

struct AboutView: View {
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(spacing: 18) {
            aboutIcon
                .frame(width: 168, height: 168)

            Text("NexaDownloader").font(.largeTitle).bold()
            Text("Version \(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "dev")").font(.subheadline).foregroundStyle(.secondary)
            Divider()
            Text("An original macOS download manager for Intel and Apple Silicon Macs.")
                .multilineTextAlignment(.center)
            Text("Features segmented multi-connection downloads, pause/resume, browser integration, and yt-dlp support for streaming sites.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
            Divider()
            Text("© 2026 NexaDownloader. Built from scratch — not affiliated with Internet Download Manager.")
                .font(.caption2)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)

            Button("Close") { dismiss() }
                .buttonStyle(.borderedProminent)
        }
        .padding(32)
        .frame(width: 460, height: 520)
    }

    @ViewBuilder
    private var aboutIcon: some View {
        if let image = AboutView.loadLogo() {
            Image(nsImage: image)
                .resizable()
                .interpolation(.high)
                .aspectRatio(contentMode: .fit)
                .shadow(color: .black.opacity(0.25), radius: 10, y: 4)
        } else {
            Image(systemName: "arrow.down.circle.fill")
                .resizable()
                .scaledToFit()
                .foregroundStyle(.blue, .teal)
        }
    }

    /// Loads the bundled 3D logo (Contents/Resources/AboutLogo.png in the
    /// assembled .app, or SwiftPM's resource bundle when run from Xcode).
    private static func loadLogo() -> NSImage? {
        if let url = Bundle.main.url(forResource: "AboutLogo", withExtension: "png"),
           let image = NSImage(contentsOf: url) {
            return image
        }
        #if SWIFT_PACKAGE
        if let url = Bundle.module.url(forResource: "AboutLogo", withExtension: "png"),
           let image = NSImage(contentsOf: url) {
            return image
        }
        #endif
        return nil
    }
}
