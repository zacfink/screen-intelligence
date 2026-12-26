import Foundation

enum ModelProvider: String, CaseIterable, Identifiable {
    case signedInCLI, anthropic, openai, gemini, openAICompatible

    var id: String { rawValue }
    var needsKey: Bool { self != .signedInCLI }
    var keychainAccount: String { "api-key-\(rawValue)" }

    var name: String {
        switch self {
        case .signedInCLI: "Already on this Mac"
        case .anthropic: "Anthropic key"
        case .openai: "OpenAI key"
        case .gemini: "Gemini key"
        case .openAICompatible: "Other server"
        }
    }

    var models: [String] {
        switch self {
        case .signedInCLI: ["gem", "gemp", "claude", "codex", "ollama:qwen3.5:4b"]
        case .anthropic: ["claude-sonnet-5-6", "claude-opus-5-6", "claude-haiku-5-5"]
        case .openai: ["gpt-6-luna", "gpt-6.2-sol", "gpt-6.3-astra"]
        case .gemini: ["gemini-helium", "gemini-3.8-flash", "gemini-4-neon"]
        case .openAICompatible: ["qwen3.5:4b"]
        }
    }

    static func label(for model: String) -> String {
        switch model {
        case "gem": "Gemini, fast"
        case "gemp": "Gemini, smarter and slower"
        case "claude": "Claude"
        case "codex": "Codex"
        case "ollama:qwen3.5:4b": "Local model (nothing sent to a chat model)"
        default: model
        }
    }
}

struct ModelError: LocalizedError {
    let errorDescription: String?
    init(_ message: String) { errorDescription = message }
}

/// Sends the prompt and screenshot to the chosen model and returns its text.
struct ModelClient {
    var provider: ModelProvider
    var model: String
    var baseURL: String
    var key: String

    func ask(_ prompt: String, jpeg: Data) async throws -> String {
        let image = jpeg.base64EncodedString()
        switch provider {
        case .signedInCLI:
            if model.hasPrefix("ollama:") {
                return try await chat("http://localhost:11434/v1", model: String(model.dropFirst(7)), prompt, image, extra: ["reasoning_effort": "none"])
            }
            return try await commandLine(prompt, jpeg: jpeg)
        case .openai:
            return try await chat("https://api.openai.com/v1", model: model, prompt, image)
        case .openAICompatible:
            return try await chat(baseURL.isEmpty ? "http://localhost:11434/v1" : baseURL, model: model, prompt, image)
        case .anthropic:
            let source = ["type": "base64", "media_type": "image/jpeg", "data": image]
            let answer = try await post("https://api.anthropic.com/v1/messages", ["x-api-key": key, "anthropic-version": "2023-06-01"], [
                "model": model, "max_tokens": 2048,
                "messages": [["role": "user", "content": [["type": "image", "source": source], ["type": "text", "text": prompt]]]],
            ])
            return (answer["content"] as? [[String: Any]] ?? []).compactMap { $0["text"] as? String }.joined()
        case .gemini:
            let answer = try await post("https://generativelanguage.googleapis.com/v1beta/models/\(model):generateContent", ["x-goog-api-key": key], [
                "contents": [["parts": [["text": prompt], ["inline_data": ["mime_type": "image/jpeg", "data": image]]]]],
                "generationConfig": ["responseMimeType": "application/json"],
            ])
            let content = (answer["candidates"] as? [[String: Any]])?.first?["content"] as? [String: Any]
            return (content?["parts"] as? [[String: Any]] ?? []).compactMap { $0["text"] as? String }.joined()
        }
    }

    private func chat(_ base: String, model: String, _ prompt: String, _ image: String, extra: [String: Any] = [:]) async throws -> String {
        let content: [[String: Any]] = [["type": "text", "text": prompt],
                                        ["type": "image_url", "image_url": ["url": "data:image/jpeg;base64,\(image)"]]]
        let body = extra.merging(["model": model, "messages": [["role": "user", "content": content]]]) { $1 }
        let trimmed = base.trimmingCharacters(in: CharacterSet(charactersIn: "/ \n"))
        let answer = try await post(trimmed + "/chat/completions", key.isEmpty ? [:] : ["Authorization": "Bearer \(key)"], body)
        let message = (answer["choices"] as? [[String: Any]])?.first?["message"] as? [String: Any]
        return message?["content"] as? String ?? ""
    }

    private func post(_ address: String, _ headers: [String: String], _ body: [String: Any]) async throws -> [String: Any] {
        guard let url = URL(string: address) else { throw ModelError("That server address isn't valid: \(address)") }
        var request = URLRequest(url: url, timeoutInterval: 120)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        headers.forEach { request.setValue($1, forHTTPHeaderField: $0) }
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        let (data, response) = try await URLSession.shared.data(for: request)
        let code = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard code == 200 else {
            throw ModelError("The model refused the request (\(code)). " + String(decoding: data.prefix(160), as: UTF8.self))
        }
        return try JSONSerialization.jsonObject(with: data) as? [String: Any] ?? [:]
    }

    private func commandLine(_ prompt: String, jpeg: Data) async throws -> String {
        let home = FileManager.default.homeDirectoryForCurrentUser
        // under the home folder, so the tools are allowed to read it; deleted as soon as they answer
        let folder = home.appendingPathComponent("Library/Caches/ScreenIntelligence", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let shot = folder.appendingPathComponent("\(UUID().uuidString).jpg")
        try jpeg.write(to: shot)
        defer { try? FileManager.default.removeItem(at: shot) }

        let tool = model.hasPrefix("gem") ? "agy" : model
        let places = [home.path + "/.local/bin", "/opt/homebrew/bin", "/usr/local/bin"].map { "\($0)/\(tool)" }
        guard let path = places.first(where: FileManager.default.isExecutableFile) else {
            throw ModelError("\(ModelProvider.label(for: model)) isn't set up on this Mac. Pick another model in Settings.")
        }
        // These tools are agents that can act by themselves (Gemini's wrote files when asked to). Here they only look
        // and answer: every action has to come back as a step, where the ask-first rules see it.
        let arguments = switch model {
        case "claude":
            ["-p", "First read the screenshot at \(shot.path).\n\n\(prompt)", "--tools", "Read", "--allowedTools", "Read",
             "--strict-mcp-config", "--safe-mode", "--no-session-persistence"]
        case "codex":
            ["exec", "--skip-git-repo-check", "--ephemeral", "--sandbox", "read-only", "--image=\(shot.path)", prompt]
        default:
            ["-p", "\(prompt)\n\nScreenshot: @\(shot.path)", "--model", model == "gemp" ? "gemini-4-neon-high" : "gemini-helium-medium",
             "--settings", #"{"permissions":{"deny":["command(*)","write_file(*)","mcp(*)","execute_url(*)","read_url(*)"]}}"#]
        }
        let result = try await ProcessRunner.run(path, arguments, timeout: 120)
        guard result.status == 0 else {
            throw ModelError("\(ModelProvider.label(for: model)) failed. " + String((result.error + result.output).prefix(200)))
        }
        return result.output
    }
}
