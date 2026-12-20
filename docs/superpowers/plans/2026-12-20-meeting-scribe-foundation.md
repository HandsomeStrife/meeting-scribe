# MeetingScribe Foundation (Stage 1) Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** A command-line tool that records a meeting as two audio tracks (your mic and a chosen app's audio), transcribes both locally with whisper.cpp, and writes a merged, speaker-labelled transcript plus metadata to a local folder in the frozen contract format.

**Architecture:** A SwiftPM package with a pure-Swift `ScribeCore` library (domain types, the contract serialisation, transcript merge and rendering, all unit-tested), a `ScribeAudio` library wrapping AVAudioEngine and ScreenCaptureKit, a `ScribeTranscribe` library wrapping the whisper.cpp xcframework, and a `scribe-record` executable that wires them into an end-to-end manual recording. Stage 2 (separate plan) adds automatic detection, sherpa-onnx diarisation, calendar metadata, SSH delivery, and the SwiftUI menu bar app on top of these same libraries.

**Tech Stack:** Swift 6.3, SwiftPM, AVFoundation, ScreenCaptureKit, CoreAudio, whisper.cpp (prebuilt xcframework via SPM binary target), XCTest.

**Spec:** `docs/superpowers/specs/2026-12-20-local-meeting-scribe-design.md`

## Global Constraints

- Target macOS 14+, build and run on Apple Silicon (dev machine macOS 26.5).
- Unsandboxed app, signed ad-hoc or with Developer ID, never App Store.
- Audio tracks are 16 kHz mono 16-bit PCM WAV. Audio stays on the Mac; nothing is uploaded in Stage 1.
- Contract JSON uses exact snake_case field names from the spec, `schema_version` is `1`, and the contract is additive-only for future fields.
- `transcript.json` segment `speaker` is exactly one of `me`, `them`, `them-1`, `them-2`, ... `start`/`end` are seconds from meeting start.
- House style for every committed string (commit messages, code comments, user-facing text): straight quotes only, no em-dashes or en-dashes, British spelling, no decorative emoji. End each commit message with `Co-Authored-By: Claude Opus 4.8 <noreply@anthropic.com>`.

## Review Focus

Inputs and failure modes the spec implies that a happy-path test will not catch, most likely to bite first. Each has its test pinned to the owning task below.

- Near-silent or very short audio (under a second) handed to whisper must yield an empty or tiny transcript without crashing or emitting garbage timestamps. Owner: Task 8.
- The output base directory is missing or unwritable at store time: the tool must fail with a clear error and must not leave a half-written meeting folder behind. Owner: Task 6.
- The audio output device changes mid-recording (AirPods connect/disconnect): the mic capture must not crash or silently stop producing samples. Owner: Task 9.
- whisper segment text with leading/trailing spaces and the `[_BEG_]`/blank special tokens must be trimmed so merged output is clean. Owner: Task 8 (mapping lives in Task 4's `labelSegments`).
- Two segments from different tracks sharing an identical `start` must both survive the merge in a stable, deterministic order (`me` before `them`). Owner: Task 4.

---

### Task 1: Package scaffold and ScribeCore domain models

**Files:**
- Create: `Package.swift`
- Create: `Sources/ScribeCore/Models.swift`
- Create: `.gitignore`
- Test: `Tests/ScribeCoreTests/ModelsTests.swift`

**Interfaces:**
- Produces:
  - `enum SpeakerLabel: Codable, Equatable { case me; case them; case themSpeaker(Int) }` with `var wireValue: String` giving `"me"`, `"them"`, `"them-1"`; encodes/decodes as that single string.
  - `struct RawSegment: Equatable { let start: Double; let end: Double; let text: String; let avgLogprob: Double }`
  - `struct TranscriptSegment: Codable, Equatable { let start: Double; let end: Double; let speaker: SpeakerLabel; let text: String; let confidence: Double? }` encoding keys `start,end,speaker,text,confidence`.
  - `struct TranscriptDocument: Codable, Equatable { let schemaVersion: Int; let meetingID: String; let segments: [TranscriptSegment] }` encoding keys `schema_version,meeting_id,segments`.
  - `struct Participant: Codable, Equatable { let name: String; let email: String?; let isSelf: Bool; let organizer: Bool }` keys `name,email,self,organizer`.
  - `struct CalendarEventRef: Codable, Equatable { let id: String; let title: String; let matchedBy: String }` keys `id,title,matched_by`.
  - `struct SourceApp: Codable, Equatable { let name: String; let bundleID: String }` keys `name,bundle_id`.
  - `struct MeetingMetadata: Codable, Equatable` with keys exactly: `schema_version, meeting_id, title, title_source, source_app, platform_guess, started_at, ended_at, duration_seconds, speaker_count_them, mic_device, participants, calendar_event, app_version, host`; `participants` and `calendar_event` are optional and omitted when nil.

- [ ] **Step 1: Write the failing test** in `ModelsTests.swift`:

```swift
func test_speakerLabel_wireValues() {
    XCTAssertEqual(SpeakerLabel.me.wireValue, "me")
    XCTAssertEqual(SpeakerLabel.them.wireValue, "them")
    XCTAssertEqual(SpeakerLabel.themSpeaker(2).wireValue, "them-2")
}
func test_speakerLabel_codableRoundTripsThroughString() throws {
    let data = try JSONEncoder().encode([SpeakerLabel.themSpeaker(1)])
    XCTAssertEqual(String(decoding: data, as: UTF8.self), "[\"them-1\"]")
    XCTAssertEqual(try JSONDecoder().decode([SpeakerLabel].self, from: data), [.themSpeaker(1)])
}
func test_metadata_omitsNilParticipantsAndUsesSnakeCase() throws {
    let m = MeetingMetadata.fixtureWithoutParticipants()  // helper in test
    let obj = try JSONSerialization.jsonObject(with: JSONEncoder().encode(m)) as! [String: Any]
    XCTAssertNotNil(obj["schema_version"]); XCTAssertNotNil(obj["duration_seconds"])
    XCTAssertNil(obj["participants"]); XCTAssertNil(obj["calendar_event"])
}
```

- [ ] **Step 2: Run and verify it fails** — Run: `swift test --filter ScribeCoreTests.ModelsTests`. Expected: FAIL (types undefined).
- [ ] **Step 3: Implement** the `Package.swift` (products: libraries `ScribeCore`, test target `ScribeCoreTests`; platforms `.macOS(.v14)`) and the types above in `Models.swift`. `SpeakerLabel` uses a custom `init(from:)`/`encode(to:)` parsing the `them-N` form. Optional fields use the default encoder behaviour with `encodeIfPresent`. Add a Swift `.gitignore` (`.build/`, `*.xcodeproj`, `.DS_Store`).
- [ ] **Step 4: Run and verify it passes** — Run: `swift test --filter ScribeCoreTests.ModelsTests`. Expected: PASS.
- [ ] **Step 5: Commit** `Package.swift`, `Sources/ScribeCore/Models.swift`, tests, `.gitignore` as "feat: scaffold package and core contract models".

---

### Task 2: Meeting ID and slug

**Files:**
- Create: `Sources/ScribeCore/MeetingID.swift`
- Test: `Tests/ScribeCoreTests/MeetingIDTests.swift`

**Interfaces:**
- Produces: `func makeMeetingID(title: String?, start: Date, calendar: Calendar, timeZone: TimeZone) -> String` returning `"yyyyMMdd-HHmmss-<slug>"` in the given time zone; with no usable title, the trailing `-<slug>` is omitted. `func slugify(_ s: String, maxLength: Int = 60) -> String`.

- [ ] **Step 1: Write the failing test:**

```swift
func test_slugify_lowercasesHyphenatesCollapsesAndTrims() {
    XCTAssertEqual(slugify("Catch-up: Saara and Dan"), "catch-up-saara-and-dan")
    XCTAssertEqual(slugify("  Multiple   spaces!!  "), "multiple-spaces")
}
func test_makeMeetingID_formatsTimestampThenSlug() {
    let d = DateComponents(calendar: .init(identifier: .gregorian), timeZone: TimeZone(identifier: "Europe/London"),
                           year: 2026, month: 12, day: 20, hour: 14, minute: 3, second: 5).date!
    XCTAssertEqual(makeMeetingID(title: "Catch-up: Saara and Dan", start: d, calendar: .init(identifier: .gregorian),
                                 timeZone: TimeZone(identifier: "Europe/London")!),
                   "20261220-140305-catch-up-saara-and-dan")
}
func test_makeMeetingID_withoutTitle_hasNoTrailingSlug() { /* asserts id == "20261220-140305" */ }
```

- [ ] **Step 2: Run and verify it fails.** Run: `swift test --filter MeetingIDTests`.
- [ ] **Step 3: Implement** `slugify` (fold to ASCII, lowercase, map any run of non-`[a-z0-9]` to a single `-`, trim leading/trailing `-`, cap length on a word boundary) and `makeMeetingID` using a fixed `DateFormatter` with the given time zone.
- [ ] **Step 4: Run and verify it passes.**
- [ ] **Step 5: Commit** as "feat: meeting id and slug generation".

---

### Task 3: Title cleaner and platform guess

**Files:**
- Create: `Sources/ScribeCore/TitleCleaner.swift`
- Test: `Tests/ScribeCoreTests/TitleCleanerTests.swift`

**Interfaces:**
- Produces: `enum MeetingPlatform: String { case googleMeet = "google-meet", teams, zoom, unknown }`; `func cleanMeetingTitle(_ raw: String) -> String` stripping trailing service suffixes; `func guessPlatform(fromURLOrTitle s: String) -> MeetingPlatform`.

- [ ] **Step 1: Write the failing test:**

```swift
func test_cleanTitle_stripsServiceSuffixes() {
    XCTAssertEqual(cleanMeetingTitle("Catch-up: Saara and Dan - Google Meet"), "Catch-up: Saara and Dan")
    XCTAssertEqual(cleanMeetingTitle("Weekly sync | Microsoft Teams"), "Weekly sync")
    XCTAssertEqual(cleanMeetingTitle("Zoom Meeting"), "Zoom Meeting") // nothing to strip
}
func test_guessPlatform() {
    XCTAssertEqual(guessPlatform(fromURLOrTitle: "https://meet.google.com/abc-defg-hij"), .googleMeet)
    XCTAssertEqual(guessPlatform(fromURLOrTitle: "teams.microsoft.com/l/meetup"), .teams)
    XCTAssertEqual(guessPlatform(fromURLOrTitle: "random tab"), .unknown)
}
```

- [ ] **Step 2: Run and verify it fails.**
- [ ] **Step 3: Implement** with a table of `(regex suffix, platform)` for Meet/Teams/Zoom and substring matching for `guessPlatform`.
- [ ] **Step 4: Run and verify it passes.**
- [ ] **Step 5: Commit** as "feat: meeting title cleaning and platform guess".

---

### Task 4: Segment labelling and transcript merge

**Files:**
- Create: `Sources/ScribeCore/TranscriptMerge.swift`
- Test: `Tests/ScribeCoreTests/TranscriptMergeTests.swift`

**Interfaces:**
- Consumes: `RawSegment`, `TranscriptSegment`, `SpeakerLabel` (Task 1).
- Produces:
  - `func labelSegments(_ raw: [RawSegment], as speaker: SpeakerLabel) -> [TranscriptSegment]` which trims each `text`, drops segments whose trimmed text is empty, and sets `confidence = min(1, max(0, exp(avgLogprob)))`.
  - `func mergeTranscript(me: [TranscriptSegment], them: [TranscriptSegment]) -> [TranscriptSegment]` sorted by `start` ascending, ties broken so `me` precedes `them*`, otherwise stable by input order.

- [ ] **Step 1: Write the failing test:**

```swift
func test_labelSegments_trimsDropsEmptyAndSetsConfidence() {
    let raw = [RawSegment(start: 0, end: 1, text: "  hello ", avgLogprob: -0.2),
               RawSegment(start: 1, end: 2, text: "   ", avgLogprob: -0.1)]
    let out = labelSegments(raw, as: .me)
    XCTAssertEqual(out.count, 1)
    XCTAssertEqual(out[0].text, "hello")
    XCTAssertEqual(out[0].speaker, .me)
    XCTAssertEqual(out[0].confidence!, exp(-0.2), accuracy: 1e-9)
}
func test_merge_sortsByStart_meBeforeThemOnTie_stable() {
    let me = [TranscriptSegment(start: 0, end: 1, speaker: .me, text: "a", confidence: nil)]
    let them = [TranscriptSegment(start: 0, end: 1, speaker: .them, text: "b", confidence: nil),
                TranscriptSegment(start: 2, end: 3, speaker: .them, text: "c", confidence: nil)]
    XCTAssertEqual(mergeTranscript(me: me, them: them).map(\.text), ["a", "b", "c"])
}
```

- [ ] **Step 2: Run and verify it fails.**
- [ ] **Step 3: Implement** both functions; use an index-stable sort (decorate with original index).
- [ ] **Step 4: Run and verify it passes.**
- [ ] **Step 5: Commit** as "feat: segment labelling and stable transcript merge".

---

### Task 5: Markdown renderer

**Files:**
- Create: `Sources/ScribeCore/MarkdownRenderer.swift`
- Test: `Tests/ScribeCoreTests/MarkdownRendererTests.swift`

**Interfaces:**
- Consumes: `MeetingMetadata`, `TranscriptSegment`, `SpeakerLabel`.
- Produces: `func renderMarkdown(metadata: MeetingMetadata, segments: [TranscriptSegment], timeZone: TimeZone) -> String`; helpers `func hms(_ seconds: Double) -> String` -> `"HH:MM:SS"`, `func humanDuration(_ seconds: Int) -> String` -> `"55m"` / `"1h 05m"`, and speaker display `me -> "Me"`, `them -> "Them"`, `them-N -> "Speaker N"`.

- [ ] **Step 1: Write the failing test** asserting exact output for a fixture meeting (title header line, the `date start to end TZ · duration · platform` line, then `[00:00:12] Me: ...` lines), plus:

```swift
func test_hms_and_duration() {
    XCTAssertEqual(hms(12), "00:00:12"); XCTAssertEqual(hms(3661), "01:01:01")
    XCTAssertEqual(humanDuration(3307), "55m"); XCTAssertEqual(humanDuration(3907), "1h 05m")
}
func test_speakerDisplay() { /* them-1 -> "Speaker 1" */ }
```

- [ ] **Step 2: Run and verify it fails.**
- [ ] **Step 3: Implement** the renderer. Platform label maps the enum to "Google Meet"/"Microsoft Teams"/"Zoom"/omitted-for-unknown.
- [ ] **Step 4: Run and verify it passes.**
- [ ] **Step 5: Commit** as "feat: transcript markdown renderer".

---

### Task 6: Transcript store (contract folder writer)

**Files:**
- Create: `Sources/ScribeCore/TranscriptStore.swift`
- Test: `Tests/ScribeCoreTests/TranscriptStoreTests.swift`

**Interfaces:**
- Consumes: `TranscriptDocument`, `MeetingMetadata` (Task 1), `renderMarkdown` (Task 5).
- Produces: `struct TranscriptStore { init(baseDirectory: URL) }` with `func write(document: TranscriptDocument, metadata: MeetingMetadata, markdown: String) throws -> URL` creating `<base>/<meeting_id>/` containing `transcript.json`, `transcript.md`, `meta.json`, `status.json` (status `{"state":"local"}`), and returning the folder URL. JSON is pretty-printed with sorted keys. Writes are atomic; on any failure the partial folder is removed and the error rethrown.

- [ ] **Step 1: Write the failing test:**

```swift
func test_write_createsAllFilesAndRoundTrips() throws {
    let base = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    let url = try TranscriptStore(baseDirectory: base).write(document: .fixture, metadata: .fixture, markdown: "# x")
    XCTAssertTrue(FileManager.default.fileExists(atPath: url.appendingPathComponent("meta.json").path))
    let back = try JSONDecoder().decode(TranscriptDocument.self,
              from: Data(contentsOf: url.appendingPathComponent("transcript.json")))
    XCTAssertEqual(back, .fixture)
}
func test_write_toUnwritableBase_throwsAndLeavesNothing() throws {
    let base = URL(fileURLWithPath: "/System/thisshouldnotbewritable-\(UUID())")
    XCTAssertThrowsError(try TranscriptStore(baseDirectory: base).write(document: .fixture, metadata: .fixture, markdown: "x"))
    XCTAssertFalse(FileManager.default.fileExists(atPath: base.path))  // Review Focus: no half-written folder
}
```

- [ ] **Step 2: Run and verify it fails.**
- [ ] **Step 3: Implement**; write into a temp sibling folder then `moveItem` into place, cleaning up the temp folder on throw.
- [ ] **Step 4: Run and verify it passes.**
- [ ] **Step 5: Commit** as "feat: local transcript store in contract layout".

---

### Task 7: 16 kHz mono WAV writer

**Files:**
- Create: `Sources/ScribeAudio/WavWriter.swift`
- Create: `Sources/ScribeAudio/` target in `Package.swift` (depends on `ScribeCore`)
- Test: `Tests/ScribeAudioTests/WavWriterTests.swift`

**Interfaces:**
- Produces: `struct WavWriter { init(url: URL, sampleRate: Int = 16000, channels: Int = 1) throws }` with `func append(_ samples: [Int16]) throws` and `func finalize() throws` (patches the RIFF/data sizes in the header). Convenience `static func write(_ samples: [Int16], to url: URL) throws`.

- [ ] **Step 1: Write the failing test:**

```swift
func test_wav_headerReportsMono16kAndCorrectDataLength() throws {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID()).wav")
    try WavWriter.write([Int16](repeating: 0, count: 16000), to: url)  // 1 second
    let d = try Data(contentsOf: url)
    XCTAssertEqual(d.subdata(in: 0..<4), Data("RIFF".utf8))
    // sampleRate at offset 24 (LE UInt32) == 16000; numChannels at 22 == 1; dataLen at 40 == 32000
}
```

- [ ] **Step 2: Run and verify it fails.**
- [ ] **Step 3: Implement** a canonical 44-byte PCM WAV header plus streamed data, finalising sizes with a `FileHandle` seek. Parse offsets in the test by reading little-endian integers.
- [ ] **Step 4: Run and verify it passes.**
- [ ] **Step 5: Commit** as "feat: 16kHz mono PCM wav writer".

---

### Task 8: whisper.cpp integration and transcriber

**Files:**
- Modify: `Package.swift` (add `WhisperFramework` binary target and `ScribeTranscribe` target)
- Create: `Sources/ScribeTranscribe/WhisperTranscriber.swift`
- Create: `Scripts/fetch-whisper-model.sh`
- Create: `Tests/ScribeTranscribeTests/WhisperTranscriberTests.swift`
- Create (test fixture): `Tests/ScribeTranscribeTests/Fixtures/jfk.wav` (16k mono, bundled from whisper.cpp samples)

**Interfaces:**
- Consumes: `RawSegment` (Task 1).
- Produces: `final class WhisperTranscriber { init(modelPath: URL) throws }` with `func transcribe(wav url: URL, language: String = "en") throws -> [RawSegment]`, each `RawSegment` carrying whisper segment `t0/t1` converted to seconds and the segment's average token logprob.

Notes for the implementer: add the whisper xcframework as a SwiftPM `binaryTarget` pointing at the current whisper.cpp release `whisper-vX.Y.Z-xcframework.zip` with its published checksum (confirm the latest at build time; the smoke test is the gate). Model the Swift wrapper on whisper.cpp's `examples/whisper.swiftui/.../LibWhisper.swift`: `whisper_init_from_file_with_params`, `whisper_full` over a `[Float]` buffer, then iterate `whisper_full_n_segments` / `whisper_full_get_segment_t0` / `_t1` / `_get_segment_text`, and average `whisper_full_get_token_p` across the segment's tokens for the logprob proxy. `fetch-whisper-model.sh` downloads `ggml-large-v3-turbo.bin` into `~/Library/Application Support/MeetingScribe/models/` (default model; overridable by arg).

- [ ] **Step 1: Write the failing smoke test:**

```swift
func test_transcribe_jfk_producesExpectedWordsAndMonotonicTimestamps() throws {
    let model = ModelLocator.testModelPath()  // skips test with clear message if model not present
    let segs = try WhisperTranscriber(modelPath: model).transcribe(wav: fixture("jfk.wav"))
    XCTAssertFalse(segs.isEmpty)
    XCTAssertTrue(segs.map(\.text).joined(separator: " ").lowercased().contains("country"))
    XCTAssertTrue(zip(segs, segs.dropFirst()).allSatisfy { $0.end <= $1.start + 0.001 })
}
func test_transcribe_nearSilence_returnsFewOrNoSegmentsWithoutCrashing() throws {
    // 0.3s of silence -> empty or tiny, no throw  (Review Focus: short/near-silent audio)
    let url = makeSilentWav(seconds: 0.3)
    XCTAssertNoThrow(try WhisperTranscriber(modelPath: ModelLocator.testModelPath()).transcribe(wav: url))
}
```

- [ ] **Step 2: Run and verify it fails** (framework/target absent, then wrapper undefined). Run: `swift test --filter WhisperTranscriberTests`.
- [ ] **Step 3: Implement** the Package.swift targets, the model fetch script, and the wrapper. Load the WAV to `[Float]` via `AVAudioFile`/manual PCM read (16k mono expected). Guard a nil context into a thrown error.
- [ ] **Step 4: Run and verify it passes** after fetching the model once (`Scripts/fetch-whisper-model.sh`). Expected: PASS.
- [ ] **Step 5: Commit** as "feat: whisper.cpp transcriber with smoke test".

---

### Task 9: Microphone recorder

**Files:**
- Create: `Sources/ScribeAudio/MicRecorder.swift`
- Test: `Tests/ScribeAudioTests/MicRecorderTests.swift`

**Interfaces:**
- Produces: `final class MicRecorder` with `func start(writingTo url: URL) throws`, `func stop() -> RecordingResult` where `struct RecordingResult { let url: URL; let startHostTime: UInt64; let frameCount: Int }`. Captures the default input via `AVAudioEngine`, converts to 16 kHz mono `Int16` with `AVAudioConverter`, and streams to a `WavWriter`. Registers for `AVAudioEngineConfigurationChange` so a device change reconfigures the tap instead of crashing.

- [ ] **Step 1: Write the test** (environment-gated, since mic needs permission and hardware):

```swift
func test_micRecorder_configurationChangeDoesNotCrashOrStop() throws {
    try XCTSkipUnless(AudioTestEnv.micAvailable)   // Review Focus: device change mid-recording
    let r = MicRecorder()
    try r.start(writingTo: tmpWav())
    NotificationCenter.default.post(name: .AVAudioEngineConfigurationChange, object: nil)
    Thread.sleep(forTimeInterval: 0.5)
    let res = r.stop()
    XCTAssertGreaterThan(res.frameCount, 0)
}
```

- [ ] **Step 2: Run and verify it fails** (skips without mic, else fails undefined).
- [ ] **Step 3: Implement** the recorder; the configuration-change handler re-installs the input tap. Record `startHostTime` from the first buffer's `AVAudioTime` for Task 11's clock alignment.
- [ ] **Step 4: Run and verify it passes** (or skips cleanly in CI; must pass when run locally with mic granted).
- [ ] **Step 5: Commit** as "feat: microphone recorder to 16kHz mono wav".

---

### Task 10: System-audio recorder (ScreenCaptureKit, app-scoped) + isolation spike

**Files:**
- Create: `Sources/ScribeAudio/SystemAudioRecorder.swift`
- Create: `docs/superpowers/notes/audio-isolation-spike.md`
- Test: `Tests/ScribeAudioTests/SystemAudioRecorderTests.swift`

**Interfaces:**
- Produces: `final class SystemAudioRecorder` with `func start(appBundleID: String, writingTo url: URL) async throws` and `func stop() async -> RecordingResult`. Uses `SCShareableContent` to find the `SCRunningApplication` for `appBundleID`, builds an `SCContentFilter` including only that app, an `SCStreamConfiguration` with `capturesAudio = true` and minimal video that is discarded, converts audio sample buffers to 16 kHz mono `Int16`, and streams to a `WavWriter`.

- [ ] **Step 1: Spike first.** Record 10 seconds of a known app's audio two ways, document findings in `audio-isolation-spike.md`: (a) ScreenCaptureKit app-scoped audio, (b) a Core Audio process tap (`CATapDescription`, macOS 14.4+). Decide which isolates a single app's audio most cleanly and note the browser same-process limitation from the spec. Implement the winner. If neither isolates at app level, record the fallback decision in the note before coding.
- [ ] **Step 2: Write the test** (environment-gated on Screen Recording permission):

```swift
func test_systemAudio_recordsChosenAppToValidWav() async throws {
    try XCTSkipUnless(AudioTestEnv.screenRecordingGranted)
    let r = SystemAudioRecorder()
    try await r.start(appBundleID: AudioTestEnv.toneAppBundleID, writingTo: tmpWav())
    try await Task.sleep(for: .seconds(2))
    let res = await r.stop()
    XCTAssertGreaterThan(res.frameCount, 0)   // valid non-empty 16k mono wav
}
```

- [ ] **Step 3: Run and verify it fails/skips**, then **implement** the chosen path.
- [ ] **Step 4: Run and verify it passes** locally with Screen Recording granted.
- [ ] **Step 5: Commit** the spike note and recorder as "feat: app-scoped system audio recorder".

---

### Task 11: Capture orchestrator (two-stream, common clock)

**Files:**
- Create: `Sources/ScribeAudio/AudioCapture.swift`
- Test: `Tests/ScribeAudioTests/AudioCaptureTests.swift`

**Interfaces:**
- Consumes: `MicRecorder` (Task 9), `SystemAudioRecorder` (Task 10).
- Produces: `actor AudioCapture` with `func start(appBundleID: String, into directory: URL) async throws` and `func stop() async throws -> CaptureResult` where `struct CaptureResult { let micURL: URL; let themURL: URL; let startedAt: Date; let endedAt: Date }`. Both recorders start as close together as possible; segments are already meeting-relative because each track starts at capture start, so no cross-track offset is needed beyond starting them together.

- [ ] **Step 1: Write the test** (gated): start, feed ~2s, stop; assert both WAV files exist, are non-empty, and `endedAt > startedAt`.
- [ ] **Step 2: Run and verify it fails/skips.**
- [ ] **Step 3: Implement** the actor; start both recorders, await both stops, return paths and wall-clock bounds.
- [ ] **Step 4: Run and verify it passes** locally.
- [ ] **Step 5: Commit** as "feat: two-stream capture orchestrator".

---

### Task 12: `scribe-record` executable (end-to-end manual pipeline)

**Files:**
- Modify: `Package.swift` (add `scribe-record` executable target depending on all three libraries)
- Create: `Sources/scribe-record/main.swift`
- Test: manual (documented verification), plus a unit test for argument parsing.

**Interfaces:**
- Consumes: `AudioCapture`, `WhisperTranscriber`, `labelSegments`, `mergeTranscript`, `renderMarkdown`, `TranscriptStore`, `makeMeetingID`, `cleanMeetingTitle`.
- Produces: a CLI `scribe-record --app <bundleID> [--title <t>] [--model <path>] [--out <dir>] [--seconds <n>]` that records until the duration elapses or SIGINT, transcribes both tracks (mic as `me`, system as `them`), merges, builds `MeetingMetadata` (with `speaker_count_them` = 1, `participants`/`calendar_event` omitted in Stage 1), and writes the meeting folder; prints the folder path.

- [ ] **Step 1: Write the failing test** for a pure `parseArguments([String]) -> RecordOptions` function (defaults, required `--app`, duration parsing). Keep the test on the parser only.
- [ ] **Step 2: Run and verify it fails.**
- [ ] **Step 3: Implement** `main.swift` wiring the pipeline, and `parseArguments`. Default `--out` to `~/Library/Application Support/MeetingScribe/recordings`.
- [ ] **Step 4: Verify** — unit: `swift test --filter RecordOptions`. Manual end-to-end: run `swift run scribe-record --app com.google.Chrome --title "Test call" --seconds 30` during a short real Meet/Teams call, grant the mic and screen-recording prompts, then confirm the printed folder contains `transcript.md` with both `Me:` and `Them:` lines, and that `transcript.json`/`meta.json` parse. Record the result in the commit body.
- [ ] **Step 5: Commit** as "feat: scribe-record end-to-end manual pipeline".

---

## Stage 2 roadmap (planned in full after Stage 1 is proven)

Built on these same libraries, in a separate plan:

- Detection engine: CoreAudio `kAudioDevicePropertyDeviceIsRunningSomewhere` listener, meeting-app/browser-tab confirmation (Apple Events + Accessibility), CoreMediaIO camera hint, a debounce state machine (pure, unit-tested in `ScribeCore`), and the minimum-length discard.
- Diarisation: `ScribeDiarize` wrapping sherpa-onnx offline diarisation on the `them` track, model fetch, and a pure overlap-alignment function in `ScribeCore` that maps diarisation speakers onto the `them` whisper segments to produce `them-1`, `them-2`.
- Metadata: EventKit calendar matching (pure selection logic in `ScribeCore`, EventKit lookup in a thin layer), participant extraction, title resolution preferring the calendar event.
- Delivery: pure `scp`/`ssh` argument construction and the retry-queue state machine in `ScribeCore`, with a thin process-exec layer; staging-then-atomic-rename and the `.complete` marker; per-meeting delivery state.
- App: SwiftUI `MenuBarExtra` with state, current-meeting panel, history, settings, and the permissions panel; `make_app.sh` to assemble and ad-hoc sign the `.app` bundle with `LSUIElement` and TCC usage strings.
- Polish: edge cases from the spec, retention, device-change handling, packaging.
