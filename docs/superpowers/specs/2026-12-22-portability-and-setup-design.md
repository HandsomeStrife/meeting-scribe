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

**LocalFolderDelivery (new, ScribeDelivery).** Mirrors `SSHDelivery` against the local filesystem, same three contract files (`transcript.md`, `transcript.json`, `meta.json`). The chosen base is expected to sit inside a synced tree (Dropbox, iCloud, a work file share) that carries the folder onward to where a `.complete`-aware watcher reads it, so the executor is built around two facts: partial state must never sync, and the revealed folder must contain `.complete`.

- Staging lives *outside* the synced base, so a sync client never uploads half-written files or the staging churn. The executor stages into a private working directory (under the app support dir) when that shares a volume with the base, which is the common case (a synced folder on the boot volume), and the reveal is then a same-volume atomic rename. When the base is on a different volume (an external drive), it falls back to staging in a dot-prefixed sibling inside the base; the brief in-base churn is the price of atomicity there. The pure layout function computes names only; the executor decides the staging location from the volumes.
- `.complete` is written into the staged folder *last, before the reveal*, so the folder is revealed as a complete unit. First-time delivery is a plain atomic rename (`moveItem`). Redelivery over an existing folder uses `FileManager.replaceItemAt`, a genuine atomic replace, so there is never a window where the previously delivered folder is gone (this is what review-focus item 4 requires, and it is stronger than the SSH path's rm-then-mv).
- Honest limitation, noted not solved: once the complete folder is handed to a sync client, the client controls upload order, so the far end may see `.complete` arrive before the other files. We minimise the risk by writing `.complete` last locally, but the far-end watcher should confirm all three files are present when it sees `.complete`. That check belongs to the separate downstream worker, not here.
- No shell, so paths with spaces or unicode need no quoting. A missing source file throws `DeliveryError.missingFile` as SSH does. A base that cannot be created or written, or a reveal that fails, throws a new `DeliveryError.localFailure(path:underlying:)`, which the drain loop already treats as a retryable failure (so an unmounted drive or offline base simply queues and retries).

**Settings (MeetingScribeKit).** Add:
- `deliveryMode: String` (`"ssh"` default, or `"local"`). Default `ssh` keeps Dan's main Mac unchanged.
- `localFolderPath: String` (empty default). A plain POSIX path; the app is unsandboxed (ad-hoc signed, no sandbox entitlement), so no security-scoped bookmark is required.

**Coordinator wiring (MeetingScribeKit).** `deliveryTarget()` becomes `deliveryDestination() -> DeliveryDestination`, reading the mode from settings. `attemptDelivery` selects the executor (`SSHDelivery` or `LocalFolderDelivery`) from the destination. Everything else in `runDeliveryPass` (queue load, due set, outcomes, `status.json`) is untouched.

**Settings UI (MeetingScribe).** A mode control (segmented or a Picker: "Deliver over SSH" / "Deliver to a local folder"). SSH mode shows the existing host/path/config/identity fields. Local mode shows the chosen path and a "Choose..." button opening `NSOpenPanel` with `canChooseDirectories = true`, `canChooseFiles = false`, `allowsMultipleSelection = false`; the selection writes `localFolderPath`. When local mode is selected but no folder has been chosen, the UI shows a clear "choose a folder" prompt and the coordinator treats delivery as unconfigured rather than queuing meetings against an empty path forever.

**CLI.** `scribe-record` and `scribe-retx` gain `--deliver-local <dir>` as an alternative to `--deliver` (which stays SSH). Supplying both is an argument error. `RecordOptions` carries the resolved destination.

### Part 2: Guided setup

**Permission classes (ScribeCore or MeetingScribeKit, pure).** Split `PermissionKind` into required and recommended for onboarding purposes:
- Required: `microphone`, `screenRecording`. Without these the app cannot record at all.
- Recommended: `calendars` (participant names), `appleEvents` / `accessibility` (browser-tab detection). The app works without them, with reduced function, so onboarding lets the user skip them.

**Onboarding state (pure, tested).** A function that, given the current per-permission input, yields the ordered step list and the flow state:
- The input per permission is `(status: PermissionStatus, actedThisSession: Bool)`, not bare status. The extra bit is necessary because `CGPreflightScreenCaptureAccess()` reports not-granted both when the permission was never given and when it was given but this running process predates the grant; bare status cannot tell those apart, and review-focus item 5 depends on telling them apart.
- `onboardingPlan(inputs:) -> OnboardingPlan` where the plan exposes, per step, its kind, class (required / recommended), and state (needsGrant / granted / needsRelaunch / unverifiable).
- The rule: for `screenRecording`, not-granted with `actedThisSession == true` is `needsRelaunch`, otherwise `needsGrant`. `appleEvents` has no clean preflight so it is `unverifiable` (never a hard granted). `microphone`, `calendars`, `accessibility` map their real status straight through. `actedThisSession` is set true when the user presses that step's action button. The accepted and self-correcting case: a user who opens Settings, grants nothing, and relaunches starts the next run with `actedThisSession == false` and so sees `needsGrant` again, not a relaunch loop.
- `isComplete`: all required steps (`microphone`, `screenRecording`) granted; recommended steps may be skipped. Drives dismissal and the `hasCompletedOnboarding` flag.

**Onboarding window (platform shell, MeetingScribe).** A `Window` scene listing each step with its live status and a primary button. For Microphone and Calendars the button calls `Permissions.request`, which shows the real OS prompt. For Screen Recording it calls `CGRequestScreenCaptureAccess()` and then, once the step reads `needsRelaunch`, offers a "Quit and reopen" button. For Accessibility it opens `settingsURL`. For Automation the button does not open the (empty, until first use) Automation pane blind; it fires one harmless Apple Events send to the configured browser, which triggers the real macOS Automation prompt in context and populates the pane. The Automation step stays skippable and never shows a hard granted tick, matching its `unverifiable` state. Status is refreshed on a short timer and when the app returns to the foreground. A final "You're set" state dismisses and sets `hasCompletedOnboarding`.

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
