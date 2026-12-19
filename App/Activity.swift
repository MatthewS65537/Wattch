import AppKit
import IOKit
import SwiftUI

extension PowerMode {
    @MainActor static var cache = ModeCache()
    @MainActor static var profile: ModeProfile?

    @MainActor static func current() async -> Self {
        let cap = await outputOf("/usr/bin/pmset", ["-g", "cap"]) ?? Data()
        let data = await outputOf("/usr/bin/pmset", ["-g", "live"]) ?? Data()
        let text = String(decoding: data, as: UTF8.self)
        profile = ModeProfile(capabilities: String(decoding: cap, as: UTF8.self), live: text)
        let result = detect(lowPower: ProcessInfo.processInfo.isLowPowerModeEnabled, liveSettings: text)
        if result == .unknown, text.split(whereSeparator: \.isNewline).contains(where: {
            $0.split(whereSeparator: \.isWhitespace) == ["lowpowermode", "0"]
        }) { return .automatic }
        return result
    }
}

func outputOf(_ executable: String, _ arguments: [String], capture: Bool = true) async -> Data? {
    await Task.detached(priority: .utility) {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = arguments
        let output = Pipe()
        if capture { process.standardOutput = output } else { process.standardOutput = FileHandle.nullDevice }
        process.standardError = FileHandle.nullDevice
        process.standardInput = FileHandle.nullDevice
        do {
            try process.run()
            let data = capture ? output.fileHandleForReading.readDataToEndOfFile() : Data()
            process.waitUntilExit()
            return process.terminationStatus == 0 ? data : nil
        } catch { return nil }
    }.value
}

private struct AppRate: Identifiable {
    let id: Int32
    let name: String
    let icon: NSImage?
    let value: String
    let helpers: Int

    static func snapshot(_ roots: [Int32: String]) async -> [Int32: CPUSample] {
        var result = [Int32: CPUSample]()
        var children = [Int32](repeating: 0, count: 128)
        var path = [CChar](repeating: 0, count: 4096)
        func sample(_ pid: Int32, owner: Int32) {
            var usage = rusage_info_v6()
            let status = withUnsafeMutablePointer(to: &usage) { pointer in
                pointer.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) {
                    proc_pid_rusage(pid, RUSAGE_INFO_V6, $0)
                }
            }
            guard status == 0 else { return }
            result[pid] = CPUSample(pid: pid, start: usage.ri_proc_start_abstime,
                                    energy: usage.ri_energy_nj, uptime: DispatchTime.now().uptimeNanoseconds,
                                    owner: owner, ticks: usage.ri_user_time &+ usage.ri_system_time)
        }
        for (pid, bundle) in roots {
            if Task.isCancelled { break }
            sample(pid, owner: pid)
            guard !bundle.isEmpty, result[pid] != nil else { continue }
            let count = children.withUnsafeMutableBytes { proc_listchildpids(pid, $0.baseAddress, Int32($0.count)) }
            guard count > 0 else { continue }
            for child in children.prefix(Int(count)) where child > 0 && roots[child] == nil {
                let length = path.withUnsafeMutableBytes { proc_pidpath(child, $0.baseAddress, UInt32($0.count)) }
                if length > 0, String(cString: path).hasPrefix(bundle + "/") { sample(child, owner: pid) }
            }
        }
        return result
    }
}

final class EnergyCounter {
    private typealias Channels = @convention(c) (CFString, CFString?, UInt64, UInt64, UInt64) -> Unmanaged<CFDictionary>?
    private typealias Subscribe = @convention(c) (CFTypeRef?, CFMutableDictionary, UnsafeMutablePointer<Unmanaged<CFMutableDictionary>?>, UInt64, CFTypeRef?) -> Unmanaged<CFTypeRef>?
    private typealias Sample = @convention(c) (CFTypeRef, CFMutableDictionary, CFTypeRef?) -> Unmanaged<CFDictionary>?
    private typealias Label = @convention(c) (CFDictionary) -> Unmanaged<CFString>?
    private typealias Counter = @convention(c) (CFDictionary, Int32) -> Int64
    private static let library = dlopen("/usr/lib/libIOReport.dylib", RTLD_LAZY | RTLD_LOCAL)
    private let subscription: CFTypeRef
    private let channels: CFMutableDictionary
    private let sample: Sample
    private let name: Label
    private let unit: Label
    private let counter: Counter
    private var energy = EnergyDelta()
    let channel: String

    init?(_ names: [String]) {
        guard let library = Self.library else { return nil }
        func symbol<T>(_ key: String, _ type: T.Type) -> T? {
            guard let address = dlsym(library, key) else { return nil }
            return unsafeBitCast(address, to: type)
        }
        guard let copy = symbol("IOReportCopyChannelsInGroup", Channels.self),
              let subscribe = symbol("IOReportCreateSubscription", Subscribe.self),
              let sample = symbol("IOReportCreateSamples", Sample.self),
              let name = symbol("IOReportChannelGetChannelName", Label.self),
              let unit = symbol("IOReportChannelGetUnitLabel", Label.self),
              let counter = symbol("IOReportSimpleGetIntegerValue", Counter.self),
              let group = copy("Energy Model" as CFString, nil, 0, 0, 0)?.takeRetainedValue(),
              let request = CFDictionaryCreateMutableCopy(nil, 0, group),
              let items = (group as NSDictionary)["IOReportChannels"] as? [NSDictionary] else { return nil }
        let matches = items.filter { names.contains(name($0 as CFDictionary)?.takeUnretainedValue() as String? ?? "") }
        guard matches.count == 1, let item = matches.first,
              let channel = name(item as CFDictionary)?.takeUnretainedValue() else { return nil }
        self.channel = channel as String
        (request as NSMutableDictionary)["IOReportChannels"] = matches
        var subscribed: Unmanaged<CFMutableDictionary>?
        let handle = subscribe(nil, request, &subscribed, 0, nil)?.takeRetainedValue()
        let selected = subscribed?.takeRetainedValue()
        guard let handle, let selected else { return nil }
        subscription = handle
        channels = selected
        self.sample = sample
        self.name = name
        self.unit = unit
        self.counter = counter
    }

    func watts() -> Double? {
        guard let values = sample(subscription, channels, nil)?.takeRetainedValue(),
              let items = (values as NSDictionary)["IOReportChannels"] as? [NSDictionary],
              items.count == 1, let item = items.first,
              name(item as CFDictionary)?.takeUnretainedValue() as String? == channel,
              let label = unit(item as CFDictionary)?.takeUnretainedValue() else { return nil }
        return energy.watts(counter: counter(item as CFDictionary, 0), unit: label as String,
                            time: ProcessInfo.processInfo.systemUptime)
    }
}

struct DisplayReading {
    var label = "Display power"
    var value = "Checking…"
    var diagnostics = "Checking display sensors"

    static func sample(controller: inout EnergyCounter?, attempted: inout Bool) async -> Self {
        var checks: [String] = []
        let sensors = PowerSensors()
        func reading(_ label: String, _ watts: Double) -> Self {
            let number = watts < 0.1 ? "<0.1" : watts.formatted(.number.precision(.fractionLength(1)))
            return Self(label: label, value: number + " W", diagnostics: checks.joined(separator: "; "))
        }
        if let sensors {
            for key in ["PBwo", "PDBR", "PBLR", "PBLC"] {
                let watts = sensors.watts(key)
                checks.append("\(key): \(sensors.status)")
                if let watts, watts <= 100 { return reading("Display backlight", watts) }
            }
        } else {
            checks.append("AppleSMC unavailable")
        }
        let first = !attempted
        if first {
            attempted = true
            controller = EnergyCounter(["DISP", "DISP0"])
        }
        if let controller {
            checks.append("IOReport \(controller.channel)")
            if let watts = controller.watts(), watts <= 100 { return reading("Display controller", watts) }
            checks.append(first ? "sampling" : "no valid energy delta")
        } else {
            checks.append("No single readable DISP / DISP0 channel")
        }
        let reason: String
        if controller != nil {
            reason = "No valid energy delta"
        } else if sensors == nil {
            reason = "Sensors inaccessible"
        } else if checks.contains(where: { $0.hasSuffix(" zero") }) {
            reason = "Zero or invalid readings"
        } else if checks.prefix(4).allSatisfy({ $0.hasSuffix("unreadable") }) {
            reason = "No readable sensor"
        } else {
            reason = "Invalid sensor data"
        }
        return Self(value: first && controller != nil ? "Sampling…" : reason, diagnostics: checks.joined(separator: "; "))
    }
}

private func componentPower(_ gpuCounter: EnergyCounter?) async -> String {
    let sensors = PowerSensors()
    let gpu = gpuCounter?.watts() ?? sensors?.watts("PG0C") ?? sensors?.watts("PG0R") ?? sensors?.watts("PCGC")
    func label(_ name: String, _ watts: Double?) -> String? {
        guard let watts else { return nil }
        let value = watts < 0.1 ? "<0.1" : watts.formatted(.number.precision(.fractionLength(1)))
        return name + " " + value + " W"
    }
    return label("GPU", gpu) ?? ""
}

struct Activity: View {
    let colors: PanelColors
    @MainActor private static var recent: (date: Date, rates: [AppRate])?

    @MainActor private static func roots() -> [Int32: String] {
        var result = [Int32: String]()
        for app in NSWorkspace.shared.runningApplications where app.activationPolicy == .regular && app.processIdentifier > 0 {
            result[app.processIdentifier] = app.bundleURL?.path ?? ""
        }
        return result
    }

    @State private var rates: [AppRate] = []
    @State private var status = "Measuring the first second…"
    @State private var signals = ""
    @State private var showingInfo = false
    private let coverage = "The top three apps include readable direct helpers inside each app bundle. CPU estimates exclude GPU, displays and unreadable processes. GPU watts require a readable sensor or energy counter. The separate display row measures only the named component. When energy is unavailable, CPU usage is shown instead (100% is one core)."
    let details: Details?

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 4) {
                Text("App energy").font(.headline).foregroundStyle(colors.text)
                Button { showingInfo.toggle() } label: {
                    Image(systemName: "info.circle").font(.body).frame(width: 20, height: 20)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("About app energy")
                .accessibilityHint(coverage)
                .help(coverage)
                .popover(isPresented: $showingInfo) {
                    Text(coverage).frame(width: 240).fixedSize(horizontal: false, vertical: true).padding()
                        .foregroundStyle(colors.text).background(colors.surface.ignoresSafeArea())
                }
                Spacer(minLength: 0)
                if !rates.isEmpty {
                    Text(status)
                    if !signals.isEmpty { Spacer(minLength: 4) }
                }
                Text(signals).monospacedDigit()
            }
            .font(.callout).foregroundStyle(colors.detail)
            VStack(alignment: .leading, spacing: 2) {
                if rates.isEmpty {
                    Text(status).foregroundStyle(colors.detail)
                }
                ForEach(rates) { rate in
                    HStack(spacing: 8) {
                        Group {
                            if let icon = rate.icon {
                                Image(nsImage: icon).resizable().interpolation(.high)
                            } else {
                                Image(systemName: "app.dashed")
                            }
                        }.frame(width: 16, height: 16).accessibilityHidden(true)
                        Text(rate.name).lineLimit(1)
                        if rate.helpers > 0 {
                            Text(rate.helpers == 1 ? "1 helper" : "\(rate.helpers) helpers")
                                .font(.caption).foregroundStyle(colors.detail).fixedSize()
                        }
                        Spacer(minLength: 0)
                        Text(rate.value).monospacedDigit().fontWeight(.medium).fixedSize()
                    }
                    .frame(minHeight: 20)
                    .accessibilityElement(children: .combine)
                }
            }
            .frame(minHeight: 64, alignment: .top)
        }
        .font(.system(size: 13))
        .onDisappear {
            guard let date = Self.recent?.date else { return }
            Task { @MainActor in
                try? await Task.sleep(for: .seconds(15))
                if Self.recent?.date == date { Self.recent = nil }
            }
        }
        .task {
            if let recent = Self.recent, (0...15).contains(Date().timeIntervalSince(recent.date)) {
                rates = recent.rates
                status = "Updating · \(recent.date.formatted(date: .omitted, time: .standard))"
            }
            var prior = [Int32: CPUSample]()
            var icons = [Int32: NSImage]()
            let gpuCounter = EnergyCounter(["GPU Energy"])
            var clock = mach_timebase_info_data_t()
            mach_timebase_info(&clock)
            let scale = Double(clock.numer) / Double(clock.denom)
            while !Task.isCancelled {
                let current = await AppRate.snapshot(Self.roots())
                guard !Task.isCancelled else { return }
                let components = await componentPower(gpuCounter)
                guard !Task.isCancelled else { return }
                signals = components
                if prior.isEmpty && !current.isEmpty {
                    prior = current
                    do { try await Task.sleep(for: .milliseconds(1050)) } catch { return }
                    continue
                }
                let totals = AppTotals.collect(current, since: prior, nanosecondsPerTick: scale)
                let energy = totals.values.contains { $0.watts > 0 }
                let top = CPUSample.top(3, values: totals) { energy ? $0.watts : $0.cpu }
                rates = top.compactMap { pid, value in
                    guard let app = NSRunningApplication(processIdentifier: pid) else { return nil }
                    let text = energy ? format(value) : (value < 0.1 ? "<0.1% CPU" : String(format: "%.1f%% CPU", value))
                    return AppRate(id: pid, name: app.localizedName ?? "App \(pid)", icon: icons[pid] ?? app.icon,
                                   value: text, helpers: totals[pid]?.helpers ?? 0)
                }
                icons = Dictionary(uniqueKeysWithValues: rates.compactMap { rate in rate.icon.map { (rate.id, $0) } })
                if current.isEmpty { status = "No readable app counters." }
                else if totals.isEmpty { status = "Comparing samples…" }
                else if rates.isEmpty { status = "No CPU activity detected" }
                else { status = energy ? "CPU estimate" : "CPU usage" }
                Self.recent = rates.isEmpty ? nil : (Date(), rates)
                prior = current
                do { try await Task.sleep(for: .seconds(5), tolerance: .seconds(1)) } catch { return }
            }
        }
    }

    private func format(_ watts: Double) -> String {
        if let rate = details?.percentPerHour(watts: watts) { return Details.percentPerHour(rate) }
        return watts < 0.1 ? "<0.1 W" : watts.formatted(.number.precision(.fractionLength(1))) + " W"
    }
}
