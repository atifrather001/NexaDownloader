import SwiftUI
import AppKit

struct DownloadListView: View {
    @ObservedObject var manager: DownloadManager

    var body: some View {
        List {
            ForEach(manager.filteredItems) { item in
                DownloadRowView(item: item, manager: manager)
            }
        }
        .listStyle(.inset(alternatesRowBackgrounds: true))
        .overlay {
            if manager.filteredItems.isEmpty {
                VStack(spacing: 12) {
                    Image(systemName: "arrow.down.circle")
                        .font(.system(size: 56))
                        .foregroundStyle(.secondary)
                    Text(manager.items.isEmpty ? "No downloads yet."
                                                   : "No downloads match the current filter.")
                        .foregroundStyle(.secondary)
                    if manager.items.isEmpty {
                        Text("Use the + button or send a link from your browser.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            }
        }
    }
}

struct DownloadRowView: View {
    @ObservedObject var item: DownloadItem
    @ObservedObject var manager: DownloadManager

    private var mainAction: String {
        item.isPausable ? "Pause" : item.isScheduled ? "Start Now" : item.isCancelled ? "Start Again" : "Resume"
    }

    private var source: String {
        if let playlist = item.playlist { return "\(playlist.title) · \(playlist.position) of \(playlist.count)" }
        return item.url.lastPathComponent.isEmpty ? item.url.absoluteString : item.url.lastPathComponent
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .top, spacing: 12) {
                // Icon
                Image(systemName: item.iconName)
                    .font(.system(size: 34))
                    .foregroundStyle(item.statusColor)
                    .frame(width: 44)

                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text(item.displayName)
                            .font(.headline)
                            .lineLimit(2)
                        Spacer()
                        Text(item.statusLabel)
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(item.statusColor.opacity(0.12), in: Capsule())
                    }
                    Text(source)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    if item.isComplete, let note = item.note {
                        Text(note)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(2)
                            .textSelection(.enabled)
                    }
                }

                VStack(alignment: .trailing, spacing: 4) {
                    Text(item.formattedSize)
                        .font(.subheadline)
                        .monospacedDigit()
                    if item.status == .downloading {
                        Text(item.formattedSpeed)
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .monospacedDigit()
                    }
                }
            }

            // Progress bar
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    RoundedRectangle(cornerRadius: 4)
                        .fill(Color.gray.opacity(0.25))
                        .frame(height: 8)
                    RoundedRectangle(cornerRadius: 4)
                        .fill(item.statusColor)
                        .frame(width: CGFloat(item.progress) * geo.size.width, height: 8)
                }
            }
            .frame(height: 8)

            // Controls
            HStack(spacing: 8) {
                Button(mainAction) {
                    item.isPausable ? manager.pause(item) : manager.resume(item)
                }
                .buttonStyle(.bordered)
                .disabled(!item.isPausable && !item.canResume)

                Button("Cancel") {
                    manager.cancel(item)
                }
                .buttonStyle(.bordered)
                .help(item.convertingFile == nil ? "Stop, and delete what was downloaded" : "Skip the conversion. The downloaded file is kept.")
                .disabled(!item.isControllable)

                if item.isScheduled {
                    Button("Change Time…") { manager.sheet = .schedule(item) }
                        .buttonStyle(.bordered)
                }

                Button("Open in Finder") {
                    manager.revealInFinder(item)
                }
                .buttonStyle(.bordered)
                .disabled(!item.isComplete)

                Spacer()

                if item.isComplete {
                    Button("Open") {
                        manager.openFile(item)
                    }
                    .buttonStyle(.borderedProminent)
                }
            }
        }
        .padding(.vertical, 4)
        .contextMenu {
            Button(mainAction) {
                item.isPausable ? manager.pause(item) : manager.resume(item)
            }
            .disabled(item.isComplete)
            Button("Cancel") { manager.cancel(item) }
                .disabled(!item.isControllable)
            Button(item.isScheduled ? "Change Time…" : "Start at a Set Time…") { manager.sheet = .schedule(item) }
                .disabled(item.isComplete)
            if item.playlist != nil {
                Divider()
                let videos = manager.unfinishedItems(inPlaylistOf: item)
                Button("Pause Whole Playlist") { videos.forEach(manager.pause) }
                    .disabled(!videos.contains { $0.isPausable })
                Button("Cancel Whole Playlist") { videos.forEach(manager.cancel) }
                    .disabled(!videos.contains { $0.isControllable })
            }
            Divider()
            Button("Reveal in Finder") { manager.revealInFinder(item) }
            Button("Copy URL") {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(item.url.absoluteString, forType: .string)
            }
            Divider()
            Button("Remove from list") { manager.remove(item) }
        }
    }
}
