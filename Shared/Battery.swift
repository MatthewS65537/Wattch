import Foundation

struct StatusBattery: Equatable {
    enum Tone { case neutral, warning, lowPower, charging }

    let level: Int?
    let state: Battery.State
    let digits: Bool
    let lowPower: Bool

    var tone: Tone {
        if state == .draining, let level, level <= 20 { return .warning }
        if lowPower { return .lowPower }
        return state == .charging ? .charging : .neutral
    }
}

struct Battery {
    enum State: String {
        case draining = "On battery"
        case charging = "Charging"
        case plugged = "Not charging"
        case full = "Full"
        case unknown = "Status unavailable"
    }

    let state: State
    let percent: Int?
    let minutes: Int?
    let watts: Double?
    var source = "Battery sensor"
    var currentSensor = "Battery"
    var systemWatts: Double?
    var systemSource = "PowerTelemetryData.SystemLoad"
    var telemetryMW: Int?
    var inputMW: Int?
    var inputWatts: Double?
    var inputSource = "PowerTelemetryData.SystemPowerIn"
    var remainingWh: Double?
    var approximateTime: String?

    var awaitingTime: Bool { state == .draining && minutes == nil }

    var statusTime: String {
        switch state {
        case .full: return "Full"
        case .plugged: return "Plugged in"
        case .charging: return minutes == nil ? "Charging…" : "\(duration) until full"
        case .draining:
            if minutes != nil { return "\(duration) left" }
            return approximateTime.map { "\($0) left" } ?? "Estimating…"
        case .unknown: return "Status unavailable"
        }
    }

    var systemRate: String? {
        systemWatts.map { $0.formatted(.number.precision(.fractionLength(1))) + " W" }
    }

    struct Draw {
        enum Kind: String {
            case input = "Mac input"
            case pack = "Battery draw"
            case load = "System draw"
        }
        let kind: Kind
        let watts: Double
        let sensor: String
        var rate: String { watts.formatted(.number.precision(.fractionLength(1))) + " W" }
    }

    var draw: Draw? {
        if state == .draining, let watts {
            return Draw(kind: .pack, watts: watts, sensor: currentSensor)
        }
        if onAdapter || state == .charging, let inputWatts {
            return Draw(kind: .input, watts: inputWatts, sensor: inputSource)
        }
        return systemWatts.map { Draw(kind: .load, watts: $0, sensor: systemSource) }
    }

    static func fresh(_ updated: Int?, now: TimeInterval) -> Bool {
        guard let updated else { return true }
        return (-2...90).contains(now - Double(updated))
    }

    mutating func applyPower(loadMW: Int?, inputMW: Int?, fresh: Bool, sensor: (String) -> Double?) {
        telemetryMW = loadMW
        self.inputMW = inputMW
        func live(_ key: String) -> Double? {
            guard let value = sensor(key), (0.1...500).contains(value) else { return nil }
            return value
        }
        if onAdapter || state == .charging {
            inputWatts = live("PDTR")
            inputSource = inputWatts == nil ? "PowerTelemetryData.SystemPowerIn" : "SMC PDTR"
            if inputWatts == nil, fresh { inputWatts = Self.systemLoad(inputMW) }
        }
        systemWatts = live("PSTR")
        systemSource = systemWatts == nil ? "PowerTelemetryData.SystemLoad" : "SMC PSTR"
        if systemWatts == nil, fresh { systemWatts = Self.systemLoad(loadMW) }
    }

    func menuTitle(percent: Bool, time: Bool, power: Bool) -> String {
        [percent ? level : nil, time ? statusTime : nil, power ? draw?.rate ?? "— W" : nil]
            .compactMap { $0 }.joined(separator: "  ")
    }

    static func systemLoad(_ milliwatts: Int?) -> Double? {
        guard let milliwatts, (100...500_000).contains(milliwatts) else { return nil }
        return Double(milliwatts) / 1_000
    }

    static func sensorWatts(type: String, bytes: [UInt8]) -> Double? {
        let watts: Double
        switch (type, bytes.count) {
        case ("ioft", 8):
            watts = Double(UInt64(littleEndian: bytes.withUnsafeBytes { $0.loadUnaligned(as: UInt64.self) })) / 65536
        case ("flt ", 4):
            watts = Double(bytes.withUnsafeBytes { $0.loadUnaligned(as: Float.self) })
        case ("sp78", 2), ("sp96", 2), ("sp87", 2):
            let raw = Int16(bitPattern: UInt16(bytes[0]) << 8 | UInt16(bytes[1]))
            watts = Double(raw) / (type == "sp78" ? 256 : type == "sp96" ? 64 : 128)
        default: return nil
        }
        return watts.isFinite && watts > 0 && watts <= 500 ? watts : nil
    }

    static func signedCurrent(_ raw: Int64?) -> Int64? {
        guard let raw else { return nil }
        let value = (0...Int64(UInt32.max)).contains(raw) ? Int64(Int32(truncatingIfNeeded: raw)) : raw
        return (-30_000...30_000).contains(value) ? value : nil
    }

    init(current: Int?, maximum: Int?, onAC: Bool?, charging: Bool?, charged: Bool?,
         emptyMinutes: Int?, fullMinutes: Int?, millivolts: Int? = nil, milliamps: Int64? = nil) {
        if let current, let maximum, maximum > 0, (0...maximum).contains(current) {
            percent = Int(100 * Double(current) / Double(maximum))
        } else {
            percent = nil
        }

        switch (onAC, charging) {
        case (false, _): state = .draining
        case (true, true): state = .charging
        case (true, false): state = charged == true || percent == 100 ? .full : .plugged
        default: state = .unknown
        }
        let estimate = state == .draining ? emptyMinutes : state == .charging ? fullMinutes : nil
        minutes = estimate.flatMap { (1..<65535).contains($0) ? $0 : nil }

        if milliamps == 0, state == .plugged || state == .full {
            watts = 0
            return
        }
        guard let millivolts, (5_000...25_000).contains(millivolts),
              let milliamps, (-30_000...30_000).contains(milliamps),
              milliamps < 0 ? [.draining, .plugged, .full].contains(state) : state == .charging,
              milliamps != 0 else {
            watts = nil
            return
        }
        let magnitude = Double(millivolts) * Double(abs(milliamps)) / 1_000_000
        watts = (0.05...250).contains(magnitude) ? magnitude : nil
    }

    func chargingStatus(holding: Bool) -> String {
        switch state {
        case .full: return "Charged"
        case .charging: return "Charging"
        case .plugged: return holding ? "On hold for Optimized Battery Charging" : "Not charging"
        case .draining: return "On battery"
        case .unknown: return "Charging status unavailable"
        }
    }

    var level: String { percent.map { "\($0)%" } ?? "—" }
    var symbol: String {
        if state == .charging { return "battery.100percent.bolt" }
        return "battery.\(((percent ?? 0) + 12) / 25 * 25)percent"
    }
    var rateLabel: String {
        if watts == 0 { return "Battery idle" }
        if state == .charging { return "Charge rate" }
        return state == .draining || watts != nil ? "Battery draw" : "Battery flow"
    }
    var estimateLabel: String {
        switch state {
        case .charging: return "Est. time to full"
        case .draining: return "Est. time left"
        default: return "Power source"
        }
    }
    var duration: String {
        if state == .plugged || state == .full { return "Adapter" }
        guard let minutes else { return "—" }
        return [minutes / 60 > 0 ? "\(minutes / 60)h" : nil,
                minutes % 60 > 0 ? "\(minutes % 60)m" : nil].compactMap { $0 }.joined(separator: " ")
    }
    var clock: String? {
        minutes.map { "\($0 / 60):" + String(format: "%02d", $0 % 60) }
    }
    var onAdapter: Bool { state == .plugged || state == .full }
    var rate: String {
        guard let watts else { return "—" }
        return watts.formatted(.number.precision(.fractionLength(watts < 10 ? 1 : 0))) + " W"
    }
    var summary: String {
        var fields = [percent.map { "\($0) percent" } ?? "Level unavailable", state.rawValue]
        if let minutes { fields.append("\(estimateLabel): \(minutes) minutes") }
        else if let approximateTime { fields.append("Time left at recent draw: \(approximateTime)") }
        if let draw { fields.append("\(draw.kind.rawValue): \(draw.rate)") }
        if draw?.kind == .input, state == .charging || (watts ?? 0) > 0, let systemRate {
            fields.append("System draw: \(systemRate)")
        }
        if draw?.kind != .pack, watts != nil { fields.append("\(rateLabel): \(rate)") }
        return fields.joined(separator: ", ")
    }
}
