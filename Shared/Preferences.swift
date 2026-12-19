import Foundation

enum Stat: String, CaseIterable, Identifiable {
    case health, condition, cycles, mode, temperature, charger
    case remaining, fullCharge, design
    static let capacities: [Stat] = [.remaining, .fullCharge, .design]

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
        case .remaining: return "Remaining"
        case .fullCharge: return "Full charge"
        case .design: return "Design capacity"
        }
    }
    var enabledByDefault: Bool { [.health, .condition, .cycles].contains(self) }
}

enum TemperatureScale: String, CaseIterable {
    case system = "System"
    case celsius = "°C"
    case fahrenheit = "°F"

    func display(_ celsius: Double, locale: Locale = .current) -> String {
        let reading = Measurement(value: celsius, unit: UnitTemperature.celsius)
        if self == .system {
            return reading.formatted(.measurement(width: .abbreviated, usage: .weather,
                numberFormatStyle: .number.precision(.fractionLength(0))).locale(locale))
        }
        let value = self == .fahrenheit ? reading.converted(to: .fahrenheit).value : celsius
        return value.formatted(.number.precision(.fractionLength(0)).locale(locale)) + " " + rawValue
    }
}

enum Preference {
    static let temperatureScale = "temperature.scale"
    static let menuPercent = "menu.percent"
    static let menuTime = "menu.time"
    static let menuFull = "menu.full"
    static let menuUntilFull = "menu.untilFull"
    static let menuTimeLeft = "menu.timeLeft"
    static let menuWatts = "menu.watts"
    static let chart = "popover.chart"
    static let apps = "popover.apps"
    static let appsExpanded = "popover.appsExpanded"

    static var defaults: [String: Any] {
        var values: [String: Any] = [menuPercent: true, menuTime: true, menuWatts: false,
                                     chart: true, apps: true, appsExpanded: false]
        for stat in Stat.allCases { values[stat.key] = stat.enabledByDefault }
        return values
    }
}

extension Preference {
    static func register(in store: UserDefaults) {
        store.register(defaults: defaults)
        let showTime = store.bool(forKey: menuTime)
        store.register(defaults: [menuFull: showTime, menuUntilFull: showTime, menuTimeLeft: showTime])
    }

    static var visibleKeys: [String] {
        [menuPercent, menuFull, menuUntilFull, menuTimeLeft, menuWatts, chart, apps] + Stat.allCases.map(\.key)
    }

    static func snapshot(_ defaults: UserDefaults) -> [String: Bool] {
        Dictionary(uniqueKeysWithValues: visibleKeys.map { ($0, defaults.bool(forKey: $0)) })
    }
}

extension Battery {
    private func menuStatus(_ preferences: [String: Bool]) -> String? {
        switch state {
        case .full:
            return preferences[Preference.menuFull] == true ? state.rawValue : nil
        case .charging, .plugged:
            guard preferences[Preference.menuUntilFull] == true else { return nil }
            return clock.map { "\($0) to full" } ?? (state == .charging ? "Charging…" : state.rawValue)
        case .draining:
            guard preferences[Preference.menuTimeLeft] == true else { return nil }
            return (clock ?? approximateTime).map { "\($0) left" } ?? "Estimating…"
        case .unknown:
            return nil
        }
    }

    func compactTitle(preferences: [String: Bool]) -> String {
        let status = menuStatus(preferences)
        guard preferences[Preference.menuWatts] == true else { return status ?? "" }
        let rate = systemWatts.map { $0.formatted(.number.precision(.fractionLength($0 < 10 ? 1 : 0))) + "W" }
        return [status, rate ?? "—W"].compactMap { $0 }.joined(separator: "  ")
    }
}
