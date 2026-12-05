import Foundation
import LoopKit

extension UserDefaults {
    enum AIKey: String {
        case claudeAPIKey = "com.loopkit.Loop.claudeAPIKey"
        case openAIAPIKey = "com.loopkit.Loop.openAIAPIKey"
        case googleGeminiAPIKey = "com.loopkit.Loop.googleGeminiAPIKey"
        case customAPIKey = "com.loopkit.Loop.customAIAPIKey"
        case customAIURL = "com.loopkit.Loop.customAIURL"
        case customAIModel = "com.loopkit.Loop.customAIModel"
        case customAIModelImage = "com.loopkit.Loop.customAIModelImage"
        case customAIModelText = "com.loopkit.Loop.customAIModelText"
        case customAIModels = "com.loopkit.Loop.customAIModels"
        case foodLogEnabled = "com.loopkit.Loop.foodLogEnabled"
        case foodLogURL = "com.loopkit.Loop.foodLogURL"
        case foodLogToken = "com.loopkit.Loop.foodLogToken"
        case customAIFormat = "com.loopkit.Loop.customAIFormat"
        case usdaAPIKey = "com.loopkit.Loop.usdaAPIKey"
        case textSearchProvider = "com.loopkit.Loop.textSearchProvider"
        case barcodeSearchProvider = "com.loopkit.Loop.barcodeSearchProvider"
        case aiImageProvider = "com.loopkit.Loop.aiImageProvider"
        case aiTextProvider = "com.loopkit.Loop.aiTextProvider"
        case preferredLanguage = "com.loopkit.Loop.AIPreferredLanguage"
        case preferredRegion = "com.loopkit.Loop.AIPreferredRegion"
        case nutritionAuthority = "com.loopkit.Loop.AINutritionAuthority"
        case sendSmallerImages = "com.loopkit.Loop.AISendSmallerImages"
        case aiTextSearchByDefault = "com.loopkit.Loop.AITextSearchByDefault"
        case aiAddImageCommentByDefault = "com.loopkit.Loop.AIAddImageCommentByDefault"
        case aiSavePhotosToLibrary = "com.loopkit.Loop.AISavePhotosToLibrary"
        case aiProgressAnimation = "com.loopkit.Loop.AIProgressAnimation"
    }

    var claudeAPIKey: String {
        get {
            string(forKey: AIKey.claudeAPIKey.rawValue) ?? ""
        }
        set {
            set(newValue, forKey: AIKey.claudeAPIKey.rawValue)
        }
    }

    var openAIAPIKey: String {
        get {
            string(forKey: AIKey.openAIAPIKey.rawValue) ?? ""
        }
        set {
            set(newValue, forKey: AIKey.openAIAPIKey.rawValue)
        }
    }

    var googleGeminiAPIKey: String {
        get {
            string(forKey: AIKey.googleGeminiAPIKey.rawValue) ?? ""
        }
        set {
            set(newValue, forKey: AIKey.googleGeminiAPIKey.rawValue)
        }
    }

    var usdaAPIKey: String {
        get {
            string(forKey: AIKey.usdaAPIKey.rawValue) ?? ""
        }

        set {
            set(newValue, forKey: AIKey.usdaAPIKey.rawValue)
        }
    }

    var customAPIKey: String {
        get { string(forKey: AIKey.customAPIKey.rawValue) ?? "" }
        set { set(newValue, forKey: AIKey.customAPIKey.rawValue) }
    }

    var customAIURL: String {
        get { string(forKey: AIKey.customAIURL.rawValue) ?? "" }
        set { set(newValue, forKey: AIKey.customAIURL.rawValue) }
    }

    var customAIModel: String {
        get { string(forKey: AIKey.customAIModel.rawValue) ?? "" }
        set { set(newValue, forKey: AIKey.customAIModel.rawValue) }
    }

    /// Model the custom provider uses for image analysis. Empty falls back to `customAIModel`.
    var customAIModelImage: String {
        get { string(forKey: AIKey.customAIModelImage.rawValue) ?? "" }
        set { set(newValue, forKey: AIKey.customAIModelImage.rawValue) }
    }

    /// Model the custom provider uses for text analysis. Empty falls back to `customAIModel`.
    var customAIModelText: String {
        get { string(forKey: AIKey.customAIModelText.rawValue) ?? "" }
        set { set(newValue, forKey: AIKey.customAIModelText.rawValue) }
    }

    /// Model IDs last discovered from the custom endpoint, kept so the pickers stay populated
    /// without a network request every time settings open.
    var customAIModels: [String] {
        get { stringArray(forKey: AIKey.customAIModels.rawValue) ?? [] }
        set { set(newValue, forKey: AIKey.customAIModels.rawValue) }
    }

    /// The custom-provider model for one analysis, falling back to the shared `customAIModel`
    /// field (the only field before per-analysis selection existed).
    func customModel(for scope: CustomAIModelScope) -> String {
        let scoped: String = switch scope {
        case .image: customAIModelImage
        case .text: customAIModelText
        }
        let trimmed = scoped.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty { return trimmed }
        return customAIModel.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    func setCustomModel(_ model: String, for scope: CustomAIModelScope) {
        let trimmed = model.trimmingCharacters(in: .whitespacesAndNewlines)
        switch scope {
        case .image: customAIModelImage = trimmed
        case .text: customAIModelText = trimmed
        }
    }

    var customAIFormat: CustomAIFormat {
        get { CustomAIFormat(rawValue: string(forKey: AIKey.customAIFormat.rawValue) ?? "") ?? .chatCompletions }
        set { set(newValue.rawValue, forKey: AIKey.customAIFormat.rawValue) }
    }

    /// Private food log: keeps calories and macros that Nightscout cannot store.
    var foodLogEnabled: Bool {
        get { bool(forKey: AIKey.foodLogEnabled.rawValue) }
        set { set(newValue, forKey: AIKey.foodLogEnabled.rawValue) }
    }

    var foodLogURL: String {
        get { string(forKey: AIKey.foodLogURL.rawValue) ?? "" }
        set { set(newValue, forKey: AIKey.foodLogURL.rawValue) }
    }

    var foodLogToken: String {
        get { string(forKey: AIKey.foodLogToken.rawValue) ?? "" }
        set { set(newValue, forKey: AIKey.foodLogToken.rawValue) }
    }

    var textSearchProvider: TextSearchProvider {
        get {
            if let str = string(forKey: AIKey.textSearchProvider.rawValue) {
                return TextSearchProvider(rawValue: str) ?? .defaultProvider
            } else {
                return .defaultProvider
            }
        }
        set {
            set(newValue.rawValue, forKey: AIKey.textSearchProvider.rawValue)
        }
    }

    var barcodeSearchProvider: BarcodeSearchProvider {
        get {
            if let str = string(forKey: AIKey.barcodeSearchProvider.rawValue) {
                return BarcodeSearchProvider(rawValue: str) ?? .defaultProvider
            } else {
                return .defaultProvider
            }
        }
        set {
            set(newValue.rawValue, forKey: AIKey.barcodeSearchProvider.rawValue)
        }
    }

    var aiImageProvider: ImageSearchProvider {
        get {
            if let str = string(forKey: AIKey.aiImageProvider.rawValue) {
                return ImageSearchProvider.resolve(rawValue: str)
            } else {
                return .defaultProvider
            }
        }
        set {
            set(newValue.rawValue, forKey: AIKey.aiImageProvider.rawValue)
        }
    }

    var aiTextProvider: AITextProvider {
        get {
            if let str = string(forKey: AIKey.aiTextProvider.rawValue) {
                return AITextProvider.resolve(rawValue: str)
            } else {
                return .defaultProvider
            }
        }
        set {
            set(newValue.rawValue, forKey: AIKey.aiTextProvider.rawValue)
        }
    }

    var userPreferredLanguageForAI: String? {
        get {
            string(forKey: AIKey.preferredLanguage.rawValue)
        }
        set {
            set(newValue, forKey: AIKey.preferredLanguage.rawValue)
        }
    }

    var userPreferredRegionForAI: String? {
        get {
            string(forKey: AIKey.preferredRegion.rawValue)
        }
        set {
            set(newValue, forKey: AIKey.preferredRegion.rawValue)
        }
    }

    var shouldSendSmallerImagesToAI: Bool {
        get {
            bool(forKey: AIKey.sendSmallerImages.rawValue)
        }
        set {
            set(newValue, forKey: AIKey.sendSmallerImages.rawValue)
        }
    }

    var aiTextSearchByDefault: Bool {
        get {
            bool(forKey: AIKey.aiTextSearchByDefault.rawValue)
        }
        set {
            set(newValue, forKey: AIKey.aiTextSearchByDefault.rawValue)
        }
    }

    var aiAddImageCommentByDefault: Bool {
        get {
            bool(forKey: AIKey.aiAddImageCommentByDefault.rawValue)
        }
        set {
            set(newValue, forKey: AIKey.aiAddImageCommentByDefault.rawValue)
        }
    }

    var aiSavePhotosToLibrary: Bool {
        get {
            bool(forKey: AIKey.aiSavePhotosToLibrary.rawValue)
        }
        set {
            set(newValue, forKey: AIKey.aiSavePhotosToLibrary.rawValue)
        }
    }

    var aiProgressAnimation: Bool {
        get {
            bool(forKey: AIKey.aiProgressAnimation.rawValue)
        }
        set {
            set(newValue, forKey: AIKey.aiProgressAnimation.rawValue)
        }
    }

    var userPreferredNutritionAuthorityForAI: NutritionAuthority {
        get {
            if let str = string(forKey: AIKey.nutritionAuthority.rawValue) {
                return NutritionAuthority(rawValue: str) ?? .localDefault
            } else {
                return .localDefault
            }
        }
        set {
            set(newValue.rawValue, forKey: AIKey.nutritionAuthority.rawValue)
        }
    }
}
