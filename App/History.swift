import Foundation

struct History {
    struct Sample {
        let date: Date
        let watts: Double
    }

    static let window: TimeInterval = 900
    static let maxGap: TimeInterval = 120

    private(set) var samples: [Sample] = []
    private var state: Battery.State?
    private var source: String?
    private(set) var label = ""

    @discardableResult
    mutating func record(_ reading: Battery?, at date: Date) -> Battery? {
        guard var battery = reading else {
            self = History()
            return nil
        }
        battery.approximateTime = nil
        let system = battery.systemWatts != nil
        let sensor = system ? battery.systemSource : battery.currentSensor
        if state != battery.state || sensor != source || date < (samples.last?.date ?? date) {
            samples.removeAll(keepingCapacity: true)
        }
        state = battery.state
        source = sensor
        label = system ? "System draw" : battery.rateLabel
        guard let watts = battery.systemWatts ?? battery.watts, watts.isFinite, watts > 0 else {
            samples.removeAll(keepingCapacity: true)
            return battery
        }
        let cutoff = date.addingTimeInterval(-Self.window)
        if let first = samples.first, first.date < cutoff {
            samples.removeFirst(samples.firstIndex { $0.date >= cutoff } ?? samples.count)
        }
        if battery.awaitingTime, let wh = battery.remainingWh, wh > 0, watts >= 1 {
            let recent = samples.reversed().prefix { date.timeIntervalSince($0.date) <= 60 }
            let mean = (recent.reduce(watts) { $0 + $1.watts }) / Double(recent.count + 1)
            let minutes = 60 * wh / mean
            if minutes > 0, minutes <= 48 * 60 {
                let rounded = Int((minutes / 15).rounded()) * 15
                let hours = rounded / 60
                let remainder = rounded % 60
                let duration = [hours > 0 ? "\(hours)h" : nil, remainder > 0 ? "\(remainder)m" : nil]
                    .compactMap { $0 }.joined(separator: " ")
                battery.approximateTime = minutes < 15 ? "<15m" : "≈\(duration)"
            }
        }
        if let last = samples.last, date.timeIntervalSince(last.date) < 5 {
            return battery
        }
        if samples.capacity == 0 { samples.reserveCapacity(Int(Self.window / 5) + 1) }
        samples.append(Sample(date: date, watts: watts))
        return battery
    }

    var runs: [ArraySlice<Sample>] {
        var result: [ArraySlice<Sample>] = []
        var start = samples.startIndex
        for index in samples.indices.dropFirst()
        where samples[index].date.timeIntervalSince(samples[index - 1].date) > Self.maxGap {
            result.append(samples[start..<index])
            start = index
        }
        if !samples.isEmpty { result.append(samples[start...]) }
        return result
    }

    var peak: Double { samples.lazy.map(\.watts).max() ?? 0 }
}
