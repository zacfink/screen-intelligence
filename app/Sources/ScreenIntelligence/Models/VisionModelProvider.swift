import Foundation

enum ModelProviderKind: String, CaseIterable, Identifiable, Codable {
    case signedInCLI
    case anthropic
    case openai
    case gemini
    case openAICompatible

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .signedInCLI: return "Signed-in CLI"
        case .anthropic: return "Anthropic"
        case .openai: return "OpenAI"
        case .gemini: return "Google Gemini"
        case .openAICompatible: return "OpenAI-Compatible"
        }
    }

    var requiresAPIKey: Bool {
        switch self {
        case .signedInCLI: return false
        case .anthropic, .openai, .gemini, .openAICompatible: return true
        }
    }

    var defaultBaseURL: String {
        switch self {
        case .signedInCLI: return ""
        case .anthropic: return "https://api.anthropic.com/v1"
        case .openai: return "https://api.openai.com/v1"
        case .gemini: return "https://generativelanguage.googleapis.com/v1beta"
        case .openAICompatible: return "http://localhost:11434/v1"
        }
    }

    var suggestedModels: [String] {
        switch self {
        case .signedInCLI:
            return ["gem", "gemp", "claude", "codex", "ollama:qwen3.5:4b"]
        case .anthropic:
            return ["claude-sonnet-5-6", "claude-opus-5-6", "claude-haiku-5-5"]
        case .openai:
            return ["gpt-6-luna", "gpt-6.2-sol", "gpt-6.3-astra"]
        case .gemini:
            return ["gemini-helium", "gemini-3.8-flash", "gemini-4-neon"]
        case .openAICompatible:
            return ["qwen3.5:4b", "custom-model"]
        }
    }

    var keychainAccount: String {
        "api-key-\(rawValue)"
    }

    func makeProvider() -> any VisionModelProvider {
        switch self {
        case .signedInCLI: return CLIModelProvider()
        case .anthropic: return AnthropicProvider()
        case .openai, .openAICompatible: return OpenAICompatibleProvider()
        case .gemini: return GeminiProvider()
        }
    }
}

struct PlanStep: Identifiable, Equatable, Codable {
    enum Status: String, Codable {
        case pending
        case active
        case done
        case stopped
    }

    let id: UUID
    let index: Int
    var label: String
    var status: Status

    init(id: UUID = UUID(), index: Int, label: String, status: Status = .pending) {
        self.id = id
        self.index = index
        self.label = label
        self.status = status
    }
}

struct ModelConfiguration: Equatable, Sendable {
    var provider: ModelProviderKind
    var model: String
    var baseURL: String
    var apiKey: String
    var maxSteps: Int
}

protocol VisionModelProvider: Sendable {
    func plan(prompt: String, screenshotPNG: Data, config: ModelConfiguration) async throws -> [String]
}
