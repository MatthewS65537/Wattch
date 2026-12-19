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

    mutating func record(_ battery: Battery?, at date: Date) {
        if state != battery?.state || date < (samples.last?.date ?? date) {
            samples.removeAll(keepingCapacity: true)
        }
        state = battery?.state
        let cutoff = date.addingTimeInterval(-Self.window)
        if let first = samples.first, first.date < cutoff {
            samples.removeFirst(samples.firstIndex { $0.date >= cutoff } ?? samples.count)
        }
        guard let watts = battery?.watts else { return }
        if let last = samples.last, date.timeIntervalSince(last.date) < 5 {
            return
        }
        if samples.capacity == 0 { samples.reserveCapacity(Int(Self.window / 5) + 1) }
        samples.append(Sample(date: date, watts: watts))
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
