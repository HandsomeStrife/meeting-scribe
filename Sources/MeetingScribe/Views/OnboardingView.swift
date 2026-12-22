import SwiftUI
import AppKit
import MeetingScribeKit

/// Tracks live permission status plus which steps the user has acted on this session, and
/// recomputes the onboarding plan. The `actedThisSession` bit is what distinguishes a never
/// granted Screen Recording from one granted after this process launched.
@MainActor
final class OnboardingModel: ObservableObject {
    @Published private(set) var plan: OnboardingPlan = onboardingPlan(inputs: [:])
    private var acted: Set<PermissionKind> = []
    private var timer: Timer?

    func start() {
        refresh()
        timer = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.refresh() }
        }
    }

    func stop() {
        timer?.invalidate()
        timer = nil
    }

    func refresh() {
        var inputs: [PermissionKind: OnboardingInput] = [:]
        for kind in PermissionKind.allCases {
            inputs[kind] = OnboardingInput(status: Permissions.status(of: kind),
                                           actedThisSession: acted.contains(kind))
        }
        plan = onboardingPlan(inputs: inputs)
    }

    /// Perform a step's action and mark it acted-on, then refresh.
    func act(_ kind: PermissionKind) {
        acted.insert(kind)
        switch kind {
        case .microphone, .calendars, .screenRecording:
            Task { await Permissions.request(kind); refresh() }
        case .accessibility:
            NSWorkspace.shared.open(kind.settingsURL)
            refresh()
        case .appleEvents:
            BrowserInspector.triggerAutomationPrompt(forBundleID: AppSettings().targetAppBundleID)
            refresh()
        }
    }
}

struct OnboardingView: View {
    @StateObject private var model = OnboardingModel()
    let onDone: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Set up Meeting Scribe").font(.title2).bold()
                Text("Grant the permissions below so the app can record and transcribe your meetings. Microphone and Screen Recording are required; the rest are optional.")
                    .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }

            ForEach(model.plan.steps, id: \.kind) { step in
                stepRow(step)
                Divider()
            }

            HStack {
                if model.plan.isComplete {
                    Label("You're set.", systemImage: "checkmark.seal.fill").foregroundStyle(.green)
                } else {
                    Text("Grant Microphone and Screen Recording to finish.").font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                Button("Done") { onDone() }
                    .keyboardShortcut(.defaultAction)
                    .disabled(!model.plan.isComplete)
            }
        }
        .padding(20)
        .frame(width: 460)
        .onAppear { model.start() }
        .onDisappear { model.stop() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            model.refresh()
        }
    }

    @ViewBuilder
    private func stepRow(_ step: OnboardingStep) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: icon(step.state)).foregroundStyle(color(step.state)).font(.title3)
            VStack(alignment: .leading, spacing: 2) {
                HStack {
                    Text(step.kind.title).font(.headline)
                    if step.cls == .recommended {
                        Text("optional").font(.caption2).foregroundStyle(.secondary)
                    }
                }
                Text(detail(step)).font(.caption).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer()
            actionButton(step)
        }
    }

    @ViewBuilder
    private func actionButton(_ step: OnboardingStep) -> some View {
        switch step.state {
        case .granted:
            EmptyView()
        case .needsRelaunch:
            Button("Quit and reopen") { Relaunch.relaunch() }
        case .needsGrant:
            Button(step.kind == .accessibility ? "Open Settings" : "Grant") { model.act(step.kind) }
        case .unverifiable:
            Button("Enable") { model.act(step.kind) }
        }
    }

    private func detail(_ step: OnboardingStep) -> String {
        switch step.kind {
        case .microphone: return "Records your side of the meeting."
        case .screenRecording: return step.state == .needsRelaunch
            ? "Granted. Quit and reopen so it takes effect."
            : "Captures the other side's audio from the meeting app."
        case .calendars: return "Names the people in the meeting from your calendar."
        case .accessibility: return "Helps detect a meeting from the active browser tab."
        case .appleEvents: return "Reads the browser tab title. macOS cannot confirm this one here; grant it when prompted."
        }
    }

    private func icon(_ s: OnboardingStepState) -> String {
        switch s {
        case .granted: return "checkmark.circle.fill"
        case .needsRelaunch: return "arrow.clockwise.circle.fill"
        case .needsGrant: return "circle"
        case .unverifiable: return "questionmark.circle"
        }
    }
    private func color(_ s: OnboardingStepState) -> Color {
        switch s {
        case .granted: return .green
        case .needsRelaunch: return .orange
        case .needsGrant: return .secondary
        case .unverifiable: return .secondary
        }
    }
}
