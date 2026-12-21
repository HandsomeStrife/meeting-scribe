import Foundation

/// A running timer as `m:ss` (minutes uncapped), for the current-meeting panel.
public func formatElapsed(_ seconds: TimeInterval) -> String {
    let total = Int(seconds)
    return String(format: "%d:%02d", total / 60, total % 60)
}

/// A finished meeting's length as a compact `Ns` / `Nm`, for the history list.
public func formatDuration(seconds: Int) -> String {
    seconds < 60 ? "\(seconds)s" : "\(seconds / 60)m"
}
