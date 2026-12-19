import Foundation

struct EnergyDelta {
    private var last: (counter: Int64, unit: String, time: TimeInterval)?

    mutating func watts(counter: Int64, unit: String, time: TimeInterval) -> Double? {
        guard counter >= 0 else { last = nil; return nil }
        defer { last = (counter, unit, time) }
        guard let last, last.unit == unit, counter > last.counter,
              (0.5...15).contains(time - last.time) else { return nil }
        let scale: Double
        switch unit {
        case "nJ": scale = 1e-9
        case "uJ", "µJ": scale = 1e-6
        case "mJ": scale = 1e-3
        case "J": scale = 1
        default: return nil
        }
        let result = Double(counter - last.counter) * scale / (time - last.time)
        return result <= 500 ? result : nil
    }
}

enum PowerMode: String {
    case automatic = "Automatic"
    case high = "High Power"
    case low = "Low Power"
    case unknown = "Mode unavailable"

    static func snap(_ x: CGFloat, width: CGFloat, choices: [Self]) -> Self? {
        guard width > 0, !choices.isEmpty, x.isFinite else { return nil }
        let fraction = min(1, max(0, x / width))
        return choices[min(choices.count - 1, Int(fraction * CGFloat(choices.count)))]
    }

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

struct ModeProfile: Equatable {
    let battery: Bool
    let high: Bool
    let combined: Bool

    init?(capabilities: String, live: String) {
        let lines = capabilities.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }
        switch lines.first {
        case "Capabilities for Battery Power:": battery = true
        case "Capabilities for AC Power:": battery = false
        default: return nil
        }
        func valid(_ key: String, values: [Substring]) -> Bool {
            live.split(whereSeparator: \.isNewline).contains {
                let pair = $0.split(whereSeparator: \.isWhitespace)
                return pair.count == 2 && pair[0] == key && values.contains(pair[1])
            }
        }
        combined = valid("powermode", values: ["0", "1", "2"])
        high = combined && lines.contains("highpowermode")
        guard lines.contains("lowpowermode"),
              combined ? (high || lines.contains("powermode")) : valid("lowpowermode", values: ["0", "1"]) else { return nil }
    }

    var source: String { battery ? "battery" : "power adapter" }

    func command(_ target: PowerMode) -> String? {
        guard target != .unknown, target != .high || high else { return nil }
        let value = target == .automatic ? 0 : target == .low ? 1 : 2
        return "/usr/bin/pmset \(battery ? "-b" : "-c") \(combined ? "powermode" : "lowpowermode") \(value)"
    }
}

struct CPUSample {
    let pid: Int32
    let start: UInt64
    let energy: UInt64
    let uptime: UInt64
    var owner: Int32?
    var ticks: UInt64 = 0

    func watts(since earlier: CPUSample) -> Double? {
        guard pid == earlier.pid, start == earlier.start, start > 0,
              energy > earlier.energy, uptime > earlier.uptime else { return nil }
        let nanoseconds = uptime - earlier.uptime
        guard (1_000_000_000...15_000_000_000).contains(nanoseconds) else { return nil }
        return Double(energy - earlier.energy) / Double(nanoseconds)
    }
}

struct AppTotals {
    var watts = 0.0
    var cpu = 0.0
    var helpers = 0

    static func collect(_ current: [Int32: CPUSample], since prior: [Int32: CPUSample],
                        nanosecondsPerTick: Double) -> [Int32: Self] {
        var totals = [Int32: Self]()
        for (pid, sample) in current {
            let owner = sample.owner ?? pid
            guard let old = prior[pid], old.owner == sample.owner,
                  old.start == sample.start, sample.start > 0, sample.uptime > old.uptime,
                  (1_000_000_000...15_000_000_000).contains(sample.uptime - old.uptime),
                  sample.ticks >= old.ticks, sample.energy >= old.energy else { continue }
            if owner != pid {
                guard let app = current[owner], app.start == prior[owner]?.start else { continue }
                totals[owner, default: Self()].helpers += 1
            }
            totals[owner, default: Self()].watts += sample.watts(since: old) ?? 0
            totals[owner, default: Self()].cpu += Double(sample.ticks - old.ticks) * nanosecondsPerTick
                / Double(sample.uptime - old.uptime) * 100
        }
        return totals
    }
}

struct ModeCache {
    static let lifetime: TimeInterval = 60

    private var entry: (mode: PowerMode, key: String, time: TimeInterval)?

    func mode(for key: String, at time: TimeInterval) -> PowerMode? {
        guard let entry, entry.key == key, time >= entry.time, time - entry.time < Self.lifetime else { return nil }
        return entry.mode
    }

    mutating func store(_ mode: PowerMode, for key: String, at time: TimeInterval) {
        entry = (mode, key, time)
    }
}

extension CPUSample {
    static func top(_ count: Int, current: [Int32: CPUSample], prior: [Int32: CPUSample]) -> [(pid: Int32, watts: Double)] {
        top(count, values: current, score: { sample in
            prior[sample.pid].flatMap { sample.watts(since: $0) }
        })
    }

    static func top<T>(_ count: Int, values: [Int32: T], score: (T) -> Double?) -> [(pid: Int32, watts: Double)] {
        guard count > 0 else { return [] }
        var best: [(pid: Int32, watts: Double)] = []
        best.reserveCapacity(count + 1)
        for (pid, sample) in values {
            guard let watts = score(sample), watts > 0 else { continue }
            guard best.count < count || watts > best[best.count - 1].watts else { continue }
            let index = best.firstIndex { watts > $0.watts } ?? best.count
            best.insert((pid, watts), at: index)
            if best.count > count { best.removeLast() }
        }
        return best
    }
}
