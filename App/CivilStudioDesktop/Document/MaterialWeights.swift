import Foundation
import Combine
import CivilCore

/// The user's list of common material unit weights (tons per cubic yard in
/// foot drawings, tonnes per cubic metre in metric ones), offered in the
/// trench template sheet and saved across drawings in the app's defaults.
/// Starts from `MaterialWeight.stock`; one list per unit system.
final class MaterialWeightLibrary: ObservableObject {
    static let shared = MaterialWeightLibrary()

    @Published private(set) var imperial: [MaterialWeight]
    @Published private(set) var metric: [MaterialWeight]

    private static let imperialKey = "materialWeights.imperial", metricKey = "materialWeights.metric"

    init(defaults: UserDefaults = .standard) {
        func load(_ key: String, stock: [MaterialWeight]) -> [MaterialWeight] {
            guard let data = defaults.data(forKey: key), let list = try? JSONDecoder().decode([MaterialWeight].self, from: data) else { return stock }
            return list
        }
        imperial = load(Self.imperialKey, stock: MaterialWeight.stock(metric: false))
        metric = load(Self.metricKey, stock: MaterialWeight.stock(metric: true))
    }

    func weights(metric isMetric: Bool) -> [MaterialWeight] { isMetric ? metric : imperial }

    /// Adds a weight, or updates the one with the same name.
    func save(name: String, weight: Double, metric isMetric: Bool) {
        let n = name.trimmingCharacters(in: .whitespaces)
        guard !n.isEmpty, weight > 0 else { return }
        var list = weights(metric: isMetric)
        if let i = list.firstIndex(where: { $0.name.caseInsensitiveCompare(n) == .orderedSame }) { list[i].weight = weight }
        else { list.append(MaterialWeight(name: n, weight: weight)) }
        set(list, metric: isMetric)
    }

    func remove(_ id: UUID, metric isMetric: Bool) {
        set(weights(metric: isMetric).filter { $0.id != id }, metric: isMetric)
    }

    func resetToStock(metric isMetric: Bool) { set(MaterialWeight.stock(metric: isMetric), metric: isMetric) }

    private func set(_ list: [MaterialWeight], metric isMetric: Bool) {
        if isMetric { metric = list } else { imperial = list }
        if let data = try? JSONEncoder().encode(list) { UserDefaults.standard.set(data, forKey: isMetric ? Self.metricKey : Self.imperialKey) }
    }
}
