@testable import FreeAPS
import UIKit
import XCTest

/// Tests for the AI food analysis pipeline: the response schema sent to the providers (offline),
/// and real requests against each configured provider (integration, skipped without keys).
///
/// Integration setup, none of it committed:
/// Every setting below is read from the environment first, then from `NAME=value` lines in a
/// `.temp/ai-tokens.env` file at the repository root (gitignored):
/// - API keys: `IAPS_AI_TEST_CLAUDE_KEY`, `IAPS_AI_TEST_GEMINI_KEY`, `IAPS_AI_TEST_OPENAI_KEY`.
///   A provider without a key is skipped.
/// - Photo: `IAPS_AI_TEST_PHOTO` (path), default `.temp/ai-test-photo.jpg` at the repository root.
/// - Models: `IAPS_AI_TEST_MODELS` = `default` (each provider's default model, the default),
///   `all` (every non-legacy model), or a comma-separated list of serialized models such as
///   `gemini/gemini-3.8-flash,claude/claude-haiku-5-5`.
final class AIFoodAnalysisTests: XCTestCase {
    // MARK: - Response schema (offline)

    func testStrictSchemaRequiresEveryPropertyAndAllowsNullForOptionalOnes() throws {
        let schema = try jsonObject(
            AIResponseSchema(object: AIAnalysisResult.schemaVisual, languageInstruction: "in English")
                .jsonSchema(dialect: .strict)
        )

        let properties = try XCTUnwrap(schema["properties"] as? [String: Any])
        let required = try XCTUnwrap(schema["required"] as? [String])
        XCTAssertEqual(Set(required), Set(properties.keys), "strict mode lists every property as required")
        XCTAssertEqual(schema["additionalProperties"] as? Bool, false)

        let imageType = try XCTUnwrap(properties["image_type"] as? [String: Any])
        XCTAssertEqual(imageType["type"] as? String, "string", "a required enum is a plain string")
        XCTAssertEqual(imageType["enum"] as? [String], ImageAnalysisType.allCases.map(\.rawValue))

        let overall = try XCTUnwrap(properties["overall_description"] as? [String: Any])
        XCTAssertEqual(overall["type"] as? [String], ["string", "null"], "an optional property allows null")
        XCTAssertEqual(overall["description"] as? String, "describe what you see on the photo; in English")

        let items = try XCTUnwrap(properties["food_items"] as? [String: Any])
        XCTAssertEqual(items["type"] as? String, "array")
        let item = try XCTUnwrap(items["items"] as? [String: Any])
        let itemProperties = try XCTUnwrap(item["properties"] as? [String: Any])
        let itemRequired = try XCTUnwrap(item["required"] as? [String])
        XCTAssertEqual(Set(itemRequired), Set(itemProperties.keys))
        XCTAssertEqual(item["additionalProperties"] as? Bool, false)
        XCTAssertEqual((itemProperties["name"] as? [String: Any])?["type"] as? String, "string")
        XCTAssertEqual((itemProperties["carbs_per_100"] as? [String: Any])?["type"] as? [String], ["number", "null"])
        XCTAssertEqual((itemProperties["units"] as? [String: Any])?["enum"] as? [String], ["grams", "milliliters"])
        XCTAssertNotNil(itemProperties[MicroNutrient.allCases[0].codingKey], "micronutrients are part of the schema")
    }

    func testLenientSchemaListsOnlyRequiredProperties() throws {
        let schema = try jsonObject(
            AIResponseSchema(object: AIAnalysisResult.schemaText, languageInstruction: "in English")
                .jsonSchema(dialect: .lenient)
        )

        XCTAssertEqual(schema["required"] as? [String], ["food_items"])
        let properties = try XCTUnwrap(schema["properties"] as? [String: Any])
        XCTAssertNil(properties["image_type"], "text analysis has no image type")
        XCTAssertEqual((properties["overall_description"] as? [String: Any])?["type"] as? String, "string")

        let item = try XCTUnwrap((properties["food_items"] as? [String: Any])?["items"] as? [String: Any])
        XCTAssertEqual(Set(try XCTUnwrap(item["required"] as? [String])), ["name", "confidence", "units"])
        XCTAssertEqual(
            (try XCTUnwrap(item["properties"] as? [String: Any])["carbs_per_100"] as? [String: Any])?["type"] as? String,
            "number"
        )
    }

    func testSerializedSchemaKeepsDefinitionOrderAndSurvivesEncoding() throws {
        let schema = AIResponseSchema(object: AIAnalysisResult.schemaVisual, languageInstruction: "in English")
            .jsonSchema(dialect: .lenient)
        let text = schema.serialized()
        let positions = try ["\"image_type\"", "\"food_items\"", "\"overall_description\"", "\"brief_description\""]
            .map { try XCTUnwrap(text.range(of: $0)?.lowerBound) }
        XCTAssertEqual(positions, positions.sorted(), "properties must be serialized in definition order")
        XCTAssertTrue(text.contains("\"description\":\"describe what you see on the photo; in English\""))

        struct Body: Encodable {
            let model: String
            let schema: OrderedJSON
        }
        let ordered = OrderedJSON(schema)
        let data = try OrderedJSON.encode(Body(model: "m", schema: ordered), splicing: [ordered])
        let decoded = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        XCTAssertEqual(decoded["model"] as? String, "m")
        XCTAssertEqual((decoded["schema"] as? [String: Any])?["type"] as? String, "object", "the placeholder was replaced")
        XCTAssertFalse(String(decoding: data, as: UTF8.self).contains("ordered-json:"))
    }

    func testPromptExampleRendersFoodItemsAsArray() throws {
        let prompt = try AIPrompts.getAnalysisPrompt(.query("banana"), responseSchema: AIAnalysisResult.schemaText)
        XCTAssertTrue(prompt.text.contains("\"food_items\": [\n"), "the example object must show food_items as an array")
        XCTAssertFalse(prompt.text.contains("(language)"), "the language placeholder is substituted")
        XCTAssertFalse(prompt.responseSchema.languageInstruction.isEmpty)
    }

    func testCustomProviderSelectionsRoundTrip() {
        XCTAssertEqual(ImageSearchProvider.resolve(rawValue: "aiModel/custom"), .aiModel(.custom))
        XCTAssertEqual(AITextProvider.resolve(rawValue: "aiModel/custom"), .aiModel(.custom))
        XCTAssertTrue(ImageSearchProvider.allCases.contains(.aiModel(.custom)))
        XCTAssertTrue(AITextProvider.allCases.contains(.aiModel(.custom)))
    }

    func testCustomModelListURLDerivation() {
        let cases: [(String, String)] = [
            ("https://example.com/v1/chat/completions", "https://example.com/v1/models"),
            ("https://example.com/v1/responses", "https://example.com/v1/models"),
            ("https://example.com/v1/completions", "https://example.com/v1/models"),
            ("https://example.com/v1/messages", "https://example.com/v1/models"),
            ("https://example.com/v1/models", "https://example.com/v1/models"),
            ("https://example.com/v1", "https://example.com/v1/models"),
            ("https://example.com", "https://example.com/models"),
            ("http://localhost:8080/v1/chat/completions?trace=1", "http://localhost:8080/v1/models")
        ]
        for (endpoint, expected) in cases {
            let url = URL(string: endpoint).flatMap(CustomAIModelCatalog.modelsURL(for:))
            XCTAssertEqual(url?.absoluteString, expected, endpoint)
        }
    }

    func testCustomModelListParsing() {
        let openAI = "{\"object\":\"list\",\"data\":[{\"id\":\"zeta\"},{\"id\":\"alpha\"}]}"
        XCTAssertEqual(CustomAIModelCatalog.parse(Data(openAI.utf8)), ["alpha", "zeta"])

        let ollama = "{\"models\":[{\"name\":\"llama3.2-vision\"},{\"model\":\"qwen3-vl:32b\"}]}"
        XCTAssertEqual(CustomAIModelCatalog.parse(Data(ollama.utf8)), ["llama3.2-vision", "qwen3-vl:32b"])

        XCTAssertEqual(CustomAIModelCatalog.parse(Data("[\"m2\",\"m1\"]".utf8)), ["m1", "m2"])
        XCTAssertEqual(CustomAIModelCatalog.parse(Data("{\"data\":[]}".utf8)), [])
        XCTAssertEqual(CustomAIModelCatalog.parse(Data("not json".utf8)), [])
    }

    func testCustomModelIsSelectedPerAnalysisWithSharedFallback() throws {
        let suite = "AIFoodAnalysisTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }

        defaults.customAIModel = "shared/model"
        XCTAssertEqual(defaults.customModel(for: .image), "shared/model")
        XCTAssertEqual(defaults.customModel(for: .text), "shared/model")

        defaults.setCustomModel(" vision/model ", for: .image)
        defaults.setCustomModel("text/model", for: .text)
        XCTAssertEqual(defaults.customModel(for: .image), "vision/model")
        XCTAssertEqual(defaults.customModel(for: .text), "text/model")

        // Clearing one analysis falls back to the shared ID instead of leaving it unset.
        defaults.setCustomModel("   ", for: .image)
        XCTAssertEqual(defaults.customModel(for: .image), "shared/model")

        defaults.customAIModels = ["a", "b"]
        XCTAssertEqual(defaults.customAIModels, ["a", "b"])
    }

    func testCustomEndpointBaseURLIsCompleted() {
        func complete(_ string: String, _ format: CustomAIFormat) -> String? {
            URL(string: string).map { CustomAIProtocol.requestURL(for: $0, format: format).absoluteString }
        }
        // Base URLs pasted from a dashboard are completed with the format's path.
        XCTAssertEqual(complete("https://host/v1", .chatCompletions), "https://host/v1/chat/completions")
        XCTAssertEqual(complete("https://host/v1/", .chatCompletions), "https://host/v1/chat/completions")
        XCTAssertEqual(complete("https://host", .chatCompletions), "https://host/v1/chat/completions")
        XCTAssertEqual(complete("https://host/v1", .anthropic), "https://host/v1/messages")
        XCTAssertEqual(complete("https://host/v1", .responses), "https://host/v1/responses")
        // A complete endpoint, or an unrecognised path, is left alone.
        XCTAssertEqual(complete("https://host/v1/chat/completions", .chatCompletions), "https://host/v1/chat/completions")
        XCTAssertEqual(complete("https://host/v1/messages", .anthropic), "https://host/v1/messages")
        XCTAssertEqual(complete("https://host/custom/llm", .chatCompletions), "https://host/custom/llm")
    }

    func testCustomProviderReadsStreamedAndArrayContent() throws {
        let url = try XCTUnwrap(URL(string: "https://example.com/api"))
        let provider = CustomAIProtocol(url: url, model: "model", apiKey: "k", format: .chatCompletions)

        // Manifest streams chat.completion.chunk events even when stream: false is requested.
        let sse = #"""
        data: {"choices":[{"delta":{"role":"assistant"}}]}
        data: {"choices":[{"delta":{"content":"{\"food_items\":"}}]}
        data: {"choices":[{"delta":{"content":"[]}"}}]}
        data: [DONE]
        """#
        XCTAssertEqual(
            try provider.extractResponse(data: Data(sse.utf8), telemetryCallback: nil),
            "{\"food_items\":[]}"
        )

        // Some gateways return the content as an array of parts.
        let partsJSON =
            #"{"choices":[{"message":{"content":[{"type":"text","text":"{\"food_items\":[]}"}]},"finish_reason":"stop"}]}"#
        let parts = Data(partsJSON.utf8)
        XCTAssertEqual(try provider.extractResponse(data: parts, telemetryCallback: nil), "{\"food_items\":[]}")

        // A plain JSON body is unaffected.
        let plain = Data(#"{"choices":[{"message":{"content":"ok"},"finish_reason":"stop"}]}"#.utf8)
        XCTAssertEqual(try provider.extractResponse(data: plain, telemetryCallback: nil), "ok")
    }

    func testAnalysisJSONRecovery() throws {
        // Prose and a code fence around the object, camelCase keys.
        let chatty = """
        Sure, here is the analysis:
        ```json
        {"imageType":"food_photo","foodItems":[{"name":"Toast","confidence":"high","carbsPer100":50}],"briefDescription":"Toast"}
        ```
        Let me know if you need anything else.
        """
        let recovered = try AIJSONRecovery.decode(chatty, as: AIAnalysisResult.self)
        XCTAssertEqual(recovered.foodItems.first?.name, "Toast")
        XCTAssertEqual(recovered.foodItems.first?.carbsPer100, 50)
        XCTAssertEqual(recovered.briefDescription, "Toast")

        // Only the food array.
        let arrayOnly = "[{\"name\":\"Apple\",\"confidence\":\"high\",\"carbs_per_100\":14}]"
        XCTAssertEqual(try AIJSONRecovery.decode(arrayOnly, as: AIAnalysisResult.self).foodItems.first?.name, "Apple")

        // A reasoning object first, the real answer second.
        let twoObjects = "{\"note\":\"thinking\"}\n{\"food_items\":[{\"name\":\"Egg\",\"confidence\":\"high\"}]}"
        XCTAssertEqual(try AIJSONRecovery.decode(twoObjects, as: AIAnalysisResult.self).foodItems.first?.name, "Egg")

        // Braces inside strings must not confuse the scanner.
        let bracesInString = #"{"brief_description":"a {brace} in text","food_items":[{"name":"Soup","confidence":"low"}]}"#
        XCTAssertEqual(try AIJSONRecovery.decode(bracesInString, as: AIAnalysisResult.self).foodItems.count, 1)

        XCTAssertThrowsError(try AIJSONRecovery.decode("no json here", as: AIAnalysisResult.self))
        XCTAssertEqual(AIJSONRecovery.excerpt(from: "a\nb\n", limit: 3), "a b")
    }

    func testCustomEndpointValidation() {
        XCTAssertNotNil(CustomAIProtocol.validURL(" https://example.com/v1/messages ", apiKey: "key"))
        XCTAssertNotNil(CustomAIProtocol.validURL("http://localhost:8080/v1/chat/completions", apiKey: ""))
        XCTAssertNil(CustomAIProtocol.validURL("http://example.com/v1/messages", apiKey: "key"))
        XCTAssertNil(CustomAIProtocol.validURL("https://user:password@example.com", apiKey: "key"))
        XCTAssertNil(CustomAIProtocol.validURL("example.com/v1/messages", apiKey: ""))
    }

    func testCustomSettingsPersist() throws {
        let suite = "AIFoodAnalysisTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.customAIURL = "https://example.com/v1/messages"
        defaults.customAIModel = "vendor/model"
        defaults.customAPIKey = "key"
        defaults.customAIFormat = .anthropic
        let reloaded = try XCTUnwrap(UserDefaults(suiteName: suite))
        XCTAssertEqual(reloaded.customAIURL, "https://example.com/v1/messages")
        XCTAssertEqual(reloaded.customAIModel, "vendor/model")
        XCTAssertEqual(reloaded.customAPIKey, "key")
        XCTAssertEqual(reloaded.customAIFormat, .anthropic)
    }

    func testCustomRequestsAndResponsesForAllFormats() throws {
        let url = try XCTUnwrap(URL(string: "https://example.com/api"))
        for format in CustomAIFormat.allCases {
            let provider = CustomAIProtocol(url: url, model: "vendor/my-model", apiKey: "secret", format: format)
            let request = try provider.buildRequest(
                prompt: "food",
                images: ["image"],
                responseSchema: nil,
                telemetryCallback: nil
            )
            XCTAssertEqual(request.url, url)
            XCTAssertEqual(request.httpMethod, "POST")
            XCTAssertEqual(request.value(forHTTPHeaderField: "Content-Type"), "application/json")
            let body = try XCTUnwrap(JSONSerialization.jsonObject(with: XCTUnwrap(request.httpBody)) as? [String: Any])
            XCTAssertEqual(body["model"] as? String, "vendor/my-model")
            let key = format == .responses ? "input" : "messages"
            let messages = try XCTUnwrap(body[key] as? [[String: Any]])
            let content = try XCTUnwrap(messages.first?["content"] as? [[String: Any]])
            XCTAssertEqual(content.count, 2)

            let response: String
            switch format {
            case .chatCompletions:
                XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer secret")
                XCTAssertEqual(content[0]["type"] as? String, "text")
                XCTAssertEqual((content[1]["image_url"] as? [String: String])?["url"], "data:image/jpeg;base64,image")
                response = #"{"choices":[{"message":{"content":"answer"},"finish_reason":"stop"}]}"#
            case .responses:
                XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer secret")
                XCTAssertEqual(content[0]["type"] as? String, "input_text")
                XCTAssertEqual(content[1]["image_url"] as? String, "data:image/jpeg;base64,image")
                response = #"{"output_text":"answer"}"#
            case .anthropic:
                XCTAssertEqual(request.value(forHTTPHeaderField: "x-api-key"), "secret")
                XCTAssertEqual(request.value(forHTTPHeaderField: "anthropic-version"), "2023-06-01")
                XCTAssertEqual(body["max_tokens"] as? Int, 16000)
                XCTAssertEqual((content[1]["source"] as? [String: String])?["data"], "image")
                response = #"{"content":[{"type":"text","text":"answer"}],"stop_reason":"end_turn"}"#
            }
            XCTAssertEqual(try provider.extractResponse(data: Data(response.utf8), telemetryCallback: nil), "answer")
        }
    }

    func testCustomProviderRejectsTruncatedAndErrorResponses() throws {
        let url = try XCTUnwrap(URL(string: "https://example.com/api"))
        let provider = CustomAIProtocol(url: url, model: "model", apiKey: "", format: .chatCompletions)
        let request = try provider.buildRequest(prompt: "food", images: [], responseSchema: nil, telemetryCallback: nil)
        XCTAssertNil(request.value(forHTTPHeaderField: "Authorization"))
        let truncated = Data(#"{"choices":[{"message":{"content":"partial"},"finish_reason":"length"}]}"#.utf8)
        XCTAssertThrowsError(try provider.extractResponse(data: truncated, telemetryCallback: nil))

        // An HTML answer identifies itself as a web page and names the URL that was called.
        let html = Data("<!DOCTYPE html><html><head><title>Sign in</title></head></html>".utf8)
        XCTAssertThrowsError(try provider.extractResponse(data: html, telemetryCallback: nil)) { error in
            let message = (error as? LocalizedError)?.errorDescription ?? "\(error)"
            XCTAssertTrue(message.contains("web page"), message)
            XCTAssertTrue(message.contains("https://example.com/api"), message)
        }
        let error = Data(#"{"error":{"message":"invalid model"}}"#.utf8)
        let response = try XCTUnwrap(HTTPURLResponse(url: url, statusCode: 400, httpVersion: nil, headerFields: nil))
        XCTAssertThrowsError(
            try provider
                .handleErrorResponse(httpResponse: response, data: error, telemetryCallback: nil)
        ) { error in
            let message = (error as? LocalizedError)?.errorDescription ?? "\(error)"
            XCTAssertTrue(message.contains("invalid model"), message)
            XCTAssertTrue(message.contains("400"), message)
        }

        // A gateway failure names the URL, so a wrong endpoint URL is identifiable from the alert.
        let badGateway = try XCTUnwrap(HTTPURLResponse(url: url, statusCode: 502, httpVersion: nil, headerFields: nil))
        XCTAssertThrowsError(
            try provider.handleErrorResponse(
                httpResponse: badGateway,
                data: Data("<html>502</html>".utf8),
                telemetryCallback: nil
            )
        ) { error in
            let message = (error as? LocalizedError)?.errorDescription ?? "\(error)"
            XCTAssertTrue(message.contains("502"), message)
            XCTAssertTrue(message.contains("https://example.com/api"), message)
        }
    }

    // MARK: - Live providers (integration)

    func testPhotoAnalysisOnConfiguredProviders() async throws {
        let models = try modelsUnderTest()
        let photo = try samplePhoto()
        let base64 = try await ImageCompression.getImageBase64(for: photo, maxSize: 1024)
        let prompt = try AIPrompts.getAnalysisPrompt(.image(photo, nil), responseSchema: AIAnalysisResult.schemaVisual)

        for (model, apiKey) in models {
            await run(model) {
                try await AIAnalysisService.create(for: model, apiKey: apiKey)
                    .analyzeImage(prompt: prompt, images: [base64], telemetryCallback: nil)
            }
        }
    }

    func testTextAnalysisOnConfiguredProviders() async throws {
        let models = try modelsUnderTest()
        let prompt = try AIPrompts.getAnalysisPrompt(
            .query("one medium banana and three small pears"),
            responseSchema: AIAnalysisResult.schemaText
        )

        for (model, apiKey) in models {
            await run(model) {
                try await AIAnalysisService.create(for: model, apiKey: apiKey)
                    .analyzeText(prompt: prompt, telemetryCallback: nil)
            }
        }
    }

    /// Runs one analysis, records its outcome as an activity, and checks the result is usable.
    /// A failure on one model is reported without stopping the others.
    private func run(_ model: AIModel, _ analysis: () async throws -> FoodItemGroup) async {
        let started = Date()
        do {
            let group = try await analysis()
            let seconds = Date().timeIntervalSince(started)
            let names = group.foodItems.map(\.name).joined(separator: ", ")
            print("[\(model.rawValue)] \(String(format: "%.1f", seconds))s: \(group.foodItems.count) item(s): \(names)")

            XCTAssertFalse(group.foodItems.isEmpty, "[\(model.rawValue)] no food items")
            for item in group.foodItems {
                XCTAssertFalse(item.name.isEmpty, "[\(model.rawValue)] item without a name")
            }
            XCTAssertTrue(
                group.foodItems.contains { $0.nutrition.values[.carbs] != nil },
                "[\(model.rawValue)] no item carries carbohydrates"
            )
        } catch {
            XCTFail("[\(model.rawValue)] failed after \(String(format: "%.1f", Date().timeIntervalSince(started)))s: \(error)")
        }
    }

    // MARK: - Configuration

    private func modelsUnderTest() throws -> [(AIModel, String)] {
        let keys = try apiKeys()
        guard !keys.isEmpty else {
            throw XCTSkip("No AI API keys: set IAPS_AI_TEST_*_KEY or create .temp/ai-tokens.env")
        }

        let selection = setting("IAPS_AI_TEST_MODELS") ?? "default"
        let candidates: [AIModel] = switch selection {
        case "default": keys.keys.map { AIModel.defaultModel(for: $0) }
        case "all": AIModel.allCases.filter { !$0.isDeprecated }
        default: try selection.split(separator: ",").map {
                let raw = $0.trimmingCharacters(in: .whitespaces)
                return try XCTUnwrap(AIModel(rawValue: raw), "unknown model '\(raw)' in IAPS_AI_TEST_MODELS")
            }
        }

        let models = candidates.compactMap { model in keys[model.provider].map { (model, $0) } }
        guard !models.isEmpty else {
            throw XCTSkip("No API key for the selected models (\(selection))")
        }
        return models
    }

    private func apiKeys() throws -> [AIProvider: String] {
        var keys: [AIProvider: String] = [:]
        for (provider, name) in [
            (AIProvider.claude, "IAPS_AI_TEST_CLAUDE_KEY"),
            (AIProvider.gemini, "IAPS_AI_TEST_GEMINI_KEY"),
            (AIProvider.openAI, "IAPS_AI_TEST_OPENAI_KEY")
        ] {
            if let key = setting(name) {
                keys[provider] = key
            }
        }
        return keys
    }

    private func samplePhoto() throws -> UIImage {
        let path = setting("IAPS_AI_TEST_PHOTO")
            ?? repositoryRoot.appendingPathComponent(".temp/ai-test-photo.jpg").path
        guard let image = UIImage(contentsOfFile: path) else {
            throw XCTSkip("No sample photo at \(path): set IAPS_AI_TEST_PHOTO or add .temp/ai-test-photo.jpg")
        }
        return image
    }

    /// A test setting: the environment variable, or the same name in `.temp/ai-tokens.env`.
    private func setting(_ name: String) -> String? {
        let value = ProcessInfo.processInfo.environment[name] ?? envFileValues[name]
        let trimmed = value?.trimmingCharacters(in: .whitespaces)
        return trimmed?.isEmpty == false ? trimmed : nil
    }

    /// `NAME=value` lines from `.temp/ai-tokens.env`; blank lines and `#` comments are ignored,
    /// surrounding quotes are stripped.
    private lazy var envFileValues: [String: String] = {
        let envFile = repositoryRoot.appendingPathComponent(".temp/ai-tokens.env")
        guard let contents = try? String(contentsOf: envFile, encoding: .utf8) else { return [:] }
        var values: [String: String] = [:]
        for line in contents.split(whereSeparator: \.isNewline) {
            let parts = line.split(separator: "=", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }
            guard parts.count == 2, !parts[0].hasPrefix("#") else { continue }
            values[parts[0]] = parts[1].trimmingCharacters(in: CharacterSet(charactersIn: "\"'"))
        }
        return values
    }()

    /// FreeAPSTests/<this file> -> repository root.
    private var repositoryRoot: URL {
        URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
    }

    private func jsonObject(_ value: JSONValue) throws -> [String: Any] {
        let data = Data(value.serialized().utf8)
        return try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
    }
}

/// The meal body sent to the private food log: the numbers that later analysis reads back.
/// A portion that is a count of servings must not be written as grams, or a beer becomes 1 g.
final class FoodLogPayloadTests: XCTestCase {
    func testMassBasedFoodWritesGramsAndNoServings() throws {
        let food = FoodItemDetailed(
            name: "Oats",
            nutrition: .per100(values: [.carbs: 20, .protein: 5, .fat: 3], portionSize: 150),
            standardServing: "bowl",
            standardServingSize: 150,
            units: .grams,
            source: .aiPhoto
        )

        let item = try itemJSON(for: food)
        XCTAssertEqual(item["grams"] as? Double, 150)
        XCTAssertEqual(item["portion"] as? String, "150 g")
        XCTAssertFalse(item.keys.contains("servings"), "a per-100 food is not a count of servings")
        XCTAssertFalse(item.keys.contains("volume_ml"))
        XCTAssertEqual(item["carbs"] as? Double, 30)
        XCTAssertEqual(item["protein"] as? Double, 7.5)
    }

    func testServingCountAndServingSizeGiveRealGrams() throws {
        let food = FoodItemDetailed(
            name: "Tim Tam",
            nutrition: .perServing(values: [.carbs: 8, .protein: 1], servingsMultiplier: 2),
            standardServing: "biscuit",
            standardServingSize: 18,
            units: .grams,
            source: .aiPhoto
        )

        let item = try itemJSON(for: food)
        XCTAssertEqual(item["grams"] as? Double, 36, "two 18 g biscuits")
        XCTAssertEqual(item["servings"] as? Double, 2)
        XCTAssertEqual(item["portion"] as? String, "2 x biscuit")
        XCTAssertEqual(item["carbs"] as? Double, 16)
    }

    func testServingWithNoKnownSizeWritesNoGrams() throws {
        let food = FoodItemDetailed(
            name: "Glass of Beer",
            nutrition: .perServing(values: [.carbs: 15.3, .protein: 2.1], servingsMultiplier: 1),
            standardServing: "glass",
            units: .grams,
            source: .aiPhoto
        )

        let item = try itemJSON(for: food)
        XCTAssertFalse(item.keys.contains("grams"), "an unknown serving size must not become 1 g")
        XCTAssertEqual(item["servings"] as? Double, 1)
        XCTAssertEqual(item["portion"] as? String, "1 x glass")
        XCTAssertEqual(item["carbs"] as? Double, 15.3)
    }

    func testServingWithNoDescriptionStillRecordsTheCount() throws {
        let food = FoodItemDetailed(
            name: "Soup",
            nutrition: .perServing(values: [.carbs: 12], servingsMultiplier: 1),
            units: .grams,
            source: .aiPhoto
        )

        let item = try itemJSON(for: food)
        XCTAssertEqual(item["servings"] as? Double, 1)
        XCTAssertEqual(item["portion"] as? String, "1 serving")
    }

    func testVolumeBasedFoodWritesMillilitresNotGrams() throws {
        let food = FoodItemDetailed(
            name: "Milk",
            nutrition: .per100(values: [.carbs: 5], portionSize: 250),
            units: .milliliters,
            source: .aiPhoto
        )

        let item = try itemJSON(for: food)
        XCTAssertEqual(item["volume_ml"] as? Double, 250)
        XCTAssertFalse(item.keys.contains("grams"))
        XCTAssertEqual(item["portion"] as? String, "250 mL")
    }

    func testMealCarriesTheTimestampAndSource() throws {
        let food = FoodItemDetailed(
            name: "Apple",
            nutrition: .per100(values: [.carbs: 14], portionSize: 100),
            units: .grams,
            source: .aiPhoto
        )

        let data = try XCTUnwrap(FoodLogClient.payload(for: food, eatenAt: Date(timeIntervalSince1970: 0)))
        let root = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        XCTAssertEqual(root["source"] as? String, "iAPS")
        XCTAssertEqual(root["name"] as? String, "Apple")
        XCTAssertEqual(root["eaten_at"] as? String, "1970-01-01T00:00:00Z")
        XCTAssertEqual(root["kcal"] as? Double, 56, "14 g of carbohydrate is 56 kcal")
    }

    private func itemJSON(for food: FoodItemDetailed) throws -> [String: Any] {
        let data = try XCTUnwrap(FoodLogClient.payload(for: food, eatenAt: Date(timeIntervalSince1970: 0)))
        let root = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        let items = try XCTUnwrap(root["items"] as? [[String: Any]])
        return try XCTUnwrap(items.first)
    }
}
