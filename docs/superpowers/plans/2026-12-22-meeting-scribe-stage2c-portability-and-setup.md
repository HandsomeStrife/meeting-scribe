# Stage 2c: Local-folder delivery and guided setup Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Let Meeting Scribe deliver finished meetings to a chosen local folder as an alternative to SSH, and walk a new user through the required permissions on first run, so the app works on a second machine (a work laptop) that may not reach cerberus.

**Architecture:** A `DeliveryDestination` the queue-draining code dispatches on (SSH today, local folder new), both behind one `MeetingDelivery` protocol, so the persistent retry queue, backoff and `status.json` logic are untouched. A new `LocalFolderDelivery` mirrors the drop-folder contract against the local filesystem, staging outside the (likely synced) base so partial state never syncs and revealing atomically. A pure, tested onboarding state machine drives a thin first-run window that handles the Screen Recording and Automation relaunch trap.

**Tech Stack:** Pure Swift, SwiftPM, macOS 14+, Apple Silicon, SwiftUI (MenuBarExtra app), AppKit glue (NSOpenPanel, relaunch), XCTest. No new external dependencies.

**Spec:** `docs/superpowers/specs/2026-12-22-portability-and-setup-design.md`

## Global Constraints

- macOS 14+, Apple Silicon, pure Swift / SwiftPM. No new third-party dependencies.
- The app is unsandboxed (ad-hoc signed, no sandbox entitlement): local paths are plain POSIX paths, no security-scoped bookmarks.
- The drop-folder contract is unchanged: the three files `transcript.md`, `transcript.json`, `meta.json`, staged then atomically revealed, with the `.complete` marker written last.
- One delivery destination at a time (SSH or local folder), never both at once. Default mode is `ssh`, so Dan's main Mac is unchanged.
- Onboarding never auto-grants and never shows a granted tick for a permission the running process cannot yet use (the relaunch trap) or cannot verify (Automation).
- British spelling in user-facing copy. House style in commit messages (no em/en dashes, straight quotes, `...` not ellipsis, italics not bold). End every commit message with `Co-Authored-By: Claude Opus 4.8 <noreply@anthropic.com>`.

## Review Focus

- Local delivery to a base folder that does not exist yet: the base is created, the meeting is delivered, `.complete` is present in the revealed folder. (Task 2)
- Local delivery when the base cannot be created or written (unmounted volume, unwritable parent): `deliver` throws `localFailure`, nothing is half-written, and the drain loop's existing failure path keeps the meeting queued with backoff. (Task 2 throws; drain/backoff already covered by existing `DeliveryDriverTests`.)
- A stale staging directory left by a prior failed local attempt: cleared and re-staged cleanly, with no merge of old and new files. (Task 2)
- Local redelivery over a meeting folder that already exists: replaced atomically via `replaceItemAt`, never a window where the previous folder is gone. (Task 2)
- Onboarding when Screen Recording is granted in System Settings but the running process predates the grant: reported as `needsRelaunch`, never `granted`. (Task 7)
- Onboarding completion with Calendars and Automation skipped: `isComplete` is true on the required pair (microphone, screenRecording) alone. (Task 7)

---

### Task 1: Delivery destination core (ScribeCore, pure)

**Files:**
- Create: `Sources/ScribeCore/DeliveryDestination.swift`
- Test: `Tests/ScribeCoreTests/DeliveryDestinationTests.swift`

**Interfaces:**
- Consumes: `DeliveryTarget` (existing, `Sources/ScribeCore/Delivery.swift`).
- Produces:
  - `protocol MeetingDelivery: Sendable { func deliver(meetingFolder: URL, meetingID: String) async throws }`
  - `enum DeliveryDestination: Equatable, Sendable { case ssh(DeliveryTarget); case localFolder(URL) }`
  - `struct LocalDeliveryLayout: Equatable { let finalFolder: URL; let inBaseStagingFolder: URL; init(base: URL, meetingID: String) }` where `finalFolder == base/meetingID` and `inBaseStagingFolder == base/".scribe-staging-\(meetingID)"` (a dot-prefixed sibling inside the base).
  - `func resolveDeliveryDestination(mode: String, host: String, path: String, sshConfigPath: String?, identityFile: String?, localFolderPath: String) -> DeliveryDestination?` returning `.ssh(...)` for mode `"ssh"`, `.localFolder(fileURL)` for mode `"local"` with a non-empty trimmed `localFolderPath`, and `nil` for mode `"local"` with an empty trimmed path (unconfigured).

- [ ] **Step 1: Write the failing tests**

```swift
func test_layout_computesSiblingStagingAndFinal() {
    let base = URL(fileURLWithPath: "/x/incoming", isDirectory: true)
    let l = LocalDeliveryLayout(base: base, meetingID: "20261221-101639-meeting")
    XCTAssertEqual(l.finalFolder.path, "/x/incoming/20261221-101639-meeting")
    XCTAssertEqual(l.inBaseStagingFolder.path, "/x/incoming/.scribe-staging-20261221-101639-meeting")
}

func test_resolve_sshMode_buildsTarget() {
    let d = resolveDeliveryDestination(mode: "ssh", host: "cerberus",
        path: "/srv/apps/transcripts/storage/incoming", sshConfigPath: nil,
        identityFile: nil, localFolderPath: "")
    XCTAssertEqual(d, .ssh(DeliveryTarget(hostAlias: "cerberus",
        basePath: "/srv/apps/transcripts/storage/incoming", sshConfigPath: nil, identityFile: nil)))
}

func test_resolve_localMode_withPath_isLocalFolder() {
    let d = resolveDeliveryDestination(mode: "local", host: "", path: "", sshConfigPath: nil,
        identityFile: nil, localFolderPath: "/Users/dan/Dropbox/Transcripts")
    XCTAssertEqual(d, .localFolder(URL(fileURLWithPath: "/Users/dan/Dropbox/Transcripts")))
}

func test_resolve_localMode_emptyPath_isNilUnconfigured() {
    XCTAssertNil(resolveDeliveryDestination(mode: "local", host: "", path: "",
        sshConfigPath: nil, identityFile: nil, localFolderPath: "   "))
}
```

- [ ] **Step 2: Run the tests to verify they fail**

Run: `swift test --filter ScribeCoreTests.DeliveryDestinationTests`
Expected: FAIL to compile (`MeetingDelivery`, `DeliveryDestination`, `LocalDeliveryLayout`, `resolveDeliveryDestination` undefined).

- [ ] **Step 3: Implement the four declarations in `Sources/ScribeCore/DeliveryDestination.swift`**

`DeliveryDestination` is `Equatable` (compares `DeliveryTarget` and `URL`). `resolveDeliveryDestination` trims `localFolderPath` with `.whitespaces`; an empty trim in local mode returns `nil`. The SSH branch builds `DeliveryTarget(hostAlias: host, basePath: path, sshConfigPath: sshConfigPath, identityFile: identityFile)`.

- [ ] **Step 4: Run the tests to verify they pass**

Run: `swift test --filter ScribeCoreTests.DeliveryDestinationTests`
Expected: PASS.

- [ ] **Step 5: Commit**

```bash
git add Sources/ScribeCore/DeliveryDestination.swift Tests/ScribeCoreTests/DeliveryDestinationTests.swift
git commit -m "Add delivery destination core: MeetingDelivery, DeliveryDestination, layout, resolver"
```

---

### Task 2: LocalFolderDelivery executor (ScribeDelivery)

**Files:**
- Create: `Sources/ScribeDelivery/LocalFolderDelivery.swift`
- Modify: `Sources/ScribeDelivery/SSHDelivery.swift` (add `localFailure` case; conform `SSHDelivery` to `MeetingDelivery`)
- Test: `Tests/ScribeDeliveryTests/LocalFolderDeliveryTests.swift`

**Interfaces:**
- Consumes: `MeetingDelivery`, `LocalDeliveryLayout` (Task 1); existing `DeliveryError` (this file).
- Produces:
  - `extension DeliveryError` gains `case localFailure(path: String, underlying: String)` (kept `Equatable` by storing the underlying error as a String).
  - `public struct SSHDelivery: MeetingDelivery, Sendable` (declaration updated; behaviour unchanged).
  - `public struct LocalFolderDelivery: MeetingDelivery, Sendable` with
    `init(base: URL, stagingRoot: URL, useInBaseStaging: (@Sendable (URL, URL) -> Bool)? = nil)`.
    The default `useInBaseStaging` returns true when `base` and `stagingRoot` are NOT on the same volume (so staging falls back inside the base); false when they share a volume (so staging lives under `stagingRoot`, off the synced tree). `deliver(meetingFolder:meetingID:)` validates the three contract files (throws `.missingFile` as SSH does), chooses the staging directory, clears any stale staging dir, copies the three files in, writes `.complete` last, then reveals: `replaceItemAt` when `base/meetingID` already exists, else `moveItem`. Base-creation or reveal failure throws `.localFailure`.

- [ ] **Step 1: Write the failing tests**

```swift
// Helper: makeMeetingFolder(id) writes the three contract files into a fresh tmp dir, like SSHDeliveryTests.
// base and stagingRoot both under NSTemporaryDirectory() so the default same-volume path (stage under stagingRoot) is exercised.

func test_deliver_toMissingBase_createsAndRevealsComplete() async throws {       // RF1
    let base = tmp().appendingPathComponent("incoming", isDirectory: true)       // does NOT exist yet
    let folder = try makeMeetingFolder("20261221-1")
    try await LocalFolderDelivery(base: base, stagingRoot: tmp()).deliver(meetingFolder: folder, meetingID: "20261221-1")
    let out = base.appendingPathComponent("20261221-1")
    XCTAssertTrue(fm.fileExists(atPath: out.appendingPathComponent(".complete").path))
    XCTAssertTrue(fm.fileExists(atPath: out.appendingPathComponent("meta.json").path))
}

func test_deliver_missingContractFile_throwsMissingFile() async throws {
    let empty = tmp(); try fm.createDirectory(at: empty, withIntermediateDirectories: true)
    do { try await LocalFolderDelivery(base: tmp(), stagingRoot: tmp()).deliver(meetingFolder: empty, meetingID: "x"); XCTFail() }
    catch let e as DeliveryError { guard case .missingFile = e else { return XCTFail("\(e)") } }
}

func test_deliver_unwritableBase_throwsLocalFailure() async throws {            // RF2
    let fileAsParent = tmp().appendingPathComponent("afile")
    try "x".write(to: fileAsParent, atomically: true, encoding: .utf8)
    let base = fileAsParent.appendingPathComponent("incoming")                   // parent is a file -> cannot mkdir
    let folder = try makeMeetingFolder("y")
    do { try await LocalFolderDelivery(base: base, stagingRoot: tmp()).deliver(meetingFolder: folder, meetingID: "y"); XCTFail() }
    catch let e as DeliveryError { guard case .localFailure = e else { return XCTFail("\(e)") } }
}

func test_deliver_clearsStaleStaging() async throws {                           // RF3
    let base = tmp().appendingPathComponent("incoming", isDirectory: true)
    // pre-create an in-base stale staging dir with a junk file, then force in-base staging.
    let layout = LocalDeliveryLayout(base: base, meetingID: "z")
    try fm.createDirectory(at: layout.inBaseStagingFolder, withIntermediateDirectories: true)
    try "junk".write(to: layout.inBaseStagingFolder.appendingPathComponent("old.txt"), atomically: true, encoding: .utf8)
    let folder = try makeMeetingFolder("z")
    try await LocalFolderDelivery(base: base, stagingRoot: tmp(), useInBaseStaging: { _, _ in true })
        .deliver(meetingFolder: folder, meetingID: "z")
    let out = base.appendingPathComponent("z")
    XCTAssertFalse(fm.fileExists(atPath: out.appendingPathComponent("old.txt").path))
    XCTAssertTrue(fm.fileExists(atPath: out.appendingPathComponent(".complete").path))
}

func test_redelivery_replacesAtomically() async throws {                        // RF4
    let base = tmp().appendingPathComponent("incoming", isDirectory: true)
    let d = LocalFolderDelivery(base: base, stagingRoot: tmp())
    try await d.deliver(meetingFolder: try makeMeetingFolder("r"), meetingID: "r")
    try await d.deliver(meetingFolder: try makeMeetingFolder("r"), meetingID: "r")   // again
    let out = base.appendingPathComponent("r")
    XCTAssertTrue(fm.fileExists(atPath: out.appendingPathComponent(".complete").path))
    XCTAssertFalse(fm.fileExists(atPath: LocalDeliveryLayout(base: base, meetingID: "r").inBaseStagingFolder.path))
}
```

- [ ] **Step 2: Run the tests to verify they fail**

Run: `swift test --filter ScribeDeliveryTests.LocalFolderDeliveryTests`
Expected: FAIL to compile (`LocalFolderDelivery`, `localFailure` undefined).

- [ ] **Step 3: Implement `LocalFolderDelivery` and the `DeliveryError.localFailure` case**

`deliver` order: validate three files; `let stagingDir = useInBaseStaging(base, stagingRoot) ? LocalDeliveryLayout(base: base, meetingID: meetingID).inBaseStagingFolder : stagingRoot.appendingPathComponent(meetingID, isDirectory: true)`; wrap the filesystem work so any thrown error below the validation becomes `.localFailure(path: base.path, underlying: String(describing: error))`: create `base` (`createDirectory withIntermediateDirectories: true`); remove `stagingDir` if it exists; create `stagingDir`; copy each contract file into it; write empty `Data()` to `stagingDir/.complete` last; then reveal `base/meetingID` with `replaceItemAt(final, withItemAt: stagingDir)` when `final` exists else `moveItem(at: stagingDir, to: final)`. The default `useInBaseStaging` compares `base` and `stagingRoot` volume identifiers via `URLResourceValues.volumeIdentifier` (private `sameVolume(_:_:)` helper), returning `true` when they differ or either is unavailable. Update `SSHDelivery`'s declaration to `public struct SSHDelivery: MeetingDelivery, Sendable`.

- [ ] **Step 4: Run the tests to verify they pass**

Run: `swift test --filter ScribeDeliveryTests.LocalFolderDeliveryTests`
Expected: PASS (5 tests).

- [ ] **Step 5: Commit**

```bash
git add Sources/ScribeDelivery/LocalFolderDelivery.swift Sources/ScribeDelivery/SSHDelivery.swift Tests/ScribeDeliveryTests/LocalFolderDeliveryTests.swift
git commit -m "Add LocalFolderDelivery: stage off the base, atomic reveal, .complete last"
```

---

### Task 3: Settings fields (MeetingScribeKit)

**Files:**
- Modify: `Sources/MeetingScribeKit/Settings.swift`
- Test: `Tests/MeetingScribeKitTests/SettingsTests.swift` (new)

**Interfaces:**
- Produces on `AppSettings`: `var deliveryMode: String` (default `"ssh"`), `var localFolderPath: String` (default `""`), `var hasCompletedOnboarding: Bool` (default `false`), each a get/`nonmutating set` over `UserDefaults` like the existing properties.

- [ ] **Step 1: Write the failing tests** (use `UserDefaults(suiteName:)` with a unique name, cleared in `setUp`/`tearDown`, passed to `AppSettings(defaults:)`)

```swift
func test_deliveryMode_defaultsToSSH() { XCTAssertEqual(AppSettings(defaults: d).deliveryMode, "ssh") }
func test_localFolderPath_defaultsEmpty() { XCTAssertEqual(AppSettings(defaults: d).localFolderPath, "") }
func test_hasCompletedOnboarding_defaultsFalse() { XCTAssertFalse(AppSettings(defaults: d).hasCompletedOnboarding) }
func test_roundTrips() {
    let s = AppSettings(defaults: d)
    s.deliveryMode = "local"; s.localFolderPath = "/p"; s.hasCompletedOnboarding = true
    let s2 = AppSettings(defaults: d)
    XCTAssertEqual(s2.deliveryMode, "local"); XCTAssertEqual(s2.localFolderPath, "/p"); XCTAssertTrue(s2.hasCompletedOnboarding)
}
```

- [ ] **Step 2: Run the tests to verify they fail**

Run: `swift test --filter MeetingScribeKitTests.SettingsTests`
Expected: FAIL to compile (properties undefined).

- [ ] **Step 3: Implement the three properties** in `AppSettings`, mirroring the existing `string(_:_:)` and `defaults.object(forKey:) as? Bool ?? ...` patterns.

- [ ] **Step 4: Run the tests to verify they pass**

Run: `swift test --filter MeetingScribeKitTests.SettingsTests`
Expected: PASS.

- [ ] **Step 5: Commit**

```bash
git add Sources/MeetingScribeKit/Settings.swift Tests/MeetingScribeKitTests/SettingsTests.swift
git commit -m "Add deliveryMode, localFolderPath and hasCompletedOnboarding settings"
```

---

### Task 4: Coordinator delivery dispatch (MeetingScribeKit)

**Files:**
- Modify: `Sources/MeetingScribeKit/RecordingCoordinator.swift`

**Interfaces:**
- Consumes: `resolveDeliveryDestination`, `DeliveryDestination`, `MeetingDelivery` (Task 1); `LocalFolderDelivery`, `SSHDelivery` (Task 2); the new settings (Task 3).
- Produces: internal behaviour only. `deliveryTarget()` is replaced by `deliveryDestination() -> DeliveryDestination?` calling `resolveDeliveryDestination` with the settings values. `attemptDelivery` becomes `attemptDelivery(_ pending: PendingDelivery, destination: DeliveryDestination) async -> DeliveryOutcome`, building `SSHDelivery(target:)` or `LocalFolderDelivery(base:stagingRoot:)` (with `stagingRoot = supportDir/"local-staging"`) and awaiting `deliver` off the main actor as today. `runDeliveryPass` early-returns (after the single-flight guard) when `deliveryDestination()` is `nil`, leaving the queue intact so meetings wait rather than fail against an empty path.

- [ ] **Step 1: Make the changes**

Replace `deliveryTarget()` with `deliveryDestination()`. In `runDeliveryPass`, after `isDelivering = true`/`defer`, add `guard let destination = deliveryDestination() else { return }` (the `force` enqueue still happens only when a destination exists). Pass `destination` into `attemptDelivery`. In `attemptDelivery`, `switch destination` to pick the executor as `any MeetingDelivery` and call `deliver`. Create `supportDir/"local-staging"` lazily (the existing `createDirectory` for `supportDir` covers the parent; `LocalFolderDelivery` creates its own staging dir).

- [ ] **Step 2: Build**

Run: `swift build 2>&1 | grep -E "error:" || echo OK`
Expected: `OK` (no errors; sherpa-onnx warnings ignored).

- [ ] **Step 3: Run the full suite to verify nothing regressed**

Run: `swift test`
Expected: all tests pass (existing `DeliveryDriverTests`, `SSHDeliveryTests`, and the new Task 1-3 tests).

- [ ] **Step 4: Commit**

```bash
git add Sources/MeetingScribeKit/RecordingCoordinator.swift
git commit -m "Dispatch delivery on destination: SSH or local folder, skip when unconfigured"
```

---

### Task 5: Settings UI for delivery mode (MeetingScribe app)

**Files:**
- Modify: `Sources/MeetingScribe/Views/SettingsView.swift`

**Interfaces:**
- Consumes: `AppSettings.deliveryMode` / `.localFolderPath` (Task 3).
- Produces: UI only.

- [ ] **Step 1: Make the changes**

Add a `Picker` bound to a `deliveryMode` `@State` (options "Deliver over SSH" tag `"ssh"`, "Deliver to a local folder" tag `"local"`), persisting to `settings.deliveryMode` on change. When mode is `"ssh"`, show the existing host/path/config/identity fields. When `"local"`, show the chosen `localFolderPath` and a "Choose..." button that opens `NSOpenPanel` (`canChooseDirectories = true`, `canChooseFiles = false`, `allowsMultipleSelection = false`); on OK, write `settings.localFolderPath = url.path` and update the `@State`. When mode is `"local"` and the path is empty, show a caption prompt "Choose a folder to deliver to." in the app's existing caption style. Load `deliveryMode` and `localFolderPath` in `onAppear`.

- [ ] **Step 2: Build**

Run: `swift build --product MeetingScribe 2>&1 | grep -E "error:" || echo OK`
Expected: `OK`.

- [ ] **Step 3: Commit**

```bash
git add Sources/MeetingScribe/Views/SettingsView.swift
git commit -m "Add delivery-mode picker and local-folder chooser to Settings"
```

Manual verification of the picker and panel is folded into Task 9.

---

### Task 6: CLI local delivery (ScribeCore + CLIs)

**Files:**
- Modify: `Sources/ScribeCore/RecordOptions.swift`
- Modify: `Sources/scribe-record/ScribeRecord.swift`
- Modify: `Sources/scribe-retx/main.swift`
- Test: `Tests/ScribeCoreTests/RecordOptionsTests.swift`

**Interfaces:**
- Consumes: `LocalFolderDelivery` (Task 2) in the CLI mains.
- Produces: `RecordOptions` gains `let deliverLocalPath: String?` (default `nil`). `parseRecordArguments` accepts `--deliver-local <dir>`; supplying both `--deliver` and `--deliver-local` throws a new `RecordArgumentError.conflictingDelivery`.

- [ ] **Step 1: Write the failing tests** (append to `RecordOptionsTests`)

```swift
func test_deliverLocal_parsed() throws {
    let o = try parseRecordArguments(["--app", "com.x", "--deliver-local", "/Users/dan/Transcripts"])
    XCTAssertEqual(o.deliverLocalPath, "/Users/dan/Transcripts")
    XCTAssertFalse(o.deliver)
}
func test_deliverAndDeliverLocal_conflict() {
    XCTAssertThrowsError(try parseRecordArguments(["--app", "com.x", "--deliver", "--deliver-local", "/p"])) {
        XCTAssertEqual($0 as? RecordArgumentError, .conflictingDelivery)
    }
}
```

- [ ] **Step 2: Run the tests to verify they fail**

Run: `swift test --filter ScribeCoreTests.RecordOptionsTests`
Expected: FAIL to compile (`deliverLocalPath`, `conflictingDelivery` undefined).

- [ ] **Step 3: Implement**

Add `deliverLocalPath` to `RecordOptions` (init param, default `nil`). Add the `--deliver-local` case to the parser and the `.conflictingDelivery` error; after parsing, `if deliver && deliverLocalPath != nil { throw .conflictingDelivery }`. In both CLI mains, when `deliverLocalPath` is set, deliver via `LocalFolderDelivery(base: URL(fileURLWithPath: path), stagingRoot: FileManager.default.temporaryDirectory.appendingPathComponent("scribe-local-staging", isDirectory: true))` instead of `SSHDelivery`, printing "Delivered to \(path)/\(meetingID)"; keep the SSH branch for `--deliver`. Update each CLI's usage string to list `--deliver-local <dir>`.

- [ ] **Step 4: Run the tests, then build the CLIs**

Run: `swift test --filter ScribeCoreTests.RecordOptionsTests`
Expected: PASS.
Run: `swift build --product scribe-record --product scribe-retx 2>&1 | grep -E "error:" || echo OK`
Expected: `OK`.

- [ ] **Step 5: Commit**

```bash
git add Sources/ScribeCore/RecordOptions.swift Sources/scribe-record/ScribeRecord.swift Sources/scribe-retx/main.swift Tests/ScribeCoreTests/RecordOptionsTests.swift
git commit -m "Add --deliver-local to both CLIs with SSH/local mutual exclusion"
```

---

### Task 7: Onboarding state machine (MeetingScribeKit, pure)

**Files:**
- Create: `Sources/MeetingScribeKit/Onboarding.swift`
- Modify: `Sources/MeetingScribeKit/Permissions.swift` (add `PermissionKind.onboardingClass`)
- Test: `Tests/MeetingScribeKitTests/OnboardingTests.swift`

**Interfaces:**
- Consumes: `PermissionKind`, `PermissionStatus` (existing).
- Produces:
  - `enum PermissionClass: Sendable { case required, recommended }` and `extension PermissionKind { var onboardingClass: PermissionClass }` (required: `.microphone`, `.screenRecording`; recommended: `.calendars`, `.accessibility`, `.appleEvents`).
  - `enum OnboardingStepState: Equatable, Sendable { case needsGrant, granted, needsRelaunch, unverifiable }`
  - `struct OnboardingInput: Equatable, Sendable { let status: PermissionStatus; let actedThisSession: Bool; init(status:actedThisSession:) }`
  - `struct OnboardingStep: Equatable, Sendable { let kind: PermissionKind; let cls: PermissionClass; let state: OnboardingStepState }`
  - `struct OnboardingPlan: Equatable, Sendable { let steps: [OnboardingStep]; var isComplete: Bool }`
  - `func onboardingPlan(inputs: [PermissionKind: OnboardingInput]) -> OnboardingPlan` building steps in `PermissionKind.allCases` order (missing kinds default to `OnboardingInput(status: .unknown, actedThisSession: false)`). State rule: `.appleEvents` is always `.unverifiable`; `.screenRecording` is `.granted` if status is `.granted`, else `.needsRelaunch` if `actedThisSession`, else `.needsGrant`; every other kind is `.granted` if status is `.granted` else `.needsGrant`. `isComplete` is true when both required steps are `.granted`.

- [ ] **Step 1: Write the failing tests**

```swift
func test_onboardingClass() {
    XCTAssertEqual(PermissionKind.microphone.onboardingClass, .required)
    XCTAssertEqual(PermissionKind.screenRecording.onboardingClass, .required)
    XCTAssertEqual(PermissionKind.calendars.onboardingClass, .recommended)
    XCTAssertEqual(PermissionKind.accessibility.onboardingClass, .recommended)
    XCTAssertEqual(PermissionKind.appleEvents.onboardingClass, .recommended)
}
func test_steps_orderedByAllCases() {
    XCTAssertEqual(onboardingPlan(inputs: [:]).steps.map(\.kind), PermissionKind.allCases)
}
func test_screenRecording_grantedButProcessPredates_needsRelaunch() {   // RF5
    let p = onboardingPlan(inputs: [.screenRecording: .init(status: .denied, actedThisSession: true)])
    XCTAssertEqual(p.steps.first { $0.kind == .screenRecording }?.state, .needsRelaunch)
}
func test_screenRecording_notActed_needsGrant() {
    let p = onboardingPlan(inputs: [.screenRecording: .init(status: .denied, actedThisSession: false)])
    XCTAssertEqual(p.steps.first { $0.kind == .screenRecording }?.state, .needsGrant)
}
func test_appleEvents_alwaysUnverifiable() {
    for input in [OnboardingInput(status: .granted, actedThisSession: true), .init(status: .denied, actedThisSession: false)] {
        let p = onboardingPlan(inputs: [.appleEvents: input])
        XCTAssertEqual(p.steps.first { $0.kind == .appleEvents }?.state, .unverifiable)
    }
}
func test_isComplete_onRequiredPairAlone() {                            // RF6
    let p = onboardingPlan(inputs: [
        .microphone: .init(status: .granted, actedThisSession: true),
        .screenRecording: .init(status: .granted, actedThisSession: true),
        .calendars: .init(status: .denied, actedThisSession: false),
        .appleEvents: .init(status: .unknown, actedThisSession: false)])
    XCTAssertTrue(p.isComplete)
}
func test_isComplete_falseWhenRequiredMissing() {
    let p = onboardingPlan(inputs: [.microphone: .init(status: .granted, actedThisSession: true)])
    XCTAssertFalse(p.isComplete)
}
```

- [ ] **Step 2: Run the tests to verify they fail**

Run: `swift test --filter MeetingScribeKitTests.OnboardingTests`
Expected: FAIL to compile (new types undefined).

- [ ] **Step 3: Implement** the types, `onboardingClass`, and `onboardingPlan` per the rule above. Keep `Onboarding.swift` free of AppKit imports (pure Foundation + the two permission enums).

- [ ] **Step 4: Run the tests to verify they pass**

Run: `swift test --filter MeetingScribeKitTests.OnboardingTests`
Expected: PASS (7 tests).

- [ ] **Step 5: Commit**

```bash
git add Sources/MeetingScribeKit/Onboarding.swift Sources/MeetingScribeKit/Permissions.swift Tests/MeetingScribeKitTests/OnboardingTests.swift
git commit -m "Add onboarding state machine and required/recommended permission classes"
```

---

### Task 8: Onboarding window, relaunch and triggering (MeetingScribe app)

**Files:**
- Create: `Sources/MeetingScribe/Views/OnboardingView.swift`
- Create: `Sources/MeetingScribe/Relaunch.swift`
- Modify: `Sources/MeetingScribe/MeetingScribeApp.swift`
- Modify: `Sources/MeetingScribe/Views/MenuContentView.swift`

**Interfaces:**
- Consumes: `onboardingPlan`, `OnboardingStepState`, `PermissionKind`, `Permissions`, `AppSettings.hasCompletedOnboarding` (Tasks 3, 7); existing `Permissions.request` and `kind.settingsURL`.
- Produces: app UI and AppKit glue only.

- [ ] **Step 1: Build the onboarding window and wiring**

Add a `Window("Set up Meeting Scribe", id: "onboarding")` scene. Its view holds an `@MainActor` observable that tracks `actedThisSession: Set<PermissionKind>`, reads live `Permissions.status(of:)`, and recomputes `onboardingPlan(inputs:)` on appear, on a short repeating timer, and when the app becomes active (`NSApplication.didBecomeActiveNotification`). Each step row shows its title, a status indicator for its `OnboardingStepState`, and a primary button:
- microphone / calendars: "Grant" -> `Task { await Permissions.request(kind) }`, then insert into `actedThisSession`.
- screenRecording: "Grant" -> `await Permissions.request(.screenRecording)` and insert into `actedThisSession`; when the step reads `.needsRelaunch`, show "Quit and reopen" calling `Relaunch.relaunch()`.
- accessibility: "Open Settings" -> `NSWorkspace.shared.open(kind.settingsURL)`, insert into `actedThisSession`.
- appleEvents: "Enable" -> fire one harmless Apple Events send to `AppSettings().targetAppBundleID` to trigger the real Automation prompt in context; the row stays `.unverifiable` and skippable, never a granted tick.
Recommended steps show a "Skip" affordance. When `plan.isComplete`, show a "You're set" state with a "Done" button that sets `AppSettings().hasCompletedOnboarding = true` and closes the window.

`Relaunch.relaunch()`: launch a detached copy of `Bundle.main.bundleURL` via `NSWorkspace.shared.openApplication(at:configuration:)` then `NSApp.terminate(nil)`.

Triggering in `MeetingScribeApp`: on launch, open the onboarding window when `!AppSettings().hasCompletedOnboarding` or any *required* permission (`PermissionKind` where `onboardingClass == .required`) is not `.granted`, using `@Environment(\.openWindow)` from an `.onAppear` on the menu label or a small `AppDelegate`/`ScenePhase` hook. Because this is a menu-bar (accessory) app, set `NSApp.setActivationPolicy(.regular)` and `NSApp.activate(ignoringOtherApps:)` while the onboarding window is shown, and return to `.accessory` when it closes. Add a "Set up..." button to `MenuContentView` (near "Quit") that opens the same window on demand.

- [ ] **Step 2: Build**

Run: `swift build --product MeetingScribe 2>&1 | grep -E "error:" || echo OK`
Expected: `OK`.

- [ ] **Step 3: Commit**

```bash
git add Sources/MeetingScribe/Views/OnboardingView.swift Sources/MeetingScribe/Relaunch.swift Sources/MeetingScribe/MeetingScribeApp.swift Sources/MeetingScribe/Views/MenuContentView.swift
git commit -m "Add guided first-run onboarding window, relaunch helper and Set up menu entry"
```

Live verification of prompts, the relaunch, and dismissal is Task 9.

---

### Task 9: Package and verify end to end (manual, Dan's Mac)

**Files:**
- Modify (only if needed): `Scripts/make_app.sh`

**Interfaces:**
- Consumes: everything above.

- [ ] **Step 1: Assemble and sign the app**

Run: `bash Scripts/make_app.sh 2>&1 | tail -5`
Expected: `build/MeetingScribe.app` assembled and ad-hoc signed with no error. If the second `Window` scene or NSOpenPanel needs an Info.plist key the script does not set, add it here and note it in the commit.

- [ ] **Step 2: Full suite green on the branch**

Run: `swift test`
Expected: all tests pass.

- [ ] **Step 3: Manual verification (Dan runs this, agent cannot grant TCC)**

Install (`cp -R build/MeetingScribe.app /Applications/`), open, and confirm: onboarding appears on first launch; granting Microphone and Screen Recording works and the Screen Recording step offers and performs the relaunch; Calendars and Automation can be granted or skipped and the flow completes on the required pair; "Set up..." reopens it. Then in Settings switch to "Deliver to a local folder", choose a folder, record a short real meeting, and confirm the finished folder (three files + `.complete`) appears in the chosen folder and that `.complete` was written last. Confirm calendar participants now populate `meta.json` (the signed app has the Calendar identity the CLI lacked).

- [ ] **Step 4: Commit any packaging change**

```bash
git add Scripts/make_app.sh
git commit -m "Package Stage 2c: onboarding window and local-folder delivery"
```
(Skip if `make_app.sh` needed no change.)

---

## Notes carried from the design

- Honest limitation (not solved here): once the complete folder is handed to a sync client, the client controls upload order, so a far-end watcher should confirm all three files are present when it sees `.complete`. That check belongs to the separate downstream worker.
- The coordinator and the GUI/packaging tasks (4, 5, 8, 9) are verified by build and by manual check, as the design states; the delivery correctness (Task 2) and the onboarding logic (Task 7) carry the behaviour and are fully unit-tested.
