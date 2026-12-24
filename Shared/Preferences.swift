import Foundation

enum Stat: String, CaseIterable, Identifiable {
    case health, condition, cycles, mode, temperature, charger
    case remaining, fullCharge, design
    static let capacities: [Stat] = [.remaining, .fullCharge, .design]
    static let popoverOrder: [Stat] = [.health, .condition, .cycles, .fullCharge, .design, .charger, .mode, .temperature, .remaining]

    var id: String { rawValue }
    var key: String { "stat." + rawValue }
    var title: String {
        switch self {
        case .health: return "Maximum capacity"
        case .condition: return "Condition"
        case .cycles: return "Cycle count"
        case .mode: return "Power mode"
        case .temperature: return "Temperature"
        case .charger: return "Charger rating"
        case .remaining: return "Stored charge"
        case .fullCharge: return "Full charge capacity"
        case .design: return "Design capacity"
        }
    }
    var enabledByDefault: Bool { [.health, .condition, .cycles].contains(self) }

    func reported(by details: Details, state: Battery.State?) -> Bool? {
        switch self {
        case .health: return details.capacityPercent != nil
        case .condition: return details.condition != nil
        case .cycles: return details.cycleCount != nil
        case .temperature: return details.celsius != nil
        case .charger: return state == .draining || details.charger != nil
        case .remaining: return details.remainingCapacity != nil
        case .fullCharge: return details.fullCapacity != nil
        case .design: return details.designCapacity != nil
        case .mode: return nil
        }
    }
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
    static let menuUntilFull = "menu.untilFull"
    static let menuTimeLeft = "menu.timeLeft"
    static let menuWatts = "menu.watts"
    static let chart = "popover.chart"
    static let apps = "popover.apps"
    static let appsExpanded = "popover.appsExpanded"

    static var defaults: [String: Any] {
        var values: [String: Any] = [menuPercent: true, menuTime: true, menuWatts: false,
                                     chart: true, apps: true, appsExpanded: true]
        for stat in Stat.allCases { values[stat.key] = stat.enabledByDefault }
        return values
    }
}

extension Preference {
    static func register(in store: UserDefaults) {
        store.register(defaults: defaults)
        let showTime = store.bool(forKey: menuTime)
        store.register(defaults: [menuUntilFull: showTime, menuTimeLeft: showTime])
    }

    static var visibleKeys: [String] {
        [menuPercent, menuUntilFull, menuTimeLeft, menuWatts, chart, apps] + Stat.allCases.map(\.key)
    }

    static func snapshot(_ defaults: UserDefaults) -> [String: Bool] {
        Dictionary(uniqueKeysWithValues: visibleKeys.map { ($0, defaults.bool(forKey: $0)) })
    }
}

extension Battery {
    private func menuStatus(_ preferences: [String: Bool]) -> String? {
        switch state {
        case .charging:
            guard preferences[Preference.menuUntilFull] == true else { return nil }
            return clock.map { "\($0) to full" }
        case .draining:
            guard preferences[Preference.menuTimeLeft] == true else { return nil }
            return (clock ?? approximateTime).map { "\($0) left" }
        case .full, .plugged, .unknown:
            return nil
        }
    }

    func compactTitle(preferences: [String: Bool]) -> String {
        let status = menuStatus(preferences)
        guard preferences[Preference.menuWatts] == true else { return status ?? "" }
        let rate = draw.map {
            $0.watts.formatted(.number.precision(.fractionLength(0...1))) + ($0.kind == .load ? "W load" : "W")
        }
        return [status, rate ?? "—W"].compactMap { $0 }.joined(separator: "  ")
    }
}
