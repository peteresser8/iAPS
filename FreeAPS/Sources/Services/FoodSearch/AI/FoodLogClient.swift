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
        let grams: Double?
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
        guard let endpoint else { return }

        let item = Item(
            name: food.name,
            brand: food.brand,
            grams: (food.units ?? .grams) == .grams ? double(food.portionSizeOrMultiplier) : nil,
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

        let meal = Meal(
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

        Task.detached(priority: .utility) {
            await post(meal, to: endpoint)
        }
    }

    private static func post(_ meal: Meal, to endpoint: URL) async {
        var request = URLRequest(url: endpoint.appendingPathComponent("meals"))
        request.httpMethod = "POST"
        request.timeoutInterval = 20
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        let token = UserDefaults.standard.foodLogToken.trimmingCharacters(in: .whitespacesAndNewlines)
        if !token.isEmpty {
            request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        }
        do {
            request.httpBody = try JSONEncoder().encode(meal)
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
