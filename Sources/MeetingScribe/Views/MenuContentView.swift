import SwiftUI
import MeetingScribeKit
import ScribeCore

enum Pane: String, CaseIterable, Identifiable {
    case home = "Home", history = "History", settings = "Settings", permissions = "Permissions"
    var id: String { rawValue }
}

struct MenuContentView: View {
    @ObservedObject var coordinator: RecordingCoordinator
    @State private var pane: Pane = .home

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Image(systemName: coordinator.activity.iconName)
                Text("Meeting Scribe").font(.headline)
                Spacer()
                Text(coordinator.activity.label).foregroundStyle(.secondary).font(.subheadline)
            }

            Picker("", selection: $pane) {
                ForEach(Pane.allCases) { Text($0.rawValue).tag($0) }
            }
            .pickerStyle(.segmented)
            .labelsHidden()

            Divider()

            switch pane {
            case .home: HomePane(coordinator: coordinator)
            case .history: RecentMeetingsView(coordinator: coordinator)
            case .settings: SettingsView(coordinator: coordinator)
            case .permissions: PermissionsView()
            }

            Divider()
            HStack {
                Button("Set up...") { AppDelegate.shared?.presentOnboarding() }
                Spacer()
                Button("Quit Meeting Scribe") { NSApplication.shared.terminate(nil) }
            }
        }
        .padding(12)
    }
}

struct HomePane: View {
    @ObservedObject var coordinator: RecordingCoordinator

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            switch coordinator.activity {
            case .recording(let since):
                TimelineView(.periodic(from: .now, by: 1)) { context in
                    let elapsed = context.date.timeIntervalSince(since)
                    Text("Recording \(formatElapsed(elapsed))").font(.title3).monospacedDigit()
                }
                HStack {
                    Button("Stop") { coordinator.stop() }.keyboardShortcut(.defaultAction)
                    Button("Not a meeting, discard", role: .destructive) { coordinator.discardCurrent() }
                }
            case .processing:
                Label("Transcribing locally...", systemImage: "waveform").foregroundStyle(.secondary)
            case .delivering:
                Label("Delivering to cerberus...", systemImage: "arrow.up.circle").foregroundStyle(.secondary)
            case .error(let message):
                Label(message, systemImage: "exclamationmark.triangle").foregroundStyle(.red)
                Button("Dismiss") { coordinator.clearError() }
            case .idle:
                Text("Ready. Press Record when your meeting starts.").foregroundStyle(.secondary)
                Button("Record") { coordinator.startManual() }.keyboardShortcut(.defaultAction)
            case .armed:
                Label("Listening for a meeting to start...", systemImage: "ear").foregroundStyle(.secondary)
                Button("Record now") { coordinator.startManual() }.keyboardShortcut(.defaultAction)
            }
        }
    }
}
