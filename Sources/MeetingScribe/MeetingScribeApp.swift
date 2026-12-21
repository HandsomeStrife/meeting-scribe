import SwiftUI
import MeetingScribeKit

@main
struct MeetingScribeApp: App {
    var body: some Scene {
        MenuBarExtra("Meeting Scribe", systemImage: "mic.slash") {
            Text("Meeting Scribe")
            Divider()
            Button("Quit") { NSApplication.shared.terminate(nil) }
        }
        .menuBarExtraStyle(.window)
    }
}
