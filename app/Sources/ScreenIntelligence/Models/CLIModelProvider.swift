import Foundation

/// Uses already-signed-in CLIs on this Mac (Claude Pro, Google AI Pro via gem/gemp, Codex, or local Ollama)
/// so Zac does not need to paste separate API keys.
struct CLIModelProvider: VisionModelProvider {
    func plan(prompt: String, screenshotPNG: Data, config: ModelConfiguration) async throws -> [String] {
        let model = config.model.trimmingCharacters(in: .whitespacesAndNewlines)

        // Local Ollama vision routes cleanly over localhost HTTP with zero shell overhead
        if model.hasPrefix("ollama:") {
            let ollamaModel = String(model.dropFirst("ollama:".count))
            let ollamaConfig = ModelConfiguration(
                provider: .openAICompatible,
                model: ollamaModel.isEmpty ? "qwen3.5:4b" : ollamaModel,
                baseURL: "http://localhost:11434/v1",
                apiKey: "",
                maxSteps: config.maxSteps
            )
            return try await OpenAICompatibleProvider().plan(
                prompt: prompt,
                screenshotPNG: screenshotPNG,
                config: ollamaConfig
            )
        }

        // Write screenshot inside ~/Library/Caches/ScreenIntelligence (within $HOME so gem/agy/claude can read it)
        let cacheDir = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Caches/ScreenIntelligence", isDirectory: true)
        try FileManager.default.createDirectory(at: cacheDir, withIntermediateDirectories: true)
        let tempURL = cacheDir.appendingPathComponent("si-screen-\(UUID().uuidString).jpg")
        try screenshotPNG.write(to: tempURL, options: .atomic)
        defer { try? FileManager.default.removeItem(at: tempURL) }

        let home = FileManager.default.homeDirectoryForCurrentUser.path
        let executable: String
        let args: [String]

        switch model {
        case "gem", "gemp":
            let path = "\(home)/.local/bin/\(model)"
            guard FileManager.default.isExecutableFile(atPath: path) else {
                throw ModelProviderError.cliNotFound(model)
            }
            executable = path
            args = ["\(prompt)\n\nScreenshot file: @\(tempURL.path)"]

        case "codex":
            let candidates = ["/opt/homebrew/bin/codex", "/usr/local/bin/codex", "\(home)/.local/bin/codex"]
            guard let path = candidates.first(where: { FileManager.default.isExecutableFile(atPath: $0) }) else {
                throw ModelProviderError.cliNotFound("codex")
            }
            executable = path
            args = ["exec", "--image", tempURL.path, prompt]

        default: // "claude"
            let candidates = ["\(home)/.local/bin/claude", "/opt/homebrew/bin/claude", "/usr/local/bin/claude"]
            guard let path = candidates.first(where: { FileManager.default.isExecutableFile(atPath: $0) }) else {
                throw ModelProviderError.cliNotFound("claude")
            }
            executable = path
            let claudePrompt = "Read the screenshot at \(tempURL.path) first using the Read tool, then respond ONLY with the JSON plan.\n\n\(prompt)"
            args = ["-p", claudePrompt, "--allowedTools", "Read"]
        }

        let result = try await ProcessRunner.run(executable, args)
        guard result.status == 0 else {
            throw ModelProviderError.cliFailed(result.error.isEmpty ? result.output : result.error)
        }
        return try PlanParser.extractSteps(from: result.output, maxSteps: config.maxSteps)
    }
}
