import SwiftUI
import MeetingScribeKit

struct SettingsView: View {
    private let settings = AppSettings()

    @State private var targetApp = ""
    @State private var model = ""
    @State private var diarize = true
    @State private var host = ""
    @State private var path = ""
    @State private var sshConfig = ""
    @State private var identity = ""
    @State private var keepAudio = true
    @State private var launchAtLogin = false
    @State private var launchError: String?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 8) {
                labeled("Record app (bundle id)", $targetApp) { settings.targetAppBundleID = $0 }
                labeled("Whisper model file", $model) { settings.modelName = $0 }
                Toggle("Diarise far side", isOn: $diarize)
                    .onChange(of: diarize) { _, v in settings.diarize = v }
                Divider()
                labeled("cerberus host alias", $host) { settings.destinationHost = $0 }
                labeled("Destination path", $path) { settings.destinationPath = $0 }
                labeled("SSH config (optional)", $sshConfig) { settings.sshConfigPath = $0 }
                labeled("Identity file (optional)", $identity) { settings.identityFile = $0 }
                Divider()
                Toggle("Keep audio locally", isOn: $keepAudio)
                    .onChange(of: keepAudio) { _, v in settings.keepAudio = v }
                Toggle("Launch at login", isOn: $launchAtLogin)
                    .onChange(of: launchAtLogin) { _, v in
                        do { try LaunchAtLogin.set(v) } catch { launchError = error.localizedDescription }
                    }
                if let launchError { Text(launchError).font(.caption).foregroundStyle(.red) }
            }
        }
        .frame(maxHeight: 300)
        .onAppear {
            targetApp = settings.targetAppBundleID
            model = settings.modelName
            diarize = settings.diarize
            host = settings.destinationHost
            path = settings.destinationPath
            sshConfig = settings.sshConfigPath
            identity = settings.identityFile
            keepAudio = settings.keepAudio
            launchAtLogin = LaunchAtLogin.isEnabled
        }
    }

    private func labeled(_ title: String, _ binding: Binding<String>, onCommit: @escaping (String) -> Void) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.caption).foregroundStyle(.secondary)
            TextField(title, text: binding)
                .textFieldStyle(.roundedBorder)
                .onChange(of: binding.wrappedValue) { _, v in onCommit(v) }
        }
    }
}
