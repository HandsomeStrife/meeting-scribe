# Stage 2c: Local-folder delivery and guided setup

## Intent and why

Meeting Scribe was built and proven on one Mac, where cerberus is always reachable over SSH and the permissions were granted once by hand. Dan now wants it on a second machine, a work laptop, and two things that were fine as one-off manual steps become real friction there:

1. The work laptop may not reach cerberus at all (different network, no VPN), so SSH delivery is the wrong default. The app needs to deliver a finished meeting to a *local folder* instead, chosen with a native picker. That folder might be a synced directory (Dropbox, iCloud, a work file share) that carries the transcript onward, or just a place to find it.

2. The permission setup is a fiddly manual dance (grant four permissions across different System Settings panes, and relaunch the app before Screen Recording and Automation take effect). It bit us repeatedly during development. Doing it blind on a second machine is worse. A guided first-run flow should walk through it.

Both are the same underlying goal: make the app behave well on a machine that isn't the original dev Mac.

## Goals

- Let a user deliver finished meeting folders to a local directory of their choosing, selected with a native folder picker, as an alternative to SSH delivery.
- Preserve the existing drop-folder contract exactly (the three files, staged then atomically revealed, `.complete` written last) for local delivery.
- Reuse the existing persistent retry queue and backoff for local delivery, so a temporarily unavailable folder (unmounted drive, offline sync) retries rather than loses the meeting.
- Give new users a guided first-run flow that walks each required permission, shows live status, deep-links to the right System Settings pane, detects when a grant lands, and handles the one required relaunch.
- Keep the flow re-runnable from the menu, and show it automatically when a required permission is missing.

## Non-goals

- Delivering to both SSH and a local folder at once. One selected destination mode at a time.
- Any change to how meetings are detected, recorded, transcribed, diarised, or to the contract itself.
- Auto-granting permissions. macOS does not allow it; the flow guides, deep-links, and detects, nothing more.
- A broader preferences or settings redesign. Onboarding reuses the existing permission primitives.
- Cloud or third-party upload destinations. Local folder and SSH only.

## Anti-goals

- A meeting must never be lost or silently dropped because the chosen local folder was unavailable at delivery time. It queues and retries, exactly as SSH failures do.
- A half-written local folder must never look complete to a watcher. Same staging-and-atomic-reveal guarantee as SSH, or it is a defect.
- Onboarding must never claim a permission is granted when the running process cannot yet use it (the Screen Recording and Automation relaunch trap). If it cannot verify, it says so plainly rather than showing a false tick.

## Approaches considered

### Delivery

*A. A delivery destination abstraction (chosen).* Introduce a destination kind the queue-draining code dispatches on: SSH (today's `DeliveryTarget`) or a local folder URL. Both conform to one `MeetingDelivery` interface with a single `deliver(meetingFolder:meetingID:)` method. The queue, backoff, retry bookkeeping, and `status.json` updates stay exactly as they are, because they never knew how delivery happened. Only a new `LocalFolderDelivery` executor and a settings mode are added. Smallest change that meets the goal, and it leaves a clean seam for any future destination.

*B. Make the SSH path handle `localhost` specially.* Deliver to a local folder by running `scp` to `localhost`. Rejected: it needs an SSH server running on the machine, drags in shell-quoting and host-key problems we would rather be rid of, and is slower and more fragile than a plain file copy.

*C. A post-delivery hook/script.* Let the user supply a shell command. Rejected: more power than asked for, a security and support burden, and it does not give the native folder picker Dan asked for.

### Onboarding

*A. A dedicated first-run window with a per-permission step list (chosen).* A window scene shown on first launch and when a required permission is missing, listing each permission with live status, an action button, and explicit handling of the relaunch step. Reuses `Permissions` and `PermissionKind`. The ordering and completion logic is a pure, tested state machine in the core; the window and the live polling are the thin untestable shell.

*B. Inline hints in the existing Permissions pane only.* Rejected: the pane already exists and is where power users go, but it does not guide a first-timer through order, the relaunch, or "you are done". That guidance is the whole point.

## Design

### Part 1: Local-folder delivery

**Destination model (ScribeCore).** Add a destination kind that the drain loop dispatches on. The persistent queue (`DeliveryQueue`, `PendingDelivery`) is unchanged: it already stores only `meetingID` and the local source `folder`. The destination is resolved at drain time from settings, not stored per item, so switching modes applies to everything pending.

- `enum DeliveryDestination { case ssh(DeliveryTarget); case localFolder(URL) }`
- A `protocol MeetingDelivery { func deliver(meetingFolder: URL, meetingID: String) async throws }`. `SSHDelivery` already has this shape; it gains conformance with no behaviour change.

**LocalFolderDelivery (new, ScribeDelivery).** Mirrors `SSHDelivery` against the local filesystem, same three contract files (`transcript.md`, `transcript.json`, `meta.json`), same guarantee:

- Pure layout function in ScribeCore, `localDeliveryLayout(base:meetingID:) -> (staging: URL, final: URL)` where staging is `<base>/.staging/<meetingID>` and final is `<base>/<meetingID>`. Tested in isolation, the local analogue of `deliveryPlan`.
- The executor: ensure `base` exists; remove any stale `<base>/.staging/<meetingID>`; create the staging dir; copy the three files in; remove any existing `<base>/<meetingID>`; `moveItem` staging to final (an atomic rename, since staging and final share the base directory and therefore the volume); write `<final>/.complete` last.
- No shell, so paths with spaces or unicode need no quoting. A missing source file throws `DeliveryError.missingFile` as SSH does. A base that cannot be created or written throws `DeliveryError.commandFailed`-equivalent (a new `DeliveryError.localFailure(path:underlying:)` case), which the drain loop already treats as a retryable failure.

**Settings (MeetingScribeKit).** Add:
- `deliveryMode: String` (`"ssh"` default, or `"local"`). Default `ssh` keeps Dan's main Mac unchanged.
- `localFolderPath: String` (empty default). A plain POSIX path; the app is unsandboxed (ad-hoc signed, no sandbox entitlement), so no security-scoped bookmark is required.

**Coordinator wiring (MeetingScribeKit).** `deliveryTarget()` becomes `deliveryDestination() -> DeliveryDestination`, reading the mode from settings. `attemptDelivery` selects the executor (`SSHDelivery` or `LocalFolderDelivery`) from the destination. Everything else in `runDeliveryPass` (queue load, due set, outcomes, `status.json`) is untouched.

**Settings UI (MeetingScribe).** A mode control (segmented or a Picker: "Deliver over SSH" / "Deliver to a local folder"). SSH mode shows the existing host/path/config/identity fields. Local mode shows the chosen path and a "Choose..." button opening `NSOpenPanel` with `canChooseDirectories = true`, `canChooseFiles = false`, `allowsMultipleSelection = false`; the selection writes `localFolderPath`.

**CLI.** `scribe-record` and `scribe-retx` gain `--deliver-local <dir>` as an alternative to `--deliver` (which stays SSH). Supplying both is an argument error. `RecordOptions` carries the resolved destination.

### Part 2: Guided setup

**Permission classes (ScribeCore or MeetingScribeKit, pure).** Split `PermissionKind` into required and recommended for onboarding purposes:
- Required: `microphone`, `screenRecording`. Without these the app cannot record at all.
- Recommended: `calendars` (participant names), `appleEvents` / `accessibility` (browser-tab detection). The app works without them, with reduced function, so onboarding lets the user skip them.

**Onboarding state (pure, tested).** A function that, given the current `[PermissionKind: PermissionStatus]`, yields the ordered step list and the flow state:
- `onboardingPlan(statuses:) -> OnboardingPlan` where the plan exposes, per step, its kind, class (required/recommended), and state (needsGrant / granted / needsRelaunch / unverifiable).
- `needsRelaunch` is derived for `screenRecording` and `appleEvents`: when the user has acted on the grant this session but the live preflight still reports not-granted (Screen Recording), or the kind is inherently unverifiable until a send (Automation). A small session flag "user has visited this step's settings" feeds this; the derivation itself is pure and tested.
- `isComplete`: all required steps granted (recommended may be skipped). Drives dismissal and the `hasCompletedOnboarding` flag.

**Onboarding window (platform shell, MeetingScribe).** A `Window` scene listing each step with its live status, a primary button ("Grant" calls `Permissions.request` where one exists, otherwise opens `settingsURL`), and, for the relaunch-trap steps, a "Quit and reopen" button once granted-pending-relaunch is detected. Status is refreshed on a short timer and when the app returns to the foreground. A final "You're set" state dismisses and sets `hasCompletedOnboarding`.

**Triggering.** Shown automatically when `hasCompletedOnboarding` is false, or when any *required* permission is missing at launch. A menu entry "Setup..." re-runs it on demand. Both wire through the coordinator/app, which owns the window's presentation.

**Relaunch.** A helper that relaunches the app bundle (launch a detached copy of the bundle, then terminate) so the newly granted Screen Recording and Automation take effect. This is AppKit glue, verified by hand.

## Review focus (inputs the tests must pin)

- Local delivery to a folder that does not exist yet: created, delivered, `.complete` present.
- Local delivery when the base is unwritable or on an unmounted volume: throws, the meeting stays queued and retries with backoff, `status.json` reflects pending, nothing is lost.
- A stale `.staging/<meetingID>` from a prior failed local attempt: cleared and re-staged cleanly, no merge of old and new files.
- Local redelivery of a meeting that already has a final folder: replaced atomically, never a half-removed folder.
- Onboarding when Screen Recording is granted in System Settings but the process predates the grant: shown as needs-relaunch, never as granted.
- Onboarding completion with Calendar and Automation skipped: flow completes on the required pair alone.

## What is left to the builder

- Exact SwiftUI layout of the onboarding window and the settings mode control (follow the existing panes' style).
- The precise relaunch mechanism (`NSWorkspace.openApplication` of the bundle URL then `NSApp.terminate`, or a small relaunch helper), chosen for reliability on an ad-hoc-signed bundle.
- Whether the pure onboarding/permission-class types live in ScribeCore (no AppKit) or MeetingScribeKit; prefer ScribeCore for the pure state, MeetingScribeKit for anything touching `Permissions`.
