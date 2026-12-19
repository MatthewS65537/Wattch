import AppKit
import SwiftUI

extension PowerMode {
    @MainActor static var cache = ModeCache()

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
    let icon: NSImage?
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
    @State private var unreadable = false
    let details: Details?

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if let rates, !rates.isEmpty {
                ForEach(rates) { rate in
                    HStack(spacing: 8) {
                        Group {
                            if let icon = rate.icon {
                                Image(nsImage: icon).resizable().interpolation(.high)
                            } else {
                                Image(systemName: "app.dashed").foregroundStyle(.secondary)
                            }
                        }
                        .frame(width: 16, height: 16)
                        .accessibilityHidden(true)
                        Text(rate.name).lineLimit(1)
                        Spacer()
                        Text(format(rate.watts)).monospacedDigit().foregroundStyle(.secondary)
                    }.accessibilityElement(children: .combine)
                }
            } else {
                Text(unreadable ? "CPU energy isn’t readable on this Mac" :
                        rates == nil ? "Measuring…" : "No app CPU activity measured")
                    .foregroundStyle(.secondary)
            }
            Text(details?.percentPerHour(watts: 1) == nil
                 ? "Estimated CPU power of each app’s main process. Excludes GPU, display and helpers."
                 : "Estimated battery %/h from CPU energy only. Excludes GPU, display and helpers.")
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .help("Top three apps over five seconds, measured only while this list is open. Not total battery drain.")
        .task {
            var prior: [Int32: CPUSample] = [:]
            var icons: [Int32: NSImage] = [:]
            while !Task.isCancelled {
                let apps = NSWorkspace.shared.runningApplications.filter { $0.activationPolicy == .regular }
                let current = await AppRate.snapshot(apps.map(\.processIdentifier))
                guard !Task.isCancelled else { return }
                unreadable = current.isEmpty && !apps.isEmpty
                if !prior.isEmpty {
                    let top = CPUSample.top(3, current: current, prior: prior)
                    let shown = top.compactMap { pid, watts -> AppRate? in
                        guard let app = apps.first(where: { $0.processIdentifier == pid }),
                              let name = app.localizedName else { return nil }
                        let icon = icons[pid] ?? app.icon
                        return AppRate(id: pid, name: name, icon: icon, watts: watts)
                    }
                    icons = Dictionary(uniqueKeysWithValues: shown.compactMap { rate in rate.icon.map { (rate.id, $0) } })
                    rates = shown
                }
                prior = current
                do { try await Task.sleep(for: .seconds(5), tolerance: .seconds(1)) } catch { return }
            }
        }
    }

    private func format(_ watts: Double) -> String {
        if let rate = details?.percentPerHour(watts: watts) { return Details.percentPerHour(rate) }
        return watts < 0.01 ? "<0.01 W" : watts.formatted(.number.precision(.fractionLength(2))) + " W"
    }
}
