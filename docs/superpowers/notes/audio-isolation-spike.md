# Audio isolation spike (Task 10)

Date: 2026-12-20

## Question

How cleanly can we capture only the meeting app's audio for the `them` track, and which API: ScreenCaptureKit application-scoped audio, or a Core Audio process tap (CATapDescription, macOS 14.4+)?

## Decision

Use ScreenCaptureKit application-scoped audio:

- Build `SCContentFilter(display:including:[app], exceptingWindows:[])` for the detected meeting application.
- `SCStreamConfiguration.capturesAudio = true` and `excludesCurrentProcessAudio = true`.
- Receive audio `CMSampleBuffer`s on an `.audio` stream output, convert 48 kHz stereo float to 16 kHz mono int16, write to `them.wav`.

Rationale:

- It is native, needs no virtual audio device, and gives application-level scoping directly, which matches the two-stream design.
- The microphone is captured separately (MicRecorder), not through ScreenCaptureKit. This deliberately avoids a known bug where enabling ScreenCaptureKit microphone capture alongside app audio corrupts the recording and delivers two different format descriptions ([Apple forum thread 805892](https://developer.apple.com/forums/thread/805892)).
- A Core Audio process tap is a viable alternative but adds its own aggregate-device plumbing for no gain here, since ScreenCaptureKit already isolates at the application level.

## Known limitation (accepted, documented)

Audio in ScreenCaptureKit filters at the application level only, not per window or per tab (Apple, WWDC22 "Meet ScreenCaptureKit"). For a browser, Google Meet audio comes from the browser process, so a different tab in the same browser (a YouTube video, say) would also land in `them.wav`. Per-tab isolation is not achievable with this API. The detection context and debounce make a competing audio tab during a call unlikely, and this is documented rather than solved, per the design spec.

## Verification status

This machine does not have Screen Recording granted, so the live capture comparison and `SystemAudioRecorderTests` could not be run in the build session. They are gated on `AudioTestEnv.screenRecordingGranted` and must be run on the target machine once Screen Recording is granted. The recorder is implemented to the ScreenCaptureKit API and compiles; live behaviour is confirmed in Task 12's manual end-to-end run.

## Sources

- Apple, "Capturing screen content in macOS": https://developer.apple.com/documentation/screencapturekit/capturing-screen-content-in-macos
- WWDC22 "Meet ScreenCaptureKit" (session 10156) and "Take ScreenCaptureKit to the next level" (10155): https://developer.apple.com/videos/play/wwdc2022/10156/
- ScreenCaptureKit microphone corruption caveat: https://developer.apple.com/forums/thread/805892
