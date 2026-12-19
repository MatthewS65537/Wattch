import AppKit
import SwiftUI

extension PowerMode {
    static func current() async -> Self {
        if ProcessInfo.processInfo.isLowPowerModeEnabled { return .low }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/pmset")
        process.arguments = ["-g", "live"]
        let output = Pipe()
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        do {
            try process.run()
            let data = output.fileHandleForReading.readDataToEndOfFile()
            process.waitUntilExit()
            guard process.terminationStatus == 0 else { return .unknown }
            return detect(lowPower: ProcessInfo.processInfo.isLowPowerModeEnabled,
                          liveSettings: String(decoding: data, as: UTF8.self))
        } catch {
            return .unknown
        }
    }
}

private struct AppRate: Identifiable {
    let id: Int32
    let name: String
    let watts: Double

    static func snapshot(_ pids: [Int32]) async -> [Int32: CPUSample] {
        var result = [Int32: CPUSample]()
        for pid in pids where pid > 0 {
            if Task.isCancelled { break }
            var usage = rusage_info_v6()
            let status = withUnsafeMutablePointer(to: &usage) { pointer in
                pointer.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) {
                    proc_pid_rusage(pid, RUSAGE_INFO_V6, $0)
                }
            }
            guard status == 0 else { continue }
            result[pid] = CPUSample(pid: pid, start: usage.ri_proc_start_abstime,
                                    energy: usage.ri_energy_nj, uptime: DispatchTime.now().uptimeNanoseconds)
        }
        return result
    }
}

struct Activity: View {
    @State private var rates: [AppRate]?

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack {
                Text("Main processes only")
                Spacer()
                Text("Est. CPU power")
            }.font(.caption).foregroundStyle(.secondary)
            if let rates, !rates.isEmpty {
                ForEach(rates) { rate in
                    HStack {
                        Text(rate.name).lineLimit(1)
                        Spacer()
                        Text(rate.watts < 0.01 ? "<0.01 W" :
                                rate.watts.formatted(.number.precision(.fractionLength(2))) + " W")
                            .monospacedDigit()
                    }.accessibilityElement(children: .combine)
                }
            } else {
                Text(rates == nil ? "Measuring for 5 seconds…" : "No readable CPU energy change")
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
        }
        .help("Top three readable app CPU estimates over five seconds. Excludes helpers, GPU and display. Not total battery draw.")
        .task {
            var prior: [Int32: CPUSample] = [:]
            while !Task.isCancelled {
                let apps = NSWorkspace.shared.runningApplications.filter { $0.activationPolicy == .regular }
                let current = await AppRate.snapshot(apps.map(\.processIdentifier))
                guard !Task.isCancelled else { return }
                if !prior.isEmpty || rates != nil {
                    let measured = apps.compactMap { app -> AppRate? in
                        let pid = app.processIdentifier
                        guard let name = app.localizedName, let previous = prior[pid],
                              let watts = current[pid]?.watts(since: previous) else { return nil }
                        return AppRate(id: pid, name: name, watts: watts)
                    }
                    rates = Array(measured.sorted { $0.watts > $1.watts }.prefix(3))
                } else if current.isEmpty {
                    rates = []
                }
                prior = current
                do { try await Task.sleep(for: .seconds(5)) } catch { return }
            }
        }
    }
}
