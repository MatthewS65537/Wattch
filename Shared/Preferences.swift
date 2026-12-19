import Foundation

enum Stat: String, CaseIterable, Identifiable {
    case health, condition, cycles, mode, temperature, charger

    var id: String { rawValue }
    var key: String { "stat." + rawValue }
    var title: String {
        switch self {
        case .health: return "Health"
        case .condition: return "Condition"
        case .cycles: return "Cycles"
        case .mode: return "Power mode"
        case .temperature: return "Temperature"
        case .charger: return "Charger"
        }
    }
    var enabledByDefault: Bool { [.health, .condition, .cycles].contains(self) }
}

enum Preference {
    static let menuPercent = "menu.percent"
    static let menuTime = "menu.time"
    static let menuWatts = "menu.watts"
    static let chart = "popover.chart"
    static let apps = "popover.apps"
    static let appsExpanded = "popover.appsExpanded"

    static var defaults: [String: Any] {
        var values: [String: Any] = [menuPercent: true, menuTime: false, menuWatts: false,
                                     chart: true, apps: true, appsExpanded: false]
        for stat in Stat.allCases { values[stat.key] = stat.enabledByDefault }
        return values
    }
}

extension Preference {
    static var visibleKeys: [String] { [menuPercent, menuTime, menuWatts, chart, apps] + Stat.allCases.map(\.key) }

    static func snapshot(_ defaults: UserDefaults) -> [String: Bool] {
        Dictionary(uniqueKeysWithValues: visibleKeys.map { ($0, defaults.bool(forKey: $0)) })
    }
}
