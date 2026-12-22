import AppKit

/// Relaunches the app bundle so a newly granted Screen Recording or Automation permission
/// takes effect (macOS only applies those to a freshly started process). Launches a detached
/// copy of this bundle, then terminates the current one.
enum Relaunch {
    static func relaunch() {
        let bundleURL = Bundle.main.bundleURL
        let config = NSWorkspace.OpenConfiguration()
        config.createsNewApplicationInstance = true
        NSWorkspace.shared.openApplication(at: bundleURL, configuration: config) { _, _ in
            DispatchQueue.main.async { NSApp.terminate(nil) }
        }
    }
}
