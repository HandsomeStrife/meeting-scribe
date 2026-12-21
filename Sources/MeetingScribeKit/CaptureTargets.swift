import Foundation
import AppKit

/// A running app the user can target for manual capture.
public struct CaptureTarget: Identifiable, Equatable, Sendable {
    public let bundleID: String
    public let name: String
    public var id: String { bundleID }
    public init(bundleID: String, name: String) {
        self.bundleID = bundleID
        self.name = name
    }
}

public enum CaptureTargets {
    /// Regular (UI) running apps with a bundle id, excluding this app, sorted by name.
    public static func running() -> [CaptureTarget] {
        let me = Bundle.main.bundleIdentifier
        return NSWorkspace.shared.runningApplications
            .filter { $0.activationPolicy == .regular }
            .compactMap { app -> CaptureTarget? in
                guard let id = app.bundleIdentifier, id != me else { return nil }
                return CaptureTarget(bundleID: id, name: app.localizedName ?? id)
            }
            .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    /// The frontmost regular app, if any, as a capture fallback when no target is configured.
    public static func frontmost() -> CaptureTarget? {
        guard let app = NSWorkspace.shared.frontmostApplication,
              let id = app.bundleIdentifier, id != Bundle.main.bundleIdentifier else { return nil }
        return CaptureTarget(bundleID: id, name: app.localizedName ?? id)
    }
}
