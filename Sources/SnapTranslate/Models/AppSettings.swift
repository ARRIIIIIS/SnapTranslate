import Foundation
import Combine
import ServiceManagement

extension Notification.Name {
    static let hotkeysChanged = Notification.Name("SnapTranslateHotkeysChanged")
}

final class AppSettings: ObservableObject {
    static let shared = AppSettings()

    private let defaults = UserDefaults.standard

    private enum Keys {
        static let profiles = "st_profiles_v2"
        static let activeProfile = "st_activeProfile"
        static let temperature = "st_temperature"
        static let captureMode = "st_captureMode"
        static let sourceLanguage = "st_sourceLanguage"
        static let targetLanguage = "st_targetLanguage"
        static let scene = "st_scene"
        static let customSystemPrompt = "st_customSystemPrompt"
        static let autoCopyResult = "st_autoCopyResult"
        static let enterToTranslate = "st_enterToTranslate"
        static let resultMode = "st_resultMode"
        static let saveHistory = "st_saveHistory"
        static let hotkeyCapture = "st_hotkeyCapture"
        static let hotkeyMain = "st_hotkeyMain"
    }

    // MARK: Model profiles

    @Published var profiles: [ModelProfile] {
        didSet {
            if let data = try? JSONEncoder().encode(profiles) {
                defaults.set(data, forKey: Keys.profiles)
            }
        }
    }

    @Published var activeProfileID: String {
        didSet { defaults.set(activeProfileID, forKey: Keys.activeProfile) }
    }

    @Published private(set) var apiKeys: [String: String]

    var activeProfile: ModelProfile {
        profiles.first { $0.id == activeProfileID } ?? profiles[0]
    }

    private func mutateActive(_ change: (inout ModelProfile) -> Void) {
        guard let idx = profiles.firstIndex(where: { $0.id == activeProfileID }) else { return }
        var p = profiles[idx]
        change(&p)
        profiles[idx] = p
    }

    var baseURL: String {
        get { activeProfile.baseURL }
        set { mutateActive { $0.baseURL = newValue } }
    }

    var modelName: String {
        get { activeProfile.model }
        set { mutateActive { $0.model = newValue } }
    }

    var disableThinking: Bool {
        activeProfile.disableThinking
    }

    var apiKey: String {
        apiKeys[activeProfileID] ?? ""
    }

    func apiKey(for id: String) -> String {
        apiKeys[id] ?? ""
    }

    func setAPIKey(_ value: String, for id: String) {
        apiKeys[id] = value
        KeychainStore.set(value, for: id)
    }

    func addProfile(_ profile: ModelProfile) {
        profiles.append(profile)
        activeProfileID = profile.id
    }

    func removeProfile(_ id: String) {
        guard profiles.count > 1 else { return }
        profiles.removeAll { $0.id == id }
        apiKeys.removeValue(forKey: id)
        KeychainStore.delete(id)
        if activeProfileID == id { activeProfileID = profiles[0].id }
    }

    var isConfigured: Bool {
        let p = activeProfile
        return !p.baseURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && !p.model.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    // MARK: Preferences

    @Published var temperature: Double {
        didSet { defaults.set(temperature, forKey: Keys.temperature) }
    }

    @Published var captureMode: CaptureMode {
        didSet { defaults.set(captureMode.rawValue, forKey: Keys.captureMode) }
    }

    @Published var sourceLanguage: SourceLanguage {
        didSet { defaults.set(sourceLanguage.rawValue, forKey: Keys.sourceLanguage) }
    }

    @Published var targetLanguage: TargetLanguage {
        didSet { defaults.set(targetLanguage.rawValue, forKey: Keys.targetLanguage) }
    }

    @Published var scene: TranslationScene {
        didSet { defaults.set(scene.rawValue, forKey: Keys.scene) }
    }

    @Published var customSystemPrompt: String {
        didSet { defaults.set(customSystemPrompt, forKey: Keys.customSystemPrompt) }
    }

    @Published var autoCopyResult: Bool {
        didSet { defaults.set(autoCopyResult, forKey: Keys.autoCopyResult) }
    }

    @Published var enterToTranslate: Bool {
        didSet { defaults.set(enterToTranslate, forKey: Keys.enterToTranslate) }
    }

    @Published var resultMode: ResultMode {
        didSet { defaults.set(resultMode.rawValue, forKey: Keys.resultMode) }
    }

    @Published var saveHistory: Bool {
        didSet { defaults.set(saveHistory, forKey: Keys.saveHistory) }
    }

    @Published var hotkeyCapture: HotKeyCombo {
        didSet {
            if let d = try? JSONEncoder().encode(hotkeyCapture) { defaults.set(d, forKey: Keys.hotkeyCapture) }
            NotificationCenter.default.post(name: .hotkeysChanged, object: nil)
        }
    }

    @Published var hotkeyMain: HotKeyCombo {
        didSet {
            if let d = try? JSONEncoder().encode(hotkeyMain) { defaults.set(d, forKey: Keys.hotkeyMain) }
            NotificationCenter.default.post(name: .hotkeysChanged, object: nil)
        }
    }

    // MARK: Launch at login

    var launchAtLogin: Bool {
        get { SMAppService.mainApp.status == .enabled }
        set {
            objectWillChange.send()
            do {
                if newValue { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
            } catch {
                NSLog("SnapTranslate: launch-at-login change failed: %@", error.localizedDescription)
            }
        }
    }

    // MARK: Init

    private init() {
        var loaded: [ModelProfile] = []
        if let data = defaults.data(forKey: Keys.profiles),
           let decoded = try? JSONDecoder().decode([ModelProfile].self, from: data),
           !decoded.isEmpty {
            loaded = decoded
        }

        var active = defaults.string(forKey: Keys.activeProfile)
        var keys: [String: String] = [:]

        if loaded.isEmpty {
            loaded = ProfileTemplate.defaultProfiles()
            active = loaded.first?.id

            // Migrate the single-endpoint config of earlier versions
            if let legacyKey = defaults.string(forKey: "st_apiKey"), !legacyKey.isEmpty {
                let legacy = ModelProfile(
                    name: "已有配置",
                    baseURL: defaults.string(forKey: "st_baseURL") ?? "https://api.deepseek.com/v1",
                    model: defaults.string(forKey: "st_modelName") ?? "deepseek-chat"
                )
                loaded.insert(legacy, at: 0)
                active = legacy.id
                KeychainStore.set(legacyKey, for: legacy.id)
                defaults.removeObject(forKey: "st_apiKey")
            }
        }

        for p in loaded {
            keys[p.id] = KeychainStore.get(p.id) ?? ""
        }

        // One-time speed migration: enable disableThinking on existing profiles so reasoning models (e.g. GLM-5.4) skip hidden CoT
        if !defaults.bool(forKey: "st_fast_nothink_migrated_v1") {
            for i in loaded.indices {
                loaded[i].disableThinking = true
            }
            if let data = try? JSONEncoder().encode(loaded) {
                defaults.set(data, forKey: Keys.profiles)
            }
            defaults.set(true, forKey: "st_fast_nothink_migrated_v1")
        }

        self.profiles = loaded
        self.apiKeys = keys
        self.activeProfileID = (active.flatMap { id in loaded.contains { $0.id == id } ? id : nil }) ?? loaded[0].id

        self.temperature = defaults.object(forKey: Keys.temperature) != nil ? defaults.double(forKey: Keys.temperature) : 0.2
        self.captureMode = defaults.string(forKey: Keys.captureMode).flatMap(CaptureMode.init(rawValue:)) ?? .ocrThenLLM
        self.sourceLanguage = defaults.string(forKey: Keys.sourceLanguage).flatMap(SourceLanguage.init(rawValue:)) ?? .auto
        self.targetLanguage = defaults.string(forKey: Keys.targetLanguage).flatMap(TargetLanguage.init(rawValue:)) ?? .smartZhEn
        self.scene = defaults.string(forKey: Keys.scene).flatMap(TranslationScene.init(rawValue:)) ?? .general
        self.customSystemPrompt = defaults.string(forKey: Keys.customSystemPrompt) ?? ""
        self.autoCopyResult = defaults.object(forKey: Keys.autoCopyResult) as? Bool ?? false
        self.enterToTranslate = defaults.object(forKey: Keys.enterToTranslate) as? Bool ?? true
        self.resultMode = defaults.string(forKey: Keys.resultMode).flatMap(ResultMode.init(rawValue:)) ?? .overlay
        self.saveHistory = defaults.object(forKey: Keys.saveHistory) as? Bool ?? true

        if let d = defaults.data(forKey: Keys.hotkeyCapture), let c = try? JSONDecoder().decode(HotKeyCombo.self, from: d) {
            self.hotkeyCapture = c
        } else {
            self.hotkeyCapture = .defaultCapture
        }
        if let d = defaults.data(forKey: Keys.hotkeyMain), let c = try? JSONDecoder().decode(HotKeyCombo.self, from: d) {
            self.hotkeyMain = c
        } else {
            self.hotkeyMain = .defaultMain
        }
    }

    // MARK: Local model auto-detect

    /// For a local profile whose model is not installed, switch to the first model the server reports.
    func autoSelectLocalModel() async {
        let p = activeProfile
        guard p.isLocal else { return }
        guard let models = try? await LLMService.shared.fetchModels(baseURL: p.baseURL, apiKey: apiKey(for: p.id)),
              !models.isEmpty, !models.contains(p.model) else { return }
        await MainActor.run {
            if self.activeProfileID == p.id {
                self.modelName = models[0]
            }
        }
    }
}
