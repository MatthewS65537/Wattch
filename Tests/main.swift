import Foundation

func reading(_ ac: Bool? = false, charging: Bool? = false, charged: Bool? = false,
             level: Int? = 72, max: Int? = 100, minutes: Int? = 320, current: Int64? = -700) -> Battery {
    Battery(current: level, maximum: max, onAC: ac, charging: charging, charged: charged,
            emptyMinutes: minutes, fullMinutes: 85, millivolts: 12000, milliamps: current)
}

let draining = reading()
precondition(draining.level == "72%" && draining.duration == "5h 20m")
precondition(draining.watts == 8.4 && draining.state == .draining)
let charging = reading(true, charging: true, current: 2000)
precondition(charging.watts == 24 && charging.duration == "1h 25m")
precondition(charging.state == .charging && charging.symbol.contains("bolt"))
let plugged = reading(true)
precondition(plugged.state == .plugged && plugged.minutes == nil && plugged.watts == 8.4)
precondition(reading(true, charged: true, level: 100).state == .full)
precondition(reading(nil).state == .unknown && reading(nil).watts == nil)
precondition(reading(level: 36, max: 50).percent == 72)
precondition(reading(level: 101).percent == nil && reading(max: 0).percent == nil)
precondition(reading(level: nil).percent == nil && reading(level: 0).percent == 0)
for bad in [-1, 0, 65535, Int.max] {
    precondition(reading(minutes: bad).minutes == nil)
}
for bad: Int64 in [0, Int64.min, 65535, 2000, -30000] {
    precondition(reading(current: bad).watts == nil)
}
precondition(reading(true, charging: true).watts == nil)
let start = Date(timeIntervalSince1970: 0)
var history = History()
for i in 0...3600 {
    history.record(draining, at: start.addingTimeInterval(Double(i)))
}
precondition(history.samples.count == 181)
history.record(charging, at: start.addingTimeInterval(3601))
precondition(history.samples.count == 1 && history.samples.first?.watts == 24)
history.record(nil, at: start)
precondition(history.samples.isEmpty)
print("Battery states, estimates, power validation and bounded history passed")

precondition(PowerMode.detect(lowPower: false, liveSettings: "Currently in use:\n powermode    2\n") == .high)
precondition(PowerMode.detect(lowPower: true, liveSettings: "powermode 2") == .low)
precondition(PowerMode.detect(lowPower: false, liveSettings: "powermode 0") == .automatic)
precondition(PowerMode.detect(lowPower: false, liveSettings: "lowpowermode 1") == .low)
for unknown in ["", "lowpowermode 0", "powermode 20", "powermode 2 corrupted", "otherpowermode 2"] {
    precondition(PowerMode.detect(lowPower: false, liveSettings: unknown) == .unknown)
}
let baseline = CPUSample(pid: 12, start: 44, energy: 100, uptime: 1_000_000_000)
let next = CPUSample(pid: 12, start: 44, energy: 6_000_000_100, uptime: 6_000_000_000)
precondition(next.watts(since: baseline) == 1.2)
for invalid in [
    CPUSample(pid: 13, start: 44, energy: 1000, uptime: next.uptime),
    CPUSample(pid: 12, start: 45, energy: 1000, uptime: next.uptime),
    CPUSample(pid: 12, start: 44, energy: 90, uptime: next.uptime),
    CPUSample(pid: 12, start: 44, energy: 1000, uptime: 22_000_000_000),
    baseline
] {
    precondition(invalid.watts(since: baseline) == nil)
}
print("Live power mode and per-app CPU energy validation passed")

precondition(draining.clock == "5:20" && reading(minutes: 65).clock == "1:05" && plugged.clock == nil)
precondition(plugged.onAdapter && !draining.onAdapter && !charging.onAdapter)

let pack = Details(cycles: 213, designCapacity: 4_382, fullCapacity: 4_120, millivolts: 12_000,
                   health: "Good", healthCondition: nil, temperature: 3_055, adapterWatts: 96)
precondition(pack.capacityPercent == 94 && pack.condition == "Normal" && pack.cycleCount == 213)
precondition(pack.celsius == 30.55 && pack.charger == 96)
let cpuShare = pack.percentPerHour(watts: 1.6)!
precondition(abs(cpuShare - 1.6 / 12 / 4.12 * 100) < 1e-9)
precondition(Details.percentPerHour(cpuShare) == "3.2%/h")
precondition(Details.percentPerHour(0.04) == "<0.1%/h" && Details.percentPerHour(12.4) == "12%/h")
precondition(Details(health: "Good", healthCondition: "Check Battery").condition == "Service recommended")
precondition(Details(health: "Fair").condition == "Limited capacity")
precondition(Details(health: "Poor").condition == "Service recommended")
precondition(Details(health: "Unexpected").condition == nil && Details().condition == nil)
precondition(Details(designCapacity: 4_382, fullCapacity: 100).capacityPercent == nil)
precondition(Details(designCapacity: 0, fullCapacity: 4_000).capacityPercent == nil)
precondition(Details(designCapacity: 4_000, fullCapacity: 4_120).capacityPercent == 103)
precondition(Details(cycles: -1, temperature: 99_999, adapterWatts: 0).cycleCount == nil)
precondition(Details(temperature: 99_999).celsius == nil && Details(adapterWatts: 0).charger == nil)
precondition(Details(fullCapacity: 4_120).percentPerHour(watts: 1) == nil)
precondition(Details(fullCapacity: 4_120, millivolts: 900).percentPerHour(watts: 1) == nil)
precondition(Details(fullCapacity: 100, millivolts: 12_000).percentPerHour(watts: 1) == nil)
precondition(pack.percentPerHour(watts: -1) == nil)
precondition(Stat.allCases.filter(\.enabledByDefault) == [.health, .condition, .cycles])
precondition(Preference.defaults.count == 6 + Stat.allCases.count)
precondition(Preference.defaults[Preference.menuPercent] as? Bool == true)
precondition(Preference.defaults[Preference.menuWatts] as? Bool == false)
print("Battery health, capacity, CPU %/h conversion and preference defaults passed")
