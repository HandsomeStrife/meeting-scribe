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
    /// Delivery destination mode: "ssh" (default) or "local".
    public var deliveryMode: String {
        get { string("deliveryMode", "ssh") }
        nonmutating set { defaults.set(newValue, forKey: "deliveryMode") }
    }
    /// Local delivery folder (empty until the user chooses one). A plain POSIX path; the app
    /// is unsandboxed, so no security-scoped bookmark is needed.
    public var localFolderPath: String {
        get { string("localFolderPath", "") }
        nonmutating set { defaults.set(newValue, forKey: "localFolderPath") }
    }
    /// Whether the guided first-run setup has been completed and dismissed.
    public var hasCompletedOnboarding: Bool {
        get { defaults.object(forKey: "hasCompletedOnboarding") as? Bool ?? false }
        nonmutating set { defaults.set(newValue, forKey: "hasCompletedOnboarding") }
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
