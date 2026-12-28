import SwiftUI
import Combine

struct ContentView: View {
    @ObservedObject private var manager = DownloadManager.shared

    var body: some View {
        VStack(spacing: 0) {
            // Toolbar
            HStack(spacing: 14) {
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

                Group {
                    if manager.filter == .logs {
                        LogActions(log: manager.log)
                    } else {
                        Button("Resume All", systemImage: "play.fill") { manager.resumeAll() }
                            .help("Continue all paused and failed downloads")
                            .disabled(manager.resumableItems.isEmpty)
                        Button("Clear Completed", systemImage: "checkmark.circle") { manager.clearCompleted() }
                            .help("Take finished downloads off this list. The files and the log are kept.")
                            .disabled(!manager.hasCompleted)
                    }
                }
                .buttonStyle(.bordered)

                // About, then Settings all the way to the right.
                iconButton("info.circle.fill", "About NexaDownloader") { manager.sheet = .about }
                iconButton("gearshape.fill", "Settings") { manager.sheet = .settings }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            .background(Material.regular)

            Divider()

            if manager.filter == .logs {
                LogsView(log: manager.log)
            } else {
                DownloadListView(manager: manager)
            }
        }
        .frame(minWidth: 900, minHeight: 600)
        .sheet(item: $manager.sheet) { sheet in
            switch sheet {
            case .add: AddDownloadView()
            case .settings: SettingsView()
            case .about: AboutView()
            case .formats(let request):
                // A new identity per link: otherwise SwiftUI keeps showing the previous video's formats.
                FormatPickerView(request: request).id(request.id)
            }
        }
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
