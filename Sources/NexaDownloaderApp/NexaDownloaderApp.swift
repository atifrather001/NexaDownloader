import SwiftUI
import Combine

struct ContentView: View {
    @StateObject private var manager = DownloadManager.shared
    @State private var showingSettings = false
    @State private var showingAbout = false
    @State private var showingFormatPicker = false

    var body: some View {
        VStack(spacing: 0) {
            // Toolbar
            HStack(spacing: 0) {
                Button(action: { showingAdd = true }) {
                    Label("Add Download", systemImage: "plus.circle.fill")
                }
                .buttonStyle(.plain)
                .help("Add a new download (⌘N)")

                Divider().frame(height: 22).padding(.vertical, 4)

                Picker("Filter", selection: $manager.filter) {
                    Text("All").tag(DownloadFilter.all)
                    Text("Active").tag(DownloadFilter.active)
                    Text("Completed").tag(DownloadFilter.completed)
                    Text("Failed").tag(DownloadFilter.failed)
                }
                .pickerStyle(.segmented)
                .frame(width: 260)

                Spacer(minLength: 0)

                // Settings button — all the way to the right
                Button(action: { showingSettings = true }) {
                    Label("Settings", systemImage: "gearshape.fill")
                }
                .buttonStyle(.plain)
                .help("Settings")

                Button(action: { showingAbout = true }) {
                    Label("About", systemImage: "info.circle.fill")
                }
                .buttonStyle(.plain)
                .help("About NexaDownloader")
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            .background(Material.regular)

            Divider()

            // Download list
            DownloadListView(manager: manager)
        }
        .frame(minWidth: 900, minHeight: 600)
        .sheet(isPresented: $showingSettings) {
            SettingsView()
        }
        .sheet(isPresented: $showingAbout) {
            AboutView()
        }
        .sheet(isPresented: $showingFormatPicker) {
            if let url = manager.formatPickerURL {
                FormatPickerView(url: url)
            }
        }
        .onChange(of: manager.formatPickerURL) { newValue in
            showingFormatPicker = newValue != nil
        }
    }
}

enum DownloadFilter: String, CaseIterable, Identifiable {
    case all, active, completed, failed
    var id: String { rawValue }
}
