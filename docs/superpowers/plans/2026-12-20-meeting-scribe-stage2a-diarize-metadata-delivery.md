# MeetingScribe Stage 2a: diarisation, calendar metadata, delivery

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Upgrade the local pipeline so the far side is split into distinct speakers (sherpa-onnx), the transcript metadata is enriched with the meeting's calendar participants and title (EventKit), and the finished transcript is delivered to cerberus over SSH under the frozen contract, with a retry queue. All wired into the existing `scribe-record` CLI.

**Architecture:** Three new seams on the Stage 1 libraries. Pure, unit-tested logic lands in `ScribeCore` (diarisation-to-segment alignment, calendar-event selection, SSH command construction, the retry-queue state machine). Thin platform layers wrap the services: `ScribeDiarize` (sherpa-onnx C API), `ScribeCalendar` (EventKit), `ScribeDelivery` (ssh/scp via Process). `scribe-record` composes them. The menu-bar app and automatic detection are a later plan (Stage 2b).

**Tech Stack:** Swift 6.3, SwiftPM, sherpa-onnx (SwiftPM package, C API), EventKit, Foundation Process, XCTest.

**Spec:** `docs/superpowers/specs/2026-12-20-local-meeting-scribe-design.md`

## Global Constraints

- All Stage 1 global constraints carry forward (macOS 14+, Apple Silicon, unsandboxed, 16 kHz mono WAV, exact snake_case contract fields, house writing style with the Co-Authored-By trailer).
- The cerberus drop-folder contract is fixed: per meeting, upload a folder `<basePath>/<meeting_id>/` containing exactly `transcript.md`, `transcript.json`, `meta.json`; audio is not uploaded. Default `basePath` is `/srv/apps/transcripts/storage/incoming`. Upload into `<basePath>/.staging/<meeting_id>/` then atomically `mv` into place, and write a `.complete` marker last.
- Transport uses `/usr/bin/scp` and `/usr/bin/ssh` with `-F <ssh config, default ~/.ssh/config>`, `-o BatchMode=yes`, `-o ConnectTimeout=<n>`, and an optional `-i <identity>`. The destination host is an SSH alias (default `cerberus`).
- Speaker labels remain `me`, `them`, `them-1`, `them-2`, ...; diarisation only ever subdivides the far side. If diarisation is unavailable or fails, the far side stays `them` and the pipeline still completes.
- `participants` and `calendar_event` are omitted from `meta.json` when no event matches; the contract is additive.

## Review Focus

- A far-side track with only one speaker (or silence) must not be over-split: diarisation producing zero or one cluster yields at most `them-1`, and an empty `them` track yields no far-side segments. Owner: Task 1 and Task 2.
- A `them` transcript segment that overlaps no diarisation segment must keep a valid label (`them`) rather than crash or produce `them-0`. Owner: Task 1.
- No calendar event matches the meeting window: `participants`/`calendar_event` are omitted and `title`/`title_source` fall back cleanly. Owner: Task 3.
- Several calendar events overlap the window: selection is deterministic (best time overlap, then title similarity), never a coin toss. Owner: Task 3.
- The destination host is unreachable or scp fails: the error is clear, the meeting is queued for retry, the local copy is untouched, and a partially uploaded folder never appears as a completed `<meeting_id>/` (staging-then-rename guarantees this). Owner: Task 4 and Task 5.
- Re-delivering the same `meeting_id` (a retry after a partial failure) must overwrite staging cleanly and still end in one complete folder. Owner: Task 4 and Task 5.

---

### Task 1: Diarisation-to-segment alignment (ScribeCore, pure)

**Files:**
- Create: `Sources/ScribeCore/Diarization.swift`
- Test: `Tests/ScribeCoreTests/DiarizationTests.swift`

**Interfaces:**
- Consumes: `TranscriptSegment`, `SpeakerLabel` (Stage 1).
- Produces:
  - `struct DiarizationSegment: Equatable, Sendable { let speaker: Int; let start: Double; let end: Double }` (sherpa's 0-based cluster index).
  - `func applyDiarization(to themSegments: [TranscriptSegment], diarization: [DiarizationSegment]) -> [TranscriptSegment]`: every input segment is assumed labelled `.them`; each is relabelled to `.themSpeaker(k)` using the diarisation segment it overlaps most in time. `k` is 1-based, assigned to distinct sherpa clusters in order of first appearance across the output ordered by segment start. A segment overlapping no diarisation segment keeps `.them`. Non-`them` inputs are returned unchanged.
  - `func distinctThemSpeakerCount(_ segments: [TranscriptSegment]) -> Int`: number of distinct `them-N` labels present.

- [ ] **Step 1: Write the failing test:**

```swift
func test_applyDiarization_labelsByMaxOverlapInFirstAppearanceOrder() {
    let them = [seg(0, 2), seg(2, 4), seg(4, 6)].map { $0.them() } // helper: .them segments
    let diar = [DiarizationSegment(speaker: 5, start: 0, end: 2),    // cluster 5 first -> them-1
                DiarizationSegment(speaker: 2, start: 2, end: 4),    // cluster 2 next  -> them-2
                DiarizationSegment(speaker: 5, start: 4, end: 6)]    // cluster 5 again -> them-1
    let out = applyDiarization(to: them, diarization: diar)
    XCTAssertEqual(out.map(\.speaker), [.themSpeaker(1), .themSpeaker(2), .themSpeaker(1)])
    XCTAssertEqual(distinctThemSpeakerCount(out), 2)
}
func test_applyDiarization_segmentWithNoOverlapStaysThem() {
    let them = [seg(10, 11).them()]
    let out = applyDiarization(to: them, diarization: [DiarizationSegment(speaker: 0, start: 0, end: 1)])
    XCTAssertEqual(out[0].speaker, .them) // Review Focus: no overlap keeps `them`, no them-0
}
func test_applyDiarization_emptyInputsAreSafe() {
    XCTAssertEqual(applyDiarization(to: [], diarization: []).count, 0)
}
```

- [ ] **Step 2: Run and verify it fails.** Run: `swift test --filter ScribeCoreTests.DiarizationTests`.
- [ ] **Step 3: Implement.** Overlap of two intervals is `max(0, min(e1,e2) - max(s1,s2))`. Keep an ordered dictionary from sherpa cluster index to 1-based label as clusters first appear.
- [ ] **Step 4: Run and verify it passes.**
- [ ] **Step 5: Commit** as "feat: diarisation-to-segment speaker alignment".

---

### Task 2: sherpa-onnx diarisation wrapper (ScribeDiarize)

**Files:**
- Modify: `Package.swift` (add the sherpa-onnx package dependency, `ScribeDiarize` target + product, test target)
- Create: `Sources/ScribeDiarize/SpeakerDiarizer.swift`
- Create: `Sources/ScribeDiarize/DiarizeModelLocator.swift`
- Create: `Scripts/fetch-diarization-models.sh`
- Create: `Tests/ScribeDiarizeTests/SpeakerDiarizerTests.swift`
- Create (fixture): `Tests/ScribeDiarizeTests/Fixtures/two-speakers.wav` (16 kHz mono, two distinct voices)

**Interfaces:**
- Consumes: `DiarizationSegment` (Task 1).
- Produces:
  - `enum DiarizeModelLocator` with `modelsDirectory` (Application Support/MeetingScribe/models) and `segmentationModel` / `embeddingModel` URLs (`sherpa-segmentation.onnx`, `sherpa-embedding.onnx`).
  - `final class SpeakerDiarizer { init(segmentationModel: URL, embeddingModel: URL, clusteringThreshold: Double = 0.5) throws }` with `func diarize(wav url: URL) throws -> [DiarizationSegment]`.

Notes for the implementer: add sherpa-onnx via SwiftPM (`https://github.com/k2-fsa/sherpa-onnx`, product `sherpa-onnx`, `import SherpaOnnx`); confirm the exact product name at build time, the smoke test is the gate. Use the offline speaker diarisation C API (`SherpaOnnxCreateOfflineSpeakerDiarization` with a pyannote segmentation model, a speaker-embedding model, and `FastClustering` driven by `threshold` so the speaker count is discovered). `fetch-diarization-models.sh` downloads the pyannote segmentation model and a speaker-embedding model from the sherpa-onnx release tags and renames them to the two filenames above. Load the WAV to mono 16 kHz float the same way the whisper wrapper does (factor the loader out of Stage 1 if convenient, else duplicate minimally).

- [ ] **Step 1: Write the failing smoke test:**

```swift
func test_diarize_twoSpeakerClip_findsTwoSpeakers() throws {
    let seg = DiarizeModelLocator.segmentationModel, emb = DiarizeModelLocator.embeddingModel
    try XCTSkipUnless(FileManager.default.fileExists(atPath: seg.path)
                      && FileManager.default.fileExists(atPath: emb.path),
                      "diarisation models missing; run Scripts/fetch-diarization-models.sh")
    let out = try SpeakerDiarizer(segmentationModel: seg, embeddingModel: emb).diarize(wav: fixture("two-speakers"))
    XCTAssertGreaterThanOrEqual(Set(out.map(\.speaker)).count, 2)
    XCTAssertTrue(zip(out, out.dropFirst()).allSatisfy { $0.start <= $1.start }) // sorted by start
}
```

- [ ] **Step 2: Run and verify it fails/skips** (dependency/target absent, then wrapper undefined).
- [ ] **Step 3: Implement** the Package.swift wiring, model locator, fetch script, and the wrapper over the C API (sort result segments by start time).
- [ ] **Step 4: Run and verify it passes** after fetching models once. Expected: PASS.
- [ ] **Step 5: Commit** as "feat: sherpa-onnx speaker diarisation wrapper".

---

### Task 3: Calendar event selection (ScribeCore pure) and EventKit source (ScribeCalendar)

**Files:**
- Create: `Sources/ScribeCore/CalendarMatch.swift`
- Modify: `Package.swift` (add `ScribeCalendar` target + product, test target)
- Create: `Sources/ScribeCalendar/EventKitCalendarSource.swift`
- Test: `Tests/ScribeCoreTests/CalendarMatchTests.swift`
- Test: `Tests/ScribeCalendarTests/EventKitCalendarSourceTests.swift`

**Interfaces:**
- Consumes: `Participant` (Stage 1).
- Produces (ScribeCore):
  - `struct CandidateEvent: Equatable, Sendable { let id: String; let title: String; let start: Date; let end: Date; let participants: [Participant] }`
  - `func selectCalendarEvent(_ candidates: [CandidateEvent], meetingStart: Date, meetingEnd: Date, hintTitle: String?) -> CandidateEvent?`: choose the candidate with the greatest temporal overlap of the meeting window; break ties by closeness of `hintTitle` to the event title (case-insensitive), then by earliest start. Returns nil when no candidate overlaps at all.
- Produces (ScribeCalendar):
  - `struct EventKitCalendarSource { init(store: EKEventStore = EKEventStore()) }` with `func candidates(from: Date, to: Date) async throws -> [CandidateEvent]` which requests calendar access, fetches events in the window across all calendars, and maps each to a `CandidateEvent` (attendees to `Participant` with `isSelf`/`organizer` from the EKParticipant flags; the organizer's `name`/`email` included).

- [ ] **Step 1: Write the failing test** (pure selection):

```swift
func test_select_prefersGreatestOverlap() {
    let a = event("a", "Standup", 0, 600, [])
    let b = event("b", "Catch-up", 300, 3600, [])
    let pick = selectCalendarEvent([a, b], meetingStart: date(400), meetingEnd: date(3500), hintTitle: nil)
    XCTAssertEqual(pick?.id, "b")
}
func test_select_tieBrokenByTitleSimilarity() { /* two equal-overlap events, hintTitle picks the closer title */ }
func test_select_noOverlapReturnsNil() {
    XCTAssertNil(selectCalendarEvent([event("a", "x", 0, 60, [])], meetingStart: date(1000), meetingEnd: date(2000), hintTitle: nil))
}
```

- [ ] **Step 2: Run and verify it fails.** Run: `swift test --filter ScribeCoreTests.CalendarMatchTests`.
- [ ] **Step 3: Implement** `selectCalendarEvent` (overlap seconds; tie-break by a simple normalised title distance). Then add the `ScribeCalendar` target and `EventKitCalendarSource`.
- [ ] **Step 4: Run and verify it passes.** For the EventKit source, add `Tests/ScribeCalendarTests/EventKitCalendarSourceTests.swift` with one test gated on calendar authorisation (`try XCTSkipUnless(EKEventStore.authorizationStatus(for: .event) == .fullAccess)`) that fetches candidates for a wide window and asserts it returns without throwing; it skips cleanly where calendar access is not granted.
- [ ] **Step 5: Commit** as "feat: calendar event selection and EventKit source".

---

### Task 4: SSH delivery command construction and retry queue (ScribeCore, pure)

**Files:**
- Create: `Sources/ScribeCore/Delivery.swift`
- Test: `Tests/ScribeCoreTests/DeliveryTests.swift`

**Interfaces:**
- Produces:
  - `struct DeliveryTarget: Equatable, Sendable { let hostAlias: String; let basePath: String; let sshConfigPath: String?; let identityFile: String?; let connectTimeoutSeconds: Int }` with a default `connectTimeoutSeconds` of 15.
  - `func sshArguments(_ target: DeliveryTarget, remoteCommand: String) -> [String]`: the argv for `/usr/bin/ssh`, including `-F`, optional `-i`, `-o BatchMode=yes`, `-o ConnectTimeout=<n>`, the host, and the command.
  - `func scpArguments(_ target: DeliveryTarget, localFiles: [URL], remoteDirectory: String) -> [String]`: the argv for `/usr/bin/scp` with the same options, the files, and `host:remoteDirectory/`.
  - `func deliveryPlan(_ target: DeliveryTarget, meetingID: String, files: [URL]) -> (mkdir: [String], scp: [String], finalize: [String])`: mkdir the staging dir, scp the files into it, then a finalize command that recreates `<base>/<meeting_id>` from staging atomically and writes `.complete`.
  - `struct PendingDelivery: Equatable, Sendable { let meetingID: String; let folder: URL; var attempts: Int; var nextAttemptAt: Date }`
  - `struct DeliveryQueue: Equatable, Sendable` with `mutating func enqueue(_:)`, `mutating func markDelivered(_ meetingID: String)`, `mutating func markFailed(_ meetingID: String, now: Date)`, and `func due(now: Date) -> [PendingDelivery]`. `markFailed` increments attempts and sets `nextAttemptAt = now + backoff(attempts)`.
  - `func deliveryBackoff(attempts: Int) -> TimeInterval`: exponential from 30s, capped at 3600s.

- [ ] **Step 1: Write the failing test:**

```swift
func test_sshArguments_includeConfigBatchAndTimeout() {
    let t = DeliveryTarget(hostAlias: "cerberus", basePath: "/srv/apps/transcripts/storage/incoming",
                           sshConfigPath: "/Users/dan/.ssh/config", identityFile: nil, connectTimeoutSeconds: 15)
    let a = sshArguments(t, remoteCommand: "echo hi")
    XCTAssertEqual(a.first, "-F"); XCTAssertTrue(a.contains("BatchMode=yes"))
    XCTAssertTrue(a.contains("ConnectTimeout=15")); XCTAssertEqual(a.last, "echo hi")
    XCTAssertTrue(a.contains("cerberus"))
}
func test_deliveryPlan_stagesThenAtomicMoveThenComplete() {
    let t = DeliveryTarget(hostAlias: "cerberus", basePath: "/b", sshConfigPath: nil, identityFile: nil, connectTimeoutSeconds: 15)
    let plan = deliveryPlan(t, meetingID: "m1", files: [URL(fileURLWithPath: "/x/meta.json")])
    XCTAssertTrue(plan.scp.contains { $0.hasSuffix(":/b/.staging/m1/") })
    // finalize recreates target from staging and touches .complete
    let fin = plan.finalize.last!
    XCTAssertTrue(fin.contains("/b/.staging/m1") && fin.contains("/b/m1") && fin.contains(".complete"))
}
func test_backoff_growsAndCaps() {
    XCTAssertEqual(deliveryBackoff(attempts: 1), 30, accuracy: 0.001)
    XCTAssertGreaterThan(deliveryBackoff(attempts: 4), deliveryBackoff(attempts: 2))
    XCTAssertLessThanOrEqual(deliveryBackoff(attempts: 20), 3600)
}
func test_queue_markFailedSchedulesFutureRetry_dueFiltersByTime() {
    var q = DeliveryQueue(); let now = Date()
    q.enqueue(PendingDelivery(meetingID: "m1", folder: URL(fileURLWithPath: "/f"), attempts: 0, nextAttemptAt: now))
    XCTAssertEqual(q.due(now: now).map(\.meetingID), ["m1"])
    q.markFailed("m1", now: now)
    XCTAssertTrue(q.due(now: now).isEmpty)                      // not due until backoff elapses
    XCTAssertEqual(q.due(now: now.addingTimeInterval(31)).map(\.meetingID), ["m1"])
    q.markDelivered("m1")
    XCTAssertTrue(q.due(now: now.addingTimeInterval(10_000)).isEmpty)
}
```

- [ ] **Step 2: Run and verify it fails.** Run: `swift test --filter ScribeCoreTests.DeliveryTests`.
- [ ] **Step 3: Implement.** The finalize remote command is a single shell string: `mkdir -p <base> && rm -rf <base>/<id> && mv <base>/.staging/<id> <base>/<id> && touch <base>/<id>/.complete`. Quote paths.
- [ ] **Step 4: Run and verify it passes.**
- [ ] **Step 5: Commit** as "feat: ssh delivery command construction and retry queue".

---

### Task 5: SSH delivery executor (ScribeDelivery) with live integration test

**Files:**
- Modify: `Package.swift` (add `ScribeDelivery` target + product, test target)
- Create: `Sources/ScribeDelivery/SSHDelivery.swift`
- Test: `Tests/ScribeDeliveryTests/SSHDeliveryTests.swift`

**Interfaces:**
- Consumes: `DeliveryTarget`, `deliveryPlan` (Task 4).
- Produces: `struct SSHDelivery { init(target: DeliveryTarget) }` with `func deliver(meetingFolder: URL, meetingID: String) async throws`, which runs the mkdir, scp (of `transcript.md`, `transcript.json`, `meta.json` found in the folder), and finalize commands via `/usr/bin/ssh` and `/usr/bin/scp` through `Process`, throwing `DeliveryError.commandFailed(stderr)` on any non-zero exit.

- [ ] **Step 1: Write the failing integration test** (gated on cerberus reachability, delivers to a throwaway temp base on the host, then verifies and cleans up):

```swift
func test_deliver_toReachableHost_producesCompleteFolder() async throws {
    try XCTSkipUnless(SSHTestEnv.cerberusReachable, "cerberus not reachable over ssh")
    let base = "/tmp/scribe-it-\(UUID().uuidString)/incoming"
    let target = DeliveryTarget(hostAlias: "cerberus", basePath: base,
                                sshConfigPath: nil, identityFile: nil, connectTimeoutSeconds: 15)
    let folder = makeLocalMeetingFolder("20261220-000000-it") // writes the 3 contract files to a temp dir
    defer { SSHTestEnv.remove(base) }
    try await SSHDelivery(target: target).deliver(meetingFolder: folder, meetingID: "20261220-000000-it")
    XCTAssertTrue(SSHTestEnv.remoteExists("\(base)/20261220-000000-it/.complete"))
    XCTAssertTrue(SSHTestEnv.remoteExists("\(base)/20261220-000000-it/meta.json"))
}
```

`SSHTestEnv` is a test helper: `cerberusReachable` runs `ssh -o BatchMode=yes -o ConnectTimeout=5 cerberus true`; `remoteExists`/`remove` run `ssh cerberus test -e .../rm -rf`.

- [ ] **Step 2: Run and verify it fails/skips.**
- [ ] **Step 3: Implement** `SSHDelivery` running the three commands in order, capturing stderr. Set `ScribeDelivery` to Swift 5 language mode if Process/concurrency friction arises (consistent with ScribeAudio).
- [ ] **Step 4: Run and verify it passes** against cerberus (it is on the LAN), or skips if unreachable.
- [ ] **Step 5: Commit** as "feat: ssh delivery executor with live integration test".

---

### Task 6: Wire diarisation, calendar and delivery into scribe-record

**Files:**
- Modify: `Sources/ScribeCore/RecordOptions.swift` (new flags)
- Modify: `Sources/scribe-record/main.swift`
- Modify: `Tests/ScribeCoreTests/RecordOptionsTests.swift`

**Interfaces:**
- Consumes: everything above plus Stage 1.
- Produces: `RecordOptions` gains `diarize: Bool` (default true), `useCalendar: Bool` (default true), `deliver: Bool` (default false), `destinationHost: String` (default "cerberus"), `destinationPath: String` (default "/srv/apps/transcripts/storage/incoming"), `sshConfigPath: String?`, `identityFile: String?`. `parseRecordArguments` accepts `--no-diarize`, `--no-calendar`, `--deliver`, `--dest-host`, `--dest-path`, `--ssh-config`, `--identity`.

- [ ] **Step 1: Write the failing test** for the new flags in `RecordOptionsTests` (defaults, `--no-diarize` sets `diarize=false`, `--deliver` + `--dest-host x` parse, unknown flags still throw).
- [ ] **Step 2: Run and verify it fails.**
- [ ] **Step 3: Implement** the parser additions, then wire `main.swift`: after transcription, if `diarize` and the diarisation models exist, run `SpeakerDiarizer` on `them.wav` and `applyDiarization` to the far-side segments, else leave them `them`; set `speaker_count_them` from `distinctThemSpeakerCount` (minimum 1 when any far-side speech exists). If `useCalendar`, fetch `EventKitCalendarSource.candidates` around the meeting window and `selectCalendarEvent`; when matched, fill `participants`, prefer the event `title` (with `title_source = "calendar"`), and set `calendar_event`. If `deliver`, after writing the folder call `SSHDelivery.deliver`; on failure print a clear message and leave the local copy (the folder) in place for a later retry. Each new stage is wrapped so a failure in it never loses the recording (Stage 1 salvage behaviour preserved).
- [ ] **Step 4: Verify** — unit: `swift test --filter ScribeCoreTests.RecordOptionsTests`. Manual end-to-end (documented, on Dan's machine): fetch models, record a real multi-party call with `--deliver`, and confirm distinct `Speaker N` lines, a `participants` list in `meta.json`, and a complete `<meeting_id>/` folder on cerberus.
- [ ] **Step 5: Commit** as "feat: wire diarisation, calendar and delivery into scribe-record".

---

## Stage 2b roadmap (separate plan, after 2a)

- Detection engine: CoreAudio `kAudioDevicePropertyDeviceIsRunningSomewhere` listener, meeting-app/browser-tab confirmation, CoreMediaIO camera hint, and a pure debounce state machine in `ScribeCore`.
- SwiftUI `MenuBarExtra` app: state, current-meeting panel, history, settings, permissions panel, launch-at-login.
- Packaging: `make_app.sh` to assemble and ad-hoc sign the `.app` bundle with `LSUIElement` and the TCC usage strings, wiring the detection engine to the Stage 1 capture and the Stage 2a processing/delivery.
