import Foundation

struct OpenAICompatibleProvider: VisionModelProvider {
    func plan(prompt: String, screenshotPNG: Data, config: ModelConfiguration) async throws -> [String] {
        let base = config.baseURL.trimmingCharacters(in: .whitespacesAndNewlines).trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        let endpointString = base.hasSuffix("/chat/completions") ? base : "\(base)/chat/completions"
        guard let url = URL(string: endpointString) else {
            throw ModelProviderError.invalidURL(endpointString)
        }

        let isLocal = endpointString.contains("localhost") || endpointString.contains("127.0.0.1")
        if !isLocal && config.apiKey.isEmpty {
            throw ModelProviderError.missingAPIKey(config.provider.displayName)
        }

        let b64 = screenshotPNG.base64EncodedString()
        let body: [String: Any] = [
            "model": config.model,
            "temperature": 0.2,
            "messages": [
                [
                    "role": "user",
                    "content": [
                        ["type": "text", "text": prompt],
                        [
                            "type": "image_url",
                            "image_url": ["url": "data:image/jpeg;base64,\(b64)"]
                        ]
                    ]
                ]
            ]
        ]

        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.timeoutInterval = 90
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        if !config.apiKey.isEmpty {
            request.setValue("Bearer \(config.apiKey)", forHTTPHeaderField: "Authorization")
        }
        request.httpBody = try JSONSerialization.data(withJSONObject: body)

        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw ModelProviderError.emptyResponse
        }
        guard (200...299).contains(http.statusCode) else {
            let text = String(data: data, encoding: .utf8) ?? ""
            throw ModelProviderError.httpError(http.statusCode, text)
        }

        struct ChatResponse: Decodable {
            struct Choice: Decodable {
                struct Message: Decodable {
                    let content: String?
                }
                let message: Message
            }
            let choices: [Choice]
        }

        let decoded = try JSONDecoder().decode(ChatResponse.self, from: data)
        guard let content = decoded.choices.first?.message.content else {
            throw ModelProviderError.emptyResponse
        }
        return try PlanParser.extractSteps(from: content, maxSteps: config.maxSteps)
    }
}
