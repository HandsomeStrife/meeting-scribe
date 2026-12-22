import SwiftUI
import AppKit
import MeetingScribeKit

@main
struct MeetingScribeApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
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

/// Owns the guided-setup window and its activation-policy dance. The app is an accessory
/// (LSUIElement), so it becomes a regular app while the window is up and returns to accessory
/// when it closes, otherwise the window would never take focus.
final class AppDelegate: NSObject, NSApplicationDelegate {
    static private(set) weak var shared: AppDelegate?
    private var window: NSWindow?

    func applicationDidFinishLaunching(_ notification: Notification) {
        AppDelegate.shared = self
        if shouldShowOnboarding() { presentOnboarding() }
    }

    private func shouldShowOnboarding() -> Bool {
        let settings = AppSettings()
        if !settings.hasCompletedOnboarding { return true }
        // Or any required permission is missing.
        return PermissionKind.allCases
            .filter { $0.onboardingClass == .required }
            .contains { Permissions.status(of: $0) != .granted }
    }

    /// Show the onboarding window, creating it if needed. Safe to call from the menu.
    func presentOnboarding() {
        NSApp.setActivationPolicy(.regular)
        if window == nil {
            let hosting = NSHostingView(rootView: OnboardingView(onDone: { [weak self] in
                AppSettings().hasCompletedOnboarding = true
                self?.closeOnboarding()
            }))
            let win = NSWindow(contentRect: .zero,
                               styleMask: [.titled, .closable],
                               backing: .buffered, defer: false)
            win.title = "Set up Meeting Scribe"
            win.contentView = hosting
            win.isReleasedWhenClosed = false
            win.center()
            window = win
        }
        window?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    private func closeOnboarding() {
        window?.close()
        NSApp.setActivationPolicy(.accessory)
    }
}
