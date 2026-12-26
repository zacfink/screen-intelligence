import Foundation

struct GeminiProvider: VisionModelProvider {
    func plan(prompt: String, screenshotPNG: Data, config: ModelConfiguration) async throws -> [String] {
        guard !config.apiKey.isEmpty else {
            throw ModelProviderError.missingAPIKey(config.provider.displayName)
        }

        let base = config.baseURL.trimmingCharacters(in: .whitespacesAndNewlines).trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        let encodedModel = config.model.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? config.model
        let encodedKey = config.apiKey.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? config.apiKey
        let endpointString = "\(base)/models/\(encodedModel):generateContent?key=\(encodedKey)"
        guard let url = URL(string: endpointString) else {
            throw ModelProviderError.invalidURL(endpointString)
        }

        let b64 = screenshotPNG.base64EncodedString()
        let body: [String: Any] = [
            "contents": [
                [
                    "parts": [
                        ["text": prompt],
                        [
                            "inline_data": [
                                "mime_type": "image/jpeg",
                                "data": b64
                            ]
                        ]
                    ]
                ]
            ],
            "generationConfig": [
                "temperature": 0.2,
                "responseMimeType": "application/json"
            ]
        ]

        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.timeoutInterval = 90
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONSerialization.data(withJSONObject: body)

        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw ModelProviderError.emptyResponse
        }
        guard (200...299).contains(http.statusCode) else {
            let text = String(data: data, encoding: .utf8) ?? ""
            throw ModelProviderError.httpError(http.statusCode, text)
        }

        struct GeminiResponse: Decodable {
            struct Candidate: Decodable {
                struct Content: Decodable {
                    struct Part: Decodable {
                        let text: String?
                    }
                    let parts: [Part]
                }
                let content: Content
            }
            let candidates: [Candidate]?
        }

        let decoded = try JSONDecoder().decode(GeminiResponse.self, from: data)
        let text = decoded.candidates?.first?.content.parts.compactMap { $0.text }.joined(separator: "\n") ?? ""
        return try PlanParser.extractSteps(from: text, maxSteps: config.maxSteps)
    }
}
