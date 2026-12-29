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
    @State private var missedSchedule = Schedule.Missed.start
    @State private var keepAwake = true
    @State private var plexDirectPlay = false
    @State private var boostVolume = false
    @State private var volumeGain = 3.0
    @State private var maxSpeed = "" // KB/s, empty = unlimited

    var body: some View {
        VStack(spacing: 20) {
            Text("Settings").font(.title2).bold()
            Divider()

            // Scrolls on small screens, so that Save stays within reach.
            ScrollView { VStack(alignment: .leading, spacing: 12) {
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

                settingsSection(title: "Finished Videos") {
                    Toggle("Make videos direct play in Plex", isOn: $plexDirectPlay)
                    HStack {
                        Toggle("Raise the volume", isOn: $boostVolume)
                        Spacer()
                        Stepper(value: $volumeGain, in: VideoOptions.gainRange, step: 0.5) {
                            Text(VideoOptions.gainText(volumeGain)).monospacedDigit()
                        }
                        .disabled(!boostVolume)
                    }
                    Text("Done after each download, and only as far as needed. Videos ready for Plex get “[Plex]” in their name. HDR and Dolby Vision pictures are never converted.")
                        .font(.caption2).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    if plexDirectPlay || boostVolume, Tools.find("ffmpeg") == nil || Tools.find("ffprobe") == nil {
                        Text("This needs ffmpeg. In Terminal, run: brew install ffmpeg")
                            .font(.caption2).foregroundStyle(.orange).textSelection(.enabled)
                    }
                }

                settingsSection(title: "Scheduled Downloads") {
                    Picker("If a start time is missed", selection: $missedSchedule) {
                        ForEach(Schedule.Missed.allCases) { Text($0.label).tag($0) }
                    }
                    Toggle("Keep the Mac awake until scheduled downloads start", isOn: $keepAwake)
                    Text("They can only start while NexaDownloader is open and the Mac is awake. A closed laptop lid still puts it to sleep.")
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
            }.padding(.trailing, 4) }
            .frame(height: min(710, (NSScreen.main?.visibleFrame.height ?? 900) - 270))

            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Updates").font(.headline)
                    Text("Version \(Updater.currentVersion)").font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                UpdateControl()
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
            missedSchedule = Preferences.shared.missedSchedule
            keepAwake = Preferences.shared.keepAwakeForSchedule
            plexDirectPlay = Preferences.shared.plexDirectPlay
            boostVolume = Preferences.shared.boostVolume
            volumeGain = Preferences.shared.volumeGain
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
        Preferences.shared.missedSchedule = missedSchedule
        Preferences.shared.keepAwakeForSchedule = keepAwake
        Preferences.shared.plexDirectPlay = plexDirectPlay
        Preferences.shared.boostVolume = boostVolume
        Preferences.shared.volumeGain = volumeGain
        manager.maxSpeedKBps = maxSpeed.isEmpty ? nil : Int(maxSpeed)
    }
}
