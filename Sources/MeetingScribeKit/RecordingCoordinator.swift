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
    private var currentTitle: String?
    private var autoStarted = false
    private var deliveryTimer: Timer?
    private var isDelivering = false

    /// Set by the app to the detection engine's suppression hook, so a manual Stop or
    /// discard tells detection not to immediately restart a meeting that is still live.
    public var onManualOverride: (() -> Void)?

    private var detection: DetectionEngine?

    public init() {
        refreshMeetings()
        startDeliveryTimer()
        if settings.autoDetect { setAutoDetect(true) }
    }

    // MARK: Automatic detection

    private func ensureDetection() -> DetectionEngine {
        if let d = detection { return d }
        let engine = DetectionEngine(
            settings: settings,
            onStart: { [weak self] meeting in self?.startAutomatic(meeting) },
            onStop: { [weak self] tooShort in self?.autoStop(durationTooShort: tooShort) })
        detection = engine
        onManualOverride = { [weak engine] in engine?.suppressUntilMicCycle() }
        return engine
    }

    /// Turn automatic detection on or off, starting/stopping the engine and reflecting the
    /// listening state in the menu bar.
    public func setAutoDetect(_ on: Bool) {
        settings.autoDetect = on
        if on {
            ensureDetection().start()
            setArmed(true)
        } else {
            detection?.stop()
            setArmed(false)
        }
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
        autoStarted = false
        beginCapture(bundleID: bundleID, title: nil)
    }

    /// Automatic detection fired. Same path as a manual Record, with the detected app
    /// and title. A no-op while already busy, so detection never double-starts.
    public func startAutomatic(_ meeting: DetectedMeeting) {
        guard !isRecording else { return }
        if case .processing = activity { return }
        if case .delivering = activity { return }
        autoStarted = true
        beginCapture(bundleID: meeting.bundleID, title: meeting.title)
    }

    private func beginCapture(bundleID: String, title: String?) {
        let temp = FileManager.default.temporaryDirectory
            .appendingPathComponent("scribe-\(UUID().uuidString)", isDirectory: true)
        Task {
            do {
                try FileManager.default.createDirectory(at: temp, withIntermediateDirectories: true)
                try await capture.start(appBundleID: bundleID, into: temp)
                currentTempDir = temp
                currentBundleID = bundleID
                currentTitle = title
                activity = .recording(since: Date())
            } catch {
                try? FileManager.default.removeItem(at: temp)
                activity = .error("Could not start recording: \(error.localizedDescription)")
            }
        }
    }

    /// Reflect that automatic detection is listening (or not), without ever overriding a
    /// busy state.
    public func setArmed(_ on: Bool) {
        switch activity {
        case .idle where on: activity = .armed
        case .armed where !on: activity = .idle
        default: break
        }
    }

    /// Automatic detection decided the meeting ended. A too-short recording is discarded
    /// without processing or delivery; otherwise it runs the normal stop path.
    public func autoStop(durationTooShort: Bool) {
        // Never touch a manually-started recording: it is the user's.
        guard shouldAutoStop(isRecording: isRecording, autoStarted: autoStarted) else { return }
        if shouldDiscardShort(durationTooShort) {
            discardCapture()
        } else {
            finishAndProcess()
        }
    }

    /// User pressed Stop. Suppress detection (the meeting may still be live) then process.
    public func stop() {
        guard isRecording else { return }
        onManualOverride?()
        finishAndProcess()
    }

    private func finishAndProcess() {
        guard isRecording, let temp = currentTempDir, let bundleID = currentBundleID else { return }
        let title = currentTitle
        currentTempDir = nil
        currentBundleID = nil
        currentTitle = nil
        autoStarted = false
        activity = .processing(meetingID: nil)
        let keepAudio = settings.keepAudio
        let options = ProcessOptions(
            modelPath: ModelLocator.path(forModelNamed: settings.modelName),
            appBundleID: bundleID,
            outDirectory: recordingsDir,
            diarize: settings.diarize,
            useCalendar: true,
            title: title)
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
                restIdle()
                refreshMeetings()
            } catch {
                var message = "Processing failed: \(error.localizedDescription)"
                if let rescued = salvageTempRecording(from: temp, into: recordingsDir) {
                    message += "\nYour recording was kept at: \(rescued.path)"
                }
                activity = .error(message)
                refreshMeetings()
            }
        }
    }

    /// User pressed "not a meeting, discard". Suppress detection then discard.
    public func discardCurrent() {
        guard isRecording else { return }
        onManualOverride?()
        discardCapture()
    }

    private func discardCapture() {
        guard isRecording else { return }
        let temp = currentTempDir
        currentTempDir = nil
        currentBundleID = nil
        currentTitle = nil
        autoStarted = false
        restIdle()
        Task {
            _ = try? await capture.stop()
            if let temp { try? FileManager.default.removeItem(at: temp) }
        }
    }

    /// Return to the resting state: Listening when detection is on, otherwise Idle.
    private func restIdle() {
        activity = (settings.autoDetect && detection != nil) ? .armed : .idle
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

    /// The resolved delivery destination from settings, or nil when local mode is selected
    /// but no folder has been chosen (unconfigured: meetings wait rather than fail).
    private func deliveryDestination() -> DeliveryDestination? {
        resolveDeliveryDestination(
            mode: settings.deliveryMode,
            host: settings.destinationHost,
            path: settings.destinationPath,
            sshConfigPath: settings.sshConfigPath.isEmpty ? nil : settings.sshConfigPath,
            identityFile: settings.identityFile.isEmpty ? nil : settings.identityFile,
            localFolderPath: settings.localFolderPath)
    }

    private var localStagingRoot: URL { supportDir.appendingPathComponent("local-staging", isDirectory: true) }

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

    /// Attempt due deliveries (or force one meeting) and reflect each outcome into that
    /// meeting's status.json. All queue-file I/O happens here on the main actor, and a
    /// single-flight guard prevents a timer tick from racing a stop/retry pass, so the
    /// load-modify-save of delivery-queue.json is never interleaved. The SSH transport is
    /// awaited off the main actor via a detached task, so the main thread never blocks.
    /// The tested drainDueDeliveries applies the precomputed outcomes to the queue.
    private func runDeliveryPass(force: String? = nil) async {
        guard !isDelivering else { return }
        isDelivering = true
        defer { isDelivering = false }

        // Unconfigured (local mode, no folder chosen): leave the queue intact so meetings wait.
        guard let destination = deliveryDestination() else { return }
        try? FileManager.default.createDirectory(at: supportDir, withIntermediateDirectories: true)
        var queue = loadDeliveryQueue(from: queueURL)
        if let force {
            queue.enqueue(PendingDelivery(meetingID: force,
                folder: recordingsDir.appendingPathComponent(force),
                attempts: 0, nextAttemptAt: Date(timeIntervalSince1970: 0)))
        }

        let now = Date()
        var outcomes: [String: DeliveryOutcome] = [:]
        for pending in queue.due(now: now) {
            outcomes[pending.meetingID] = await Self.attemptDelivery(
                pending, destination: destination, localStagingRoot: localStagingRoot)
        }

        let events = drainDueDeliveries(queue: &queue, now: now) { pending in
            outcomes[pending.meetingID] ?? .failed("not attempted")
        }
        try? saveDeliveryQueue(queue, to: queueURL)

        for event in events {
            let folder = recordingsDir.appendingPathComponent(event.meetingID)
            var lastError: String?
            if case .failed(let message) = event.outcome { lastError = message }
            try? writeStatus(StatusDoc(state: event.newState, attempts: event.attempts, lastError: lastError),
                             toFolder: folder)
        }
    }

    /// Run one delivery off the main actor, mapping success/failure to an outcome. The
    /// executor is chosen from the destination; both conform to MeetingDelivery.
    private static func attemptDelivery(_ pending: PendingDelivery, destination: DeliveryDestination,
                                        localStagingRoot: URL) async -> DeliveryOutcome {
        let executor: any MeetingDelivery
        switch destination {
        case .ssh(let target):
            executor = SSHDelivery(target: target)
        case .localFolder(let base):
            executor = LocalFolderDelivery(base: base, stagingRoot: localStagingRoot)
        }
        return await Task.detached {
            do {
                try await executor.deliver(meetingFolder: pending.folder, meetingID: pending.meetingID)
                return DeliveryOutcome.delivered
            } catch {
                return DeliveryOutcome.failed(String(describing: error))
            }
        }.value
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
