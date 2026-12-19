import Foundation

enum PowerMode: String {
    case automatic = "Automatic"
    case high = "High Power"
    case low = "Low Power"
    case unknown = "Mode unavailable"

    static func detect(lowPower: Bool, liveSettings: String) -> Self {
        if lowPower { return .low }
        for line in liveSettings.split(whereSeparator: \.isNewline) {
            let fields = line.split(whereSeparator: \.isWhitespace)
            guard fields.count == 2 else { continue }
            switch (fields[0], fields[1]) {
            case ("powermode", "2"): return .high
            case ("powermode", "1"), ("lowpowermode", "1"): return .low
            case ("powermode", "0"): return .automatic
            default: continue
            }
        }
        return .unknown
    }
}

struct CPUSample {
    let pid: Int32
    let start: UInt64
    let energy: UInt64
    let uptime: UInt64

    func watts(since earlier: CPUSample) -> Double? {
        guard pid == earlier.pid, start == earlier.start, start > 0,
              energy > earlier.energy, uptime > earlier.uptime else { return nil }
        let nanoseconds = uptime - earlier.uptime
        guard (1_000_000_000...15_000_000_000).contains(nanoseconds) else { return nil }
        return Double(energy - earlier.energy) / Double(nanoseconds)
    }
}
