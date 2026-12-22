# Meeting Scribe

A Mac menu bar app that notices when you're in a meeting, records both sides, transcribes it locally, and drops the transcript onto another machine over SSH. Granola or Otter, roughly, except the audio never leaves your Mac and there's no subscription.

I built it because I kept losing the thread of calls and wanted notes I could act on afterwards, without handing a recording of other people to someone else's cloud. Whisper does the transcription on-device, sherpa-onnx works out who said what on the far side, and the only thing that goes anywhere is the finished text.

One honest caveat up front: speaker separation falls apart when people are on speakerphone rather than headphones. Everyone's voice bleeds across both tracks and the diariser ends up splitting the far side into a dozen phantom speakers. On a headphones call it's fine. On a speakerphone free-for-all it isn't, and that's acoustics, not something I can fix in code.

The summarising, and the part that turns "Dan: chase the invoice" into an actual task, live in a separate worker. This app's job ends when the transcript lands in the drop folder.

## What it does

- Detects a meeting from the microphone going live together with a known meeting app or a browser tab (Meet, Teams, Zoom). Camera is deliberately not a signal, so a video-off call still records.
- Records your mic as one track and the meeting app's audio as another, through ScreenCaptureKit.
- Transcribes both tracks locally with whisper.cpp, large-v3-turbo by default.
- Splits the far side into separate speakers with sherpa-onnx, and labels your own track "Me".
- Pulls participant names from the matching calendar event.
- Delivers the transcript to a folder on another machine over SSH, keeping the audio local as the source of truth.

Recording starts on its own about 20 seconds into a call and stops once the mic has been quiet for a while. Anything shorter than a minute is thrown away. You can also start and stop it by hand from the menu.

## Requirements

- macOS 14 or later. Built and tested on Apple Silicon.
- The Swift toolchain (the Xcode command line tools are enough).
- An SSH host you can reach, set in Settings, if you want delivery. Without one it still records and transcribes locally.

## Building and installing

On a fresh machine, clone it and make sure the Swift toolchain is present:

```
git clone git@github.com:HandsomeStrife/meeting-scribe.git
cd meeting-scribe
xcode-select --install   # only if you don't already have the command line tools
swift build              # optional, just to confirm it compiles before packaging
```

The whisper framework and the models are large, so they're not in the repo. Fetch them first:

```
Scripts/fetch-whisper-framework.sh     # the whisper.cpp xcframework
Scripts/fetch-whisper-model.sh         # large-v3-turbo, about 1.5 GB
Scripts/fetch-diarization-models.sh    # the sherpa-onnx speaker models
```

Then build and sign the app:

```
bash Scripts/make_app.sh
cp -R build/MeetingScribe.app /Applications/
open /Applications/MeetingScribe.app
```

First launch puts an icon in the menu bar. Open it and grant the permissions it asks for: Microphone, Screen Recording, Calendars, and Automation (for reading the active browser tab). macOS only applies Screen Recording and Automation after the app restarts, so quit and reopen it once.

In Settings, set your meeting browser's bundle id (Brave by default) and, if you want delivery, the SSH host and the destination path.

## Command line

There are two command line tools, if you'd rather skip the app or you're testing.

`scribe-record` records a single meeting and exits:

```
swift run scribe-record --app com.brave.Browser --title "Catch-up" --deliver
```

```
usage: scribe-record --app <bundleID> [--title <t>] [--model <path>] [--out <dir>] [--seconds <n>]
                     [--no-diarize] [--no-calendar] [--deliver] [--dest-host <h>] [--dest-path <p>]
                     [--ssh-config <path>] [--identity <path>]
```

`scribe-retx` re-transcribes a meeting you already recorded against a different model, without recording it again. Useful for re-running an old call once you've downloaded a better model.

## The drop-folder contract

Per meeting, the app delivers a folder named with a sortable timestamp and a slug of the title, say `20261221-150042-catch-up/`, holding:

- `transcript.md`, the readable transcript, timestamped, with Me and Speaker N labels
- `transcript.json`, the same thing as structured segments (start, end, speaker, text) so a worker can parse rather than scrape it
- `meta.json`, the metadata: title, source app, start, end, duration, participants, schema version
- `.complete`, an empty marker written last, so a watcher never picks up a half-uploaded folder

The folder is staged under a dot-prefixed name and then moved into place in one step, so it either appears whole or not at all. The audio stays on your Mac.

## How it's put together

Pure Swift, SwiftPM. `ScribeCore` holds the logic with no platform dependencies (the contract, the two-track merge, the detection state machine, the delivery queue) and carries almost all of the tests. The platform targets (`ScribeAudio`, `ScribeTranscribe`, `ScribeDiarize`, `ScribeCalendar`, `ScribeDelivery`) wrap the frameworks and native libraries, `ScribePipeline` joins the processing into a single path shared by the app and both CLIs, and `MeetingScribe` is the menu bar app on top.

## Licence

MIT. See [LICENSE](LICENSE).
