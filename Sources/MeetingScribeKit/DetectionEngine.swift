import Foundation
import AppKit
import ScribeCore

/// Ties the mic monitor and browser inspector to the pure Detector, and calls back
/// when a meeting should start or stop. Samples context on a timer and on every mic
/// change; yields to the auto-detect setting, the deny-list, and a manual-override
/// suppression that latches until the mic cycles off then on again.
@MainActor
public final class DetectionEngine {
    private let onStart: (DetectedMeeting) -> Void
    private let onStop: (Bool) -> Void
    private let settings: AppSettings
    private let mic = MicActivityMonitor()
    private var detector = Detector()
    private var timer: Timer?
    private var suppressed = false
    private var evaluating = false
    private var activeMeeting: DetectedMeeting?
    private let pollInterval: TimeInterval = 5

    public init(settings: AppSettings = AppSettings(),
                onStart: @escaping (DetectedMeeting) -> Void,
                onStop: @escaping (Bool) -> Void) {
        self.settings = settings
        self.onStart = onStart
        self.onStop = onStop
    }

    public func start() {
        guard timer == nil else { return } // idempotent: a second start() must not add a timer
        mic.onChange = { [weak self] live in
            guard let self else { return }
            // A mic off->on edge (onChange only fires on a flip) is a new session: clear
            // any manual-override suppression so detection can re-arm.
            if live { self.suppressed = false }
            self.evaluate(now: Date())
        }
        mic.start()
        let t = Timer.scheduledTimer(withTimeInterval: pollInterval, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.evaluate(now: Date()) }
        }
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    public func stop() {
        timer?.invalidate()
        timer = nil
        mic.stop()
    }

    /// Latch detection off until the microphone goes not-live then live again, so a
    /// manual Stop or discard during a live meeting does not immediately re-trigger.
    public func suppressUntilMicCycle() {
        suppressed = true
    }

    /// Read the browser tab off the main actor (AppleScript can block or trigger a TCC
    /// prompt), then apply the detection step on the main actor. Single-flight so a timer
    /// tick and a mic change do not overlap.
    private func evaluate(now: Date) {
        guard settings.autoDetect, !evaluating else { return }
        evaluating = true
        Task { @MainActor in
            defer { self.evaluating = false }
            let tab = await Task.detached { BrowserInspector.frontmostBrowserTab() }.value
            self.step(tab: tab, now: now)
        }
    }

    private func step(tab: BrowserTab?, now: Date) {
        let denied = Set(settings.denyList)
        let running = CaptureTargets.running().map(\.bundleID)
        let detected = classifyMeeting(frontTab: tab, runningBundleIDs: running, denyList: denied)
        // Sustain a live meeting while its app keeps running, so tabbing away does not split it.
        let meeting = effectiveMeeting(detected: detected, active: activeMeeting,
                                       runningBundleIDs: running, denyList: denied)
        let command = detector.update(micLive: mic.isLive, meeting: meeting, now: now)
        guard !suppressed else { return }
        switch command {
        case .none:
            break
        case .start(let m):
            activeMeeting = m
            onStart(m)
        case .stop(let tooShort):
            activeMeeting = nil
            onStop(tooShort)
        }
    }
}
