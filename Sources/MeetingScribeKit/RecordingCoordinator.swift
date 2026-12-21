import Foundation
import Combine
import AppKit
import ScribeCore
import ScribeAudio
import ScribeTranscribe
import ScribePipeline
import ScribeDelivery

/// Drives a manual recording through capture -> processing -> queued delivery, and publishes
/// the app's activity and meeting history for the menu-bar UI. Automatic detection (Stage 2b-2)
/// will call the same start/stop/process path.
@MainActor
public final class RecordingCoordinator: ObservableObject {
    @Published public private(set) var activity: AppActivity = .idle
    @Published public private(set) var meetings: [MeetingSummary] = []

    private let settings = AppSettings()
    private let capture = AudioCapture()
    private var currentTempDir: URL?
    private var currentBundleID: String?
    private var deliveryTimer: Timer?

    public init() {
        refreshMeetings()
        startDeliveryTimer()
    }

    // MARK: Paths

    private var supportDir: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("MeetingScribe", isDirectory: true)
    }
    private var recordingsDir: URL { supportDir.appendingPathComponent("recordings", isDirectory: true) }
    private var queueURL: URL { supportDir.appendingPathComponent("delivery-queue.json") }

    private var isRecording: Bool { if case .recording = activity { return true } else { return false } }

    // MARK: Manual record

    public func startManual() {
        guard !isRecording else { return }
        guard let bundleID = resolvedTargetBundleID() else {
            activity = .error("No app selected to record. Pick one in Settings.")
            return
        }
        let temp = FileManager.default.temporaryDirectory
            .appendingPathComponent("scribe-\(UUID().uuidString)", isDirectory: true)
        Task {
            do {
                try FileManager.default.createDirectory(at: temp, withIntermediateDirectories: true)
                try await capture.start(appBundleID: bundleID, into: temp)
                currentTempDir = temp
                currentBundleID = bundleID
                activity = .recording(since: Date())
            } catch {
                try? FileManager.default.removeItem(at: temp)
                activity = .error("Could not start recording: \(error.localizedDescription)")
            }
        }
    }

    public func stop() {
        guard isRecording, let temp = currentTempDir, let bundleID = currentBundleID else { return }
        currentTempDir = nil
        currentBundleID = nil
        activity = .processing(meetingID: nil)
        let keepAudio = settings.keepAudio
        let options = ProcessOptions(
            modelPath: ModelLocator.path(forModelNamed: settings.modelName),
            appBundleID: bundleID,
            outDirectory: recordingsDir,
            diarize: settings.diarize,
            useCalendar: true,
            title: nil)
        Task {
            do {
                let result = try await capture.stop()
                let processed = try await MeetingProcessor().process(
                    micURL: result.micURL, themURL: result.themURL,
                    startedAt: result.startedAt, endedAt: result.endedAt, options: options)
                if keepAudio {
                    for name in ["mic.wav", "them.wav"] {
                        let src = temp.appendingPathComponent(name)
                        let dst = processed.folder.appendingPathComponent(name)
                        try? FileManager.default.removeItem(at: dst)
                        try? FileManager.default.moveItem(at: src, to: dst)
                    }
                }
                try? FileManager.default.removeItem(at: temp)
                enqueue(meetingID: processed.meetingID, folder: processed.folder)
                activity = .delivering
                await runDeliveryPass()
                activity = .idle
                refreshMeetings()
            } catch {
                activity = .error("Processing failed: \(error.localizedDescription)")
                refreshMeetings()
            }
        }
    }

    public func discardCurrent() {
        guard isRecording else { return }
        let temp = currentTempDir
        currentTempDir = nil
        currentBundleID = nil
        activity = .idle
        Task {
            _ = try? await capture.stop()
            if let temp { try? FileManager.default.removeItem(at: temp) }
        }
    }

    public func clearError() {
        if case .error = activity { activity = .idle }
    }

    private func resolvedTargetBundleID() -> String? {
        let configured = settings.targetAppBundleID.trimmingCharacters(in: .whitespaces)
        if !configured.isEmpty { return configured }
        return CaptureTargets.frontmost()?.bundleID
    }

    // MARK: Delivery

    private func deliveryTarget() -> DeliveryTarget {
        DeliveryTarget(
            hostAlias: settings.destinationHost,
            basePath: settings.destinationPath,
            sshConfigPath: settings.sshConfigPath.isEmpty ? nil : settings.sshConfigPath,
            identityFile: settings.identityFile.isEmpty ? nil : settings.identityFile)
    }

    private func enqueue(meetingID: String, folder: URL) {
        var q = loadDeliveryQueue(from: queueURL)
        q.enqueue(PendingDelivery(meetingID: meetingID, folder: folder, attempts: 0, nextAttemptAt: Date()))
        try? FileManager.default.createDirectory(at: supportDir, withIntermediateDirectories: true)
        try? saveDeliveryQueue(q, to: queueURL)
    }

    public func retry(_ meetingID: String) {
        Task { await runDeliveryPass(force: meetingID); refreshMeetings() }
    }

    public func deliverNow() {
        Task { await runDeliveryPass(); refreshMeetings() }
    }

    /// Attempt due deliveries (or force one meeting) off the main actor, then reflect each
    /// outcome into that meeting's status.json. Uses the tested drainDueDeliveries via a
    /// blocking adapter so the queue-mutation logic stays in one place.
    private func runDeliveryPass(force: String? = nil) async {
        let target = deliveryTarget()
        let queueURL = self.queueURL
        let recordingsDir = self.recordingsDir
        let events = await Task.detached { () -> [DeliveryEvent] in
            var q = loadDeliveryQueue(from: queueURL)
            if let force { q.enqueue(PendingDelivery(meetingID: force,
                folder: recordingsDir.appendingPathComponent(force), attempts: 0,
                nextAttemptAt: Date(timeIntervalSince1970: 0))) }
            let evs = drainDueDeliveries(queue: &q, now: Date()) { pending in
                let sem = DispatchSemaphore(value: 0)
                let box = OutcomeBox()
                Task {
                    do {
                        try await SSHDelivery(target: target)
                            .deliver(meetingFolder: pending.folder, meetingID: pending.meetingID)
                        box.outcome = .delivered
                    } catch {
                        box.outcome = .failed(String(describing: error))
                    }
                    sem.signal()
                }
                sem.wait()
                return box.outcome
            }
            try? saveDeliveryQueue(q, to: queueURL)
            return evs
        }.value

        for event in events {
            let folder = recordingsDir.appendingPathComponent(event.meetingID)
            var lastError: String?
            if case .failed(let message) = event.outcome { lastError = message }
            try? writeStatus(StatusDoc(state: event.newState, attempts: event.attempts, lastError: lastError),
                             toFolder: folder)
        }
    }

    private func startDeliveryTimer() {
        let timer = Timer.scheduledTimer(withTimeInterval: 60, repeats: true) { [weak self] _ in
            Task { @MainActor in
                guard let self else { return }
                await self.runDeliveryPass()
                self.refreshMeetings()
            }
        }
        deliveryTimer = timer
    }

    // MARK: History

    public func refreshMeetings() {
        meetings = listMeetings(inBaseDirectory: recordingsDir)
    }

    public func reveal(_ summary: MeetingSummary) {
        NSWorkspace.shared.activateFileViewerSelecting([summary.folder])
    }

    public func openTranscript(_ summary: MeetingSummary) {
        NSWorkspace.shared.open(summary.folder.appendingPathComponent("transcript.md"))
    }

    public func delete(_ summary: MeetingSummary) {
        try? FileManager.default.removeItem(at: summary.folder)
        var q = loadDeliveryQueue(from: queueURL)
        q.markDelivered(summary.meetingID) // remove from queue if present
        try? saveDeliveryQueue(q, to: queueURL)
        refreshMeetings()
    }
}

/// A mutable, Sendable-relaxed box to carry an async outcome back across the blocking adapter.
final class OutcomeBox: @unchecked Sendable {
    var outcome: DeliveryOutcome = .failed("unknown")
}
