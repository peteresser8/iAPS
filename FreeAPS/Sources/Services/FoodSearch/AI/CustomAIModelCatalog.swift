import Foundation

/// The analysis a custom-provider model is used for. Image analysis normally needs a vision
/// model while text analysis can run on a cheaper one, so the two are selected separately.
enum CustomAIModelScope {
    case image
    case text
}

/// Model discovery for the custom provider: any OpenAI- or Anthropic-compatible endpoint can be
/// asked which model IDs it serves, so the food-search pickers can offer them instead of forcing
/// a hand-typed ID.
///
/// `GET {endpoint}/models` is served by OpenAI, Anthropic, llama.cpp, Ollama, LM Studio, vLLM,
/// OpenRouter, LiteLLM and Manifest-style routers.
enum CustomAIModelCatalog {
    struct Credentials {
        let endpoint: URL
        let apiKey: String
        let format: CustomAIFormat
    }

    enum CatalogError: LocalizedError {
        case invalidEndpoint
        case httpStatus(Int, String?)
        case noModels

        var errorDescription: String? {
            switch self {
            case .invalidEndpoint:
                return NSLocalizedString(
                    "Enter a valid endpoint URL first. API keys require HTTPS.",
                    comment: "Error when the custom endpoint URL is missing or invalid"
                )
            case let .httpStatus(status, detail):
                let base = String(
                    format: NSLocalizedString(
                        "The endpoint answered HTTP %d when asked for its model list.",
                        comment: "Error when the custom endpoint model list request fails"
                    ),
                    status
                )
                guard let detail, !detail.isEmpty else { return base }
                return base + " " + detail
            case .noModels:
                return NSLocalizedString(
                    "The endpoint returned no model IDs. Type one in the Model ID field instead.",
                    comment: "Error when the custom endpoint model list is empty or unparseable"
                )
            }
        }
    }

    /// Model list URL for an endpoint that performs a single request. The operation segment is
    /// replaced, so `/v1/chat/completions`, `/v1/responses`, `/v1/completions` and `/v1/messages`
    /// all become `/v1/models`; anything else (a base URL, or one already ending in `/models`)
    /// simply has `models` appended.
    static func modelsURL(for endpoint: URL) -> URL? {
        guard var components = URLComponents(url: endpoint, resolvingAgainstBaseURL: false),
              components.scheme != nil, components.host != nil
        else { return nil }

        components.query = nil
        components.fragment = nil

        var parts = components.path.split(separator: "/").map(String.init)
        let operations: Set<String> = ["completions", "completion", "messages", "responses", "models"]
        if let last = parts.last, operations.contains(last) {
            parts.removeLast()
            if parts.last == "chat" {
                parts.removeLast()
            }
        }
        parts.append("models")
        components.path = "/" + parts.joined(separator: "/")
        return components.url
    }

    static func fetch(_ credentials: Credentials, session: URLSession = .shared) async throws -> [String] {
        guard let url = modelsURL(for: credentials.endpoint) else { throw CatalogError.invalidEndpoint }

        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.timeoutInterval = 20
        request.setValue("application/json", forHTTPHeaderField: "Accept")

        let key = credentials.apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        if !key.isEmpty {
            if credentials.format == .anthropic {
                request.setValue(key, forHTTPHeaderField: "x-api-key")
                request.setValue("2023-06-01", forHTTPHeaderField: "anthropic-version")
            } else {
                request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
            }
        }

        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw CatalogError.noModels }
        guard (200 ..< 300).contains(http.statusCode) else {
            throw CatalogError.httpStatus(http.statusCode, snippet(from: data))
        }

        let ids = parse(data)
        guard !ids.isEmpty else { throw CatalogError.noModels }
        return ids
    }

    /// Accepts the shapes seen in the wild: `{"data":[{"id":"…"}]}` (OpenAI, Anthropic),
    /// `{"models":[{"name":"…"}]}` (Ollama, LM Studio native), a bare array, and plain strings.
    /// A `{"models":[…],"object":"list"}` wrapper is also unwrapped.
    static func parse(_ data: Data) -> [String] {
        guard let json = try? JSONSerialization.jsonObject(with: data) else { return [] }

        let entries: [Any]
        switch json {
        case let array as [Any]:
            entries = array
        case let object as [String: Any]:
            entries = (object["data"] as? [Any]) ?? (object["models"] as? [Any]) ?? []
        default:
            return []
        }

        var ids = Set<String>()
        for entry in entries {
            if let id = string(from: entry) {
                ids.insert(id)
            }
        }
        return ids.sorted { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending }
    }

    private static func string(from entry: Any) -> String? {
        if let value = entry as? String {
            let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.isEmpty ? nil : trimmed
        }
        guard let object = entry as? [String: Any] else { return nil }
        for key in ["id", "model", "name"] {
            if let value = object[key] as? String {
                let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
                if !trimmed.isEmpty { return trimmed }
            }
        }
        return nil
    }

    /// The endpoint's own explanation for a rejection, trimmed so it fits in a settings row.
    private static func snippet(from data: Data) -> String? {
        guard let text = String(data: data, encoding: .utf8) else { return nil }
        let cleaned = text
            .replacingOccurrences(of: "\n", with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty else { return nil }
        return String(cleaned.prefix(160))
    }
}
