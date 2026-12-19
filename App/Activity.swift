import AppKit
import IOKit
import SwiftUI

extension PowerMode {
    @MainActor static var cache = ModeCache()

    static func current() async -> Self {
        let data = await outputOf("/usr/bin/pmset", ["-g", "live"]) ?? Data()
        let text = String(decoding: data, as: UTF8.self)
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

private func gpuBusy() async -> Int? {
    let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("IOAccelerator"))
    guard service != 0 else { return nil }
    defer { IOObjectRelease(service) }
    guard let stats = IORegistryEntryCreateCFProperty(service, "PerformanceStatistics" as CFString, nil, 0)?
        .takeRetainedValue() as? [String: Any], let value = stats["Device Utilization %"] as? Int,
        (0...100).contains(value) else { return nil }
    return value
}

struct Activity: View {
    @MainActor private static var recent: (date: Date, rates: [AppRate])?
    @MainActor private static var baseline: [Int32: CPUSample] = [:]

    @MainActor private static func roots() -> [Int32: String] {
        var result = [Int32: String]()
        for app in NSWorkspace.shared.runningApplications where app.activationPolicy == .regular && app.processIdentifier > 0 {
            result[app.processIdentifier] = app.bundleURL?.path ?? ""
        }
        return result
    }

    @MainActor static func prepare() async {
        let samples = await AppRate.snapshot(roots())
        if !Task.isCancelled { baseline = samples }
    }
    @State private var rates: [AppRate] = []
    @State private var status = "Measuring the first second…"
    @State private var signals = "Checking GPU and displays…"
    let details: Details?

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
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
                        Text("+\(rate.helpers)").accessibilityLabel("\(rate.helpers) helpers").help("Included helpers")
                    }
                    Spacer(minLength: 0)
                    Text(rate.value).monospacedDigit().fontWeight(.medium).fixedSize()
                }.accessibilityElement(children: .combine)
            }
            Text(status).fixedSize(horizontal: false, vertical: true)
            Text(signals).fontWeight(.medium)
        }
        .font(.system(size: 13))
        .help("Top three apps by readable counters. + counts direct helpers inside the app bundle. GPU and displays are system signals, not app watts.")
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
                status = "Last sample · \(recent.date.formatted(date: .omitted, time: .standard)) · Updating…"
            }
            var prior = Self.baseline
            Self.baseline.removeAll()
            if let last = prior.values.map(\.uptime).max(),
               !(1_000_000_000...10_000_000_000).contains(DispatchTime.now().uptimeNanoseconds &- last) {
                prior.removeAll()
            }
            var icons = [Int32: NSImage]()
            var clock = mach_timebase_info_data_t()
            mach_timebase_info(&clock)
            let scale = Double(clock.numer) / Double(clock.denom)
            while !Task.isCancelled {
                let current = await AppRate.snapshot(Self.roots())
                let gpu = await gpuBusy()
                guard !Task.isCancelled else { return }
                let displays = NSScreen.screens.count
                signals = "System · GPU " + (gpu.map { "\($0)% busy" } ?? "unavailable") + " · \(displays) display" + (displays == 1 ? "" : "s")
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
                else if totals.isEmpty { status = "Waiting for two comparable samples…" }
                else if rates.isEmpty { status = "No CPU change detected. Energy unavailable." }
                else if energy { status = "Estimated CPU only · + counts helpers. Excludes GPU, display and unreadable processes." }
                else { status = "Energy unavailable. CPU usage only (100% = one core), including sampled helpers." }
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
