import Foundation
import Photos
import SlideButton
import SwiftUI

struct FoodSearchSettingsView: View {
    @ObservedObject private var aiService = ConfigurableFoodAnalysisService.shared
    @Environment(\.dismiss) private var dismiss

    @ObservedObject var state: AddCarbs.StateModel

    @State private var claudeKey: String = ""
    @State private var openAIKey: String = ""
    @State private var googleGeminiKey: String = ""
    @State private var customKey: String = ""
    @State private var customURL: String = ""
    @State private var customModel: String = ""
    @State private var customModelImage: String = ""
    @State private var customModelText: String = ""
    @State private var customModels: [String] = []
    @State private var isLoadingCustomModels: Bool = false
    @State private var customModelsStatus: String = ""
    @State private var customFormat: CustomAIFormat = .chatCompletions
    @State private var foodLogEnabled: Bool = false
    @State private var foodLogURL: String = ""
    @State private var foodLogToken: String = ""
    @State private var showFoodLogToken: Bool = false
    @State private var usdaKey: String = ""

    @State private var photoLibraryAuthStatus: PHAuthorizationStatus = .notDetermined

    // API Key visibility toggles - start with keys hidden (secure)
    @State private var showClaudeKey: Bool = false
    @State private var showOpenAIKey: Bool = false
    @State private var showGoogleGeminiKey: Bool = false
    @State private var showCustomKey: Bool = false
    @State private var showUSDAKey: Bool = false

    @State private var imageSearchProvider: ImageSearchProvider = .defaultProvider
    @State private var aiTextProvider: AITextProvider = .defaultProvider
    @State private var textSearchProvider: TextSearchProvider = .defaultProvider
    @State private var barcodeSearchProvider: BarcodeSearchProvider = .defaultProvider
    @State private var preferredNutritionAuthority: NutritionAuthority = .localDefault

    @State private var aiTextSearchByDefault: Bool = false
    @State private var aiAddImageCommentByDefault: Bool = false
    @State private var sendSmallerImages: Bool = false
    @State private var aiSavePhotosToLibrary: Bool = false
    @State private var aiProgressAnimation: Bool = false

    @State private var preferredLanguage: String = ""
    @State private var preferredRegion: String = ""

    @State private var languageOptionsState: [(code: String, name: String)] = []
    @State private var regionOptionsState: [(code: String, name: String)] = []

    @State private var showingStatistics = false

    private func systemLanguageCode() -> String {
        if let first = Locale.preferredLanguages.first {
            let loc = Locale(identifier: first)
            if let lang = loc.language.languageCode?.identifier {
                return lang
            }
        }
        if let lang = Locale.current.language.languageCode?.identifier {
            return lang
        }
        return "en"
    }

    private func systemRegionCode() -> String {
        if let region = Locale.current.region?.identifier {
            return region
        } else if let regionCode = (Locale.current as NSLocale).object(forKey: .countryCode) as? String {
            return regionCode
        }
        return "US"
    }

    private func buildLanguageOptions() {
        let codes = Set(Locale.LanguageCode.isoLanguageCodes.map(\.identifier))
        let locale = Locale.current
        let items: [(String, String)] = codes.compactMap { code -> (String, String)? in
            let id = Locale.identifier(fromComponents: [NSLocale.Key.languageCode.rawValue: code])
            let display = locale.localizedString(forLanguageCode: code) ?? Locale(identifier: id)
                .localizedString(forLanguageCode: code) ?? code
            return (code, display)
        }
        .sorted { $0.1.localizedCaseInsensitiveCompare($1.1) == .orderedAscending }
        languageOptionsState = items
    }

    private func buildRegionOptions() {
        let codes = Set(Locale.Region.isoRegions.map(\.identifier))
        let locale = Locale.current
        let items: [(String, String)] = codes.compactMap { code -> (String, String)? in
            let display = locale.localizedString(forRegionCode: code) ?? code
            return (code, display)
        }
        .sorted { $0.1.localizedCaseInsensitiveCompare($1.1) == .orderedAscending }
        regionOptionsState = items
    }

    private func displayName(for code: String, in options: [(code: String, name: String)]) -> String {
        options.first(where: { $0.code == code })?.name ?? code
    }

    var body: some View {
        NavigationStack {
            Form {
                Section(
                    header: Text("Food Search Provider Configuration"),
                ) {
                    if state.ai {
                        Section(header: Text("Medical Disclaimer")) {
                            Text(
                                "AI nutritional estimates are approximations only. Always consult with your healthcare provider for medical decisions. Verify nutritional information whenever possible. Use at your own risk."
                            )
                            .font(.caption)
                            .foregroundColor(.red)
                        }

                        VStack(alignment: .leading, spacing: 6) {
                            Text("Provider for AI Image Analysis")
                                .font(.title3)

                            Picker("", selection: $imageSearchProvider) {
                                ForEach(ImageSearchProvider.pickerCases(current: imageSearchProvider), id: \.self) { provider in
                                    HStack(spacing: 12) {
                                        Text(provider.providerName)
                                            .font(.caption)
                                        if let modelName = provider.modelName {
                                            Text(modelName)
                                                .font(.subheadline)
                                                .padding(.horizontal, 6)
                                                .padding(.vertical, 2)
                                                .background(Color.orange.opacity(0.15))
                                                .cornerRadius(4)
                                        }

                                        Spacer()

                                        if let deprecation = provider.deprecation {
                                            AIModelDeprecationBadge(deprecation: deprecation)
                                        }

                                        if let fast = provider.fast, fast {
                                            Text("Fast")
                                                .font(.caption2)
                                                .padding(.horizontal, 6)
                                                .padding(.vertical, 2)
                                                .background(Color.green.opacity(0.15))
                                                .cornerRadius(4)
                                        }
                                    }
                                    .tag(provider)
                                }
                            }
                            .pickerStyle(.navigationLink)

                            if let deprecation = imageSearchProvider.deprecation {
                                AIModelDeprecationNotice(providerName: imageSearchProvider.providerName, deprecation: deprecation)
                            }

                            if imageSearchProvider.isCustomProvider {
                                CustomModelSelectionRow(
                                    title: "Custom Model for Images",
                                    hint: "Image analysis needs a model that accepts images (vision).",
                                    selection: $customModelImage,
                                    fallback: customModel,
                                    options: customModels,
                                    isLoading: isLoadingCustomModels,
                                    status: customModelsStatus,
                                    reload: loadCustomModels
                                )
                            }
                        }
                        .padding(.vertical, 4)

                        VStack(alignment: .leading, spacing: 6) {
                            Text("Provider for AI Text Analysis")
                                .font(.title3)

                            Picker("", selection: $aiTextProvider) {
                                ForEach(AITextProvider.pickerCases(current: aiTextProvider), id: \.self) { provider in
                                    HStack(spacing: 12) {
                                        Text(provider.providerName)
                                            .font(.caption)
                                        if let modelName = provider.modelName {
                                            Text(modelName)
                                                .font(.subheadline)
                                                .padding(.horizontal, 6)
                                                .padding(.vertical, 2)
                                                .background(Color.orange.opacity(0.15))
                                                .cornerRadius(4)
                                        }

                                        Spacer()

                                        if let deprecation = provider.deprecation {
                                            AIModelDeprecationBadge(deprecation: deprecation)
                                        }

                                        if let fast = provider.fast, fast {
                                            Text("Fast")
                                                .font(.caption2)
                                                .padding(.horizontal, 6)
                                                .padding(.vertical, 2)
                                                .background(Color.green.opacity(0.15))
                                                .cornerRadius(4)
                                        }
                                    }
                                    .tag(provider)
                                }
                            }
                            .pickerStyle(.navigationLink)

                            if let deprecation = aiTextProvider.deprecation {
                                AIModelDeprecationNotice(providerName: aiTextProvider.providerName, deprecation: deprecation)
                            }

                            if aiTextProvider.isCustomProvider {
                                CustomModelSelectionRow(
                                    title: "Custom Model for Text",
                                    hint: "Used for text and voice food queries.",
                                    selection: $customModelText,
                                    fallback: customModel,
                                    options: customModels,
                                    isLoading: isLoadingCustomModels,
                                    status: customModelsStatus,
                                    reload: loadCustomModels
                                )
                            }
                        }
                        .padding(.vertical, 4)
                    }

                    VStack(alignment: .leading, spacing: 4) {
                        Text("Provider for Text/Voice Search")
                            .font(.title3)

                        Picker("", selection: $textSearchProvider) {
                            ForEach(TextSearchProvider.allCases, id: \.self) { provider in
                                HStack(spacing: 12) {
                                    Text(provider.providerName)
                                        .font(.caption)

                                    Spacer()
                                }
                                .tag(provider)
                            }
                        }
                        .pickerStyle(.navigationLink)
                    }
                    .padding(.vertical, 4)

                    VStack(alignment: .leading, spacing: 4) {
                        Text("Provider for Barcode Scanning")
                            .font(.title3)

                        Picker("", selection: $barcodeSearchProvider) {
                            ForEach(BarcodeSearchProvider.allCases, id: \.self) { provider in
                                HStack(spacing: 12) {
                                    Text(provider.providerName)
                                        .font(.caption)

                                    Spacer()
                                }
                                .tag(provider)
                            }
                        }
                        .pickerStyle(.navigationLink)
                    }
                    .padding(.vertical, 4)
                }

                Section(
                    header: Text("USDA Food Database"),
                    footer: Text(
                        "Leave empty to use the default DEMO_KEY, which is rate-limited. A free personal API key allows more requests."
                    )
                ) {
                    APIKeyRow(
                        label: "USDA FoodData API Key",
                        hint: "Get a free key at fdc.nal.usda.gov/api-key-signup.",
                        placeholder: "Optional — uses DEMO_KEY if empty",
                        text: $usdaKey,
                        isVisible: $showUSDAKey
                    )
                }

                if state.ai {
                    Section(
                        header: Text("API Keys"),
                        footer: Text(
                            "For a custom provider, enter the full endpoint URL, including its path (for example, https://example.com/v1/chat/completions), and select Custom Provider above. API keys require HTTPS. HTTP sends food data unencrypted. The model must follow the requested JSON format; image analysis also requires vision support. Loading the model list lets you pick a model per analysis above; the Model ID here is the fallback for both."
                        )
                    ) {
                        APIKeyRow(
                            label: "Claude API Key",
                            hint: "Get an API key at console.anthropic.com.",
                            placeholder: "Enter your Claude API key",
                            text: $claudeKey,
                            isVisible: $showClaudeKey
                        )
                        APIKeyRow(
                            label: "Google Gemini API Key",
                            hint: "Get a free API key at ai.google.dev.",
                            placeholder: "Enter your Google Gemini API key",
                            text: $googleGeminiKey,
                            isVisible: $showGoogleGeminiKey
                        )
                        APIKeyRow(
                            label: "ChatGPT (OpenAI) API Key",
                            hint: "Get an API key at platform.openai.com.",
                            placeholder: "Enter your OpenAI API key",
                            text: $openAIKey,
                            isVisible: $showOpenAIKey
                        )
                        Picker("API format", selection: $customFormat) {
                            ForEach(CustomAIFormat.allCases, id: \.self) { format in
                                Text(format.description).tag(format)
                            }
                        }
                        TextField("Custom Provider Endpoint URL", text: $customURL)
                            .keyboardType(.URL)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                        // A base URL is completed with the format's path, so show what is actually
                        // called: a URL outside the API answers with a web page, not JSON.
                        if let endpoint = CustomAIProtocol.validURL(customURL, apiKey: customKey) {
                            Text(
                                String(
                                    format: NSLocalizedString(
                                        "Requests go to %@",
                                        comment: "Shows the resolved custom endpoint URL"
                                    ),
                                    CustomAIProtocol.requestURL(for: endpoint, format: customFormat).absoluteString
                                )
                            )
                            .font(.caption)
                            .foregroundColor(.secondary)
                        }
                        TextField("Model ID (fallback for both analyses)", text: $customModel)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                        Button {
                            loadCustomModels()
                        } label: {
                            HStack {
                                Image(systemName: "arrow.clockwise")
                                Text(isLoadingCustomModels ? "Loading models …" : "Load models from endpoint")
                                Spacer()
                                if !customModels.isEmpty {
                                    Text("\(customModels.count)")
                                        .foregroundColor(.secondary)
                                        .font(.caption)
                                }
                            }
                        }
                        .disabled(isLoadingCustomModels)
                        if !customModelsStatus.isEmpty {
                            Text(customModelsStatus)
                                .font(.caption)
                                .foregroundColor(.secondary)
                        }
                        APIKeyRow(
                            label: "Custom API Key",
                            hint: "Optional if your provider does not require authentication.",
                            placeholder: "Enter your custom API key",
                            text: $customKey,
                            isVisible: $showCustomKey
                        )
                    }

                    Section(
                        header: Text("Food Log"),
                        footer: Text(
                            "Optional. Each AI-analysed meal is also posted to your own food log, which keeps the calories, protein, fat, fibre and micronutrients that Nightscout has no fields for. Nothing is sent unless this is on."
                        )
                    ) {
                        Toggle("Record meals to my food log", isOn: $foodLogEnabled)
                        if foodLogEnabled {
                            TextField("Food log URL (http://host:8787)", text: $foodLogURL)
                                .keyboardType(.URL)
                                .textInputAutocapitalization(.never)
                                .autocorrectionDisabled()
                            APIKeyRow(
                                label: "Food log token",
                                hint: "The bearer token from the log's config.",
                                placeholder: "Enter your food log token",
                                text: $foodLogToken,
                                isVisible: $showFoodLogToken
                            )
                        }
                    }

                    Section(
                        header: Text("Localization"),
                        footer: Text(
                            "Choose a specific language and region for AI output."
                        )
                    ) {
                        Picker("Nutrition Authority", selection: $preferredNutritionAuthority) {
                            ForEach(NutritionAuthority.allCases, id: \.self) { authority in
                                Text(authority.description).tag(authority)
                            }
                        }

                        NavigationLink {
                            OptionSelectionView(
                                title: "Preferred Language",
                                options: languageOptionsState,
                                selection: $preferredLanguage
                            )
                        } label: {
                            HStack {
                                Text("Preferred Language")
                                Spacer()
                                Text(
                                    preferredLanguage.isEmpty
                                        ? displayName(for: systemLanguageCode(), in: languageOptionsState)
                                        : displayName(for: preferredLanguage, in: languageOptionsState)
                                )
                                .foregroundColor(.secondary)
                            }
                        }

                        NavigationLink {
                            OptionSelectionView(
                                title: "Preferred Region",
                                options: regionOptionsState,
                                selection: $preferredRegion
                            )
                        } label: {
                            HStack {
                                Text("Preferred Region")
                                Spacer()
                                Text(
                                    preferredRegion.isEmpty
                                        ? displayName(for: systemRegionCode(), in: regionOptionsState)
                                        : displayName(for: preferredRegion, in: regionOptionsState)
                                )
                                .foregroundColor(.secondary)
                            }
                        }
                    }

                    Section(
                        header: Text("Default Text Search Method"),
                        footer: Text(
                            "Sets which search method is selected by default when you open the food search view. You can always toggle between AI and database search using the button next to the search field."
                        )
                    ) {
                        Toggle("Default to AI search", isOn: $aiTextSearchByDefault)
                    }

                    Section(
                        header: Text("Image Annotations"),
                        footer: Text(
                            "When enabled, you'll be prompted to add optional text descriptions to food images."
                        )
                    ) {
                        Toggle("Show annotation prompt for images", isOn: $aiAddImageCommentByDefault)
                    }

                    Section(
                        header: Text("Image Processing"),
                        footer: Text(
                            "When enabled, images are resized to a smaller resolution before sending to AI. This reduces data usage and speeds up analysis, but the AI will see less detail."
                        )
                    ) {
                        Toggle("Send smaller images to AI", isOn: $sendSmallerImages)
                    }

                    Section(
                        header: Text("Photo Library"),
                        footer: Text(
                            "When enabled, photos taken will be saved into the iAPS album in your photo library."
                        )
                    ) {
                        switch photoLibraryAuthStatus {
                        case .authorized,
                             .limited:
                            // Permission granted - show toggle
                            Toggle("Save Photos", isOn: $aiSavePhotosToLibrary)

                        case .notDetermined:
                            // Can request permission - show button
                            Button {
                                Task {
                                    let newStatus = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
                                    await MainActor.run {
                                        photoLibraryAuthStatus = newStatus
                                        if newStatus == .authorized || newStatus == .limited {
                                            aiSavePhotosToLibrary = true
                                        }
                                    }
                                }
                            } label: {
                                Label("Enable Photo Library Access", systemImage: "photo.on.rectangle")
                            }

                        case .denied,
                             .restricted:
                            // Permission denied - show explanation and settings button
                            VStack(alignment: .leading, spacing: 8) {
                                Text("Photo library access is required to save images.")
                                    .font(.caption)
                                    .foregroundColor(.secondary)

                                Button {
                                    if let url = URL(string: UIApplication.openSettingsURLString) {
                                        UIApplication.shared.open(url)
                                    }
                                } label: {
                                    Label("Open Settings", systemImage: "gear")
                                }
                            }

                        @unknown default:
                            EmptyView()
                        }
                    }

                    let allStats = AIUsageStatistics.getAllStatistics()
                    if !allStats.isEmpty {
                        Section(
                            header: Text("Usage Statistics"),
                            footer: Text("View performance metrics for AI models you've used.")
                        ) {
                            Button {
                                showingStatistics = true
                            } label: {
                                HStack {
                                    Image(systemName: "chart.bar.fill")
                                        .foregroundColor(.accentColor)
                                    Text("AI Usage Statistics")
                                    Spacer()
                                    Text("\(allStats.count)")
                                        .foregroundColor(.secondary)
                                        .font(.caption)
                                }
                            }
                        }
                    }

                    Section(
                        header: Text("Miscellaneous"),
                    ) {
                        Toggle("AI Progress Animation", isOn: $aiProgressAnimation)
                    }
                }
            }
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button {
                        saveSettings()
                    } label: {
                        HStack {
                            Text("Save")
                        }
                    }
                }
                ToolbarItem(placement: .cancellationAction) {
                    Button {
                        dismiss()
                    } label: {
                        HStack {
                            Text("Cancel")
                        }
                    }
                }
            }
        }
        .navigationBarBackButtonHidden(true)
        .navigationTitle("Food Search Settings")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            readPersistedValues()
            buildLanguageOptions()
            buildRegionOptions()
            if imageSearchProvider.isCustomProvider || aiTextProvider.isCustomProvider,
               customModels.isEmpty, !isLoadingCustomModels
            {
                loadCustomModels()
            }
        }
        .task {
            photoLibraryAuthStatus = PHPhotoLibrary.authorizationStatus(for: .addOnly)
        }
        .sheet(isPresented: $showingStatistics) {
            AIStatisticsView()
                .presentationDetents([.medium, .large])
                .presentationDragIndicator(.visible)
        }
    }

    /// Asks the custom endpoint which models it serves, using the values currently on screen so a
    /// URL just typed does not have to be saved first.
    private func loadCustomModels() {
        guard !isLoadingCustomModels else { return }
        guard let endpoint = CustomAIProtocol.validURL(customURL, apiKey: customKey) else {
            customModelsStatus = NSLocalizedString(
                "Enter a valid endpoint URL first. API keys require HTTPS.",
                comment: "Error when the custom endpoint URL is missing or invalid"
            )
            return
        }
        let key = customKey
        let format = customFormat
        isLoadingCustomModels = true
        customModelsStatus = NSLocalizedString("Contacting the endpoint …", comment: "Status while loading the custom model list")
        Task {
            do {
                let ids = try await CustomAIModelCatalog.fetch(
                    .init(endpoint: endpoint, apiKey: key, format: format)
                )
                await MainActor.run {
                    customModels = ids
                    UserDefaults.standard.customAIModels = ids
                    isLoadingCustomModels = false
                    customModelsStatus = String(
                        format: NSLocalizedString("Found %d models.", comment: "Status after loading the custom model list"),
                        ids.count
                    )
                }
            } catch {
                await MainActor.run {
                    isLoadingCustomModels = false
                    customModelsStatus = error.localizedDescription
                }
            }
        }
    }

    private func readPersistedValues() {
        claudeKey = ConfigurableFoodAnalysisService.shared.getAPIKey(for: .claude) ?? ""
        openAIKey = ConfigurableFoodAnalysisService.shared.getAPIKey(for: .openAI) ?? ""
        googleGeminiKey = ConfigurableFoodAnalysisService.shared.getAPIKey(for: .gemini) ?? ""
        customKey = UserDefaults.standard.customAPIKey
        customURL = UserDefaults.standard.customAIURL
        customModel = UserDefaults.standard.customAIModel
        customModelImage = UserDefaults.standard.customAIModelImage
        customModelText = UserDefaults.standard.customAIModelText
        customModels = UserDefaults.standard.customAIModels
        foodLogEnabled = UserDefaults.standard.foodLogEnabled
        foodLogURL = UserDefaults.standard.foodLogURL
        foodLogToken = UserDefaults.standard.foodLogToken
        customFormat = UserDefaults.standard.customAIFormat
        usdaKey = UserDefaults.standard.usdaAPIKey

        preferredLanguage = UserDefaults.standard.userPreferredLanguageForAI ?? ""
        preferredRegion = UserDefaults.standard.userPreferredRegionForAI ?? ""

        imageSearchProvider = UserDefaults.standard.aiImageProvider
        aiTextProvider = UserDefaults.standard.aiTextProvider
        textSearchProvider = UserDefaults.standard.textSearchProvider
        barcodeSearchProvider = UserDefaults.standard.barcodeSearchProvider
        preferredNutritionAuthority = UserDefaults.standard.userPreferredNutritionAuthorityForAI

        aiTextSearchByDefault = UserDefaults.standard.aiTextSearchByDefault
        aiAddImageCommentByDefault = UserDefaults.standard.aiAddImageCommentByDefault
        sendSmallerImages = UserDefaults.standard.shouldSendSmallerImagesToAI
        aiSavePhotosToLibrary = UserDefaults.standard.aiSavePhotosToLibrary
        aiProgressAnimation = UserDefaults.standard.aiProgressAnimation
    }

    private func saveSettings() {
        aiService.setAPIKey(claudeKey, for: .claude)
        aiService.setAPIKey(openAIKey, for: .openAI)
        aiService.setAPIKey(googleGeminiKey, for: .gemini)
        aiService.setAPIKey(customKey, for: .custom)
        UserDefaults.standard.customAIURL = customURL.trimmingCharacters(in: .whitespacesAndNewlines)
        UserDefaults.standard.customAIModel = customModel.trimmingCharacters(in: .whitespacesAndNewlines)
        UserDefaults.standard.setCustomModel(customModelImage, for: .image)
        UserDefaults.standard.setCustomModel(customModelText, for: .text)
        UserDefaults.standard.customAIFormat = customFormat
        UserDefaults.standard.foodLogEnabled = foodLogEnabled
        UserDefaults.standard.foodLogURL = foodLogURL.trimmingCharacters(in: .whitespacesAndNewlines)
        UserDefaults.standard.foodLogToken = foodLogToken.trimmingCharacters(in: .whitespacesAndNewlines)
        UserDefaults.standard.usdaAPIKey = usdaKey

        UserDefaults.standard.userPreferredLanguageForAI = preferredLanguage.isEmpty ? nil : preferredLanguage
        UserDefaults.standard.userPreferredRegionForAI = preferredRegion.isEmpty ? nil : preferredRegion

        UserDefaults.standard.aiImageProvider = imageSearchProvider
        UserDefaults.standard.aiTextProvider = aiTextProvider
        UserDefaults.standard.textSearchProvider = textSearchProvider
        UserDefaults.standard.barcodeSearchProvider = barcodeSearchProvider
        UserDefaults.standard.userPreferredNutritionAuthorityForAI = preferredNutritionAuthority

        UserDefaults.standard.aiTextSearchByDefault = aiTextSearchByDefault
        UserDefaults.standard.aiAddImageCommentByDefault = aiAddImageCommentByDefault
        UserDefaults.standard.shouldSendSmallerImagesToAI = sendSmallerImages
        UserDefaults.standard.aiSavePhotosToLibrary = aiSavePhotosToLibrary
        UserDefaults.standard.aiProgressAnimation = aiProgressAnimation

        dismiss()
    }
}

private struct CustomModelSelectionRow: View {
    let title: String
    let hint: String
    @Binding var selection: String
    let fallback: String
    let options: [String]
    let isLoading: Bool
    let status: String
    let reload: () -> Void

    private var trimmedSelection: String {
        selection.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var trimmedFallback: String {
        fallback.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Catalog entries plus the stored value even when the endpoint no longer lists it, so a
    /// working selection is never silently dropped.
    private var rows: [String] {
        var list = options
        if !trimmedSelection.isEmpty, !list.contains(trimmedSelection) {
            list.insert(trimmedSelection, at: 0)
        }
        return list
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(NSLocalizedString(title, comment: "Title of the custom provider model picker"))
                .font(.title3)

            if rows.isEmpty {
                HStack(alignment: .top, spacing: 8) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundColor(.orange)
                    Text(
                        status.isEmpty
                            ? NSLocalizedString(
                                "No models loaded yet. Load them from your endpoint under API Keys below.",
                                comment: "Hint when the custom model list has not been loaded"
                            )
                            : status
                    )
                    .font(.caption)
                    .foregroundColor(.secondary)
                }
                Button {
                    reload()
                } label: {
                    Label(
                        isLoading
                            ? NSLocalizedString("Loading …", comment: "Custom model list button while loading")
                            : NSLocalizedString("Load models now", comment: "Custom model list button"),
                        systemImage: "arrow.clockwise"
                    )
                }
                .disabled(isLoading)
            } else {
                Picker("", selection: $selection) {
                    Text(
                        String(
                            format: NSLocalizedString(
                                "Fallback model ID (“%@”)",
                                comment: "Custom model picker row that clears the per-analysis model"
                            ),
                            trimmedFallback.isEmpty
                                ? NSLocalizedString("not set", comment: "Placeholder when no custom model ID is set")
                                : trimmedFallback
                        )
                    )
                    .tag("")
                    ForEach(rows, id: \.self) { id in
                        Text(id).tag(id)
                    }
                }
                .pickerStyle(.navigationLink)
            }

            Text(NSLocalizedString(hint, comment: "Hint under the custom model picker"))
                .font(.caption)
                .foregroundColor(.secondary)
        }
        .padding(.vertical, 4)
    }
}

private struct APIKeyRow: View {
    let label: String
    let hint: String
    let placeholder: String
    @Binding var text: String
    @Binding var isVisible: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(NSLocalizedString(label, comment: ""))
                        .font(.subheadline)
                    Text(NSLocalizedString(hint, comment: ""))
                        .font(.caption)
                        .foregroundColor(.secondary)
                }
                Spacer()
                Button {
                    isVisible.toggle()
                } label: {
                    Image(systemName: isVisible ? "eye.slash" : "eye")
                        .foregroundColor(.secondary)
                        .font(.subheadline)
                }
                .buttonStyle(.plain)
            }
            StableSecureField(placeholder: NSLocalizedString(placeholder, comment: ""), text: $text, isSecure: !isVisible)
        }
        .padding(.vertical, 2)
    }
}

private struct StableSecureField: View {
    let placeholder: String
    @Binding var text: String
    let isSecure: Bool

    var body: some View {
        if isSecure {
            SecureField(placeholder, text: $text)
                .textFieldStyle(RoundedBorderTextFieldStyle())
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
        } else {
            TextField(placeholder, text: $text)
                .textFieldStyle(RoundedBorderTextFieldStyle())
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
        }
    }
}

// MARK: - Deprecated model indicators

/// Small badge for a picker row: "Deprecated" plus the vendor's shutdown date when known.
struct AIModelDeprecationBadge: View {
    let deprecation: AIModelDeprecation

    var body: some View {
        Text(label)
            .font(.caption2)
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(Color.red.opacity(0.15))
            .cornerRadius(4)
    }

    private var label: String {
        if let date = deprecation.shutdownDate {
            return String(
                format: NSLocalizedString(
                    "Deprecated · until %@",
                    comment: "Badge for a deprecated AI model with a shutdown date"
                ),
                date.formatted(date: .abbreviated, time: .omitted)
            )
        }
        return NSLocalizedString("Legacy", comment: "Badge for an AI model that is no longer in the vendor's current lineup")
    }
}

/// Warning shown under a picker whose current selection is deprecated.
struct AIModelDeprecationNotice: View {
    let providerName: String
    let deprecation: AIModelDeprecation

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: deprecation.isPastShutdown ? "xmark.octagon.fill" : "exclamationmark.triangle.fill")
                .foregroundColor(deprecation.isPastShutdown ? .red : .orange)
            Text(message)
                .font(.caption)
                .foregroundColor(.secondary)
        }
        .padding(.top, 2)
    }

    private var message: String {
        if let date = deprecation.shutdownDate {
            let formatted = date.formatted(date: .long, time: .omitted)
            if deprecation.isPastShutdown {
                return String(
                    format: NSLocalizedString(
                        "%1$@ shut this model down on %2$@. Requests will fail; please select another model.",
                        comment: "Notice when the selected AI model is past its shutdown date"
                    ),
                    providerName, formatted
                )
            }
            return String(
                format: NSLocalizedString(
                    "%1$@ has deprecated this model and will shut it down on %2$@. Please select another model before then.",
                    comment: "Notice when the selected AI model has a scheduled shutdown date"
                ),
                providerName, formatted
            )
        }
        return String(
            format: NSLocalizedString(
                "This model is no longer in %@'s current lineup. It still works, but may be retired or unavailable to new accounts later; consider selecting a current model.",
                comment: "Notice when the selected AI model is legacy, with no announced shutdown date"
            ),
            providerName
        )
    }
}
