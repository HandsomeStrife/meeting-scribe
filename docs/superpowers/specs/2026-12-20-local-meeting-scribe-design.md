# Local meeting scribe: design

Date: 2026-12-20
Status: approved (verbally, in brainstorming); builder-checked 2026-12-20
Working name: MeetingScribe (placeholder, rename later)

## Intent and the why

Dan runs business meetings on Teams and Google Meet, usually plain conversations. He loses track of what was said and what he agreed to do. He wants his own private version of Granola or Otter: a Mac menu bar app that notices when he is in a meeting, records and transcribes it automatically, and gets the transcript onto his server (cerberus) so a separate piece of work can summarise it and turn the action items into tasks on his project boards.

The example he gave is a HappyScribe summary email: themed sections of bullets plus an Action Items list where each item is attributed to a person. That output is the end goal of the whole pipeline, but the summarising and board-pushing are explicitly out of scope for this build. This build produces the raw material for it: an accurate, speaker-separated transcript delivered to a known folder on cerberus, with metadata, under a fixed contract.

## Goals

- Detect automatically when Dan is in a web meeting (Teams, Google Meet, Zoom), with minimal false positives.
- Record both sides of the call: his microphone and the meeting app's audio.
- Transcribe locally and offline with whisper.cpp. No audio leaves the machine.
- Separate speakers: "Me" for Dan (free, because it is his mic track), and distinct labels for each voice on the far side via local diarisation.
- Deliver a finished transcript plus metadata to a folder on cerberus over SSH, under a fixed, documented contract so a second developer can build the cerberus-side summariser against it.
- Live quietly in the menu bar with clear state, manual override, and a list of past meetings.

## Non-goals

- Summarising the transcript. That is the cerberus worker's job.
- Pushing action items to project boards (Trello, etc.). Also the cerberus worker.
- Real-time / live transcription during the call. Transcription runs in a batch after the call ends.
- Putting real names to far-side speakers. The app outputs anonymous labels (Speaker 1, 2); naming is inferred downstream by the summariser or corrected by a human.
- Any platform other than macOS. Any user other than Dan.

## Anti-goals (what would make this a failure even if it technically works)

- Recording things that are not meetings (voice notes, dictation, a video playing).
- Sending audio off the machine, ever, without an explicit opt-in.
- Silent failures that lose a meeting. A failed upload must be visible and retryable; local copies are the source of truth.

## Constraints

- macOS 13+ for ScreenCaptureKit system-audio capture. Target is macOS 14+ (dev machine is 26.5, Apple Silicon).
- Requires TCC permissions the user must grant: Microphone, Screen Recording (for system audio), Automation/Accessibility (to read the meeting title from the browser or app window), and Calendars (to read attendees via EventKit).
- Delivery depends on `ssh`/`scp` reaching cerberus. cerberus is `192.168.0.234` on the LAN via the `cerberus` SSH alias, key auth. A GUI app launched from Finder does not inherit the shell environment or the SSH agent, so key handling must be explicit (see Delivery).
- No separate Anthropic API key or bill: summarisation is out of scope, so there is no LLM call in this app at all.

## Approaches considered

### Language and architecture

- Pure Swift (chosen). Roughly 80% of the app is talking to Apple frameworks that are Swift-first and delegate-heavy: CoreAudio, CoreMediaIO, ScreenCaptureKit, MenuBarExtra. whisper.cpp (C++) and sherpa-onnx (C API) link in cleanly through a bridging target. Least glue, least pain.
- Pure Rust (rejected). CoreMediaIO has no usable wrapper and ScreenCaptureKit's async/delegate design fights the Rust bindings. Most of the effort would go into FFI glue rather than the app.
- Hybrid Swift + Rust core (rejected for this build). There is no portable business logic heavy enough to justify it, now that summarisation is out of scope.

### Recording

- Two-stream (chosen). Capture the microphone and the meeting app's audio as two separate tracks, transcribe each independently, and merge by timestamp. This gives clean Me-versus-Them separation for free and is the right input for the downstream summariser.
- Single mixed file (rejected). Simpler, but produces a flat, unattributed wall of text, which defeats the point.

### Far-side speaker separation (diarisation)

- sherpa-onnx offline diarisation (chosen). A plain C API (`SherpaOnnxCreateOfflineSpeakerDiarization`) callable from Swift, pairing a pyannote segmentation ONNX model with a speaker-embedding ONNX model and clustering. Fully offline, no Python. Run on the Them track only; the Me track is already identified. Clustering uses a threshold so the number of far-side speakers is discovered rather than fixed.
- pyannote.audio (rejected). Best quality but drags in Python and PyTorch, which is heavy and against "least pain" for a menu bar app.
- None (rejected, but is the graceful-degradation path). If diarisation is disabled or fails, the far side is labelled "Them" with no sub-speakers; the pipeline still produces a usable transcript.

### Delivery

- scp over the existing `cerberus` SSH alias, staged then atomically renamed into place (chosen). Simple, uses infrastructure that already exists.
- A watched local outbox synced by a separate agent (rejected). More moving parts for no benefit on a single personal machine.

## Architecture

Components, all in one Swift app:

1. Detection engine. CoreAudio and CoreMediaIO property listeners decide when a meeting is happening.
2. Capture engine. AVAudioEngine taps the microphone; ScreenCaptureKit captures the meeting app's audio. Two 16 kHz mono WAV tracks.
3. Transcription. whisper.cpp transcribes each track with segment timestamps.
4. Diarisation. sherpa-onnx labels far-side speakers on the Them track; labels are aligned onto the Them transcript segments.
5. Merge and render. Produces `transcript.json` (structured) and `transcript.md` (readable).
6. Delivery. scp of the transcript + metadata to cerberus under the contract, with a retry queue.
7. UI. A SwiftUI `MenuBarExtra`: state, current meeting, history, settings, permission status.

### Detection

Primary signal is the microphone going live, via a CoreAudio `kAudioDevicePropertyDeviceIsRunningSomewhere` listener on input devices. macOS does not expose which process holds the mic through a clean public API, so the app confirms with heuristics rather than trusting the mic alone:

- A known meeting app is running. Bundle ids: Zoom (`us.zoom.xos`), Teams (`com.microsoft.teams2`, `com.microsoft.teams`), and browsers (`com.google.Chrome`, `com.apple.Safari`, `com.microsoft.edgemac`, `company.thebrowser.Browser`, etc.).
- For a browser, the active tab/window title or URL matches a meeting (`meet.google.com`, `teams.microsoft.com`, `zoom.us`). Read via Apple Events to the browser (AppleScript) with an Accessibility (AXUIElement) fallback. This also yields the meeting title for metadata.
- Camera in use (CoreMediaIO) raises confidence but is not required, because business calls are often audio-only.

Debounce: start recording only after the mic has been continuously live for a floor period (default 20s) with a meeting app/tab detected. This filters notification blips and short dictations. Recordings under a minimum length (default 60s) are discarded unless the user kept them. An allow/deny list lets Dan mark an app as "never record" or "always record".

Manual override is always present: the menu bar shows the live state with a Stop and a "not a meeting, discard" control, and a way to start recording by hand.

### Capture

- Microphone: `AVAudioEngine` input node tap, converted to 16 kHz mono, written to `mic.wav`.
- System audio: ScreenCaptureKit `SCStream` with an `SCContentFilter` scoped to the detected meeting application so that music and notification sounds are excluded. `capturesAudio = true`; video is requested at a minimal size and frames are discarded. Audio sample buffers are converted to 16 kHz mono and written to `them.wav`.
- 16 kHz mono is what both whisper.cpp and sherpa-onnx consume, so the stored tracks double as the archive. No separate high-rate copy is kept, to save space.

### Transcription

whisper.cpp built as a C++ SwiftPM target (or prebuilt xcframework), Metal-accelerated on Apple Silicon. Each track is transcribed with segment-level timestamps. Default model `ggml-large-v3-turbo` for a good speed/quality balance on M-series; the model is downloaded to Application Support on first run and the choice is user-configurable (smaller models for weaker machines). Language defaults to English, with auto-detect configurable.

### Diarisation

sherpa-onnx offline diarisation runs on `them.wav` only. Config: a pyannote 3.0 segmentation ONNX model plus a multilingual speaker-embedding ONNX model (a 3D-Speaker ERes2Net or WeSpeaker export), with FastClustering driven by a distance threshold so the far-side speaker count is discovered. Models download to Application Support on first run. The result is a list of `{speaker:int, start, end}` segments; each whisper segment on the Them track is assigned the diarisation speaker whose interval it overlaps most. Output labels are `them-1`, `them-2`, and so on. On failure the whole Them side falls back to the single label `them`.

### Merge and transcript format

Me segments (speaker `me`) and Them segments (`them-N`) are merged and sorted by start time.

`transcript.json`:

```json
{
  "schema_version": 1,
  "meeting_id": "20261220-140305-catch-up-saara-and-dan",
  "segments": [
    { "start": 12.34, "end": 15.67, "speaker": "me", "text": "...", "confidence": 0.94 },
    { "start": 15.90, "end": 18.20, "speaker": "them-1", "text": "...", "confidence": 0.88 }
  ]
}
```

`speaker` is one of `me`, `them-1`, `them-2`, ..., or `them` when diarisation is off or failed. `start`/`end` are seconds from the start of the meeting. `confidence` is whisper's per-segment average token probability (0 to 1), included so the summariser can weight shakier attributions. The contract is frozen for breaking changes but additive: new optional fields (for example per-word timestamps, if the cerberus worker later needs them) can be added without bumping `schema_version` in a way that breaks a reader, because `schema_version` lets a reader branch on anything that ever does change incompatibly.

`transcript.md` (readable):

```
# Catch-up: Saara and Dan
2026-12-20 14:03 to 14:58 GMT · 55m · Google Meet

[00:00:12] Me: ...
[00:00:16] Speaker 1: ...
[00:00:20] Speaker 2: ...
```

### Metadata

`meta.json`:

```json
{
  "schema_version": 1,
  "meeting_id": "20261220-140305-catch-up-saara-and-dan",
  "title": "Catch-up: Saara and Dan",
  "title_source": "chrome-tab",
  "source_app": { "name": "Google Chrome", "bundle_id": "com.google.Chrome" },
  "platform_guess": "google-meet",
  "started_at": "2026-12-20T14:03:05Z",
  "ended_at": "2026-12-20T14:58:12Z",
  "duration_seconds": 3307,
  "speaker_count_them": 2,
  "mic_device": "MacBook Pro Microphone",
  "participants": [
    { "name": "Dan", "email": "dan@advocatr.com", "self": true, "organizer": true },
    { "name": "Saara Idelbi", "email": "saara@example.com", "self": false, "organizer": false }
  ],
  "calendar_event": { "id": "...", "title": "Catch-up: Saara and Dan", "matched_by": "time+title" },
  "app_version": "0.1.0",
  "host": "dans-macbook"
}
```

`title` prefers the matched calendar event title, then the browser tab or app window title with meeting-service suffixes stripped; `title_source` records where it came from (`calendar`, `chrome-tab`, `window-title`, `argument` for a manually supplied title via the Stage 1 CLI, or `fallback-timestamp`). `participants` is the attendee list from the matched calendar event (see Participant enrichment); it is omitted when no event matches. `calendar_event` records the match and how it was made so the downstream worker can trust or ignore it.

## Delivery and the cerberus drop-folder contract

This is the interface to the second developer, so it is fixed here.

- Destination base: `/srv/apps/transcripts/storage/incoming/` on cerberus (configurable in settings; default assumes a Laravel-style layout).
- Per meeting, the app uploads a folder named by `meeting_id` containing exactly: `transcript.md`, `transcript.json`, `meta.json`.
- Audio stays on the Mac by default and is not uploaded. Shipping audio too is a future setting, off by default.
- Atomic handover: files are scp'd into a staging path `incoming/.staging/<meeting_id>/`, then moved with a single `ssh cerberus mv` into `incoming/<meeting_id>/`. The final folder therefore only ever appears complete. A zero-byte `.complete` marker is also written last inside it, belt and braces, for a watcher that prefers a sentinel over directory-move events.
- The app creates `incoming/` and `.staging/` with `mkdir -p` if absent.
- Transport: `/usr/bin/scp` and `/usr/bin/ssh` invoked with `-F <configured ssh config, default ~/.ssh/config>` so the `cerberus` alias resolves, plus `BatchMode=yes` and a connect timeout. Because a Finder-launched app has no SSH agent, the identity is handled explicitly: an optional `IdentityFile` in settings, else the default keys in `~/.ssh`. A passphrase-protected key with no reachable agent is detected and surfaced as a clear, actionable error rather than hanging.
- Retry queue: a failed upload is queued and retried on an interval and on network/reachability changes. The UI shows per-meeting delivery state (local only, uploaded, failed) with a manual retry.

## Local storage

`~/Library/Application Support/MeetingScribe/recordings/<meeting_id>/` holds `mic.wav`, `them.wav`, `transcript.md`, `transcript.json`, `meta.json`, and a small `status.json` (recording / processing / uploaded / failed). The UI lists meetings by enumerating these folders; no database is needed in v1.

## UI (menu bar)

- Status icon per state: idle, armed (listening), recording, processing, uploading, error.
- Current-meeting panel: title, elapsed time, Stop, and "not a meeting, discard".
- Recent meetings: title, date, duration, delivery state, with reveal-in-Finder, open transcript, retry upload, delete.
- Settings: auto-detect on/off; app allow/deny list; whisper model; diarisation on/off; cerberus host alias, SSH config path, identity file, and destination path; microphone device; launch at login; whether to keep audio and for how long.
- Permissions panel: live status for Microphone, Screen Recording, Automation, Accessibility, and Calendars, each with a button that opens the right System Settings pane.

## Edge cases

- Meeting app holds the mic but it is not a meeting (voice memo): handled by the confirmation window, debounce, and the deny list.
- Very short mic activations: debounced away by the floor period and the minimum-length discard.
- Audio device changes mid-call (AirPods connect): the capture engine handles route changes without dropping the recording.
- Sleep or lock mid-call: recording is finalised cleanly on interruption and treated as a completed (if short) meeting.
- Disk space low: warn and stop rather than corrupt a recording.
- Meeting app on a secondary display: the SCK content filter targets the application, not a single display.

## Security, privacy, and consent

Everything stays on the Mac except the text transcript and metadata, which go only to Dan's own server on his LAN. There is no third-party service and no LLM call in this app. Recording other people has consent and legal implications that vary by jurisdiction; enforcing disclosure is out of scope, but the app keeps a visible recording state and makes it easy to discard, which supports honest disclosure. This is noted so the downstream worker and Dan are aware, not as a feature to build here.

## Builder-check resolutions (2026-12-20)

A fresh engineer reviewed the doc. The decisions below answer the review. One point (participants enrichment) is left open for Dan and marked as such.

- Distribution and sandbox. This is a personal tool Dan builds in Xcode and runs on his own Mac. It ships unsandboxed, signed ad-hoc or with his Developer ID, not through the App Store. This is a deliberate call, not an oversight: the App Sandbox forbids the arbitrary subprocess exec (`scp`/`ssh`), the out-of-container reads of `~/.ssh`, and the cross-app Apple Events the design depends on. Sandboxing is therefore off the table and the delivery and detection designs stand as written. If the app ever needed to be sandboxed, delivery would move to in-process SSH (SwiftNIO SSH or libssh2) and detection would lose Apple Events title reading; that is explicitly out of scope.
- Browser-first detection. Dan's meetings are web-based Teams and Google Meet, so detection and title extraction target the browser case (readable tab URL and title). Native Zoom/Teams desktop apps are a best-effort secondary path: detection still works from mic-plus-app-running, but `title` may be generic (for example "Zoom Meeting") and `title_source` records that. `meta.json` promises a good `title` only for the browser case.
- Audio isolation is a spike before the capture engine hardens. The first implementation task after a single-track proof is to confirm how cleanly the meeting app's audio can be isolated, and to choose between ScreenCaptureKit application-scoped audio and a Core Audio process tap (CATapDescription, macOS 14.4+). Known limitation to accept: for a browser, audio comes from the browser process, so neither API can exclude a different tab in the same browser. If Dan has a video playing in another tab of the same browser during a call, it can leak into `them.wav`. The debounce and meeting-context detection make this unlikely in practice, and it is documented rather than solved. If the chosen API cannot isolate even at the application level, the capture engine is revisited at that point.
- Contract extensibility. The drop-folder contract is frozen against breaking changes but is additive: optional fields can be added later without breaking the cerberus reader (see the `transcript.json` note). This removes the risk of freezing `schema_version` 1 too early.
- Tuning data. Diarisation model and threshold tuning needs real multi-party calls. Rather than a separate data-collection project, the early milestones (manual record, then two-stream) produce exactly those recordings from Dan's own real meetings, which become the tuning set. If Dan has existing recordings with known speaker turns, they speed this up but are not required.
- Resource policy for back-to-back meetings. Capture always has priority. Transcription and diarisation of a finished meeting run in a background queue that pauses while a new capture is live and resumes when it ends, so heavy GPU/CPU work never degrades an active recording.

### Participant enrichment (decided: yes, from calendar)

Dan chose to enrich `meta.json` with the meeting's participants from his calendar, so the downstream summariser can turn "Speaker 1" into a real name. The participant-panel scrape was declined as too fragile.

Design: when a recording starts (and again when it finalises, in case it was created late), the app looks for a calendar event whose time window overlaps the recording, using Apple's EventKit so it reads whatever calendars are already in macOS Calendar, including Dan's Google calendar if it is subscribed there. This keeps it native and avoids a separate Google OAuth flow. Matching is by time overlap, broken by title similarity when several events overlap. The matched event supplies the attendee list (name, email, self and organizer flags) and the preferred `title`. Requires the Calendar TCC permission. If the Google calendar is not present in Calendar, or no event matches, `participants` and `calendar_event` are simply omitted and everything else proceeds. A direct Google Calendar API integration is a possible future fallback if EventKit coverage proves insufficient, but is out of scope for v1.

## Left to the builder

- Final default whisper model and whether to bundle it or download on first run (lean: download on first run).
- Final speaker-embedding model choice and clustering threshold defaults (tune against a real call).
- Exact debounce and minimum-length defaults (start at 20s / 60s, expose in settings).
- App name and icon (placeholder MeetingScribe).

## Suggested milestones (for the plan)

1. Capture and transcribe a single track end to end from a manual start/stop.
2. Two-stream capture plus timestamp merge into the transcript formats.
3. Automatic detection (mic + meeting-app/tab heuristic + debounce) with manual override.
4. Far-side diarisation and label alignment.
5. Metadata: calendar matching via EventKit, participant extraction, title resolution.
6. Delivery to cerberus under the contract, with the retry queue.
7. Menu bar UI, settings, and the permissions panel.
8. Polish: edge cases, device-change handling, discard/retention, packaging.
