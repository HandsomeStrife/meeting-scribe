import Foundation

/// User-facing settings, backed by UserDefaults. Defaults match the CLI's.
public struct AppSettings {
    private let defaults: UserDefaults
    public init(defaults: UserDefaults = .standard) { self.defaults = defaults }

    private func string(_ key: String, _ fallback: String) -> String {
        defaults.string(forKey: key) ?? fallback
    }

    public var targetAppBundleID: String {
        get { string("targetAppBundleID", "com.brave.Browser") }
        nonmutating set { defaults.set(newValue, forKey: "targetAppBundleID") }
    }
    public var modelName: String {
        get { string("modelName", "ggml-large-v3-turbo.bin") }
        nonmutating set { defaults.set(newValue, forKey: "modelName") }
    }
    public var diarize: Bool {
        get { defaults.object(forKey: "diarize") as? Bool ?? true }
        nonmutating set { defaults.set(newValue, forKey: "diarize") }
    }
    public var destinationHost: String {
        get { string("destinationHost", "cerberus") }
        nonmutating set { defaults.set(newValue, forKey: "destinationHost") }
    }
    public var destinationPath: String {
        get { string("destinationPath", "/srv/apps/transcripts/storage/incoming") }
        nonmutating set { defaults.set(newValue, forKey: "destinationPath") }
    }
    public var sshConfigPath: String {
        get { string("sshConfigPath", "") }
        nonmutating set { defaults.set(newValue, forKey: "sshConfigPath") }
    }
    public var identityFile: String {
        get { string("identityFile", "") }
        nonmutating set { defaults.set(newValue, forKey: "identityFile") }
    }
    public var keepAudio: Bool {
        get { defaults.object(forKey: "keepAudio") as? Bool ?? true }
        nonmutating set { defaults.set(newValue, forKey: "keepAudio") }
    }
    public var autoDetect: Bool {
        get { defaults.object(forKey: "autoDetect") as? Bool ?? true }
        nonmutating set { defaults.set(newValue, forKey: "autoDetect") }
    }
    /// Bundle ids that must never trigger automatic recording.
    public var denyList: [String] {
        get { defaults.stringArray(forKey: "denyList") ?? [] }
        nonmutating set { defaults.set(newValue, forKey: "denyList") }
    }
}
