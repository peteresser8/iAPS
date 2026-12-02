import Foundation

protocol AnalysisServiceBase {}

protocol ImageAnalysisService: Sendable, AnalysisServiceBase {
    func analyzeImage(
        prompt: String,
        images: [String],
        telemetryCallback: (@Sendable(String) -> Void)?
    ) async throws -> FoodItemGroup
}

protocol TextAnalysisService: Sendable, AnalysisServiceBase {
    func analyzeText(
        prompt: String,
        telemetryCallback: (@Sendable(String) -> Void)?
    ) async throws -> FoodItemGroup
}

protocol BarcodeAnalysisService: Sendable, AnalysisServiceBase {
    func analyzeBarcode(
        barcode: String,
        telemetryCallback: (@Sendable(String) -> Void)?
    ) async throws -> FoodItemGroup
}

struct AIAnalysisService {
    private let proto: AIProviderProtocol
    private let client: AIProviderClient
    /// The custom provider is the only one whose answer is not constrained by the vendor's
    /// structured-output mode, so its answers need the extra tolerance and a clearer error.
    private let isCustomProvider: Bool

    init(_ proto: AIProviderProtocol) {
        self.proto = proto
        client = AIProviderClient(proto: proto)
        isCustomProvider = proto is CustomAIProtocol
    }

    static func create(for aiModel: AIModel, apiKey: String, customModel: String? = nil) throws -> AIAnalysisService {
        let proto: AIProviderProtocol
        switch aiModel {
        case let .openAI(model): proto = OpenAIProtocol(model: model, apiKey: apiKey)
        case let .gemini(model): proto = GeminiProtocol(model: model, apiKey: apiKey)
        case let .claude(model): proto = ClaudeProtocol(model: model, apiKey: apiKey)
        case .custom:
            let defaults = UserDefaults.standard
            let model = (customModel ?? defaults.customAIModel).trimmingCharacters(in: .whitespacesAndNewlines)
            guard let url = CustomAIProtocol.validURL(defaults.customAIURL, apiKey: apiKey),
                  !model.isEmpty
            else {
                throw AIFoodAnalysisError.customError(
                    "Enter a valid custom endpoint URL and model ID. API keys require HTTPS."
                )
            }
            proto = CustomAIProtocol(
                url: url,
                model: model,
                apiKey: apiKey.trimmingCharacters(in: .whitespacesAndNewlines),
                format: defaults.customAIFormat
            )
        }
        return AIAnalysisService(proto)
    }
}

extension AIAnalysisService: ImageAnalysisService {
    func analyzeImage(
        prompt: String,
        images: [String],
        telemetryCallback: (@Sendable(String) -> Void)?
    ) async throws -> FoodItemGroup {
        try await analyzeImage(prompt: prompt, responseSchema: nil, images: images, telemetryCallback: telemetryCallback)
    }

    /// Analysis with the answer constrained to the prompt's response schema.
    func analyzeImage(
        prompt: AIAnalysisPrompt,
        images: [String],
        telemetryCallback: (@Sendable(String) -> Void)?
    ) async throws -> FoodItemGroup {
        try await analyzeImage(
            prompt: prompt.text,
            responseSchema: prompt.responseSchema,
            images: images,
            telemetryCallback: telemetryCallback
        )
    }

    private func analyzeImage(
        prompt: String,
        responseSchema: AIResponseSchema?,
        images: [String],
        telemetryCallback: (@Sendable(String) -> Void)?
    ) async throws -> FoodItemGroup {
        let response = try await client.executeQuery(
            prompt: prompt,
            images: images,
            responseSchema: responseSchema,
            telemetryCallback: telemetryCallback
        )

        let result = try decodeAnalysis(response)
        let source: FoodItemSource = switch result.imageType {
        case .foodPhoto: .aiPhoto
        case .menuPhoto: .aiMenu
        case .recipePhoto: .aiRecipe
        case nil: .aiPhoto
        }
        return AIAnalysisResult.createFoodItemGroup(
            result: result,
            source: source
        )
    }
}

extension AIAnalysisService: TextAnalysisService {
    func analyzeText(
        prompt: String,
        telemetryCallback: (@Sendable(String) -> Void)?
    ) async throws -> FoodItemGroup {
        try await analyzeText(prompt: prompt, responseSchema: nil, telemetryCallback: telemetryCallback)
    }

    /// Analysis with the answer constrained to the prompt's response schema.
    func analyzeText(
        prompt: AIAnalysisPrompt,
        telemetryCallback: (@Sendable(String) -> Void)?
    ) async throws -> FoodItemGroup {
        try await analyzeText(prompt: prompt.text, responseSchema: prompt.responseSchema, telemetryCallback: telemetryCallback)
    }

    private func analyzeText(
        prompt: String,
        responseSchema: AIResponseSchema?,
        telemetryCallback: (@Sendable(String) -> Void)?
    ) async throws -> FoodItemGroup {
        let response = try await client.executeQuery(
            prompt: prompt,
            images: [],
            responseSchema: responseSchema,
            telemetryCallback: telemetryCallback
        )

        let result = try decodeAnalysis(response)
        return AIAnalysisResult.createFoodItemGroup(
            result: result,
            source: .aiText
        )
    }
}

extension AnalysisServiceBase {
    func decode<T: Decodable>(
        _ content: String,
        as type: T.Type
    ) throws -> T {
        try AIJSONRecovery.decode(content, as: type)
    }
}

extension AIAnalysisService {
    /// Parse the model's answer. For the custom provider — the one whose JSON the API does not
    /// enforce — an unreadable answer is reported with its opening text, so the cause (prose,
    /// different keys, truncation) is visible instead of a bare "failed to parse".
    private func decodeAnalysis(_ content: String) throws -> AIAnalysisResult {
        do {
            return try decode(content, as: AIAnalysisResult.self)
        } catch {
            guard isCustomProvider else { throw error }
            throw AIFoodAnalysisError.customError(
                String(
                    format: NSLocalizedString(
                        "The custom provider's answer could not be read as the expected JSON. It started with: “%@”",
                        comment: "Error showing the beginning of an unreadable custom AI answer"
                    ),
                    AIJSONRecovery.excerpt(from: content)
                )
            )
        }
    }
}

/// Recovery for AI answers that are not the bare JSON object the prompt asked for. A model without
/// schema enforcement may wrap the object in prose or fences, camelCase the keys, emit several
/// objects in a row, or return only the food array.
enum AIJSONRecovery {
    static func decode<T: Decodable>(_ content: String, as type: T.Type) throws -> T {
        let decoder = JSONDecoder()
        var lastError: Error?

        for candidate in candidates(from: content) {
            guard let data = candidate.data(using: .utf8) else { continue }
            do {
                return try decoder.decode(type, from: data)
            } catch {
                lastError = error
            }
        }

        debug(
            .service,
            "Failed to decode AI response JSON (\(type)): \(String(describing: lastError)): \(String(content.prefix(600)))"
        )
        throw AIFoodAnalysisError.responseParsingFailed
    }

    /// The beginning of the answer, single-lined and shortened, for an error message.
    static func excerpt(from content: String, limit: Int = 160) -> String {
        let collapsed = content
            .replacingOccurrences(of: "\n", with: " ")
            .replacingOccurrences(of: "\r", with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !collapsed.isEmpty else {
            return NSLocalizedString("(empty answer)", comment: "Shown when an AI answer is empty")
        }
        return String(collapsed.prefix(limit))
    }

    /// JSON texts worth trying, most likely first: the first `{`-to-last-`}` cut, then every
    /// balanced object, then the same texts with camelCase keys rewritten to snake_case, and
    /// finally a bare array wrapped as the `food_items` object the decoder expects.
    static func candidates(from content: String) -> [String] {
        let cleaned = stripFences(content)
        var candidates: [String] = []

        func add(_ text: String?) {
            guard let text, !text.isEmpty, !candidates.contains(text) else { return }
            candidates.append(text)
        }

        add(outermostObject(in: cleaned))
        for object in balancedObjects(in: cleaned) {
            add(object)
        }
        add(cleaned)

        for base in candidates {
            add(normalizedKeys(base))
        }
        for base in candidates {
            let trimmed = base.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.hasPrefix("["), trimmed.hasSuffix("]") {
                add("{\"food_items\":\(trimmed)}")
            }
        }

        return candidates.map(fixingTrailingCommas)
    }

    // MARK: - Text cleanup

    private static func stripFences(_ content: String) -> String {
        content
            .replacingOccurrences(of: "```json", with: "")
            .replacingOccurrences(of: "```JSON", with: "")
            .replacingOccurrences(of: "```", with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// From the first `{` to the last `}`. The historical behaviour: right when the answer holds a
    /// single object, wrong when the model says something after it or emits two objects.
    private static func outermostObject(in text: String) -> String? {
        guard let start = text.firstIndex(of: "{"),
              let end = text.lastIndex(of: "}"),
              start < end
        else { return nil }
        return String(text[start ... end])
    }

    /// Every complete `{…}` block, ignoring braces inside strings.
    static func balancedObjects(in text: String) -> [String] {
        var objects: [String] = []
        var depth = 0
        var start: String.Index?
        var inString = false
        var escaped = false

        for index in text.indices {
            let character = text[index]
            if inString {
                if escaped {
                    escaped = false
                } else if character == "\\" {
                    escaped = true
                } else if character == "\"" {
                    inString = false
                }
                continue
            }

            switch character {
            case "\"":
                inString = true
            case "{":
                if depth == 0 { start = index }
                depth += 1
            case "}":
                guard depth > 0 else { continue }
                depth -= 1
                if depth == 0, let start {
                    objects.append(String(text[start ... index]))
                }
            default:
                continue
            }
        }
        return objects
    }

    /// Models that were not given a schema sometimes camelCase the properties.
    private static let keyRenames: [(String, String)] = [
        ("\"foodItems\"", "\"food_items\""),
        ("\"imageType\"", "\"image_type\""),
        ("\"briefDescription\"", "\"brief_description\""),
        ("\"overallDescription\"", "\"overall_description\""),
        ("\"diabetesConsiderations\"", "\"diabetes_considerations\""),
        ("\"standardName\"", "\"standard_name\""),
        ("\"portionEstimateSize\"", "\"portion_estimate_size\""),
        ("\"standardServing\"", "\"standard_serving\""),
        ("\"standardServingSize\"", "\"standard_serving_size\""),
        ("\"preparationMethod\"", "\"preparation_method\""),
        ("\"visualCues\"", "\"visual_cues\""),
        ("\"glycemicIndex\"", "\"glycemic_index\""),
        ("\"caloriesPer100\"", "\"calories_per_100\""),
        ("\"carbsPer100\"", "\"carbs_per_100\""),
        ("\"fatPer100\"", "\"fat_per_100\""),
        ("\"fiberPer100\"", "\"fiber_per_100\""),
        ("\"proteinPer100\"", "\"protein_per_100\""),
        ("\"sugarsPer100\"", "\"sugars_per_100\""),
        ("\"assessmentNotes\"", "\"assessment_notes\""),
        ("\"items\"", "\"food_items\""),
        ("\"foods\"", "\"food_items\"")
    ]

    private static func normalizedKeys(_ text: String) -> String {
        keyRenames.reduce(text) { result, rename in
            result.replacingOccurrences(of: rename.0, with: rename.1)
        }
    }

    private static func fixingTrailingCommas(_ text: String) -> String {
        // The old implementation searched for the literal `,\\s*}` (a regex, never matched), so
        // trailing commas were never actually removed. Walk the text instead, leaving strings alone.
        var out = ""
        out.reserveCapacity(text.count)
        var inString = false
        var escaped = false
        var index = text.startIndex

        while index < text.endIndex {
            let character = text[index]

            if inString {
                out.append(character)
                if escaped {
                    escaped = false
                } else if character == "\\" {
                    escaped = true
                } else if character == "\"" {
                    inString = false
                }
                index = text.index(after: index)
                continue
            }

            if character == "\"" {
                inString = true
                out.append(character)
                index = text.index(after: index)
                continue
            }

            if character == "," {
                var lookahead = text.index(after: index)
                while lookahead < text.endIndex, text[lookahead].isWhitespace {
                    lookahead = text.index(after: lookahead)
                }
                if lookahead < text.endIndex, ["}", "]"].contains(text[lookahead]) {
                    index = text.index(after: index)
                    continue
                }
            }

            out.append(character)
            index = text.index(after: index)
        }
        return out
    }
}
