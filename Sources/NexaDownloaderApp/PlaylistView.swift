import SwiftUI

/// Choose which videos of a playlist or channel to download, and in what quality.
struct PlaylistView: View {
    let request: PlaylistRequest
    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var manager = DownloadManager.shared
    @AppStorage("playlistQuality") private var quality = PlaylistQuality.p1080
    @State private var info: PlaylistInfo?
    @State private var error: String?
    @State private var process: ToolProcess?
    @State private var section: String?
    @State private var chosen: Set<String> = []
    @State private var startAt: Date?

    private var visible: [PlaylistEntry] { info?.entries(in: section) ?? [] }

    var body: some View {
        VStack(spacing: 0) {
            Text(info?.isChannel == true ? "Download Channel" : "Download Playlist").font(.title2).bold()
                .padding(.top, 16)
            Text(info?.title ?? request.url.absoluteString)
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .truncationMode(.middle)
                .padding(.horizontal)
                .padding(.bottom, 8)
            Divider()

            if let info {
                selectionBar(info)
                List(visible) { entry in row(entry) }
                    .listStyle(.inset(alternatesRowBackgrounds: true))
                Divider()
                options(info)
            } else if let error {
                VStack(spacing: 8) {
                    Image(systemName: "exclamationmark.triangle").foregroundStyle(.orange)
                    Text(error).font(.callout).foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                        .textSelection(.enabled)
                    Button("Try Again") { load() }
                }
                .padding()
                .frame(maxHeight: .infinity)
            } else {
                VStack(spacing: 8) {
                    ProgressView("Reading the list of videos…")
                    Text("A large channel can take a minute or two.").font(.caption).foregroundStyle(.secondary)
                }
                .frame(maxHeight: .infinity)
            }

            Divider()
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button(buttonTitle) { startDownload() }
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut(.defaultAction)
                    .disabled(chosen.isEmpty)
            }
            .padding()
        }
        .frame(width: 600, height: 700)
        .onAppear {
            startAt = request.startAt
            load()
        }
        .onDisappear { process?.stop() }
    }

    private var buttonTitle: String {
        let action = startAt == nil ? "Download" : "Schedule"
        return chosen.isEmpty ? action : "\(action) \(chosen.count) Video\(chosen.count == 1 ? "" : "s")"
    }

    private func selectionBar(_ info: PlaylistInfo) -> some View {
        HStack {
            Text("\(chosen.count) of \(info.entries.count) selected")
                .font(.callout).monospacedDigit()
            if info.skipped > 0 {
                Text("· \(info.skipped) unavailable").font(.callout).foregroundStyle(.secondary)
                    .help("Private, deleted and live videos can't be downloaded.")
            }
            Spacer()
            if info.sections.count > 1 {
                Picker("Show", selection: $section) {
                    Text("Everything").tag(String?.none)
                    ForEach(info.sections, id: \.self) { Text($0).tag(String?.some($0)) }
                }
                .fixedSize()
                // What is shown is what gets downloaded.
                .onChange(of: section) { chosen = Set(visible.map(\.id)) }
            }
            Button("Select All") { chosen = Set(visible.map(\.id)) }
            Button("Select None") { chosen = [] }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
    }

    private func row(_ entry: PlaylistEntry) -> some View {
        Toggle(isOn: Binding(get: { chosen.contains(entry.id) },
                             set: { if $0 { chosen.insert(entry.id) } else { chosen.remove(entry.id) } })) {
            HStack {
                Text(entry.title).lineLimit(1).truncationMode(.tail).help(entry.title)
                Spacer()
                if let duration = entry.duration {
                    Text(Duration.seconds(duration).formatted(.time(pattern: duration >= 3600 ? .hourMinuteSecond : .minuteSecond)))
                        .font(.caption).foregroundStyle(.secondary).monospacedDigit()
                }
            }
        }
        .toggleStyle(.checkbox)
    }

    private func options(_ info: PlaylistInfo) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Picker("Quality", selection: $quality) {
                    ForEach(PlaylistQuality.allCases) { Text($0.label).tag($0) }
                }
                .fixedSize()
                Spacer()
                Text("Saved in “\(sanitizedFilename(info.title))” in \(request.folder.lastPathComponent)")
                    .font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
            }
            StartTimeControl(startAt: $startAt)
            Text(Playlists.pace)
                .font(.caption).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            if let warning = Playlists.accountWarning {
                Label(warning, systemImage: "exclamationmark.triangle.fill")
                    .font(.caption).foregroundStyle(.orange)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
    }

    private func load() {
        error = nil
        process = Playlists.load(request.url) { result in
            switch result {
            case .success(let loaded):
                info = loaded
                chosen = Set(loaded.entries.map(\.id))
            case .failure(let failure):
                error = failure.localizedDescription
            }
        }
    }

    private func startDownload() {
        guard let info else { return }
        manager.add(info, entries: info.entries.filter { chosen.contains($0.id) }, quality: quality,
                    folder: request.folder, startAt: startAt)
        dismiss()
    }
}
