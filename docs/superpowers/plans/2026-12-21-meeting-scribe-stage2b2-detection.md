# Meeting Scribe Stage 2b-2: Automatic meeting detection Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Make recording automatic: notice when Dan is in a web meeting (microphone live plus a known meeting app or browser tab), silently start recording after a debounce, and stop when the meeting ends, driving the same `RecordingCoordinator` start/stop/process path the manual buttons already use.

**Architecture:** The decision logic is pure and fully tested in `ScribeCore`: a meeting classifier (bundle ids + URL patterns → a `DetectedMeeting`) and a debounced detection state machine (`Detector`) that turns a stream of (mic-live, meeting-context, now) samples into start/stop commands. The platform plumbing lives in `MeetingScribeKit`: a CoreAudio mic-activity monitor, an Apple Events browser-tab inspector, and a `DetectionEngine` that samples both, feeds the pure `Detector`, and calls the coordinator. `RecordingCoordinator` gains an `armed`/automatic path and a short-recording discard. The app owns one `DetectionEngine`, started when auto-detect is on.

**Tech Stack:** Swift 6 / SwiftPM, CoreAudio (`AudioObjectAddPropertyListener`, `kAudioDevicePropertyDeviceIsRunningSomewhere`), Apple Events / `NSAppleScript` for browser tab reading (needs Automation TCC), AppKit `NSWorkspace`, SwiftUI, XCTest.

**Spec:** `docs/superpowers/specs/2026-12-20-local-meeting-scribe-design.md` (Detection section).

## Global Constraints

- All earlier global constraints carry forward: macOS 14+, Apple Silicon, unsandboxed, the fixed cerberus contract, house writing style with the `Co-Authored-By: Claude Opus 4.8 <noreply@anthropic.com>` commit trailer.
- Detection decisions (brainstorming, locked): primary signal is the microphone going live (`kAudioDevicePropertyDeviceIsRunningSomewhere`), confirmed by a known meeting app running OR a browser tab/URL matching a meeting service; no camera signal in this slice. On a confirmed meeting, auto-start is **silent** after the start debounce, with the menu-bar state visible and a discard control always present (no notification, no confirm-click).
- Meeting bundle ids: Zoom `us.zoom.xos`; Teams `com.microsoft.teams2`, `com.microsoft.teams`; browsers `com.google.Chrome`, `com.brave.Browser`, `com.apple.Safari`, `com.microsoft.edgemac`, `company.thebrowser.Browser`. Meeting URL hosts: `meet.google.com`, `teams.microsoft.com`, `zoom.us`.
- Debounce defaults (exposed later, hard-coded constants here): start after mic continuously live with a meeting context for **20s**; stop after mic continuously not-live (or context lost) for **30s**; discard an auto recording shorter than **60s** without processing or delivering it.
- A deny-list of bundle ids marks apps that must never trigger auto-recording.
- Manual override is absolute: automatic detection never starts while the coordinator is already busy (recording/processing/delivering), and after a manual Stop or a discard it suppresses auto-start for the rest of that mic-live session (a cooldown), so the app never fights the user.

## Review Focus

- Mic live but no meeting context (dictation, a voice note, a non-meeting call): must NOT auto-start. Owner: Task 1 (classifier returns nil) and Task 2 (start requires a context).
- A meeting tab open but mic never goes live (reading a calendar invite, a muted lobby): must NOT auto-start. Owner: Task 2.
- A brief mic blip or a notification sound under 20s: debounced away, no recording. Owner: Task 2.
- An auto recording that ends under 60s: discarded without processing or delivery, nothing sent to cerberus. Owner: Task 2 (reports duration) and Task 6 (discard path).
- A denied app (deny-list) holding the mic with a meeting tab: must NOT auto-start. Owner: Task 1.
- The browser tab cannot be read (Automation not granted, AppleScript fails): detection degrades to mic + meeting-app-running rather than crashing or hanging. Owner: Task 4 (nil on failure) and Task 1 (app-running path still classifies).
- User manually stops a meeting that is still live: detection does not immediately restart it. Owner: Task 5/Task 6 (post-stop suppression).

---

### Task 1: Meeting classifier (ScribeCore, pure)

**Files:**
- Create: `Sources/ScribeCore/MeetingClassifier.swift`
- Test: `Tests/ScribeCoreTests/MeetingClassifierTests.swift`

**Interfaces:**
- Produces:
  - `enum MeetingPlatform: String, Sendable { case googleMeet = "google-meet", teams, zoom, unknown }`
  - `struct DetectedMeeting: Equatable, Sendable { public let bundleID: String; public let title: String?; public let platform: MeetingPlatform }`
  - `struct BrowserTab: Equatable, Sendable { public let bundleID: String; public let url: String?; public let title: String? }`
  - `let meetingAppBundleIDs: Set<String>` (the native app ids: Zoom, Teams) and `let browserBundleIDs: Set<String>`.
  - `func classifyMeeting(frontTab: BrowserTab?, runningBundleIDs: [String], denyList: Set<String>) -> DetectedMeeting?`:
    1. If `frontTab` is a browser whose `url`/`title` host matches a meeting service and its bundle id is not denied → `DetectedMeeting(bundleID: tab.bundleID, title: tab.title, platform: matched)`.
    2. Else if a native meeting app (`us.zoom.xos`/Teams) is running and not denied → `DetectedMeeting(bundleID: thatApp, title: nil, platform: zoom/teams)`.
    3. Else nil. A denied bundle id is never returned.

- [ ] **Step 1: Write the failing tests:**

```swift
func test_classify_googleMeetTabDetected() {
    let tab = BrowserTab(bundleID: "com.brave.Browser", url: "https://meet.google.com/abc-defg-hij", title: "Catch-up - Google Meet")
    let m = classifyMeeting(frontTab: tab, runningBundleIDs: ["com.brave.Browser"], denyList: [])
    XCTAssertEqual(m?.platform, .googleMeet)
    XCTAssertEqual(m?.bundleID, "com.brave.Browser")
    XCTAssertEqual(m?.title, "Catch-up - Google Meet")
}
func test_classify_nonMeetingTabIsNil() {
    let tab = BrowserTab(bundleID: "com.brave.Browser", url: "https://news.ycombinator.com", title: "Hacker News")
    XCTAssertNil(classifyMeeting(frontTab: tab, runningBundleIDs: ["com.brave.Browser"], denyList: []))
}
func test_classify_nativeZoomRunningDetectedWithoutTab() {
    let m = classifyMeeting(frontTab: nil, runningBundleIDs: ["us.zoom.xos"], denyList: [])
    XCTAssertEqual(m?.platform, .zoom)
}
func test_classify_deniedAppNeverDetected() {
    let tab = BrowserTab(bundleID: "com.brave.Browser", url: "https://meet.google.com/x", title: "x")
    XCTAssertNil(classifyMeeting(frontTab: tab, runningBundleIDs: ["com.brave.Browser"], denyList: ["com.brave.Browser"]))
}
func test_classify_teamsUrlDetected() {
    let tab = BrowserTab(bundleID: "com.google.Chrome", url: "https://teams.microsoft.com/l/meetup-join/x", title: "Meeting | Microsoft Teams")
    XCTAssertEqual(classifyMeeting(frontTab: tab, runningBundleIDs: ["com.google.Chrome"], denyList: [])?.platform, .teams)
}
```

- [ ] **Step 2: Run and verify it fails.** Run: `swift test --filter ScribeCoreTests.MeetingClassifierTests`.
- [ ] **Step 3: Implement** `MeetingClassifier.swift`. Match the URL host first, falling back to the title substring (`Google Meet`/`Microsoft Teams`/`Zoom`) when the URL is nil. Reuse the existing `guessPlatform` logic if it already maps these; otherwise keep the mapping here and leave `guessPlatform` alone.
- [ ] **Step 4: Run tests and full suite.** Expected: PASS.
- [ ] **Step 5: Commit.**

---

### Task 2: Debounced detection state machine (ScribeCore, pure)

**Files:**
- Create: `Sources/ScribeCore/Detector.swift`
- Test: `Tests/ScribeCoreTests/DetectorTests.swift`

**Interfaces:**
- Consumes: `DetectedMeeting` (Task 1).
- Produces:
  - `struct DetectionConfig: Sendable { public var startDebounce: TimeInterval = 20; public var stopDebounce: TimeInterval = 30; public var minLength: TimeInterval = 60; public init() {} }`
  - `enum DetectionCommand: Equatable, Sendable { case none; case start(DetectedMeeting); case stop(durationTooShort: Bool) }`
  - `struct Detector: Sendable { public init(config: DetectionConfig = .init()); public mutating func update(micLive: Bool, meeting: DetectedMeeting?, now: Date) -> DetectionCommand }`
  - Behaviour: while idle, when `micLive && meeting != nil`, remember the instant; once that condition has held continuously for `startDebounce`, emit `.start(meeting)` once and enter recording, remembering the start time. While recording, when `!micLive || meeting == nil` holds continuously for `stopDebounce`, emit `.stop(durationTooShort: (stopInstant - startTime) < minLength)` once and return to idle. Any break in the pending condition resets that pending timer. Re-entrancy: `.start`/`.stop` are each emitted exactly once per transition; subsequent `update`s in the same phase return `.none`.

- [ ] **Step 1: Write the failing tests** (drive synthetic time; `t(s)` = `Date(timeIntervalSince1970: s)`):

```swift
func test_startsOnlyAfterDebounce() {
    var d = Detector()
    let m = DetectedMeeting(bundleID: "b", title: nil, platform: .googleMeet)
    XCTAssertEqual(d.update(micLive: true, meeting: m, now: t(0)), .none)
    XCTAssertEqual(d.update(micLive: true, meeting: m, now: t(19)), .none)
    XCTAssertEqual(d.update(micLive: true, meeting: m, now: t(20)), .start(m))
    XCTAssertEqual(d.update(micLive: true, meeting: m, now: t(25)), .none) // start fires once
}
func test_micLiveWithoutMeetingNeverStarts() {
    var d = Detector()
    XCTAssertEqual(d.update(micLive: true, meeting: nil, now: t(0)), .none)
    XCTAssertEqual(d.update(micLive: true, meeting: nil, now: t(100)), .none)
}
func test_meetingWithoutMicNeverStarts() {
    var d = Detector()
    let m = DetectedMeeting(bundleID: "b", title: nil, platform: .zoom)
    XCTAssertEqual(d.update(micLive: false, meeting: m, now: t(0)), .none)
    XCTAssertEqual(d.update(micLive: false, meeting: m, now: t(100)), .none)
}
func test_briefBlipResetsStartTimer() {
    var d = Detector()
    let m = DetectedMeeting(bundleID: "b", title: nil, platform: .zoom)
    _ = d.update(micLive: true, meeting: m, now: t(0))
    XCTAssertEqual(d.update(micLive: false, meeting: nil, now: t(10)), .none) // reset
    XCTAssertEqual(d.update(micLive: true, meeting: m, now: t(25)), .none)     // only 15s in
    XCTAssertEqual(d.update(micLive: true, meeting: m, now: t(30)), .start(m)) // 20s since t(10)
}
func test_stopsAfterStopDebounce_longEnough() {
    var d = Detector()
    let m = DetectedMeeting(bundleID: "b", title: nil, platform: .zoom)
    _ = d.update(micLive: true, meeting: m, now: t(0))
    _ = d.update(micLive: true, meeting: m, now: t(20)) // start at t20
    XCTAssertEqual(d.update(micLive: false, meeting: nil, now: t(120)), .none)
    XCTAssertEqual(d.update(micLive: false, meeting: nil, now: t(150)), .stop(durationTooShort: false))
}
func test_stopReportsTooShortUnderMinLength() {
    var d = Detector()
    let m = DetectedMeeting(bundleID: "b", title: nil, platform: .zoom)
    _ = d.update(micLive: true, meeting: m, now: t(0))
    _ = d.update(micLive: true, meeting: m, now: t(20))  // start at t20
    _ = d.update(micLive: false, meeting: nil, now: t(30))
    XCTAssertEqual(d.update(micLive: false, meeting: nil, now: t(60)), .stop(durationTooShort: true)) // 40s < 60s
}
```

- [ ] **Step 2: Run and verify it fails.**
- [ ] **Step 3: Implement** `Detector`.
- [ ] **Step 4: Run tests and full suite.** Expected: PASS.
- [ ] **Step 5: Commit.**

---

### Task 3: Microphone-activity monitor (MeetingScribeKit, platform)

**Files:**
- Create: `Sources/MeetingScribeKit/MicActivityMonitor.swift`
- Test: none meaningful (hardware/CoreAudio); any pure helper gets a test.

**Interfaces:**
- Produces: `final class MicActivityMonitor { public init(); public var onChange: ((Bool) -> Void)?; public func start(); public func stop(); public var isLive: Bool { get } }` — installs an `AudioObjectAddPropertyListener` for `kAudioDevicePropertyDeviceIsRunningSomewhere` on each input device (and the default input), coalescing to a single Bool (any input running). Calls `onChange` on the main queue when it flips.

- [ ] **Step 1:** Implement the monitor. Enumerate input devices via `kAudioHardwarePropertyDevices` filtered to those with input streams; add listeners; recompute `isLive` as the OR.
- [ ] **Step 2: Verify build.** Run: `swift build`. Manual verification (mic going live flips `isLive`) happens in Task 8.
- [ ] **Step 3: Commit.**

---

### Task 4: Browser-tab inspector (MeetingScribeKit, platform)

**Files:**
- Create: `Sources/MeetingScribeKit/BrowserInspector.swift`
- Test: `Tests/MeetingScribeKitTests/BrowserInspectorTests.swift` (pure script-selection only)

**Interfaces:**
- Consumes: `BrowserTab` (Task 1), `CaptureTargets`/`NSWorkspace`.
- Produces:
  - `enum BrowserInspector { static func frontmostBrowserTab() -> BrowserTab? }` — if the frontmost app is a known browser, run its AppleScript to get the active tab URL and title; return nil if not a browser or the script fails (Automation not granted). Chromium browsers (Chrome/Brave/Edge/Arc) share one script form; Safari another.
  - `static func script(forBundleID: String) -> String?` (pure, testable: returns the right AppleScript text for a known browser id, nil otherwise).

- [ ] **Step 1: Write the failing test:** `test_script_knownBrowsersNonNil_unknownNil` — `script(forBundleID:)` is non-nil for `com.brave.Browser`, `com.google.Chrome`, `com.apple.Safari`, and nil for `com.unknown.app`.
- [ ] **Step 2: Run and verify it fails.** Run: `swift test --filter MeetingScribeKitTests.BrowserInspectorTests`.
- [ ] **Step 3: Implement** `BrowserInspector`, executing the script via `NSAppleScript`; any error or missing permission yields nil (never throws, never blocks).
- [ ] **Step 4: Run the test and full suite; `swift build`.** Expected: PASS.
- [ ] **Step 5: Commit.**

---

### Task 5: DetectionEngine (MeetingScribeKit, platform)

**Files:**
- Create: `Sources/MeetingScribeKit/DetectionEngine.swift`
- Test: none meaningful (timers/live); the decision logic it delegates to is Task 1/2 and already tested.

**Interfaces:**
- Consumes: `MicActivityMonitor`, `BrowserInspector`, `classifyMeeting`, `Detector`, `AppSettings` (deny-list, auto-detect flag).
- Produces: `@MainActor final class DetectionEngine { public init(onStart: @escaping (DetectedMeeting) -> Void, onStop: @escaping (Bool) -> Void); public func start(); public func stop(); public func suppressUntilMicCycle() }` — starts the mic monitor; on any mic change and on a periodic (~5s) context poll, builds `BrowserTab?` from `BrowserInspector.frontmostBrowserTab()` and `runningBundleIDs` from `NSWorkspace`, calls `classifyMeeting`, feeds `Detector.update`, and invokes `onStart`/`onStop(durationTooShort:)` for the returned command. `suppressUntilMicCycle` latches detection off until the mic goes not-live then live again (the manual-override cooldown).

- [ ] **Step 1:** Implement the engine: a repeating timer for context polling plus the mic `onChange` hook, both calling one private `evaluate(now:)`. Honour the auto-detect setting and deny-list each evaluate. Implement suppression as a flag cleared on a mic not-live→live edge.
- [ ] **Step 2: Verify build.** Run: `swift build`. Live behaviour verified in Task 8.
- [ ] **Step 3: Commit.**

---

### Task 6: Coordinator automatic path, armed state, short-discard (ScribeCore + MeetingScribeKit)

**Files:**
- Modify: `Sources/ScribeCore/AppState.swift` (add `.armed`)
- Modify: `Sources/MeetingScribeKit/RecordingCoordinator.swift`
- Test: `Tests/ScribeCoreTests/AppStateTests.swift` (armed mapping), `Tests/MeetingScribeKitTests/` (pure discard helper)

**Interfaces:**
- `AppActivity` gains `case armed` with its own `iconName` (`"ear"`) and `label` (`"Listening"`).
- `RecordingCoordinator` gains:
  - `public func setArmed(_ on: Bool)` — reflects the engine listening (idle↔armed), never overriding a busy state.
  - `public func startAutomatic(_ meeting: DetectedMeeting)` — same as `startManual` but uses `meeting.bundleID`/`meeting.title`, sets an `autoStarted` flag.
  - `public func autoStop(durationTooShort: Bool)` — if `durationTooShort`, discard the capture without processing or delivery (reuse the discard path, no cerberus send); else run the normal stop/process/deliver.
  - After any manual `stop()`/`discardCurrent()` on an auto-started meeting, call the engine's `suppressUntilMicCycle()` so detection does not immediately restart.
  - `func shouldDiscardShort(_ tooShort: Bool) -> Bool` — trivial pure helper, tested.
- The engine is wired in Task 8; the coordinator exposes these entry points now.

- [ ] **Step 1: Write failing tests:** `AppStateTests` — `.armed.label == "Listening"` and a non-empty, distinct `iconName`; a `shouldDiscardShort` test.
- [ ] **Step 2: Run and verify they fail.**
- [ ] **Step 3: Implement** the `.armed` case and the coordinator methods. The short-discard path deletes the temp capture dir and returns to idle/armed without writing a meeting folder.
- [ ] **Step 4: Run tests and full suite; `swift build`.** Expected: PASS.
- [ ] **Step 5: Commit.**

---

### Task 7: Settings and UI for auto-detect (MeetingScribe, GUI, manual-verify)

**Files:**
- Modify: `Sources/MeetingScribeKit/Settings.swift` (add `autoDetect: Bool` default true, `denyList: [String]`)
- Modify: `Sources/MeetingScribe/Views/SettingsView.swift` (auto-detect toggle, deny-list editor)
- Modify: `Sources/MeetingScribe/Views/MenuContentView.swift` (show the `armed`/Listening state)

**Interfaces:**
- `AppSettings.autoDetect` and `AppSettings.denyList` (stored as a `[String]` in UserDefaults).
- Settings pane: a "Detect meetings automatically" toggle and a simple deny-list add/remove of bundle ids.

- [ ] **Step 1:** Add the settings and the controls. Pure settings round-trip through UserDefaults as elsewhere.
- [ ] **Step 2: Verify build and full suite.** Run: `swift build && swift test`. Expected: compiles, no regression.
- [ ] **Step 3: Commit.**

---

### Task 8: Wire the engine into the app, package, end-to-end manual verification

**Files:**
- Modify: `Sources/MeetingScribe/MeetingScribeApp.swift` / `RecordingCoordinator` (own a `DetectionEngine`, start it when `autoDetect` is on, stop it when off)
- Modify: `Resources/MeetingScribe-Info.plist` if an Apple Events usage string needs refining
- Modify: a `docs/` note on the detection behaviour

**Interfaces:**
- The coordinator (or app) creates one `DetectionEngine(onStart: { coordinator.startAutomatic($0) }, onStop: { coordinator.autoStop(durationTooShort: $0) })`, toggled by the `autoDetect` setting, and arms/disarms the UI via `setArmed`.

- [ ] **Step 1:** Wire it, guarding that detection never starts while busy and respects suppression.
- [ ] **Step 2: Build the bundle.** Run: `bash Scripts/make_app.sh`. Expected: signed app builds and launches.
- [ ] **Step 3: Manual end-to-end (Dan's machine).** With auto-detect on and Automation granted for the browser: join a Meet/Teams call; confirm the icon goes idle → Listening → (after ~20s) Recording without a click; leave the call; confirm it auto-stops after ~30s and the meeting processes and delivers; confirm a <60s call is discarded with nothing sent; confirm a non-meeting mic use (voice note) does not record; confirm a manual Stop during a live meeting does not immediately restart; confirm a denied app never triggers. Record results in the ledger (environment-gated).
- [ ] **Step 4: Commit** the wiring and docs note.

---

## Notes for the executor

- Tasks 1, 2, and the pure bits of 6 are the tested core and carry the detection correctness (every Review Focus item maps to them). Tasks 3, 4, 5, 7, 8 are platform/GUI/packaging, unit-tested only where pure logic appears and otherwise verified by the explicit manual steps on Dan's machine, as in Stage 2b-1.
- The CoreAudio mic monitor, the Apple Events tab read, and live detection cannot run in a headless/tmux session; they need the signed `.app` and a real call, so their verification is Dan's manual pass (Task 8), mirroring every prior hardware/permission-bound slice.
- Keep manual override absolute: when in doubt, detection yields to the user. The suppression-after-stop and never-start-while-busy rules exist so the app never fights a human decision.
