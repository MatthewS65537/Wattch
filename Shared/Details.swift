import Foundation

struct Details: Equatable {
    var cycles: Int?
    var designCapacity: Int?
    var fullCapacity: Int?
    var remainingCapacity: Int?
    var millivolts: Int?
    var health: String?
    var healthCondition: String?
    var temperature: Int?
    var adapterWatts: Int?
    var reportedHealth: Int?
    var optimizedEngaged: Bool?

    var optimizedStatus: String {
        guard let optimizedEngaged else { return "Not reported" }
        return optimizedEngaged ? "Charging on hold" : "No active hold"
    }

    static func ratedCapacity(_ value: Int?) -> Int? {
        value.flatMap { (500...40_000).contains($0) ? $0 : nil }
    }

    static func remaining(_ numbers: [String: NSNumber]) -> Int? {
        for (current, maximum) in [("AppleRawCurrentCapacity", "AppleRawMaxCapacity"),
                                   ("CurrentCapacity", "MaxCapacity")] {
            if let full = ratedCapacity(numbers[maximum]?.intValue),
               let charge = numbers[current]?.intValue, (0...full).contains(charge) {
                return charge
            }
        }
        return nil
    }

    static func remainingEnergy(_ numbers: [String: NSNumber], percent: Int?, millivolts: Int) -> Double? {
        guard (5_000...25_000).contains(millivolts), percent != 0 else { return nil }
        let charge: Double
        if let remaining = remaining(numbers) {
            charge = Double(remaining)
        } else if let percent, (1...100).contains(percent),
                  let full = ["AppleRawMaxCapacity", "NominalChargeCapacity", "MaxCapacity"]
                    .compactMap({ ratedCapacity(numbers[$0]?.intValue) }).first {
            charge = Double(full) * Double(percent) / 100
        } else {
            return nil
        }
        let wh = charge * Double(millivolts) / 1_000_000
        return wh > 0 && wh <= 120 ? wh : nil
    }

    static func profile(_ data: Data) -> Details? {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let entries = root["SPPowerDataType"] as? [[String: Any]],
              let info = entries.compactMap({ $0["sppower_battery_health_info"] as? [String: Any] }).first else { return nil }
        let raw = info["sppower_battery_health_maximum_capacity"] as? String
        let percent = raw.flatMap { Int($0.trimmingCharacters(in: CharacterSet.whitespaces.union(CharacterSet(charactersIn: "%")))) }
        return Details(cycles: info["sppower_battery_cycle_count"] as? Int,
                       health: info["sppower_battery_health"] as? String, reportedHealth: percent)
    }

    var capacityPercent: Int? {
        if let reportedHealth, (1...100).contains(reportedHealth) { return reportedHealth }
        guard let designCapacity, let fullCapacity, (500...40_000).contains(designCapacity) else { return nil }
        let ratio = Double(fullCapacity) / Double(designCapacity)
        return (0.2...1.3).contains(ratio) ? Int((ratio * 100).rounded()) : nil
    }

    var condition: String? {
        switch healthCondition {
        case "Check Battery", "Permanent Battery Failure": return "Service recommended"
        default: break
        }
        switch health {
        case "Good", "Normal": return "Normal"
        case "Fair": return "Limited capacity"
        case "Poor", "Check Battery", "Permanent Battery Failure", "Service Recommended": return "Service recommended"
        default: return nil
        }
    }

    var cycleCount: Int? { cycles.flatMap { (0...20_000).contains($0) ? $0 : nil } }

    var celsius: Double? {
        temperature.flatMap { (-2_000...8_000).contains($0) ? Double($0) / 100 : nil }
    }

    var charger: Int? { adapterWatts.flatMap { (1...500).contains($0) ? $0 : nil } }

    func percentPerHour(watts: Double) -> Double? {
        guard watts >= 0, let fullCapacity, (500...40_000).contains(fullCapacity),
              let millivolts, (5_000...25_000).contains(millivolts) else { return nil }
        let amps = watts / (Double(millivolts) / 1_000)
        return amps / (Double(fullCapacity) / 1_000) * 100
    }

    static func percentPerHour(_ value: Double) -> String {
        if value < 0.1 { return "<0.1%/h" }
        return value.formatted(.number.precision(.fractionLength(value < 10 ? 1 : 0))) + "%/h"
    }
}
