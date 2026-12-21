import SwiftUI
import MeetingScribeKit

struct PermissionsView: View {
    @State private var refreshToken = 0

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Permissions").font(.subheadline).bold()
                Spacer()
                Button { refreshToken += 1 } label: { Image(systemName: "arrow.clockwise") }
                    .buttonStyle(.borderless)
            }
            ForEach(PermissionKind.allCases, id: \.self) { kind in
                let status = Permissions.status(of: kind)
                HStack {
                    Image(systemName: icon(status)).foregroundStyle(color(status))
                    Text(kind.title)
                    Spacer()
                    if status == .notDetermined {
                        Button("Request") { Task { await Permissions.request(kind); refreshToken += 1 } }
                            .buttonStyle(.borderless).font(.caption)
                    }
                    Button("Settings") { NSWorkspace.shared.open(kind.settingsURL) }
                        .buttonStyle(.borderless).font(.caption)
                }
            }
            Text("Screen Recording and Automation apply only after you quit and reopen the app.")
                .font(.caption2).foregroundStyle(.secondary)
        }
        .id(refreshToken)
    }

    private func icon(_ s: PermissionStatus) -> String {
        switch s {
        case .granted: return "checkmark.circle.fill"
        case .denied: return "xmark.circle.fill"
        case .notDetermined: return "questionmark.circle"
        case .unknown: return "minus.circle"
        }
    }
    private func color(_ s: PermissionStatus) -> Color {
        switch s {
        case .granted: return .green
        case .denied: return .red
        case .notDetermined: return .orange
        case .unknown: return .secondary
        }
    }
}
