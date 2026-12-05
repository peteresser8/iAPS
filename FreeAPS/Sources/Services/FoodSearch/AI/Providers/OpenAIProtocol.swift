import Foundation

enum CustomAIFormat: String, CaseIterable {
    case chatCompletions
    case responses
    case anthropic

    var description: String {
        switch self {
        case .chatCompletions: "OpenAI Chat Completions"
        case .responses: "OpenAI Responses"
        case .anthropic: "Anthropic Messages"
        }
    }
}

struct CustomAIProtocol: AIProviderProtocol {
    let url: URL
    let model: String
    let apiKey: String
    let format: CustomAIFormat

    var timeoutsConfig: ModelTimeoutsConfig {
        ModelTimeoutsConfig(requestTimeoutInterval: 120, timeoutIntervalForRequest: 150, timeoutIntervalForResource: 180)
    }

    /// The endpoint to call. A configured base URL — a bare host, or `/v1` as dashboards usually
    /// show it — is completed with the format's path. Pasting the base URL is the mistake that
    /// otherwise POSTs outside the API and receives a Cloudflare Access sign-in page.
    var requestURL: URL {
        Self.requestURL(for: url, format: format)
    }

    static func requestURL(for url: URL, format: CustomAIFormat) -> URL {
        guard var components = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return url }
        let endpoint: [String] = switch format {
        case .chatCompletions: ["chat", "completions"]
        case .responses: ["responses"]
        case .anthropic: ["messages"]
        }
        var parts = components.path.split(separator: "/").map(String.init)
        let knownEndpoints: Set<String> = ["completions", "responses", "messages"]
        if let last = parts.last, knownEndpoints.contains(last) { return url }
        if parts.isEmpty {
            parts = ["v1"] + endpoint
        } else if let last = parts.last, last.range(of: "^v[0-9]+$", options: .regularExpression) != nil {
            parts += endpoint
        } else {
            return url
        }
        components.path = "/" + parts.joined(separator: "/")
        return components.url ?? url
    }

    var numberOfRetries: Int { 1 }

    private static let jsonOnlyInstruction =
        "Reply with the JSON object only. No prose, no markdown, no code fences: the first character must be { and the last }."

    static func validURL(_ value: String, apiKey: String) -> URL? {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let components = URLComponents(string: trimmed),
              let scheme = components.scheme?.lowercased(),
              scheme == "https" || (scheme == "http" && apiKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty),
              let host = components.host, !host.isEmpty,
              components.user == nil, components.password == nil, components.fragment == nil,
              let url = components.url
        else { return nil }
        return url
    }

    func buildRequest(
        prompt: String,
        images: [String],
        responseSchema _: AIResponseSchema?,
        telemetryCallback _: ((String) -> Void)?
    ) throws -> URLRequest {
        var request = URLRequest(url: requestURL)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        if !apiKey.isEmpty {
            if format == .anthropic {
                request.setValue(apiKey, forHTTPHeaderField: "x-api-key")
            } else {
                request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
            }
        }
        if format == .anthropic {
            request.setValue("2023-06-01", forHTTPHeaderField: "anthropic-version")
        }

        var content: [[String: Any]]
        var body: [String: Any] = ["model": model]
        // Nothing on this path enforces the response schema, so ask for the bare object.
        let prompt = prompt + "\n\n" + Self.jsonOnlyInstruction
        // Routers (Manifest's `auto`, for one) stream even when this is false, so the response
        // path reassembles server-sent events as well.
        body["stream"] = false
        switch format {
        case .chatCompletions:
            content = [["type": "text", "text": prompt]]
            content += images.map { ["type": "image_url", "image_url": ["url": "data:image/jpeg;base64,\($0)"]] }
            body["messages"] = [["role": "user", "content": content]]
        case .responses:
            content = [["type": "input_text", "text": prompt]]
            content += images.map { ["type": "input_image", "image_url": "data:image/jpeg;base64,\($0)"] }
            body["input"] = [["role": "user", "content": content]]
        case .anthropic:
            content = [["type": "text", "text": prompt]]
            content += images.map {
                ["type": "image", "source": ["type": "base64", "media_type": "image/jpeg", "data": $0]]
            }
            body["messages"] = [["role": "user", "content": content]]
            body["max_tokens"] = 16000
        }
        do {
            request.httpBody = try JSONSerialization.data(withJSONObject: body)
        } catch {
            throw AIFoodAnalysisError.requestCreationFailed
        }
        return request
    }

    func handleErrorResponse(
        httpResponse: HTTPURLResponse,
        data: Data,
        telemetryCallback _: ((String) -> Void)?
    ) throws {
        guard (200 ..< 300).contains(httpResponse.statusCode) else {
            if httpResponse.statusCode == 429 {
                throw AIFoodAnalysisError.rateLimitExceeded(provider: "Custom Provider")
            }
            // Routers (Manifest, OpenRouter, LiteLLM) explain themselves in error.message.
            if let payload = try? JSONDecoder().decode(CustomErrorResponse.self, from: data),
               let message = payload.error?.message, !message.isEmpty
            {
                throw AIFoodAnalysisError.customError(
                    String(
                        format: NSLocalizedString(
                            "The custom provider rejected the request (HTTP %d from %@): %@",
                            comment: "Error when the custom endpoint answers with an error and a message"
                        ),
                        httpResponse.statusCode,
                        requestURL.absoluteString,
                        message
                    )
                )
            }

            let text = String(decoding: data, as: UTF8.self)
                .replacingOccurrences(of: "\n", with: " ")
                .trimmingCharacters(in: .whitespacesAndNewlines)

            // 502/503/504 with no JSON body is a proxy or tunnel failing, not the app making a
            // malformed request, and the URL is what identifies which hop failed.
            if [502, 503, 504].contains(httpResponse.statusCode) {
                throw AIFoodAnalysisError.customError(
                    String(
                        format: NSLocalizedString(
                            "The gateway answered HTTP %d for %@: the provider behind it did not respond. Check that this URL is the API endpoint and that the host is up.",
                            comment: "Error when a gateway in front of the custom endpoint fails"
                        ),
                        httpResponse.statusCode,
                        requestURL.absoluteString
                    )
                )
            }

            throw AIFoodAnalysisError.customError(
                String(
                    format: NSLocalizedString(
                        "The custom provider answered HTTP %d from %@: “%@”",
                        comment: "Error when the custom endpoint answers with an unexpected status"
                    ),
                    httpResponse.statusCode,
                    requestURL.absoluteString,
                    text
                        .isEmpty ? NSLocalizedString("(empty body)", comment: "Shown when a response body is empty") :
                        String(text.prefix(160))
                )
            )
        }
    }

    func extractResponse(data: Data, telemetryCallback: ((String) -> Void)?) throws -> String {
        switch format {
        case .responses:
            return try OpenAIProtocol(model: .defaultModel, apiKey: apiKey)
                .extractResponse(data: data, telemetryCallback: telemetryCallback)
        case .anthropic:
            return try ClaudeProtocol(model: .defaultModel, apiKey: apiKey)
                .extractResponse(data: data, telemetryCallback: telemetryCallback)
        case .chatCompletions:
            if let streamed = Self.assembleStreamedContent(from: data) {
                guard !streamed.isEmpty else {
                    throw AIFoodAnalysisError.customError(
                        unreadable("the event stream carried no text", data: data)
                    )
                }
                return streamed
            }
            let response: CustomChatResponse
            do {
                response = try JSONDecoder().decode(CustomChatResponse.self, from: data)
            } catch {
                // Some gateways send the content as an array of parts instead of a string.
                if let text = Self.messageText(from: data), !text.isEmpty {
                    return text
                }
                debug(.service, "Failed to decode custom provider response: \(error)")
                throw AIFoodAnalysisError.customError(
                    unreadable("the answer was not a chat completion", data: data)
                )
            }
            guard let choice = response.choices.first else {
                throw AIFoodAnalysisError.customError(unreadable("the answer held no choices", data: data))
            }
            if choice.finish_reason == "length" {
                throw AIFoodAnalysisError.customError("The custom provider response was cut off. Please try again.")
            }
            guard let content = choice.message.content, !content.isEmpty else {
                throw AIFoodAnalysisError.customError(unreadable("the answer held no text", data: data))
            }
            return content
        }
    }

    /// The user-readable reason plus the beginning of what actually arrived, so an unexpected
    /// answer shape (a stream where a completion was expected, an empty body, a sign-in page)
    /// identifies itself instead of saying "failed to parse".
    private func unreadable(_ reason: String, data: Data) -> String {
        let text = String(decoding: data, as: UTF8.self)
            .replacingOccurrences(of: "\n", with: " ")
            .replacingOccurrences(of: "\r", with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)

        let lowered = text.lowercased()
        if lowered.contains("<html") || lowered.contains("<!doctype") {
            return String(
                format: NSLocalizedString(
                    "The endpoint answered with a web page, not the API (POST %@). Use the full API path, for example https://your-host/v1/chat/completions. A Cloudflare Access sign-in page here means the URL is outside the API route.",
                    comment: "Error when the custom endpoint returns an HTML page instead of JSON"
                ),
                requestURL.absoluteString
            )
        }

        return String(
            format: NSLocalizedString(
                "The custom provider's answer could not be read (%@). POST %@ returned: “%@”",
                comment: "Error when a custom provider answer has an unexpected shape"
            ),
            reason,
            requestURL.absoluteString,
            text.isEmpty
                ? NSLocalizedString("(empty answer)", comment: "Shown when an AI answer is empty")
                : String(text.prefix(160))
        )
    }

    /// Text of a `chat.completion.chunk` stream, or nil when `data` is not a server-sent event
    /// stream. Gateways such as Manifest can stream even when `stream: false` was requested.
    static func assembleStreamedContent(from data: Data) -> String? {
        let body = String(decoding: data, as: UTF8.self)
        guard body.contains("data:") || body.contains("event:") else { return nil }

        var text = ""
        var sawEvent = false
        for line in body.split(separator: "\n", omittingEmptySubsequences: false) {
            let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
            guard trimmed.hasPrefix("data:") else { continue }
            sawEvent = true
            let payload = String(trimmed.dropFirst("data:".count)).trimmingCharacters(in: .whitespacesAndNewlines)
            guard payload != "[DONE]", !payload.isEmpty,
                  let chunkData = payload.data(using: .utf8),
                  let json = try? JSONSerialization.jsonObject(with: chunkData) as? [String: Any],
                  let choices = json["choices"] as? [[String: Any]]
            else { continue }
            for choice in choices {
                if let delta = choice["delta"] as? [String: Any] {
                    text += Self.plainText(delta["content"]) ?? ""
                }
                if let message = choice["message"] as? [String: Any] {
                    text += Self.plainText(message["content"]) ?? ""
                }
            }
        }
        guard sawEvent else { return nil }
        return text
    }

    /// `choices[0].message.content` from any response shape, including content as an array of
    /// parts.
    private static func messageText(from data: Data) -> String? {
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let choices = json["choices"] as? [[String: Any]],
              let message = choices.first?["message"] as? [String: Any]
        else { return nil }
        return plainText(message["content"])
    }

    private static func plainText(_ value: Any?) -> String? {
        if let text = value as? String { return text }
        if let parts = value as? [[String: Any]] {
            let texts = parts.compactMap { $0["text"] as? String }
            return texts.isEmpty ? nil : texts.joined()
        }
        return nil
    }
}

private struct CustomErrorResponse: Decodable {
    struct APIError: Decodable { let message: String? }
    let error: APIError?
}

private struct CustomChatResponse: Decodable {
    struct Choice: Decodable {
        struct Message: Decodable { let content: String? }
        let message: Message
        let finish_reason: String?
    }

    let choices: [Choice]
}

struct OpenAIProtocol: AIProviderProtocol {
    private let apiURL = URL(string: "https://api.openai.com/v1/responses")!

    let model: OpenAIModel
    let apiKey: String

    var timeoutsConfig: ModelTimeoutsConfig { model.timeoutsConfig }

    var numberOfRetries: Int { 1 }

    func buildRequest(
        prompt: String,
        images: [String],
        responseSchema: AIResponseSchema?,
        telemetryCallback _: ((String) -> Void)?
    ) throws -> URLRequest {
        var request = URLRequest(url: apiURL)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")

        let textPart = OpenAIResponsesContent.input_text(text: prompt)
        let imageParts = images.map {
            OpenAIResponsesContent.input_image(imageURL: "data:image/jpeg;base64,\($0)")
        }

        let inputMessages: [OpenAIResponsesMessage] = [
            OpenAIResponsesMessage(role: "user", content: [textPart] + imageParts)
        ]

        // Structured Outputs (json_schema, strict) is enforced on every model the app offers;
        // JSON mode remains the fallback when no schema is supplied.
        var textOptions: OpenAIResponsesTextOptions?
        var stream: Bool?
        let schema = responseSchema.map { OrderedJSON($0.jsonSchema(dialect: .strict)) }
        if let schema {
            textOptions = OpenAIResponsesTextOptions(format: .init(
                type: "json_schema",
                name: "food_analysis",
                strict: true,
                schema: schema
            ))
        } else if model.isReasoningModel {
            textOptions = OpenAIResponsesTextOptions(format: .init(type: "json_object", name: nil, strict: nil, schema: nil))
        }
        if model.isReasoningModel {
            stream = false
        }

        let body = OpenAIResponsesRequest(
            model: model,
            input: inputMessages,
            // Reasoning tokens count against this limit, so leave headroom above the JSON answer.
            max_output_tokens: 16000,
            temperature: model.temperature,
            text: textOptions,
            stream: stream,
            reasoning: model.reasoningEffort.map { OpenAIReasoningOptions(effort: $0) }
        )

        do {
            request.httpBody = try OrderedJSON.encode(body, splicing: [schema])
        } catch {
            throw AIFoodAnalysisError.requestCreationFailed
        }

        return request
    }

    func handleErrorResponse(
        httpResponse: HTTPURLResponse,
        data: Data,
        telemetryCallback _: ((String) -> Void)?
    ) throws {
        if httpResponse.statusCode != 200 {
            if let apiError = try? JSONDecoder().decode(OpenAIErrorResponse.self, from: data) {
                let message = apiError.error.message ?? "Unknown error"
                let code = apiError.error.code ?? apiError.error.type ?? ""
                debug(.service, "OpenAI API error \(httpResponse.statusCode): \(message) [code: \(code)]")

                switch code {
                case "insufficient_quota":
                    throw AIFoodAnalysisError.creditsExhausted(provider: "OpenAI")
                case "rate_limit_exceeded":
                    throw AIFoodAnalysisError.rateLimitExceeded(provider: "OpenAI")
                case "invalid_api_key":
                    throw AIFoodAnalysisError.customError("Invalid OpenAI API key. Please check your configuration.")
                case "model_not_found":
                    throw AIFoodAnalysisError.customError("Model not found.")
                default:
                    if message.localizedCaseInsensitiveContains("quota") {
                        throw AIFoodAnalysisError.creditsExhausted(provider: "OpenAI")
                    } else if message.localizedCaseInsensitiveContains("rate limit") {
                        throw AIFoodAnalysisError.rateLimitExceeded(provider: "OpenAI")
                    } else if message.localizedCaseInsensitiveContains("invalid"),
                              message.localizedCaseInsensitiveContains("key")
                    {
                        throw AIFoodAnalysisError.customError("Invalid OpenAI API key. Please check your configuration.")
                    } else if message.localizedCaseInsensitiveContains("model"),
                              message.localizedCaseInsensitiveContains("not found")
                    {
                        throw AIFoodAnalysisError.customError("Model not found.")
                    }
                }
            } else {
                debug(.service, "OpenAI API error \(httpResponse.statusCode) (response body not decodable as error JSON)")
            }

            if httpResponse.statusCode == 429 {
                throw AIFoodAnalysisError.rateLimitExceeded(provider: "OpenAI")
            } else if httpResponse.statusCode == 402 {
                throw AIFoodAnalysisError.creditsExhausted(provider: "OpenAI")
            } else if httpResponse.statusCode == 403 {
                throw AIFoodAnalysisError.quotaExceeded(provider: "OpenAI")
            }

            throw AIFoodAnalysisError.apiError(httpResponse.statusCode)
        }
    }

    func extractResponse(
        data: Data,
        telemetryCallback _: ((String) -> Void)?
    ) throws -> String {
        let responsesPayload: OpenAIResponsesResponse
        do {
            responsesPayload = try JSONDecoder().decode(OpenAIResponsesResponse.self, from: data)
        } catch {
            debug(.service, "Failed to decode OpenAI response: \(error): \(String(decoding: data, as: UTF8.self))")
            throw AIFoodAnalysisError.responseParsingFailed
        }

        if responsesPayload.status == "incomplete" {
            let reason = responsesPayload.incomplete_details?.reason ?? "unknown"
            let reasoningTokens = responsesPayload.usage?.output_tokens_details?.reasoning_tokens ?? -1
            debug(
                .service,
                "OpenAI response is incomplete (reason: \(reason), output tokens: \(responsesPayload.usage?.output_tokens ?? -1), of which reasoning: \(reasoningTokens)); the JSON is likely cut off"
            )
            if reason == "max_output_tokens" {
                throw AIFoodAnalysisError
                    .customError("The OpenAI response was cut off before the analysis was complete. Please try again.")
            }
        }

        guard let content = extractContent(from: responsesPayload), !content.isEmpty else {
            debug(
                .service,
                "Could not extract text content from OpenAI response payload: \(String(decoding: data, as: UTF8.self))"
            )
            throw AIFoodAnalysisError.responseParsingFailed
        }

        return content
    }

    // Unified content extraction for /responses
    // Priority order:
    // 1) output_text (string)
    // 2) output (array of segments with type/text)
    // 3) content (array) with items that may contain text or nested message content
    private func extractContent(from payload: OpenAIResponsesResponse) -> String? {
        if let outputText = payload.output_text, !outputText.isEmpty {
            return outputText
        }

        if let output = payload.output, !output.isEmpty {
            var parts: [String] = []
            for message in output {
                if let items = message.content {
                    for item in items {
                        if let t = item.text, item.type == nil || item.type == "output_text" {
                            parts.append(t)
                        }
                    }
                }
            }
            if !parts.isEmpty { return parts.joined(separator: "\n") }
        }

        if let contentArr = payload.content, !contentArr.isEmpty {
            let parts = contentArr.compactMap { $0.text ?? $0.message?.content }
            if !parts.isEmpty { return parts.joined(separator: "\n") }
        }

        return nil
    }
}

// Request
private struct OpenAIResponsesRequest: Encodable {
    let model: OpenAIModel
    let input: [OpenAIResponsesMessage]
    let max_output_tokens: Int
    let temperature: Double?
    let text: OpenAIResponsesTextOptions?
    let stream: Bool?
    let reasoning: OpenAIReasoningOptions?
}

private struct OpenAIReasoningOptions: Encodable {
    let effort: String
}

private struct OpenAIResponsesTextOptions: Encodable {
    struct Format: Encodable {
        let type: String
        let name: String?
        let strict: Bool?
        let schema: OrderedJSON?
    }

    let format: Format
}

private struct OpenAIResponsesMessage: Encodable {
    let role: String
    let content: [OpenAIResponsesContent]
}

private enum OpenAIResponsesContent: Encodable {
    case input_text(text: String)
    case input_image(imageURL: String)

    enum CodingKeys: String, CodingKey { case type, text, image_url }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        switch self {
        case let .input_text(text):
            try container.encode("input_text", forKey: .type)
            try container.encode(text, forKey: .text)
        case let .input_image(imageURL):
            try container.encode("input_image", forKey: .type)
            try container.encode(imageURL, forKey: .image_url)
        }
    }
}

// Response
private struct OpenAIResponsesResponse: Decodable {
    let output_text: String?
    let output: [OpenAIResponsesMessageOutput]?
    let content: [OpenAIResponsesContentItem]?
    let status: String?
    let incomplete_details: OpenAIIncompleteDetails?
    let usage: OpenAIResponsesUsage?
}

private struct OpenAIIncompleteDetails: Decodable {
    let reason: String?
}

private struct OpenAIResponsesUsage: Decodable {
    struct OutputTokensDetails: Decodable { let reasoning_tokens: Int? }
    let input_tokens: Int?
    let output_tokens: Int?
    let output_tokens_details: OutputTokensDetails?
}

private struct OpenAIResponsesMessageOutput: Decodable {
    let id: String?
    let type: String?
    let status: String?
    let role: String?
    let content: [OpenAIResponsesOutputContent]?
}

private struct OpenAIResponsesOutputContent: Decodable {
    let type: String?
    let text: String?
}

private struct OpenAIResponsesContentItem: Decodable {
    let type: String?
    let text: String?
    let message: OpenAIResponsesMessagePayload?
}

private struct OpenAIResponsesMessagePayload: Decodable {
    let content: String?
}

// Error Response
private struct OpenAIErrorResponse: Decodable {
    struct APIError: Decodable {
        let message: String?
        let type: String?
        let param: String?
        let code: String?
    }

    let error: APIError
}
