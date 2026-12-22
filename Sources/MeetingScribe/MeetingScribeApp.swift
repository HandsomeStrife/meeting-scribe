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
/// when it closes, otherwise the window would never take focus. `windowWillClose` is the one
/// teardown path, so dismissing with the red button restores accessory and stops the model's
/// timer just as the Done button does.
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate {
    static private(set) weak var shared: AppDelegate?
    private var window: NSWindow?
    private var model: OnboardingModel?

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

    /// Show the onboarding window, creating a fresh model and window each time. Safe to call
    /// from the menu.
    func presentOnboarding() {
        NSApp.setActivationPolicy(.regular)
        if window == nil {
            let model = OnboardingModel()
            model.start()
            self.model = model
            let hosting = NSHostingView(rootView: OnboardingView(model: model, onDone: { [weak self] in
                AppSettings().hasCompletedOnboarding = true
                self?.window?.close()
            }))
            let win = NSWindow(contentRect: .zero,
                               styleMask: [.titled, .closable],
                               backing: .buffered, defer: false)
            win.title = "Set up Meeting Scribe"
            win.contentView = hosting
            win.isReleasedWhenClosed = false
            win.delegate = self
            win.center()
            window = win
        }
        window?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    func windowWillClose(_ notification: Notification) {
        model?.stop()
        model = nil
        window = nil
        NSApp.setActivationPolicy(.accessory)
    }
}
