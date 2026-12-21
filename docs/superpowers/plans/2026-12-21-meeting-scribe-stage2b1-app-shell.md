# Meeting Scribe Stage 2b-1: Menu-bar app shell, manual record, queue-draining delivery Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Ship an installable, ad-hoc-signed macOS menu-bar `.app` that a human can grant permissions to, record a meeting by hand, and have the transcript processed locally and delivered to cerberus with a persistent retry queue, reusing the Stage 1/2a pipeline unchanged.

**Architecture:** New pure logic lands in `ScribeCore` (delivery-status model, persistent delivery queue, a pure driver tick, meeting-history listing, the app-state model). The transcribe/diarise/calendar/merge/write orchestration that currently lives inside the `scribe-record` CLI is extracted into a new `ScribePipeline` library and called by both the CLI and the app, so there is one processing path. A new SwiftUI `MenuBarExtra` executable target `MeetingScribe` composes `ScribeAudio` + `ScribePipeline` + `ScribeCore` behind a `RecordingCoordinator`, and `Scripts/make_app.sh` wraps the built binary into a signed `.app` bundle. Automatic detection is deliberately out of scope here (Stage 2b-2); this slice records only on an explicit button press.

**Tech Stack:** Swift 6 / SwiftPM, SwiftUI `MenuBarExtra`, ServiceManagement (`SMAppService`) for launch-at-login, AVFoundation / ScreenCaptureKit / EventKit / ApplicationServices for permission status, Foundation, XCTest. Reuses whisper.cpp and sherpa-onnx via the existing libraries.

**Spec:** `docs/superpowers/specs/2026-12-20-local-meeting-scribe-design.md` (UI, delivery contract, permissions, packaging sections).

## Global Constraints

- All earlier global constraints carry forward: macOS 14+, Apple Silicon, **unsandboxed**, 16 kHz mono WAV, the exact snake_case contract fields, house writing style with the `Co-Authored-By: Claude Opus 4.8 <noreply@anthropic.com>` commit trailer.
- The cerberus drop-folder contract is fixed and unchanged: per meeting a folder `<basePath>/<meeting_id>/` containing exactly `transcript.md`, `transcript.json`, `meta.json`; audio is never uploaded; stage into `<basePath>/.staging/<meeting_id>/` then atomically `mv` into place and write `.complete` last; default `basePath` `/srv/apps/transcripts/storage/incoming`.
- Transport unchanged: `/usr/bin/scp` and `/usr/bin/ssh` with `-F <ssh config, default ~/.ssh/config>`, `-o BatchMode=yes`, `-o ConnectTimeout=<n>`, optional `-i <identity>`, host alias default `cerberus`.
- The app ships as an unsandboxed `.app`, ad-hoc signed (`codesign --sign -`), `LSUIElement` true (menu-bar only, no Dock icon), with usage strings for Microphone, Calendars and Apple Events. Screen Recording has no usage string; it is a system-driven prompt on first `SCStream`.
- Speaker labels and the additive contract rules are unchanged. The app adds no new contract fields.
- Local store stays `~/Library/Application Support/MeetingScribe/recordings/<meeting_id>/` holding `mic.wav`, `them.wav`, the three contract files, and `status.json`. The persistent delivery queue lives at `~/Library/Application Support/MeetingScribe/delivery-queue.json`.

## Review Focus

- `status.json` must reflect the real delivery outcome, not a constant. Stage 1 always wrote `"state":"local"` even after a successful upload; after this slice it reads `local` before delivery, `delivered` after success, `failed` after a failed attempt. Owner: Task 1 and Task 3.
- The persistent delivery queue must survive an app restart, and a missing or corrupt `delivery-queue.json` must degrade to an empty queue rather than crash the app on launch. Owner: Task 2.
- A delivery that keeps failing must back off (30s doubling, capped at 3600s), stay retryable, and never touch or lose the local copy. Owner: Task 3.
- The history list must skip a recording folder with a missing or malformed `meta.json`/`status.json` rather than throw and blank the whole list. Owner: Task 4.
- Manual record with no target app chosen, or a chosen app that is not running/capturable, must fail with a clear message and leave no half-written meeting folder. Owner: Task 8.
- A `.app` launched from Finder inherits no shell `PATH` and no SSH agent. Delivery must either work (absolute `/usr/bin` paths, default `~/.ssh` keys) or surface the passphrase/agent problem as an actionable error, never hang. Owner: Task 8 and Task 9.

---

### Task 1: Delivery status model and the status.json fix (ScribeCore, pure)

**Files:**
- Create: `Sources/ScribeCore/DeliveryStatus.swift`
- Modify: `Sources/ScribeCore/TranscriptStore.swift` (write a `StatusDoc`, not an inline dict)
- Test: `Tests/ScribeCoreTests/DeliveryStatusTests.swift`

**Interfaces:**
- Consumes: `scribeJSONEncoder()` (Stage 1).
- Produces:
  - `enum DeliveryState: String, Codable, Sendable { case local, delivered, failed }`
  - `struct StatusDoc: Codable, Equatable, Sendable { public var state: DeliveryState; public var attempts: Int; public var lastError: String?; public init(state:DeliveryState, attempts:Int = 0, lastError:String? = nil) }` with snake_case coding keys (`last_error`).
  - `func writeStatus(_ doc: StatusDoc, toFolder folder: URL) throws` (writes `status.json` atomically).
  - `func readStatus(inFolder folder: URL) -> StatusDoc?` (nil when absent or malformed).
- `TranscriptStore.write` keeps writing `status.json`, but as `StatusDoc(state: .local)` encoded through `writeStatus`, so the file shape is owned in one place.

- [ ] **Step 1: Write the failing test:**

```swift
func test_statusDoc_encodesSnakeCaseAndRoundTrips() throws {
    let doc = StatusDoc(state: .failed, attempts: 2, lastError: "timeout")
    let data = try scribeJSONEncoder().encode(doc)
    let json = String(decoding: data, as: UTF8.self)
    XCTAssertTrue(json.contains("\"last_error\""))
    XCTAssertTrue(json.contains("\"state\" : \"failed\""))
    let back = try JSONDecoder().decode(StatusDoc.self, from: data) // decoder uses convertFromSnakeCase
    XCTAssertEqual(back, doc)
}
func test_writeAndReadStatus_roundTripsInFolder() throws {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: dir) }
    try writeStatus(StatusDoc(state: .delivered), toFolder: dir)
    XCTAssertEqual(readStatus(inFolder: dir)?.state, .delivered)
}
func test_readStatus_missingOrMalformedIsNil() throws {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: dir) }
    XCTAssertNil(readStatus(inFolder: dir))
    try Data("not json".utf8).write(to: dir.appendingPathComponent("status.json"))
    XCTAssertNil(readStatus(inFolder: dir))
}
```

- [ ] **Step 2: Run and verify it fails.** Run: `swift test --filter ScribeCoreTests.DeliveryStatusTests`. Expected: FAIL (types undefined).
- [ ] **Step 3: Implement `DeliveryStatus.swift`** with the types and free functions above. Match the existing decoder convention used by `TranscriptDocument`/`MeetingMetadata` tests (a `JSONDecoder` with `keyDecodingStrategy = .convertFromSnakeCase`); if those tests use an explicit `CodingKeys` instead, follow that same style for consistency.
- [ ] **Step 4: Point `TranscriptStore.write` at `writeStatus(StatusDoc(state: .local), ...)`** in place of the inline `["state": "local"]` dict, so the file is produced by one code path.
- [ ] **Step 5: Run the test and the full suite.** Run: `swift test`. Expected: PASS, no regression.
- [ ] **Step 6: Commit.**

```bash
git add Sources/ScribeCore/DeliveryStatus.swift Sources/ScribeCore/TranscriptStore.swift Tests/ScribeCoreTests/DeliveryStatusTests.swift
git commit -m "Add DeliveryState/StatusDoc and own status.json in one writer"
```

---

### Task 2: Persistent delivery queue (ScribeCore, pure)

**Files:**
- Modify: `Sources/ScribeCore/Delivery.swift` (add `Codable` to `PendingDelivery` and `DeliveryQueue`; add load/save)
- Test: `Tests/ScribeCoreTests/DeliveryQueuePersistenceTests.swift`

**Interfaces:**
- Consumes: `DeliveryQueue`, `PendingDelivery` (Stage 2a).
- Produces:
  - `PendingDelivery: Codable` and `DeliveryQueue: Codable` (the private `items` array encodes under key `items`; add explicit `CodingKeys`/`init(from:)` if the private stored property needs it).
  - `func loadDeliveryQueue(from url: URL) -> DeliveryQueue` (empty queue when the file is missing or cannot be decoded; never throws).
  - `func saveDeliveryQueue(_ queue: DeliveryQueue, to url: URL) throws` (atomic write).

- [ ] **Step 1: Write the failing test:**

```swift
func test_queue_savesAndLoadsRoundTrip() throws {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID()).json")
    defer { try? FileManager.default.removeItem(at: url) }
    var q = DeliveryQueue()
    q.enqueue(PendingDelivery(meetingID: "m1", folder: URL(fileURLWithPath: "/tmp/m1"),
                              attempts: 1, nextAttemptAt: Date(timeIntervalSince1970: 1000)))
    try saveDeliveryQueue(q, to: url)
    XCTAssertEqual(loadDeliveryQueue(from: url), q)
}
func test_loadQueue_missingFileIsEmpty() {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID()).json")
    XCTAssertEqual(loadDeliveryQueue(from: url).all.count, 0)
}
func test_loadQueue_corruptFileIsEmpty() throws {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID()).json")
    defer { try? FileManager.default.removeItem(at: url) }
    try Data("{ broken".utf8).write(to: url)
    XCTAssertEqual(loadDeliveryQueue(from: url).all.count, 0)
}
```

- [ ] **Step 2: Run and verify it fails.** Run: `swift test --filter ScribeCoreTests.DeliveryQueuePersistenceTests`. Expected: FAIL.
- [ ] **Step 3: Implement** the `Codable` conformances and the two free functions.
- [ ] **Step 4: Run the test and full suite.** Run: `swift test`. Expected: PASS.
- [ ] **Step 5: Commit.**

---

### Task 3: Pure delivery-driver tick (ScribeCore, pure)

**Files:**
- Create: `Sources/ScribeCore/DeliveryDriver.swift`
- Test: `Tests/ScribeCoreTests/DeliveryDriverTests.swift`

**Interfaces:**
- Consumes: `DeliveryQueue`, `PendingDelivery`, `deliveryBackoff(attempts:)`, `DeliveryState`.
- Produces:
  - `enum DeliveryOutcome: Equatable, Sendable { case delivered; case failed(String) }`
  - `struct DeliveryEvent: Equatable, Sendable { public let meetingID: String; public let outcome: DeliveryOutcome; public let newState: DeliveryState; public let attempts: Int }`
  - `func drainDueDeliveries(queue: inout DeliveryQueue, now: Date, deliver: (PendingDelivery) -> DeliveryOutcome) -> [DeliveryEvent]`: for each item `due(now:)`, call `deliver`; on `.delivered` call `queue.markDelivered` and emit an event with `newState: .delivered`; on `.failed` call `queue.markFailed(_, now:)` and emit `newState: .failed` with the post-increment attempts. Items not due are left untouched and produce no event. Ordering of events follows `due(now:)` order.

- [ ] **Step 1: Write the failing test:**

```swift
func test_drain_deliversDueRemovesFromQueue() {
    var q = DeliveryQueue()
    q.enqueue(PendingDelivery(meetingID: "ok", folder: URL(fileURLWithPath: "/tmp/ok"),
                              attempts: 0, nextAttemptAt: Date(timeIntervalSince1970: 0)))
    let events = drainDueDeliveries(queue: &q, now: Date(timeIntervalSince1970: 10)) { _ in .delivered }
    XCTAssertEqual(events.map(\.outcome), [.delivered])
    XCTAssertEqual(events.first?.newState, .delivered)
    XCTAssertTrue(q.all.isEmpty)
}
func test_drain_failedBacksOffAndStays() {
    var q = DeliveryQueue()
    let now = Date(timeIntervalSince1970: 100)
    q.enqueue(PendingDelivery(meetingID: "x", folder: URL(fileURLWithPath: "/tmp/x"),
                              attempts: 0, nextAttemptAt: Date(timeIntervalSince1970: 0)))
    let events = drainDueDeliveries(queue: &q, now: now) { _ in .failed("timeout") }
    XCTAssertEqual(events.first?.newState, .failed)
    XCTAssertEqual(q.all.first?.attempts, 1)
    XCTAssertEqual(q.all.first?.nextAttemptAt, now.addingTimeInterval(deliveryBackoff(attempts: 1)))
    XCTAssertTrue(q.due(now: now).isEmpty) // backed off, not immediately due
}
func test_drain_skipsNotDue() {
    var q = DeliveryQueue()
    q.enqueue(PendingDelivery(meetingID: "later", folder: URL(fileURLWithPath: "/tmp/l"),
                              attempts: 0, nextAttemptAt: Date(timeIntervalSince1970: 10_000)))
    var called = false
    let events = drainDueDeliveries(queue: &q, now: Date(timeIntervalSince1970: 1)) { _ in called = true; return .delivered }
    XCTAssertFalse(called); XCTAssertTrue(events.isEmpty); XCTAssertEqual(q.all.count, 1)
}
```

- [ ] **Step 2: Run and verify it fails.** Run: `swift test --filter ScribeCoreTests.DeliveryDriverTests`. Expected: FAIL.
- [ ] **Step 3: Implement `drainDueDeliveries`** and the two types.
- [ ] **Step 4: Run the test and full suite.** Expected: PASS.
- [ ] **Step 5: Commit.**

---

### Task 4: Meeting-history listing (ScribeCore, pure)

**Files:**
- Create: `Sources/ScribeCore/MeetingSummary.swift`
- Test: `Tests/ScribeCoreTests/MeetingSummaryTests.swift`

**Interfaces:**
- Consumes: `MeetingMetadata`, `readStatus` (Task 1), the `scribeJSONEncoder`/decoder convention.
- Produces:
  - `struct MeetingSummary: Equatable, Sendable { public let meetingID: String; public let title: String; public let startedAt: Date; public let durationSeconds: Int; public let speakerCountThem: Int; public let deliveryState: DeliveryState; public let folder: URL }`
  - `func listMeetings(inBaseDirectory baseDirectory: URL) -> [MeetingSummary]`: enumerate immediate subfolders (ignore `.staging` and dotfiles), decode each `meta.json`, read `status.json` (default `.local` when absent), skip any folder whose `meta.json` is missing or undecodable, sort by `startedAt` descending.

- [ ] **Step 1: Write the failing test** (build two folders on disk, one valid with a `meta.json`, one with a broken `meta.json`; assert only the valid one is returned, with its `deliveryState` read from `status.json`, and that `.staging` is ignored).

```swift
func test_listMeetings_readsValidSkipsBrokenSortsDesc() throws { /* temp dir with 2 good + 1 broken + .staging; assert count==2, order newest-first, broken skipped */ }
func test_listMeetings_defaultsDeliveryStateToLocalWhenNoStatus() throws { /* folder with meta.json, no status.json -> .local */ }
```

- [ ] **Step 2: Run and verify it fails.** Run: `swift test --filter ScribeCoreTests.MeetingSummaryTests`.
- [ ] **Step 3: Implement** `MeetingSummary` and `listMeetings`, reusing the project's decoder convention and `readStatus`.
- [ ] **Step 4: Run the test and full suite.** Expected: PASS.
- [ ] **Step 5: Commit.**

---

### Task 5: App-state model (ScribeCore, pure)

**Files:**
- Create: `Sources/ScribeCore/AppState.swift`
- Test: `Tests/ScribeCoreTests/AppStateTests.swift`

**Interfaces:**
- Produces:
  - `enum AppActivity: Equatable, Sendable { case idle; case recording(since: Date); case processing(meetingID: String?); case delivering; case error(String) }`
  - `extension AppActivity { public var iconName: String { ... }; public var label: String { ... } }` mapping each case to an SF Symbol name and a short human label (idle "Idle", recording "Recording", processing "Transcribing", delivering "Delivering", error "Error"). These strings are the only UI copy owned in the pure layer so they can be asserted.

- [ ] **Step 1: Write the failing test** asserting `iconName` and `label` for each case, and that `recording(since:)` with two different dates are equal only when the dates match.
- [ ] **Step 2: Run and verify it fails.**
- [ ] **Step 3: Implement.**
- [ ] **Step 4: Run the test and full suite.** Expected: PASS.
- [ ] **Step 5: Commit.**

---

### Task 6: Extract the processing pipeline into ScribePipeline (integration) and reuse it in the CLIs

**Files:**
- Create: `Sources/ScribePipeline/MeetingProcessor.swift`
- Create: `Sources/ScribePipeline/ProcessOptions.swift`
- Modify: `Package.swift` (new library target `ScribePipeline` depending on `ScribeCore`, `ScribeTranscribe`, `ScribeDiarize`, `ScribeCalendar`; v5 language mode)
- Modify: `Sources/scribe-record/ScribeRecord.swift` and `Sources/scribe-retx/main.swift` to call `MeetingProcessor` instead of inlining the pipeline
- Test: `Tests/ScribePipelineTests/MeetingProcessorTests.swift` (smoke, gated on models present, mirroring `SpeakerDiarizerTests`)

**Interfaces:**
- Consumes: `CaptureResult`-shaped inputs (two WAV URLs + start/end `Date`), `WhisperTranscriber`, `labelSegments`, `SpeakerDiarizer`, `DiarizeModelLocator`, `applyDiarization`, `distinctThemSpeakerCount`, `mergeTranscript`, `renderMarkdown`, `EventKitCalendarSource`, `selectCalendarEvent`, `makeMeetingID`, `MeetingMetadata`, `TranscriptDocument`, `TranscriptStore`.
- Produces:
  - `struct ProcessOptions: Sendable { public var modelPath: URL; public var diarize: Bool; public var useCalendar: Bool; public var title: String?; public var appBundleID: String; public var outDirectory: URL; public init(...) }`
  - `struct ProcessResult: Sendable { public let folder: URL; public let meetingID: String }`
  - `struct MeetingProcessor { public init(); public func process(micURL: URL, themURL: URL, startedAt: Date, endedAt: Date, options: ProcessOptions) async throws -> ProcessResult }` — the exact body currently in `ScribeRecord.main` between "Transcribing" and writing the folder, including the best-effort diarisation and calendar steps and the `title_source` resolution. No behaviour change.
- The CLIs keep their own argument parsing, capture (record) / WAV-reading (retx), WAV-moving, and delivery; only the middle (transcribe → write folder) moves into `MeetingProcessor`.

- [ ] **Step 1: Write the failing smoke test:** `test_process_producesFolderWithContractFiles` — skipped unless a whisper model and the diarisation models are present (reuse the gating style from `SpeakerDiarizerTests`); feed the committed two-speaker fixture as both tracks, assert the returned folder contains `transcript.md`, `transcript.json`, `meta.json`, and `meeting_id` is non-empty.
- [ ] **Step 2: Run and verify it fails** (module/type undefined). Run: `swift test --filter ScribePipelineTests`.
- [ ] **Step 3: Create the target and move the code.** Add `ScribePipeline` to `Package.swift`. Move the orchestration into `MeetingProcessor.process`. Delete the moved code from `ScribeRecord.swift` and have it call the processor; do the same for `scribe-retx`.
- [ ] **Step 4: Verify.** Run: `swift build` (both CLIs link). Run: `swift test` (smoke test passes where models exist, otherwise skips; nothing else regresses). Manually confirm `swift run scribe-record` still prints usage, and `scribe-retx` still accepts its flags.
- [ ] **Step 5: Commit.**

---

### Task 7: Permissions status and launch-at-login (app layer)

**Files:**
- Create: `Sources/MeetingScribe/Permissions.swift`
- Create: `Sources/MeetingScribe/LaunchAtLogin.swift`
- Modify: `Package.swift` (new `executableTarget` `MeetingScribe`, created here, depending on `ScribeCore`, `ScribeAudio`, `ScribePipeline`, `ScribeDelivery`; v5 language mode)
- Test: `Tests/MeetingScribeTests/PermissionsTests.swift` (only the pure mapping below)

**Interfaces:**
- Produces:
  - `enum PermissionKind: CaseIterable, Sendable { case microphone, screenRecording, calendars, accessibility, appleEvents }` with `var title: String` and `var settingsURL: URL` (the `x-apple.systempreferences:` deep link for each pane).
  - `enum PermissionStatus: Sendable { case granted, denied, notDetermined, unknown }`
  - `struct Permissions { public static func status(of kind: PermissionKind) -> PermissionStatus; public static func request(_ kind: PermissionKind) async }` using `AVCaptureDevice.authorizationStatus(for: .audio)`, `CGPreflightScreenCaptureAccess()`, `EKEventStore.authorizationStatus(for: .event)`, `AXIsProcessTrusted()`, and an Apple Events probe. `request` triggers the OS prompt where one exists (mic, calendars, `CGRequestScreenCaptureAccess`).
  - `enum LaunchAtLogin { public static var isEnabled: Bool { get }; public static func set(_ on: Bool) throws }` via `SMAppService.mainApp.register()/unregister()`.
- The only unit-tested part is the pure `title`/`settingsURL` mapping; the live status calls are verified manually in Task 9.

- [ ] **Step 1: Write the failing test** asserting every `PermissionKind` has a non-empty `title` and a `settingsURL` whose scheme is `x-apple.systempreferences`.
- [ ] **Step 2: Run and verify it fails.**
- [ ] **Step 3: Implement** both files and add the `MeetingScribe` target to `Package.swift`.
- [ ] **Step 4: Verify.** Run: `swift test --filter MeetingScribeTests.PermissionsTests` then `swift build`. Expected: PASS and the app target compiles.
- [ ] **Step 5: Commit.**

---

### Task 8: RecordingCoordinator and the MenuBarExtra UI (app, GUI, manual-verify)

**Files:**
- Create: `Sources/MeetingScribe/MeetingScribeApp.swift` (`@main` `App` with a `MenuBarExtra`)
- Create: `Sources/MeetingScribe/RecordingCoordinator.swift` (`@MainActor final class ... : ObservableObject`)
- Create: `Sources/MeetingScribe/CaptureTargets.swift` (list running, capturable apps for the manual picker)
- Create: `Sources/MeetingScribe/Views/MenuContentView.swift`, `Views/RecentMeetingsView.swift`, `Views/SettingsView.swift`, `Views/PermissionsView.swift`
- Create: `Sources/MeetingScribe/Settings.swift` (`UserDefaults`-backed app settings: target app, model name, diarise on/off, cerberus host/basePath/ssh config/identity, keep-audio)
- Test: none new that is meaningful at the GUI layer; the coordinator leans on the pure types already tested. Any genuinely pure helper added here (e.g. formatting elapsed time) gets a unit test in `Tests/MeetingScribeTests`.

**Interfaces:**
- Consumes: `AudioCapture`, `MeetingProcessor`/`ProcessOptions`/`ProcessResult`, `SSHDelivery`/`DeliveryTarget`, `DeliveryQueue` + `loadDeliveryQueue`/`saveDeliveryQueue` + `drainDueDeliveries`, `writeStatus`/`StatusDoc`, `listMeetings`/`MeetingSummary`, `AppActivity`, `Permissions`, `LaunchAtLogin`, `Settings`.
- `RecordingCoordinator` responsibilities:
  - `@Published var activity: AppActivity` and `@Published var meetings: [MeetingSummary]`.
  - `func startManual()`: resolve the target app from `Settings` (or the current frontmost capturable app); create a temp capture dir; `AudioCapture.start`; set `.recording(since:)`. A missing/not-running target throws and sets `.error` with a clear message; no folder is created.
  - `func stop()`: `AudioCapture.stop()`; set `.processing`; on a background task run `MeetingProcessor.process`; move `mic.wav`/`them.wav` into the result folder; write `StatusDoc(.local)`; enqueue a `PendingDelivery`; persist the queue; then run a delivery pass.
  - `func discardCurrent()`: stop capture and delete the temp dir without processing.
  - `func deliverNow()` / timer tick: `drainDueDeliveries` with a `deliver` closure that calls `SSHDelivery.deliver`; translate each `DeliveryEvent` into `writeStatus` on that meeting's folder; persist the queue; refresh `meetings`. Runs on a repeating timer (default 60s) and once at launch.
  - `func retry(_ meetingID:)`, `func reveal(_:)`, `func openTranscript(_:)`, `func delete(_:)` for the history rows.
- The `MenuBarExtra` label is the `activity.iconName` SF Symbol; the content is `MenuContentView` showing the current-meeting panel (elapsed, Stop, "not a meeting, discard") when recording, the recent-meetings list, and buttons into Settings and Permissions.

- [ ] **Step 1:** Build the coordinator and views. Where a pure helper appears (elapsed-time formatting, target-app resolution rules), write its unit test first per TDD.
- [ ] **Step 2: Verify build.** Run: `swift build`. Expected: the app target compiles. Run `swift test` to confirm no regression.
- [ ] **Step 3: Manual smoke (Dan's machine, after Task 9 packaging):** launch the app, press Record against a browser, speak, press Stop, confirm a meeting appears in the list, `status.json` goes `local` then `delivered`, and the folder lands on cerberus. This step is checked off during Task 9's manual verification, not here.
- [ ] **Step 4: Commit.**

---

### Task 9: Packaging, signing, and end-to-end manual verification

**Files:**
- Create: `Scripts/make_app.sh`
- Create: `Resources/MeetingScribe-Info.plist`
- Create: `Resources/MeetingScribe.entitlements`
- Create: `Resources/menubar-icon` assets (placeholder SF Symbol is used at runtime; a `.icns` app icon is optional placeholder)
- Modify: `README` or `docs/` note on building and installing the app

**Interfaces / contents:**
- `make_app.sh`: `swift build -c release --product MeetingScribe`, assemble `MeetingScribe.app/Contents/{MacOS,Resources}`, copy the binary, copy `Info.plist` (with `LSUIElement=true`, `CFBundleIdentifier` e.g. `local.meetingscribe`, `NSMicrophoneUsageDescription`, `NSCalendarsUsageDescription`, `NSAppleEventsUsageDescription`, `LSMinimumSystemVersion=14.0`), then `codesign --force --deep --options runtime --entitlements Resources/MeetingScribe.entitlements --sign - MeetingScribe.app`. Print the path and an `open`/install hint. Output under `build/` (git-ignored).
- `MeetingScribe.entitlements`: unsandboxed (no `com.apple.security.app-sandbox`); no special entitlements required beyond what ad-hoc signing allows, since the app is unsandboxed and talks to subprocesses and `~/.ssh` freely.

- [ ] **Step 1:** Write `make_app.sh`, the `Info.plist`, and the entitlements.
- [ ] **Step 2: Build the bundle.** Run: `bash Scripts/make_app.sh`. Expected: a signed `MeetingScribe.app`; `codesign -dv` shows an ad-hoc signature; `spctl`/Gatekeeper is not required for a locally built personal tool.
- [ ] **Step 3: Manual end-to-end (Dan's machine).** Install/launch the `.app`; confirm a menu-bar icon appears and there is no Dock icon (`LSUIElement`). Open the Permissions panel; grant Microphone, Screen Recording, Calendars, Accessibility and Automation via the deep links; confirm statuses flip to granted. Press Record against a live browser meeting, speak, press Stop. Confirm: the activity icon walks idle → recording → processing → delivering; a meeting row appears with the real title; `status.json` ends `delivered`; the `<meeting_id>/` folder with the three contract files and `.complete` is on cerberus; `participants` is now populated from the calendar (the `.app` has a grantable Calendar identity, unlike the CLI). Toggle launch-at-login and confirm `SMAppService` reflects it.
- [ ] **Step 4:** Record the manual results in the ledger (these are environment-gated and cannot run in CI), then commit the scripts and resources.

```bash
git add Scripts/make_app.sh Resources/
git commit -m "Package MeetingScribe.app: make_app.sh, Info.plist, ad-hoc signing"
```

---

## Notes for the executor

- Tasks 1 to 5 are pure and fully TDD'd; Task 6 is a behaviour-preserving extraction verified by the existing CLIs plus a gated smoke test; Tasks 7 to 9 are the platform/GUI/packaging layer, unit-tested only where pure logic appears and otherwise verified by the explicit manual steps on Dan's machine (the same pattern as the Stage 1/2a capture and calendar code).
- Automatic detection (CoreAudio mic-live listener, meeting-app/tab confirmation, CoreMediaIO camera hint, debounce state machine) and its wiring into `RecordingCoordinator.startManual`'s automatic counterpart are Stage 2b-2, a separate plan. This slice must leave a clean seam: detection will later call the same `start`/`stop`/process path the manual buttons use.
