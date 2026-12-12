import AppKit
import Foundation

class Preferences {
    static var shared = Preferences()

    private let defaults: UserDefaults
    private let basePath: String

    init(defaults: UserDefaults = .standard, basePath: String = NSHomeDirectory() + "/.meeting-recorder") {
        self.defaults = defaults
        self.basePath = basePath
    }

    // MARK: - Transcription

    var whisperModel: String {
        get { defaults.string(forKey: "whisperModel") ?? "" }
        set { defaults.set(newValue, forKey: "whisperModel") }
    }

    var meetingLanguage: String {
        get { defaults.string(forKey: "meetingLanguage") ?? "" }
        set { defaults.set(newValue, forKey: "meetingLanguage") }
    }

    var domainTerms: String {
        get { defaults.string(forKey: "domainTerms") ?? "" }
        set { defaults.set(newValue, forKey: "domainTerms") }
    }

    // MARK: - Automation

    var autoTranscribe: Bool {
        get { defaults.object(forKey: "autoTranscribe") as? Bool ?? true }
        set { defaults.set(newValue, forKey: "autoTranscribe") }
    }

    var autoSave: Bool {
        get { defaults.object(forKey: "autoSave") as? Bool ?? true }
        set { defaults.set(newValue, forKey: "autoSave") }
    }

    /// Capture system audio output (other participants in video calls) alongside the mic.
    /// Requires Screen Recording permission. On first use macOS will prompt.
    var captureSystemAudio: Bool {
        get { defaults.object(forKey: "captureSystemAudio") as? Bool ?? true }
        set { defaults.set(newValue, forKey: "captureSystemAudio") }
    }

    /// Run the microphone input through Apple's Voice Processing AU
    /// (acoustic echo cancellation + noise suppression). Recommended when
    /// the user is on speaker — the remote participants' voices coming back
    /// through the mic are subtracted, so the mic stem contains only the
    /// in-room speaker(s). Diarization then sees a clean source-aware split
    /// between mic (you) and the system stem (everyone else).
    var voiceProcessingEnabled: Bool {
        get { defaults.object(forKey: "voiceProcessingEnabled") as? Bool ?? false }
        set { defaults.set(newValue, forKey: "voiceProcessingEnabled") }
    }

    // MARK: - Speaker matching thresholds

    /// Cosine similarity required to auto-match a diarized speaker to a known
    /// person. Default tuned for max-over-samples matching.
    var autoMatchThreshold: Float {
        get {
            let v = defaults.double(forKey: "autoMatchThreshold")
            return v > 0 ? Float(v) : Float(PeopleStore.defaultAutoMatchThreshold)
        }
        set { defaults.set(Double(newValue), forKey: "autoMatchThreshold") }
    }

    /// Minimum cosine to show a person as a recommendation (below auto).
    var recommendThreshold: Float {
        get {
            let v = defaults.double(forKey: "recommendThreshold")
            return v > 0 ? Float(v) : 0.30
        }
        set { defaults.set(Double(newValue), forKey: "recommendThreshold") }
    }

    // MARK: - Global Hotkey

    /// Hardware key code for the global toggle-recording hotkey (default: 15 = 'R').
    var hotkeyKeyCode: UInt16 {
        get {
            guard let value = defaults.object(forKey: "hotkeyKeyCode") as? Int else { return 15 }
            return UInt16(exactly: value) ?? 15
        }
        set { defaults.set(Int(newValue), forKey: "hotkeyKeyCode") }
    }

    /// Raw modifier flags for the global hotkey (default: Ctrl + Opt).
    var hotkeyModifiers: UInt {
        get {
            let v = defaults.object(forKey: "hotkeyModifiers") as? UInt
            return v ?? (NSEvent.ModifierFlags.control.rawValue | NSEvent.ModifierFlags.option.rawValue)
        }
        set { defaults.set(newValue, forKey: "hotkeyModifiers") }
    }

    // MARK: - Paths

    private func directory(_ key: String, fallback: String) -> String {
        guard let value = defaults.string(forKey: key) else { return fallback }
        let path = (value as NSString).expandingTildeInPath
        return path.hasPrefix("/") ? path : fallback
    }

    var meetingsPath: String {
        get { directory("meetingsPath", fallback: defaultMeetingsPath) }
        set { defaults.set(newValue, forKey: "meetingsPath") }
    }

    var recordingsPath: String {
        get { directory("recordingsPath", fallback: defaultRecordingsPath) }
        set { defaults.set(newValue, forKey: "recordingsPath") }
    }

    /// Path to Obsidian vault directory containing people pages (e.g. wiki/people/).
    /// If empty, wikilink generation for speakers is disabled.
    var peoplePagesPath: String {
        get { defaults.string(forKey: "peoplePagesPath") ?? "" }
        set { defaults.set(newValue, forKey: "peoplePagesPath") }
    }

    // MARK: - Retention

    var retentionEnabled: Bool {
        get { retentionDays > 0 }
        set { retentionDays = newValue ? 30 : 0 }
    }

    var retentionDays: Int {
        get { defaults.integer(forKey: "retentionDays") }
        set { defaults.set(newValue, forKey: "retentionDays") }
    }

    var retentionMode: String {
        get { defaults.string(forKey: "retentionMode") ?? "audio" }
        set { defaults.set(newValue, forKey: "retentionMode") }
    }

    // MARK: - Onboarding

    var onboardingCompleted: Bool {
        get { defaults.bool(forKey: "onboardingCompleted") }
        set { defaults.set(newValue, forKey: "onboardingCompleted") }
    }

    /// The name the user entered during onboarding (used to pre-create their Person).
    var userName: String {
        get { defaults.string(forKey: "userName") ?? "" }
        set { defaults.set(newValue, forKey: "userName") }
    }

    // MARK: - Defaults

    private var defaultMeetingsPath: String { basePath + "/meetings" }
    private var defaultRecordingsPath: String { basePath + "/recordings" }
    static var peoplePath: String { shared.basePath + "/people" }

    // Legacy path for migration
    static var legacyVoicesPath: String { shared.basePath + "/voices" }
}
