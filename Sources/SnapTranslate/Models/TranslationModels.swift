import Foundation

enum SourceLanguage: String, CaseIterable, Identifiable, Codable {
    case auto = "自动检测"
    case zhCN = "简体中文"
    case en = "English"
    case ja = "日本語"
    case ko = "한국어"
    case fr = "Français"
    case de = "Deutsch"
    case es = "Español"

    var id: String { rawValue }
}

enum TargetLanguage: String, CaseIterable, Identifiable, Codable {
    case smartZhEn = "智能中英"
    case zhCN = "简体中文"
    case en = "English"
    case ja = "日本語"
    case ko = "한국어"
    case fr = "Français"
    case de = "Deutsch"
    case es = "Español"

    var id: String { rawValue }
}

enum TranslationScene: String, CaseIterable, Identifiable, Codable {
    case general = "通用"
    case tech = "技术"
    case academic = "学术"
    case casual = "口语"

    var id: String { rawValue }

    var styleInstruction: String {
        switch self {
        case .general:
            return "准确、自然、流畅地翻译，保留原文语气与格式。"
        case .tech:
            return "这是软件工程或技术领域内容。保留代码标识符、API 名称、专有名词及技术术语的准确性。"
        case .academic:
            return "使用严谨、规范的学术书面语进行翻译，保持逻辑严密与术语统一。"
        case .casual:
            return "使用自然、地道的日常口语表达，避免生硬的机器翻译腔。"
        }
    }
}

enum ResultMode: String, CaseIterable, Identifiable, Codable {
    case overlay
    case compare
    case card

    var id: String { rawValue }

    var title: String {
        switch self {
        case .overlay: return "原位覆盖"
        case .compare: return "左右对照"
        case .card: return "文字卡片"
        }
    }
}

enum CaptureMode: String, CaseIterable, Identifiable, Codable {
    case ocrThenLLM = "ocr_llm"
    case visionDirect = "vision_direct"

    var id: String { rawValue }

    var title: String {
        switch self {
        case .ocrThenLLM: return "本地 OCR + LLM"
        case .visionDirect: return "多模态 Vision 直译"
        }
    }
}

/// A saved model endpoint (OpenAI-compatible).
struct ModelProfile: Codable, Identifiable, Equatable {
    var id: String = UUID().uuidString
    var name: String
    var baseURL: String
    var model: String
    /// Send reasoning_effort=none so reasoning models (Qwen3, etc.) answer immediately.
    var disableThinking: Bool = false

    var isLocal: Bool {
        let u = baseURL.lowercased()
        return u.contains("localhost") || u.contains("127.0.0.1") || u.contains("0.0.0.0") || u.contains("[::1]")
    }
}

struct ProfileTemplate: Identifiable {
    let id: String
    let name: String
    let baseURL: String
    let model: String
    let disableThinking: Bool

    func makeProfile() -> ModelProfile {
        ModelProfile(name: name, baseURL: baseURL, model: model, disableThinking: disableThinking)
    }

    static let all: [ProfileTemplate] = [
        ProfileTemplate(id: "tokenhub", name: "腾讯 TokenHub", baseURL: "https://tokenhub.tencentmaas.com/v1", model: "hunyuan-turbos-latest", disableThinking: true),
        ProfileTemplate(id: "tokenhub-intl", name: "腾讯 TokenHub（国际站）", baseURL: "https://tokenhub-intl.tencentmaas.com/v1", model: "hunyuan-turbos-latest", disableThinking: true),
        ProfileTemplate(id: "deepseek", name: "DeepSeek", baseURL: "https://api.deepseek.com/v1", model: "deepseek-chat", disableThinking: true),
        ProfileTemplate(id: "siliconflow", name: "硅基流动", baseURL: "https://api.siliconflow.cn/v1", model: "Qwen/Qwen2.5-7B-Instruct", disableThinking: true),
        ProfileTemplate(id: "openai", name: "OpenAI", baseURL: "https://api.openai.com/v1", model: "gpt-4o-mini", disableThinking: true),
        ProfileTemplate(id: "ollama", name: "Ollama（本地）", baseURL: "http://localhost:11434/v1", model: "qwen2.5:7b", disableThinking: true),
        ProfileTemplate(id: "lmstudio", name: "LM Studio（本地）", baseURL: "http://localhost:1234/v1", model: "local-model", disableThinking: true)
    ]

    static func defaultProfiles() -> [ModelProfile] {
        ["ollama", "tokenhub"].compactMap { id in all.first { $0.id == id }?.makeProfile() }
    }
}

struct HotKeyCombo: Codable, Equatable {
    var keyCode: UInt32
    /// Carbon modifier mask (cmdKey = 256, shiftKey = 512, optionKey = 2048, controlKey = 4096)
    var modifiers: UInt32
    var label: String

    static let defaultCapture = HotKeyCombo(keyCode: 15, modifiers: 256 | 512, label: "⌘⇧R")
    static let defaultMain = HotKeyCombo(keyCode: 17, modifiers: 256 | 512, label: "⌘⇧T")
}
