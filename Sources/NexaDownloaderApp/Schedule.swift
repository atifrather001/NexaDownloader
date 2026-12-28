// Schedule.swift
// Downloads that start at a set time: the rules, and the controls for choosing
// one. DownloadManager starts them from its one-second timer, so that only
// happens while the app is open and the Mac is awake.

import SwiftUI

enum Schedule {
    /// What to do with a download whose time passed while the app was closed or the Mac asleep.
    enum Missed: String, CaseIterable, Identifiable {
        case start, wait
        var id: String { rawValue }
        var label: String { self == .start ? "Start as soon as possible" : "Keep it paused" }
    }

    /// A start this much after the set time counts as missed.
    static let tolerance: TimeInterval = 120

    /// The next 2:00 AM.
    static var suggestion: Date {
        Calendar.current.nextDate(after: Date(), matching: DateComponents(hour: 2), matchingPolicy: .nextTime)
            ?? Date().addingTimeInterval(3600)
    }

    /// "today at 2:00 AM", "tomorrow at …", or "Jan 5 at …"
    static func text(_ date: Date) -> String {
        let time = date.formatted(date: .omitted, time: .shortened)
        let calendar = Calendar.current
        if calendar.isDateInToday(date) { return "today at \(time)" }
        if calendar.isDateInTomorrow(date) { return "tomorrow at \(time)" }
        if calendar.isDateInYesterday(date) { return "yesterday at \(time)" }
        return "\(date.formatted(.dateTime.month(.abbreviated).day())) at \(time)"
    }
}

/// Now, or at a set time. nil means now.
struct StartTimeControl: View {
    @Binding var startAt: Date?
    var allowsNow = true
    @AppStorage("keepAwakeForSchedule") private var keepAwake = true

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                if allowsNow {
                    Picker("Start", selection: Binding(get: { startAt != nil },
                                                       set: { startAt = $0 ? Schedule.suggestion : nil })) {
                        Text("Now").tag(false)
                        Text("At a set time").tag(true)
                    }
                    .pickerStyle(.segmented)
                    .fixedSize()
                }
                if let date = startAt {
                    DatePicker("Start time", selection: Binding(get: { date }, set: { startAt = $0 }), in: Date()...)
                        .labelsHidden()
                }
                Spacer(minLength: 0)
            }
            if startAt != nil {
                Toggle("Keep this Mac awake until then", isOn: $keepAwake)
                    .font(.callout)
                Text("Leave NexaDownloader open; closing its window is fine. A closed laptop lid still puts the Mac to sleep. If the time is missed, Settings decides what happens.")
                    .font(.caption).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

/// Sets or changes the start time of downloads already in the list.
struct ScheduleView: View {
    let item: DownloadItem
    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var manager = DownloadManager.shared
    @State private var startAt: Date?
    @State private var wholePlaylist = true

    private var others: [DownloadItem] { manager.unfinishedItems(inPlaylistOf: item) }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Start at a Set Time").font(.title2).bold()
            Text(item.displayName).font(.callout).foregroundStyle(.secondary).lineLimit(2)
            StartTimeControl(startAt: $startAt, allowsNow: false)
            if others.count > 1 {
                Toggle("All \(others.count) unfinished videos of this playlist", isOn: $wholePlaylist)
            }
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button("Schedule") {
                    if let startAt {
                        manager.schedule(others.count > 1 && wholePlaylist ? others : [item], at: startAt)
                    }
                    dismiss()
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(24)
        .frame(width: 460)
        .onAppear { startAt = item.startAt ?? Schedule.suggestion }
    }
}
