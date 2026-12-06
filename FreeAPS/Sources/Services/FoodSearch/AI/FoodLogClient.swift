import Foundation

/// Sends an analysed meal to the private food log (`~/foodlog` on the tailnet).
///
/// Nightscout only has a place for carbohydrate grams, so calories, protein, fat, fibre and the
/// micronutrients the AI estimated are dropped when a meal becomes a carb entry. This keeps them.
///
/// Uploads are best effort: a log that is unreachable or misconfigured must never stop a meal
/// from reaching the loop.
enum FoodLogClient {
    private struct Item: Encodable {
        let name: String
        let brand: String?
        /// Mass of the portion in grams, or nil when the portion is not a mass.
        let grams: Double?
        /// Volume of the portion in millilitres, for foods measured by volume.
        let volume_ml: Double?
        /// Serving count, for a food whose nutrition is per serving.
        let servings: Double?
        /// The portion in words, e.g. `1 glass` or `180 g`.
        let portion: String?
        let kcal: Double
        let carbs: Double
        let protein: Double
        let fat: Double
        let fiber: Double
        let sugars: Double
        let micronutrients: [Micronutrient]
    }

    private struct Micronutrient: Encodable {
        let substance: String
        let amount: Double
        let unit: String
    }

    private struct Meal: Encodable {
        let eaten_at: String
        let name: String
        let source: String
        let kcal: Double
        let carbs: Double
        let protein: Double
        let fat: Double
        let fiber: Double
        let items: [Item]
    }

    /// Where the log lives, or nil when it is switched off or the URL is unusable.
    static var endpoint: URL? {
        let defaults = UserDefaults.standard
        guard defaults.foodLogEnabled else { return nil }
        let trimmed = defaults.foodLogURL.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URL(string: trimmed),
              let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https",
              url.host != nil
        else { return nil }
        return url
    }

    static func upload(_ food: FoodItemDetailed, eatenAt: Date) {
        guard let endpoint, let body = payload(for: food, eatenAt: eatenAt) else { return }

        Task.detached(priority: .utility) {
            await post(body, to: endpoint)
        }
    }

    /// The body the service stores. Internal so a test can check the portion fields without a network.
    static func payload(for food: FoodItemDetailed, eatenAt: Date) -> Data? {
        try? JSONEncoder().encode(meal(for: food, eatenAt: eatenAt))
    }

    private static func meal(for food: FoodItemDetailed, eatenAt: Date) -> Meal {
        let item = Item(
            name: food.name,
            brand: food.brand,
            grams: grams(of: food),
            volume_ml: millilitres(of: food),
            servings: servings(of: food),
            portion: portionDescription(of: food),
            kcal: double(food.caloriesInThisPortion) ?? 0,
            carbs: double(food.nutrientInThisPortion(.carbs)) ?? 0,
            protein: double(food.nutrientInThisPortion(.protein)) ?? 0,
            fat: double(food.nutrientInThisPortion(.fat)) ?? 0,
            fiber: double(food.nutrientInThisPortion(.fiber)) ?? 0,
            sugars: double(food.nutrientInThisPortion(.sugars)) ?? 0,
            micronutrients: food.micronutrient
                .filter { $0.amount > 0 }
                .map { Micronutrient(substance: $0.substance.rawValue, amount: double($0.amount) ?? 0, unit: $0.unit) }
        )

        return Meal(
            eaten_at: ISO8601DateFormatter().string(from: eatenAt),
            name: food.name,
            source: "iAPS",
            kcal: item.kcal,
            carbs: item.carbs,
            protein: item.protein,
            fat: item.fat,
            fiber: item.fiber,
            items: [item]
        )
    }

    /// How much was eaten, in the food's own unit. A per-100 food stores that quantity directly; a
    /// per-serving food stores a count of servings, so the quantity is the count times the serving
    /// size. A serving with no size has no known quantity, and guessing one would poison the log.
    private static func quantity(of food: FoodItemDetailed) -> Double? {
        switch food.nutrition {
        case let .per100(_, portionSize):
            return double(portionSize)
        case let .perServing(_, servingsMultiplier):
            guard let size = double(food.standardServingSize), size > 0,
                  let count = double(servingsMultiplier)
            else { return nil }
            return count * size
        }
    }

    private static func grams(of food: FoodItemDetailed) -> Double? {
        guard (food.units ?? .grams) == .grams else { return nil }
        return quantity(of: food)
    }

    private static func millilitres(of food: FoodItemDetailed) -> Double? {
        guard food.units == .milliliters else { return nil }
        return quantity(of: food)
    }

    private static func servings(of food: FoodItemDetailed) -> Double? {
        guard case let .perServing(_, servingsMultiplier) = food.nutrition else { return nil }
        return double(servingsMultiplier)
    }

    private static func portionDescription(of food: FoodItemDetailed) -> String? {
        switch food.nutrition {
        case let .per100(_, portionSize):
            let amount = NSDecimalNumber(decimal: portionSize).stringValue
            return food.units == .milliliters ? "\(amount) mL" : "\(amount) g"
        case let .perServing(_, servingsMultiplier):
            let count = NSDecimalNumber(decimal: servingsMultiplier).stringValue
            let serving = food.standardServing?.trimmingCharacters(in: .whitespacesAndNewlines)
            guard let serving, !serving.isEmpty else {
                return servingsMultiplier == 1 ? "\(count) serving" : "\(count) servings"
            }
            return "\(count) x \(serving)"
        }
    }

    private static func post(_ body: Data, to endpoint: URL) async {
        var request = URLRequest(url: endpoint.appendingPathComponent("meals"))
        request.httpMethod = "POST"
        request.timeoutInterval = 20
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        let token = UserDefaults.standard.foodLogToken.trimmingCharacters(in: .whitespacesAndNewlines)
        if !token.isEmpty {
            request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        }
        do {
            request.httpBody = body
            let (data, response) = try await URLSession.shared.data(for: request)
            let status = (response as? HTTPURLResponse)?.statusCode ?? 0
            if !(200 ..< 300).contains(status) {
                debug(
                    .service,
                    "Food log rejected the meal (HTTP \(status)): \(String(decoding: data.prefix(200), as: UTF8.self))"
                )
            }
        } catch {
            debug(.service, "Food log upload failed: \(error.localizedDescription)")
        }
    }

    private static func double(_ value: Decimal?) -> Double? {
        guard let value else { return nil }
        return NSDecimalNumber(decimal: value).doubleValue
    }
}
