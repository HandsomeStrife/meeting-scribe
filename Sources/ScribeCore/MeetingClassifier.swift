import Foundation

/// A browser's currently active tab, as read from the browser.
public struct BrowserTab: Equatable, Sendable {
    public let bundleID: String
    public let url: String?
    public let title: String?
    public init(bundleID: String, url: String?, title: String?) {
        self.bundleID = bundleID
        self.url = url
        self.title = title
    }
}

/// A meeting detection has concluded: this app, on this platform, is in a call.
public struct DetectedMeeting: Equatable, Sendable {
    public let bundleID: String
    public let title: String?
    public let platform: MeetingPlatform
    public init(bundleID: String, title: String?, platform: MeetingPlatform) {
        self.bundleID = bundleID
        self.title = title
        self.platform = platform
    }
}

/// Native (non-browser) meeting apps, mapped to their platform.
public let meetingAppBundleIDs: [String: MeetingPlatform] = [
    "us.zoom.xos": .zoom,
    "com.microsoft.teams2": .teams,
    "com.microsoft.teams": .teams,
]

/// Browsers we know how to read a tab from.
public let browserBundleIDs: Set<String> = [
    "com.google.Chrome",
    "com.brave.Browser",
    "com.apple.Safari",
    "com.microsoft.edgemac",
    "company.thebrowser.Browser",
]

/// Decide whether the given front browser tab and running apps constitute a meeting.
/// The browser tab is matched first (it also yields a title); otherwise a running
/// native meeting app counts. A denied bundle id is never returned.
public func classifyMeeting(frontTab: BrowserTab?, runningBundleIDs: [String], denyList: Set<String>) -> DetectedMeeting? {
    if let tab = frontTab, browserBundleIDs.contains(tab.bundleID), !denyList.contains(tab.bundleID) {
        let platform = guessPlatform(fromURLOrTitle: tab.url ?? tab.title ?? "")
        if platform != .unknown {
            return DetectedMeeting(bundleID: tab.bundleID, title: tab.title, platform: platform)
        }
    }
    for bundleID in runningBundleIDs where !denyList.contains(bundleID) {
        if let platform = meetingAppBundleIDs[bundleID] {
            return DetectedMeeting(bundleID: bundleID, title: nil, platform: platform)
        }
    }
    return nil
}

/// The meeting context to feed the detector. Prefer a freshly-detected meeting; otherwise,
/// while a recording is already in progress, sustain the active meeting as long as its app
/// is still running and not denied, so tabbing away to take notes does not split a call.
public func effectiveMeeting(detected: DetectedMeeting?, active: DetectedMeeting?,
                             runningBundleIDs: [String], denyList: Set<String>) -> DetectedMeeting? {
    if let detected { return detected }
    if let active, runningBundleIDs.contains(active.bundleID), !denyList.contains(active.bundleID) {
        return active
    }
    return nil
}
