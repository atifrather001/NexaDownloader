import SwiftUI
import AppKit

struct DownloadListView: View {
    @ObservedObject var manager: DownloadManager
    @State private var selected: Set<UUID> = []
    /// The downloads Remove Selected is asking about.
    @State private var removing: [DownloadItem] = []

    /// Only what is on screen, so nothing is removed unseen.
    private var selectedItems: [DownloadItem] { manager.filteredItems.filter { selected.contains($0.id) } }

    var body: some View {
        VStack(spacing: 0) {
            if !manager.filteredItems.isEmpty {
                selectionBar
                Divider()
            }
            list
        }
        .onChange(of: manager.filter) { selected = [] }
        .confirmationDialog(removing.count == 1 ? "Remove 1 download from the list?" : "Remove \(removing.count) downloads from the list?",
                            isPresented: Binding(get: { !removing.isEmpty }, set: { if !$0 { removing = [] } })) {
            Button("Remove", role: .destructive) { [removing] in remove(removing) }
        } message: {
            Text(removeWarning(removing))
        }
    }

    private var selectionBar: some View {
        let chosen = selectedItems, all = manager.filteredItems
        return HStack(spacing: 12) {
            Toggle("Select All", isOn: Binding(get: { chosen.count == all.count },
                                               set: { selected = $0 ? Set(all.map(\.id)) : [] }))
                .toggleStyle(.checkbox)
            if !chosen.isEmpty {
                Text("\(chosen.count) selected").foregroundStyle(.secondary).monospacedDigit()
            }
            Spacer()
            Button("Remove Selected", systemImage: "minus.circle") {
                // Nothing is lost by taking finished or cancelled downloads off the list.
                if chosen.allSatisfy({ $0.isComplete || $0.isCancelled }) { remove(chosen) } else { removing = chosen }
            }
            .buttonStyle(.bordered)
            .help("Take the ticked downloads off this list. Finished files and the log are kept.")
            .disabled(chosen.isEmpty)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 6)
    }

    private func remove(_ chosen: [DownloadItem]) {
        manager.remove(chosen)
        selected.subtract(chosen.map(\.id))
    }

    private func isSelected(_ item: DownloadItem) -> Binding<Bool> {
        Binding(get: { selected.contains(item.id) },
                set: { if $0 { selected.insert(item.id) } else { selected.remove(item.id) } })
    }

    private var list: some View {
        List {
            ForEach(manager.filteredItems) { item in
                DownloadRowView(item: item, manager: manager, isSelected: isSelected(item))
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

func removeWarning(_ chosen: [DownloadItem]) -> String {
    var lines: [String] = []
    let converting = chosen.filter { !$0.isComplete && $0.convertingFile != nil }.count
    let unfinished = chosen.filter { !$0.isComplete && !$0.isCancelled }.count - converting
    if unfinished > 0 {
        lines.append(unfinished == 1 ? "1 unfinished download will stop, and what it has downloaded so far is deleted."
                                     : "\(unfinished) unfinished downloads will stop, and what they have downloaded so far is deleted.")
    }
    if converting > 0 {
        lines.append(converting == 1 ? "1 conversion will stop. The downloaded file is kept."
                                     : "\(converting) conversions will stop. The downloaded files are kept.")
    }
    lines.append("Your finished files and the Logs tab are not affected.")
    return lines.joined(separator: "\n")
}

struct DownloadRowView: View {
    @ObservedObject var item: DownloadItem
    @ObservedObject var manager: DownloadManager
    @Binding var isSelected: Bool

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
                Toggle("Select \(item.displayName)", isOn: $isSelected)
                    .toggleStyle(.checkbox)
                    .labelsHidden()
                    .frame(height: 34)
                    .help("Tick to remove it with Remove Selected")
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
            Button("Remove from list") { manager.remove([item]) }
        }
    }
}
