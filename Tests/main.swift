import Foundation

func icon(_ level: Int?, _ state: Battery.State, lowPower: Bool = false) -> StatusBattery {
    StatusBattery(level: level, state: state, digits: true, lowPower: lowPower)
}

let ordinary = icon(21, .draining)
let saving = icon(21, .draining, lowPower: true)
precondition(ordinary != saving && ordinary.tone == .neutral && saving.tone == .lowPower)
precondition(icon(20, .draining).tone == .warning)
precondition(icon(0, .draining, lowPower: true).tone == .warning)
precondition(icon(10, .charging).tone == .charging)
precondition(icon(10, .charging, lowPower: true).tone == .lowPower)
precondition(icon(10, .plugged).tone == .neutral && icon(100, .full).tone == .neutral)
precondition(icon(nil, .draining).tone == .neutral && icon(nil, .unknown).tone == .neutral)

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
var gpuEnergy = EnergyDelta()
precondition(Battery.sensorWatts(type: "ioft", bytes: [0,128,2,0,0,0,0,0]) == 2.5)
precondition(Battery.sensorWatts(type: "ioft", bytes: [0,128,2,0]) == nil)
precondition(Battery.sensorWatts(type: "ioft", bytes: Array(repeating: 255, count: 8)) == nil)
precondition(Details().optimizedStatus == "Not reported")
precondition(Details(optimizedEngaged: false).optimizedStatus == "No active hold")
precondition(Details(optimizedEngaged: true).optimizedStatus == "Charging on hold")
precondition(reading(true, charged: true, level: 100).chargingStatus(holding: false) == "Charged")
precondition(plugged.chargingStatus(holding: false) == "Not charging")
precondition(plugged.chargingStatus(holding: true) == "On hold for Optimized Battery Charging")
precondition(charging.chargingStatus(holding: true) == "Charging" && draining.chargingStatus(holding: true) == "On battery")
precondition(reading(nil).chargingStatus(holding: false) == "Charging status unavailable")
let partial = Details(cycles: 30_000, designCapacity: 6249, fullCapacity: 5368, millivolts: 12840, health: "Good", adapterWatts: 94)
precondition(partial.capacityPercent == 86)
precondition(Stat.popoverOrder.count == Stat.allCases.count && Set(Stat.popoverOrder) == Set(Stat.allCases))
for stat in Stat.allCases {
    precondition(stat.reported(by: partial, state: .full) == [.health: true, .condition: true, .cycles: false, .mode: nil,
        .temperature: false, .charger: true, .remaining: false, .fullCharge: true, .design: true][stat]!)
    precondition(stat == .mode || stat.reported(by: Details(), state: .plugged) == false)
}
precondition(Stat.charger.reported(by: Details(), state: .draining) == true)
let snapChoices: [PowerMode] = [.low, .automatic, .high]
precondition(PowerMode.snap(-10, width: 300, choices: snapChoices) == .low)
precondition(PowerMode.snap(100, width: 300, choices: snapChoices) == .automatic)
precondition(PowerMode.snap(320, width: 300, choices: snapChoices) == .high)
precondition(PowerMode.snap(255, width: 300, choices: [.low, .automatic]) == .automatic)
precondition(PowerMode.snap(5, width: 0, choices: snapChoices) == nil)
precondition(gpuEnergy.watts(counter: 1000, unit: "mJ", time: 0) == nil)
precondition(gpuEnergy.watts(counter: 9000, unit: "mJ", time: 2) == 4)
precondition(gpuEnergy.watts(counter: 9000, unit: "mJ", time: 4) == nil)
precondition(gpuEnergy.watts(counter: 500, unit: "mJ", time: 6) == nil)
precondition(gpuEnergy.watts(counter: 600, unit: "unknown", time: 8) == nil)
precondition(gpuEnergy.watts(counter: 700, unit: "unknown", time: 10) == nil)
var history = History()
for i in 0...3600 {
    history.record(draining, at: start.addingTimeInterval(Double(i)))
}
precondition(history.samples.count == 181)
var powered = charging
powered.applyPower(loadMW: 12000, inputMW: 36000, fresh: true) { $0 == "PDTR" ? 41.7 : 17.5 }
history.record(powered, at: start.addingTimeInterval(3601))
precondition(history.samples.count == 1 && history.samples.first?.watts == 41.7)
precondition(powered.watts == 24 && powered.systemWatts == 17.5 && powered.draw?.kind == .input)
precondition(powered.compactTitle(preferences: [Preference.menuWatts: true]) == "41.7W")
powered.inputWatts = 43
history.record(powered, at: start.addingTimeInterval(3602))
precondition(history.samples.map(\.watts) == [43])
powered.applyPower(loadMW: 12000, inputMW: 36000, fresh: true) { _ in 0 }
history.record(powered, at: start.addingTimeInterval(3611))
precondition(history.samples.map(\.watts) == [36] && powered.systemWatts == 12)
powered.applyPower(loadMW: 12000, inputMW: 0, fresh: true) { _ in nil }
precondition(powered.draw?.kind == .load && powered.draw?.watts == 12)
powered.applyPower(loadMW: 12000, inputMW: 36000, fresh: false) { _ in .nan }
precondition(powered.draw == nil && powered.watts == 24)
precondition(Battery.fresh(10, now: 75) && !Battery.fresh(10, now: 101))
var unplugged = reading(minutes: nil)
unplugged.remainingWh = 42
unplugged.applyPower(loadMW: 10000, inputMW: 36000, fresh: true) { key in
    precondition(key == "PSTR")
    return 21
}
precondition(history.record(unplugged, at: start.addingTimeInterval(3621))?.approximateTime == "≈5h")
precondition(history.samples.map(\.watts) == [8.4] && unplugged.draw?.kind == .pack)
var acFull = reading(true, charged: true, level: 100, current: 0)
acFull.applyPower(loadMW: 12279, inputMW: 12279, fresh: false) { $0 == "PDTR" ? 23.1 : 12.3 }
precondition(acFull.draw?.watts == 23.1 && acFull.watts == 0 && acFull.statusTime == "Full")
history.record(nil, at: start)
precondition(history.samples.isEmpty)
print("Battery states, estimates, power validation and bounded history passed")

var firstRead = reading(level: 100, minutes: nil, current: nil)
firstRead.systemWatts = 12.9
firstRead.remainingWh = Details.remainingEnergy(["AppleRawCurrentCapacity": 5375, "AppleRawMaxCapacity": 5375],
                                               percent: 100, millivolts: 12000)
var live = History()
let firstEstimate = live.record(firstRead, at: start)!
precondition(firstEstimate.watts == nil && firstEstimate.statusTime == "≈5h left" && firstEstimate.minutes == nil)
precondition(live.label == "System draw" && live.samples.map(\.watts) == [12.9])
precondition(Details.remainingEnergy(["MaxCapacity": 100], percent: 70, millivolts: 12000) == nil)
precondition(Details.remainingEnergy(["AppleRawMaxCapacity": 5000], percent: 50, millivolts: 12000) == 30)
precondition(Details.remainingEnergy(["AppleRawMaxCapacity": 5000], percent: 0, millivolts: 12000) == nil)
precondition(Details.remainingEnergy(["AppleRawMaxCapacity": 5000], percent: 50, millivolts: 0) == nil)
var changed = firstRead
changed.systemWatts = 30.1
precondition(live.record(changed, at: start.addingTimeInterval(10))?.approximateTime == "≈3h")
precondition(live.record(firstRead, at: start.addingTimeInterval(80))?.approximateTime == "≈5h")
changed.systemSource = "SMC PSTR"
live.record(changed, at: start.addingTimeInterval(90))
precondition(live.samples.count == 1)
precondition(live.record(draining, at: start.addingTimeInterval(100))?.statusTime == "5h 20m left")
precondition(live.label == "Battery draw" && live.samples.map(\.watts) == [8.4])
live.record(charging, at: start.addingTimeInterval(110))
precondition(live.samples.isEmpty && live.label.isEmpty && charging.draw == nil)
live.record(firstRead, at: start.addingTimeInterval(120))
precondition(live.samples.count == 1)
var lost = firstEstimate
lost.systemWatts = nil
precondition(live.record(lost, at: start.addingTimeInterval(130))?.statusTime == "Estimating…")
precondition(live.samples.isEmpty)
lost = firstRead
lost.remainingWh = nil
precondition(live.record(lost, at: start.addingTimeInterval(140))?.approximateTime == nil)
print("First-snapshot estimate, 60-second window, missing inputs and source isolation passed")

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
precondition(Details.remaining(["CurrentCapacity": 78, "MaxCapacity": 100, "AppleRawMaxCapacity": 5000]) == nil)
precondition(Details.remaining(["AppleRawCurrentCapacity": 52, "AppleRawMaxCapacity": 4900]) == 52)
precondition(Details.remaining(["CurrentCapacity": 0, "MaxCapacity": 4900]) == 0)
precondition(Details.remaining(["CurrentCapacity": 5001, "MaxCapacity": 4900]) == nil)
precondition(Details.ratedCapacity(100) == nil && Details.ratedCapacity(5000) == 5000)
let us = Locale(identifier: "en_US")
let uk = Locale(identifier: "en_GB")
precondition(TemperatureScale.system.display(20, locale: us).contains("68"))
precondition(TemperatureScale.system.display(20, locale: uk).contains("20"))
precondition(TemperatureScale.celsius.display(20, locale: us) == "20 °C")
precondition(TemperatureScale.fahrenheit.display(20, locale: uk) == "68 °F")
precondition(Preference.defaults.count == 6 + Stat.allCases.count)
precondition(Preference.defaults[Preference.menuPercent] as? Bool == true)
precondition(Preference.defaults[Preference.menuWatts] as? Bool == false)
print("Battery health, capacity, CPU %/h conversion and preference defaults passed")

var gapped = History()
for second in stride(from: 0, through: 300, by: 10) {
    gapped.record(draining, at: start.addingTimeInterval(Double(second)))
}
gapped.record(draining, at: start.addingTimeInterval(600))
for second in stride(from: 800, through: 830, by: 10) {
    gapped.record(draining, at: start.addingTimeInterval(Double(second)))
}
precondition(gapped.runs.map(\.count) == [31, 1, 4] && gapped.peak == 8.4)
precondition(History().runs.isEmpty && History().peak == 0)
var pruned = History()
for second in stride(from: 0, through: 2000, by: 7) {
    pruned.record(draining, at: start.addingTimeInterval(Double(second)))
}
precondition(pruned.samples.first!.date >= start.addingTimeInterval(2000 - 900 - 7))
precondition(pruned.samples.allSatisfy { start.addingTimeInterval(1995).timeIntervalSince($0.date) <= 900 })

var modes = ModeCache()
precondition(modes.mode(for: "true-false", at: 10) == nil)
modes.store(.high, for: "true-false", at: 10)
precondition(modes.mode(for: "true-false", at: 69) == .high)
precondition(modes.mode(for: "true-false", at: 70) == nil && modes.mode(for: "false-false", at: 20) == nil)
precondition(modes.mode(for: "true-false", at: 5) == nil)

func cpu(_ pid: Int32, _ joules: UInt64, _ uptime: UInt64) -> CPUSample {
    CPUSample(pid: pid, start: 1, energy: joules, uptime: uptime)
}
let before = Dictionary(uniqueKeysWithValues: (1...20).map { ($0, cpu($0, 1, 1_000_000_000)) })
var after = Dictionary(uniqueKeysWithValues: (1...20).map {
    ($0, cpu($0, 1 + UInt64($0) * 100_000_000, 6_000_000_000))
})
after[21] = cpu(21, 9_000_000_000, 6_000_000_000)
after[5] = cpu(5, 0, 6_000_000_000)
let ranked = CPUSample.top(3, current: after, prior: before)
precondition(ranked.map(\.pid) == [20, 19, 18] && abs(ranked[0].watts - 0.4) < 1e-9)
precondition(CPUSample.top(3, current: after, prior: [:]).isEmpty)
precondition(CPUSample.top(30, current: after, prior: before).count == 19)

precondition(Battery.signedCurrent(4_294_966_596) == -700)
precondition(Battery.signedCurrent(65_535) == nil)
precondition(Battery.systemLoad(7421) == 7.421 && Battery.systemLoad(0) == nil)
let idle = reading(true, charged: true, level: 100, current: 0)
precondition(idle.watts == 0 && idle.rateLabel == "Battery idle" && idle.duration == "Adapter")
var loaded = idle
loaded.systemWatts = Battery.systemLoad(16850)
precondition(loaded.statusTime == "Full" && loaded.watts == 0 && loaded.systemWatts == 16.85)
precondition(loaded.systemRate != loaded.rate && idle.systemRate == nil)
precondition(loaded.menuTitle(percent: true, time: true, power: true) == "100%  Full  " + loaded.systemRate!)
precondition(idle.menuTitle(percent: false, time: false, power: true) == "— W")
precondition(charging.menuTitle(percent: false, time: true, power: false) == "1h 25m until full")
precondition(draining.statusTime == "5h 20m left" && charging.statusTime == "1h 25m until full")
precondition(plugged.statusTime == "Plugged in" && reading(minutes: nil).statusTime == "Estimating…")
precondition(Battery.sensorWatts(type: "flt ", bytes: [0, 0, 128, 65]) == 16)
precondition(Battery.sensorWatts(type: "flt ", bytes: [0, 0, 128, 127]) == nil)
precondition(Battery.sensorWatts(type: "sp78", bytes: [4, 128]) == 4.5)
precondition(Battery.sensorWatts(type: "sp78", bytes: [0, 0]) == nil)
let ac = "Capabilities for AC Power:\n lowpowermode\n highpowermode"
let mobile = "Capabilities for Battery Power:\n lowpowermode"
let pro = ModeProfile(capabilities: ac, live: " powermode 0")
precondition(pro?.command(.high) == "/usr/bin/pmset -c powermode 2")
precondition(pro?.command(.unknown) == nil)
let basic = ModeProfile(capabilities: mobile, live: " lowpowermode 0")
precondition(basic?.command(.low) == "/usr/bin/pmset -b lowpowermode 1")
precondition(basic?.command(.automatic) == "/usr/bin/pmset -b lowpowermode 0")
precondition(basic?.command(.high) == nil)
precondition(ModeProfile(capabilities: mobile, live: "powermode 0") == nil)
precondition(ModeProfile(capabilities: ac, live: "powermode 20") == nil)
precondition(reading(true, charged: true, level: 100, current: nil).watts == nil)
let json = #"{"SPPowerDataType":[{"sppower_battery_health_info":{"sppower_battery_cycle_count":232,"sppower_battery_health":"Good","sppower_battery_health_maximum_capacity":"93\u00A0%"}}]}"#
let report = Details.profile(Data(json.utf8))
precondition(report?.capacityPercent == 93 && report?.condition == "Normal" && report?.cycleCount == 232)
precondition(Details.profile(Data("{}".utf8)) == nil)
let child = CPUSample(pid: 15, start: 56, energy: 10, uptime: baseline.uptime, owner: 12)
var later = CPUSample(pid: 15, start: 56, energy: 500_000_010, uptime: next.uptime, owner: 12, ticks: 100_000_000)
func totals() -> AppTotals? {
    AppTotals.collect([12: next, 15: later], since: [12: baseline, 15: child], nanosecondsPerTick: 1)[12]
}
precondition(totals()?.helpers == 1 && totals()?.watts == 1.3 && totals()?.cpu == 2)
later.owner = 13
precondition(totals()?.helpers == 0 && totals()?.watts == 1.2)
print("Idle AC, sensor units, System Information, helper attribution and CPU time passed")

let suite = UserDefaults(suiteName: "wattch-tests")!
suite.removePersistentDomain(forName: "wattch-tests")
Preference.register(in: suite)
let initial = Preference.snapshot(suite)
suite.set(true, forKey: Preference.appsExpanded)
suite.set("x", forKey: "NSStatusItem Preferred Position Item-0")
precondition(Preference.snapshot(suite) == initial)
suite.set(true, forKey: Preference.menuWatts)
precondition(Preference.snapshot(suite) != initial && Preference.snapshot(suite)[Preference.menuWatts] == true)
precondition(initial.count == 6 + Stat.allCases.count)
let statusKeys = [Preference.menuUntilFull, Preference.menuTimeLeft]
precondition(statusKeys.allSatisfy { initial[$0] == true })
suite.set(false, forKey: Preference.menuTime)
Preference.register(in: suite)
precondition(statusKeys.allSatisfy { !suite.bool(forKey: $0) })
suite.set(true, forKey: "menu.full")
suite.set(true, forKey: Preference.menuUntilFull)
let reopened = UserDefaults(suiteName: "wattch-tests")!
Preference.register(in: reopened)
precondition(statusKeys.map { reopened.bool(forKey: $0) } == [true, false])
precondition(Preference.snapshot(reopened)["menu.full"] == nil)
func statusSample(_ ac: Bool, _ charging: Bool, _ percent: Int, _ minutes: Int?) -> Battery {
    Battery(current: percent, maximum: 100, onAC: ac, charging: charging, charged: nil,
            emptyMinutes: minutes, fullMinutes: minutes)
}
var projected = firstEstimate
projected.systemWatts = nil
for (sample, key, expected) in [
    (statusSample(true, false, 100, nil), Preference.menuUntilFull, ""),
    (statusSample(true, true, 75, 65), Preference.menuUntilFull, "1:05 to full"),
    (statusSample(true, true, 75, -1), Preference.menuUntilFull, ""),
    (statusSample(true, false, 75, 65), Preference.menuUntilFull, ""),
    (statusSample(false, false, 75, 155), Preference.menuTimeLeft, "2:35 left"),
    (projected, Preference.menuTimeLeft, "≈5h left"),
    (Battery(current: nil, maximum: nil, onAC: nil, charging: nil, charged: nil,
             emptyMinutes: nil, fullMinutes: nil), Preference.menuTimeLeft, ""),
    (statusSample(false, false, 75, 0), Preference.menuTimeLeft, "")
] {
    precondition(sample.compactTitle(preferences: initial) == expected)
    for enabled in statusKeys {
        precondition(sample.compactTitle(preferences: [enabled: true]) == (key == enabled ? expected : ""))
    }
    precondition(sample.compactTitle(preferences: [Preference.menuWatts: true]) == "—W")
    var measured = sample
    measured.systemWatts = 12
    precondition(measured.compactTitle(preferences: [key: true, Preference.menuWatts: true]) ==
                 (expected.isEmpty ? "12W load" : expected + "  12W load"))
}
suite.removePersistentDomain(forName: "wattch-tests")
print("Trace runs, pruning, power mode cache, top-app ranking and preference filtering passed")
