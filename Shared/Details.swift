import Foundation

struct Details: Equatable {
    var cycles: Int?
    var designCapacity: Int?
    var fullCapacity: Int?
    var millivolts: Int?
    var health: String?
    var healthCondition: String?
    var temperature: Int?
    var adapterWatts: Int?

    var capacityPercent: Int? {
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
        case "Good": return "Normal"
        case "Fair": return "Limited capacity"
        case "Poor": return "Service recommended"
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
