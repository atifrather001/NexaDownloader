import SwiftUI

// MARK: - FormatPickerView
// Pick resolution, audio and subtitles for a streaming-site URL.

struct FormatPickerView: View {
    let request: FormatRequest
    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var manager = DownloadManager.shared
    @State private var info: MediaInfo?
    @State private var error: String?
    @State private var usingMedia = false
    @State private var process: ToolProcess?
    @State private var video: FormatOption?
    @State private var audio: FormatOption?
    @State private var subtitle: FormatOption?
    @State private var startAt: Date?

    var body: some View {
        VStack(spacing: 0) {
            Text("Choose Format").font(.title2).bold()
                .padding(.top, 16)
            Text((usingMedia ? request.title : nil) ?? info?.title ?? request.url.absoluteString)
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .truncationMode(.middle)
                .padding(.horizontal)
                .padding(.bottom, 8)
            Divider()

            if let info {
                List {
                    if !info.video.isEmpty {
                        section("Video resolution (highest → lowest)", info.video, $video, none: "No video (audio only)")
                    }
                    if !info.audio.isEmpty && video?.includesAudio != true {
                        section("Audio", info.audio, $audio, none: video == nil ? nil : "No audio")
                    }
                    if !info.subtitles.isEmpty {
                        section("Subtitles (SRT)", info.subtitles, $subtitle, none: "No subtitles")
                    }
                }
                .listStyle(.inset(alternatesRowBackgrounds: true))
            } else if let error {
                VStack(spacing: 8) {
                    Image(systemName: "exclamationmark.triangle").foregroundStyle(.orange)
                    Text(error).font(.callout).foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                        .textSelection(.enabled)
                    Button("Try Again") { loadFormats() }
                }
                .padding()
                .frame(maxHeight: .infinity)
            } else {
                ProgressView("Loading formats…")
                    .frame(maxHeight: .infinity)
            }

            Divider()
            StartTimeControl(startAt: $startAt)
                .padding([.horizontal, .top])
            HStack {
                if let list = Playlists.listURL(for: request.url) {
                    Button("Whole Playlist…") {
                        manager.sheet = .playlist(PlaylistRequest(url: list, folder: request.folder, startAt: startAt))
                    }
                }
                Spacer()
                Button("Cancel") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button(startAt == nil ? "Download" : "Schedule") { startDownload() }
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut(.defaultAction)
                    .disabled(info == nil || (video == nil && audio == nil))
            }
            .padding()
        }
        .frame(width: 520, height: 620)
        .onAppear {
            startAt = request.startAt
            loadFormats()
        }
        .onDisappear { process?.stop() }
    }

    private func section(_ title: String, _ options: [FormatOption], _ selection: Binding<FormatOption?>,
                         none: String?) -> some View {
        Section {
            if let none {
                FormatRow(label: none, isSelected: selection.wrappedValue == nil) { selection.wrappedValue = nil }
            }
            ForEach(options) { option in
                FormatRow(label: option.label, note: option.note, filesize: option.filesize,
                          isSelected: selection.wrappedValue == option) { selection.wrappedValue = option }
            }
        } header: {
            Text(title).font(.headline)
        }
    }

    private func loadFormats() {
        error = nil
        info = nil
        usingMedia = false
        load(request.url, referrer: request.referrer)
    }

    private func load(_ url: URL, referrer: String?) {
        process = YtDlp.loadInfo(for: url, referrer: referrer) { result in
            switch result {
            case .success(let loaded):
                video = loaded.video.first
                audio = loaded.audio.first
                info = loaded
            case .failure(let failure):
                if let media = request.media, !usingMedia {
                    usingMedia = true
                    return load(media, referrer: request.url.absoluteString)
                }
                error = failure.localizedDescription
            }
        }
    }

    private func startDownload() {
        guard let info else { return }
        manager.add(url: usingMedia ? request.media! : request.url, folder: request.folder,
                    job: YtDlpJob(info: info, video: video, audio: audio, subtitle: subtitle,
                                  referrer: usingMedia ? request.url.absoluteString : request.referrer,
                                  fixedTitle: usingMedia ? request.title : nil),
                    startAt: startAt)
        dismiss()
    }
}

struct FormatRow: View {
    let label: String
    var note = ""
    var filesize: Int64?
    let isSelected: Bool
    let onTap: () -> Void

    var body: some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(label).font(.body)
                if !note.isEmpty {
                    Text(note).font(.caption2).foregroundStyle(.secondary).lineLimit(1)
                }
            }
            Spacer()
            if let filesize {
                Text(ByteCountFormatter.string(fromByteCount: filesize, countStyle: .file))
                    .font(.caption2).foregroundStyle(.secondary)
            }
            Image(systemName: isSelected ? "largecircle.fill.circle" : "circle")
                .foregroundStyle(isSelected ? Color.accentColor : .secondary)
        }
        .contentShape(Rectangle())
        .onTapGesture(perform: onTap)
    }
}
