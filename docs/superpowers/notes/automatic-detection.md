# Automatic meeting detection (Stage 2b-2)

The app detects meetings and records them without a click.

## Signals

- **Primary:** the microphone going live, via CoreAudio's
  `kAudioDevicePropertyDeviceIsRunningSomewhere` on every input device
  (`MicActivityMonitor`). This is the same signal behind the orange mic dot, and it
  does not reveal which process holds the mic.
- **Confirmation:** a known meeting app is running, or the frontmost browser's active
  tab URL/title matches a meeting service (`meet.google.com`, `teams.microsoft.com`,
  `zoom.us`), read via Apple Events (`BrowserInspector`). No camera signal.

Both are combined by the pure `classifyMeeting` and fed, with the mic state, to the
pure `Detector` state machine.

## Timing

- Start only after mic + a meeting context hold continuously for **20s**.
- Stop after mic-not-live (or context lost) holds continuously for **30s**.
- An auto recording shorter than **60s** is discarded without processing or delivery,
  so nothing reaches cerberus.

## Yielding to the user

- Detection never starts while the coordinator is already recording, processing, or
  delivering.
- A manual Stop or "not a meeting, discard" suppresses detection until the microphone
  cycles off then on again, so it does not immediately restart a meeting that is still
  live. Detection-driven stops do not suppress.
- A deny-list of bundle ids never triggers auto-recording.
- Auto-detect is a Settings toggle (default on); turning it off stops the engine.

## Permissions

The signed `.app` needs Microphone, Screen Recording, and (for tab reading) Automation
for the browser, plus Calendars for participants. Automation prompts the first time the
app reads a browser tab. If Automation is denied, detection degrades to mic +
meeting-app-running (no tab title).
