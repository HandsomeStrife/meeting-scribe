import Foundation
import AVFoundation
import CoreGraphics
import EventKit
import ApplicationServices

/// The macOS privacy permissions this app needs, each mapped to its System Settings pane.
public enum PermissionKind: CaseIterable, Sendable {
    case microphone
    case screenRecording
    case calendars
    case accessibility
    case appleEvents

    public var title: String {
        switch self {
        case .microphone: return "Microphone"
        case .screenRecording: return "Screen Recording"
        case .calendars: return "Calendars"
        case .accessibility: return "Accessibility"
        case .appleEvents: return "Automation"
        }
    }

    /// Deep link to the relevant Privacy & Security pane in System Settings.
    public var settingsURL: URL {
        let anchor: String
        switch self {
        case .microphone: anchor = "Privacy_Microphone"
        case .screenRecording: anchor = "Privacy_ScreenCapture"
        case .calendars: anchor = "Privacy_Calendars"
        case .accessibility: anchor = "Privacy_Accessibility"
        case .appleEvents: anchor = "Privacy_Automation"
        }
        return URL(string: "x-apple.systempreferences:com.apple.preference.security?\(anchor)")!
    }
}

public enum PermissionStatus: Sendable, Equatable {
    case granted
    case denied
    case notDetermined
    case unknown
}

/// Live status of, and requests for, the app's privacy permissions.
public enum Permissions {
    public static func status(of kind: PermissionKind) -> PermissionStatus {
        switch kind {
        case .microphone:
            switch AVCaptureDevice.authorizationStatus(for: .audio) {
            case .authorized: return .granted
            case .denied, .restricted: return .denied
            case .notDetermined: return .notDetermined
            @unknown default: return .unknown
            }
        case .screenRecording:
            return CGPreflightScreenCaptureAccess() ? .granted : .denied
        case .calendars:
            let status = EKEventStore.authorizationStatus(for: .event)
            if #available(macOS 14.0, *) {
                switch status {
                case .fullAccess, .writeOnly: return .granted
                case .denied, .restricted: return .denied
                case .notDetermined: return .notDetermined
                @unknown default: return .unknown
                }
            } else {
                switch status {
                case .authorized: return .granted
                case .denied, .restricted: return .denied
                case .notDetermined: return .notDetermined
                @unknown default: return .unknown
                }
            }
        case .accessibility:
            return AXIsProcessTrusted() ? .granted : .denied
        case .appleEvents:
            // No clean preflight for per-target Automation; report unknown until a send occurs.
            return .unknown
        }
    }

    /// Trigger the OS prompt where one exists. No-op for kinds without a programmatic request.
    public static func request(_ kind: PermissionKind) async {
        switch kind {
        case .microphone:
            _ = await AVCaptureDevice.requestAccess(for: .audio)
        case .screenRecording:
            _ = CGRequestScreenCaptureAccess()
        case .calendars:
            let store = EKEventStore()
            if #available(macOS 14.0, *) {
                _ = try? await store.requestFullAccessToEvents()
            }
        case .accessibility, .appleEvents:
            break
        }
    }
}
