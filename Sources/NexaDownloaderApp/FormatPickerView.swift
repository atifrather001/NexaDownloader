import SwiftUI

// MARK: - FormatPickerView
// Mac-side floating window: pick resolution, audio, subtitles for a streaming URL.

struct FormatPickerView: View {
    let url: URL
    @Environment(\.dismiss) private var dismiss
    @StateObject private var manager = DownloadManager.shared
    @State private var formats: [FormatOption] = []
    @State private var isLoading = true
    @State private var error: String?
    @State private var selectedVideo: FormatOption?
    @State private var selectedAudio: FormatOption?
    @State private var selectedSubtitle: FormatOption?
    @State private var isDownloading = false

    var body: some View {
        VStack(spacing: 0) {
            Text("Choose Format").font(.title2).bold()
                .padding(.top, 16)
            Text(url.host ?? url.absoluteString)
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .truncationMode(.middle)
            Divider()

            if isLoading {
                ProgressView("Loading formats…")
                    .frame(maxHeight: .infinity)
            } else if let error = error {
                VStack(spacing: 8) {
                    Image(systemName: "exclamationmark.triangle").foregroundStyle(.orange)
                    Text(error).font(.caption).foregroundStyle(.secondary).multilineTextAlignment(.center)
                    Button("Try again") { loadFormats() }
                }
                .padding()
                .frame(maxHeight: .infinity)
            } else {
                List {
                    videoSection
                    audioSection
                    subtitleSection
                }
                .listStyle(.inset(alternatesRowBackgrounds: true))

                Divider()
                HStack {
                    Spacer()
                    Button("Cancel") { dismiss() }
                    Button("Download") {
                        startDownload()
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(isDownloading || formats.isEmpty)
                }
                .padding()
            }
        }
        .frame(width: 520, height: 620)
        .onAppear { loadFormats() }
        .onDisappear {
            manager.formatPickerURL = nil
        }
    }

    @ViewBuilder
    var videoSection: some View {
        Section {
            ForEach(videoFormats) { fmt in
                FormatRow(fmt: fmt, isSelected: selectedVideo?.id == fmt.id) {
                    selectedVideo = fmt
                }
            }
        } header: {
            Text("Video resolution (highest → lowest)").font(.headline)
        }
    }

    @ViewBuilder
    var audioSection: some View {
        Section {
            ForEach(audioFormats) { fmt in
                FormatRow(fmt: fmt, isSelected: selectedAudio?.id == fmt.id) {
                    selectedAudio = fmt
                }
            }
        } header: {
            Text("Audio").font(.headline)
        }
    }

    @ViewBuilder
    var subtitleSection: some View {
        Section {
            ForEach(subtitleFormats) { fmt in
                FormatRow(fmt: fmt, isSelected: selectedSubtitle?.id == fmt.id) {
                    selectedSubtitle = fmt
                }
            }
        } header: {
            Text("Subtitles (SRT)").font(.headline)
        }
    }

    var videoFormats: [FormatOption] { formats.filter { $0.kind == .video } }
    var audioFormats: [FormatOption] { formats.filter { $0.kind == .audio } }
    var subtitleFormats: [FormatOption] { formats.filter { $0.kind == .subtitle } }

    private func loadFormats() {
        manager.listFormats(for: url, ytDlpPath: manager.ytDlpPath) { result in
            DispatchQueue.main.async {
                isLoading = false
                switch result {
                case .success(let fmt):
                    self.formats = fmt
                    // auto-select best video + best audio
                    self.selectedVideo = videoFormats.first
                    self.selectedAudio = audioFormats.first
                    self.selectedSubtitle = subtitleFormats.first
                case .failure(let err):
                    self.error = err.localizedDescription
                }
            }
        }
    }

    private func startDownload() {
        isDownloading = true
        var formatId = "bestvideo+bestaudio/best"
        if let v = selectedVideo, let a = selectedAudio {
            formatId = "\(v.id)+\(a.id)/best"
        } else if let v = selectedVideo {
            formatId = v.id
        } else if let a = selectedAudio {
            formatId = a.id
        }
        let subLangs: [String]
        if let s = selectedSubtitle {
            // extract lang from id "sub:en"
            subLangs = String(s.id.dropFirst(4)).components(separatedBy: ",")
        } else {
            subLangs = ["en"]
        }

        let folder = manager.defaultDownloadsFolder
        manager.downloadWithYtDlp(
            url: url, formatId: formatId,
            subtitles: selectedSubtitle != nil,
            subtitleLangs: subLangs,
            outputFolder: folder
        ) { result in
            DispatchQueue.main.async {
                isDownloading = false
                switch result {
                case .success(let folderURL):
                    // yt-dlp has finished writing the file to folderURL by now.
                    let item = DownloadItem(url: self.url)
                    item.suggestedFilename = self.url.lastPathComponent.isEmpty ? "video" : self.url.lastPathComponent
                    item.destinationURL = folderURL
                    item.totalBytes = -1
                    item.downloadedBytes = 0
                    item.status = .completed
                    self.manager.items.append(item)
                    self.manager.saveDownloads()
                    self.dismiss()
                case .failure(let err):
                    self.error = err.localizedDescription
                    self.isDownloading = false
                }
            }
        }
    }
}

struct FormatRow: View {
    let fmt: FormatOption
    let isSelected: Bool
    let onTap: () -> Void

    var body: some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(fmt.label).font(.body)
                if let note = fmt.note, !note.isEmpty {
                    Text(note).font(.caption2).foregroundStyle(.secondary).lineLimit(1)
                }
            }
            Spacer()
            if let size = fmt.filesize {
                Text(ByteCountFormatter.string(fromByteCount: size, countStyle: .file))
                    .font(.caption2).foregroundStyle(.secondary)
            }
            Image(systemName: isSelected ? "largecircle.fill.circle" : "circle")
                .foregroundStyle(isSelected ? Color.accentColor : .secondary)
        }
        .contentShape(Rectangle())
        .onTapGesture(perform: onTap)
    }
}
