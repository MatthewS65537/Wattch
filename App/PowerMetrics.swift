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
