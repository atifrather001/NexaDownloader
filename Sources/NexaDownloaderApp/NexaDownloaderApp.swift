import SwiftUI
import Combine

struct ContentView: View {
    @ObservedObject private var manager = DownloadManager.shared
    /// The downloads Clear All is asking about.
    @State private var clearing: [DownloadItem] = []

    var body: some View {
        VStack(spacing: 0) {
            // Toolbar
            HStack(spacing: 10) {
                Button(action: { manager.sheet = .add }) {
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
                    Text("Logs").tag(DownloadFilter.logs)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .fixedSize()

                Spacer(minLength: 0)

                // Icons only when the window is too narrow for the names.
                ViewThatFits(in: .horizontal) {
                    listActions.fixedSize()
                    listActions.labelStyle(.iconOnly)
                }
                .buttonStyle(.bordered)

                // About, then Settings all the way to the right.
                HStack(spacing: 3) {
                    iconButton("arrow.triangle.2.circlepath", "Check for Updates") { Updater.shared.checkInAbout() }
                    iconButton("info.circle.fill", "About NexaDownloader") { manager.sheet = .about }
                    iconButton("gearshape.fill", "Settings") { manager.sheet = .settings }
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            .background(Material.regular)

            Divider()

            NoticesView(manager: manager)

            if manager.filter == .logs {
                LogsView(log: manager.log)
            } else {
                DownloadListView(manager: manager)
            }
        }
        .frame(minWidth: 900, minHeight: 600)
        .confirmationDialog("Clear the whole list?",
                            isPresented: Binding(get: { !clearing.isEmpty }, set: { if !$0 { clearing = [] } })) {
            Button("Clear All", role: .destructive) { [clearing] in manager.clear(clearing) }
        } message: {
            Text(clearAllMessage)
        }
        .sheet(item: $manager.sheet) { sheet in
            switch sheet {
            case .add: AddDownloadView()
            case .settings: SettingsView()
            case .about: AboutView()
            case .formats(let request):
                // A new identity per link: otherwise SwiftUI keeps showing the previous video's formats.
                FormatPickerView(request: request).id(request.id)
            case .playlist(let request): PlaylistView(request: request).id(request.id)
            case .schedule(let item): ScheduleView(item: item)
            }
        }
    }

    private var listActions: some View {
        HStack(spacing: 8) {
            if manager.filter == .logs {
                LogActions(log: manager.log)
            } else {
                Button("Resume All", systemImage: "play.fill") { manager.resumeAll() }
                    .help("Resume All: continue all paused and failed downloads")
                    .disabled(manager.resumableItems.isEmpty)
                Button("Clear Completed", systemImage: "checkmark.circle") { manager.clearCompleted() }
                    .help("Clear Completed: take finished downloads off this list. The files and the log are kept.")
                    .disabled(!manager.hasCompleted)
                if manager.filter == .all {
                    Button("Clear All…", systemImage: "trash") { clearing = manager.clearableItems }
                        .help("Clear All: empty this list, except downloads that are running. Finished files and the log are kept.")
                        .disabled(manager.clearableItems.isEmpty)
                }
            }
        }
    }

    private var clearAllMessage: String {
        let waiting = clearing.filter { $0.isScheduled || $0.isActive }.count
        return clearAllWarning(resumable: clearing.filter { !$0.isComplete && !$0.isCancelled }.count - waiting,
                               waiting: waiting, running: manager.items.filter(manager.isRunning).count)
    }

    private func iconButton(_ icon: String, _ name: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: 18))
                .frame(width: 26, height: 26)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(name)
        .accessibilityLabel(name)
    }
}

func clearAllWarning(resumable: Int, waiting: Int, running: Int) -> String {
    var lines: [String] = []
    if waiting > 0 {
        lines.append(waiting == 1 ? "1 waiting or scheduled download will not start."
                                  : "\(waiting) waiting or scheduled downloads will not start.")
    }
    if resumable > 0 {
        lines.append(resumable == 1 ? "1 unfinished download will lose its progress and can't be resumed."
                                    : "\(resumable) unfinished downloads will lose their progress and can't be resumed.")
    }
    if running > 0 {
        lines.append(running == 1 ? "1 download is still running and stays in the list."
                                  : "\(running) downloads are still running and stay in the list.")
    }
    lines.append("Your finished files and the Logs tab are not affected.")
    return lines.joined(separator: "\n")
}
