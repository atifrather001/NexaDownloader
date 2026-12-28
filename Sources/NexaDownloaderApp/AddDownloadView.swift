import SwiftUI
import AppKit

struct AddDownloadView: View {
    @Environment(\.dismiss) private var dismiss
    @StateObject private var manager = DownloadManager.shared
    @State private var url = ""
    @State private var savePath = ""
    @State private var segments = 8
    @State private var startAt: Date?
    @State private var errorMessage = ""

    var body: some View {
        VStack(spacing: 16) {
            Text("Add Download").font(.title2).bold()
            Divider()

            VStack(alignment: .leading, spacing: 8) {
                Text("URL").font(.caption).bold().foregroundStyle(.secondary)
                TextField("A file, video, YouTube playlist or channel", text: $url)
                    .textFieldStyle(.roundedBorder)
                    .autocorrectionDisabled()
            }

            VStack(alignment: .leading, spacing: 8) {
                Text("Save to").font(.caption).bold().foregroundStyle(.secondary)
                HStack {
                    TextField("/Users/you/Downloads", text: $savePath)
                        .textFieldStyle(.roundedBorder)
                    Button("Choose…") {
                        let panel = NSOpenPanel()
                        panel.canChooseFiles = false
                        panel.canChooseDirectories = true
                        panel.allowsMultipleSelection = false
                        if panel.runModal() == .OK {
                            savePath = panel.url?.path ?? ""
                        }
                    }
                }
            }

            VStack(alignment: .leading, spacing: 8) {
                Text("Connections (segments)").font(.caption).bold().foregroundStyle(.secondary)
                Stepper(value: $segments, in: 1...32) {
                    Text("\(segments) connection\(segments == 1 ? "" : "s")")
                }
            }

            StartTimeControl(startAt: $startAt)

            if !errorMessage.isEmpty {
                Text(errorMessage)
                    .foregroundStyle(.red)
                    .font(.caption)
            }

            HStack {
                Spacer()
                Button("Cancel") { dismiss() }
                Button(startAt == nil ? "Start Download" : "Schedule Download") {
                    addDownload()
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
                .disabled(url.isEmpty)
            }
        }
        .padding(24)
        .frame(width: 460)
        .onAppear {
            savePath = manager.defaultDownloadsFolder.path
            segments = manager.defaultSegmentCount
        }
    }

    private func addDownload() {
        guard let link = DownloadManager.webURL(from: url) else {
            errorMessage = "Please enter a valid web address, starting with https:// or http://."
            return
        }
        let path = (savePath as NSString).expandingTildeInPath
        let folder = path.isEmpty ? manager.defaultDownloadsFolder : URL(fileURLWithPath: path, isDirectory: true)
        manager.sheet = nil // replaced by the format picker if this is a video page
        manager.add(url: link, folder: folder, segmentCount: segments, startAt: startAt)
    }
}
