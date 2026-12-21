import SwiftUI
import MeetingScribeKit

@main
struct MeetingScribeApp: App {
    @StateObject private var coordinator = RecordingCoordinator()

    var body: some Scene {
        MenuBarExtra {
            MenuContentView(coordinator: coordinator)
                .frame(width: 380)
        } label: {
            Image(systemName: coordinator.activity.iconName)
        }
        .menuBarExtraStyle(.window)
    }
}
