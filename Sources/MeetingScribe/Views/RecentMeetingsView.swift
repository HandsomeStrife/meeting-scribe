import SwiftUI
import MeetingScribeKit
import ScribeCore

struct RecentMeetingsView: View {
    @ObservedObject var coordinator: RecordingCoordinator

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("Recent meetings").font(.subheadline).bold()
                Spacer()
                Button { coordinator.refreshMeetings() } label: { Image(systemName: "arrow.clockwise") }
                    .buttonStyle(.borderless)
            }
            if coordinator.meetings.isEmpty {
                Text("No meetings yet.").foregroundStyle(.secondary).font(.footnote)
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 8) {
                        ForEach(coordinator.meetings, id: \.meetingID) { meeting in
                            MeetingRow(meeting: meeting, coordinator: coordinator)
                            Divider()
                        }
                    }
                }
                .frame(maxHeight: 220)
            }
        }
    }
}

private struct MeetingRow: View {
    let meeting: MeetingSummary
    @ObservedObject var coordinator: RecordingCoordinator

    private var stateLabel: String {
        switch meeting.deliveryState {
        case .local: return "local"
        case .delivered: return "delivered"
        case .failed: return "failed"
        }
    }
    private var stateColor: Color {
        switch meeting.deliveryState {
        case .local: return .secondary
        case .delivered: return .green
        case .failed: return .red
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(meeting.title).font(.body).lineLimit(1)
            HStack(spacing: 6) {
                Text(meeting.startedAt, style: .date).font(.caption).foregroundStyle(.secondary)
                Text(formatDuration(seconds: meeting.durationSeconds)).font(.caption).foregroundStyle(.secondary)
                Text(stateLabel).font(.caption).foregroundStyle(stateColor)
                Spacer()
            }
            HStack(spacing: 10) {
                Button("Open") { coordinator.openTranscript(meeting) }.buttonStyle(.borderless).font(.caption)
                Button("Reveal") { coordinator.reveal(meeting) }.buttonStyle(.borderless).font(.caption)
                if meeting.deliveryState != .delivered {
                    Button("Retry") { coordinator.retry(meeting.meetingID) }.buttonStyle(.borderless).font(.caption)
                }
                Button("Delete", role: .destructive) { coordinator.delete(meeting) }.buttonStyle(.borderless).font(.caption)
            }
        }
    }
}
