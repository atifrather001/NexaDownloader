import SwiftUI
import AppKit

struct AddDownloadView: View {
    @Environment(\.dismiss) private var dismiss
    @StateObject private var manager = DownloadManager.shared
    @State private var url = ""
    @State private var savePath = ""
    @State private var segments = 8
    @State private var isAdding = false
    @State private var errorMessage = ""

    var body: some View {
        VStack(spacing: 16) {
            Text("Add Download").font(.title2).bold()
            Divider()

            VStack(alignment: .leading, spacing: 8) {
                Text("URL").font(.caption).bold().foregroundStyle(.secondary)
                TextField("https://example.com/file.zip", text: $url)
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

            if !errorMessage.isEmpty {
                Text(errorMessage)
                    .foregroundStyle(.red)
                    .font(.caption)
            }

            HStack {
                Spacer()
                Button("Cancel") { dismiss() }
                Button("Start Download") {
                    addDownload()
                }
                .buttonStyle(.borderedProminent)
                .disabled(url.isEmpty || isAdding)
            }
        }
        .padding(24)
        .frame(width: 460)
        .onAppear {
            savePath = DownloadManager.shared.defaultDownloadsFolder.path
        }
    }

    private func addDownload() {
        guard let urlObj = URL(string: url.trimmingCharacters(in: .whitespacesAndNewlines)),
              urlObj.scheme != nil else {
            errorMessage = "Please enter a valid URL."
            return
        }
        isAdding = true
        manager.add(url: urlObj, savePath: savePath.isEmpty ? nil : savePath, segmentCount: segments) { result in
            isAdding = false
            switch result {
            case .success:
                dismiss()
            case .failure(let err):
                errorMessage = err.localizedDescription
            }
        }
    }
}
