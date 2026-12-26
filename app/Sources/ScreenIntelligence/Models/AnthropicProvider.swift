import Foundation

struct AnthropicProvider: VisionModelProvider {
    func plan(prompt: String, screenshotPNG: Data, config: ModelConfiguration) async throws -> [String] {
        guard !config.apiKey.isEmpty else {
            throw ModelProviderError.missingAPIKey(config.provider.displayName)
        }

        let base = config.baseURL.trimmingCharacters(in: .whitespacesAndNewlines).trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        let endpointString = base.hasSuffix("/messages") ? base : "\(base)/messages"
        guard let url = URL(string: endpointString) else {
            throw ModelProviderError.invalidURL(endpointString)
        }

        let b64 = screenshotPNG.base64EncodedString()
        let body: [String: Any] = [
            "model": config.model,
            "max_tokens": 1024,
            "temperature": 0.2,
            "messages": [
                [
                    "role": "user",
                    "content": [
                        [
                            "type": "image",
                            "source": [
                                "type": "base64",
                                "media_type": "image/jpeg",
                                "data": b64
                            ]
                        ],
                        [
                            "type": "text",
                            "text": prompt
                        ]
                    ]
                ]
            ]
        ]

        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.timeoutInterval = 90
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue(config.apiKey, forHTTPHeaderField: "x-api-key")
        request.setValue("2023-06-01", forHTTPHeaderField: "anthropic-version")
        request.httpBody = try JSONSerialization.data(withJSONObject: body)

        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw ModelProviderError.emptyResponse
        }
        guard (200...299).contains(http.statusCode) else {
            let text = String(data: data, encoding: .utf8) ?? ""
            throw ModelProviderError.httpError(http.statusCode, text)
        }

        struct AnthropicResponse: Decodable {
            struct Block: Decodable {
                let type: String
                let text: String?
            }
            let content: [Block]
        }

        let decoded = try JSONDecoder().decode(AnthropicResponse.self, from: data)
        let text = decoded.content.compactMap { $0.text }.joined(separator: "\n")
        return try PlanParser.extractSteps(from: text, maxSteps: config.maxSteps)
    }
}
