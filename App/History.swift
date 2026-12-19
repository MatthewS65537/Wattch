import Foundation

struct History {
    struct Sample {
        let date: Date
        let watts: Double
    }

    private(set) var samples: [Sample] = []
    private var state: Battery.State?

    mutating func record(_ battery: Battery?, at date: Date) {
        if state != battery?.state || date < (samples.last?.date ?? date) {
            samples.removeAll(keepingCapacity: true)
        }
        state = battery?.state
        samples.removeAll { date.timeIntervalSince($0.date) > 900 }
        guard let watts = battery?.watts else { return }
        if let last = samples.last, date.timeIntervalSince(last.date) < 5 {
            return
        }
        samples.append(Sample(date: date, watts: watts))
    }
}
