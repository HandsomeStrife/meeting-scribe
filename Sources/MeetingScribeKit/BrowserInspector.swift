import Foundation
import AppKit
import ScribeCore

/// Reads the active tab of the frontmost browser via Apple Events. Needs Automation
/// permission for that browser; any failure (not a browser, permission not granted,
/// no window) yields nil, so detection degrades to mic + app-running rather than hanging.
public enum BrowserInspector {
    /// The AppleScript to read the active tab's "URL\ntitle" for a known browser, or nil.
    public static func script(forBundleID bundleID: String) -> String? {
        switch bundleID {
        case "com.google.Chrome", "com.brave.Browser", "com.microsoft.edgemac", "company.thebrowser.Browser":
            return """
            tell application id "\(bundleID)"
                if (count of windows) is 0 then return ""
                set t to active tab of front window
                return (URL of t) & linefeed & (title of t)
            end tell
            """
        case "com.apple.Safari":
            return """
            tell application id "com.apple.Safari"
                if (count of windows) is 0 then return ""
                return (URL of current tab of front window) & linefeed & (name of current tab of front window)
            end tell
            """
        default:
            return nil
        }
    }

    /// Fire one harmless Apple Events send to `bundleID` so macOS shows the real Automation
    /// prompt in context (and populates the otherwise-empty Automation pane). Does nothing
    /// useful with the result; onboarding cannot verify the grant, only provoke the prompt.
    public static func triggerAutomationPrompt(forBundleID bundleID: String) {
        let source = "tell application id \"\(bundleID)\" to count windows"
        guard let apple = NSAppleScript(source: source) else { return }
        var errorInfo: NSDictionary?
        _ = apple.executeAndReturnError(&errorInfo)
    }

    /// The frontmost app's active browser tab, or nil if it is not a known browser or
    /// the tab cannot be read.
    public static func frontmostBrowserTab() -> BrowserTab? {
        guard let bundleID = NSWorkspace.shared.frontmostApplication?.bundleIdentifier,
              let source = script(forBundleID: bundleID) else { return nil }
        guard let apple = NSAppleScript(source: source) else { return nil }
        var errorInfo: NSDictionary?
        let result = apple.executeAndReturnError(&errorInfo)
        guard errorInfo == nil, let raw = result.stringValue else { return nil }
        let parts = raw.components(separatedBy: "\n")
        let url = parts.first.flatMap { $0.isEmpty ? nil : $0 }
        let title = parts.count > 1 ? parts[1...].joined(separator: "\n") : nil
        return BrowserTab(bundleID: bundleID, url: url, title: title?.isEmpty == true ? nil : title)
    }
}
