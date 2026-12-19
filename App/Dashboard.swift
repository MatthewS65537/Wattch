import SwiftUI

struct Dashboard: View {
    @AppStorage(Preference.appsExpanded) private var appsExpanded = false
    @State private var mode: PowerMode?
    @State private var modeRevision = 0
    @ObservedObject private var action = ModeAction.shared
    @State private var requested: PowerMode?
    @State private var shortcut = ""
    let battery: Battery?
    let details: Details?
    let history: History
    let date: Date
    let stats: [Stat]
    let showChart: Bool
    let showApps: Bool
    let openSettings: () -> Void

    var body: some View {
        ViewThatFits(in: .vertical) {
            content.fixedSize(horizontal: false, vertical: true)
            ScrollView { content }.frame(height: 540)
        }
        .frame(width: 368)
        .frame(maxHeight: 600)
        .fixedSize(horizontal: false, vertical: true)
        .task { if showApps && !appsExpanded { await Activity.prepare() } }
        .onChange(of: action.revision) { modeRevision += 1 }
        .alert("Run “\(shortcut)” in Shortcuts?", isPresented: Binding(get: { requested != nil }, set: { if !$0 { requested = nil } }), presenting: requested) { target in
            Button("Run Shortcut") { action.run(target, shortcut: shortcut) }
            Button("Cancel", role: .cancel) {}
        } message: { target in
            Text("This runs all actions in your shortcut for \(target.rawValue). macOS may request authorization.")
        }
        .onReceive(NotificationCenter.default.publisher(for: .NSProcessInfoPowerStateDidChange)) { _ in
            modeRevision += 1
        }
        .onChange(of: battery?.state) { modeRevision += 1 }
        .task(id: modeRevision) {
            let key = "\(battery?.state == .draining)-\(ProcessInfo.processInfo.isLowPowerModeEnabled)"
            let now = ProcessInfo.processInfo.systemUptime
            if let cached = PowerMode.cache.mode(for: key, at: now) {
                mode = cached
                return
            }
            let value = await PowerMode.current()
            guard !Task.isCancelled else { return }
            PowerMode.cache.store(value, for: key, at: ProcessInfo.processInfo.systemUptime)
            mode = value
        }
    }

    private var content: some View {
        VStack(alignment: .leading, spacing: 12) {
            header
            if let battery {
                HStack(alignment: .firstTextBaseline) {
                    metric(battery.minutes == nil && !battery.onAdapter ? battery.level : battery.duration,
                           battery.minutes == nil && !battery.onAdapter ? "Battery level" : battery.estimateLabel,
                           size: 31, alignment: .leading)
                    Spacer(minLength: 8)
                    if let load = battery.systemWatts {
                        metric(load.formatted(.number.precision(.fractionLength(1))) + " W", "System load", size: 31, alignment: .trailing)
                            .help("SystemLoad from battery telemetry, not adapter rating or app power")
                    } else if battery.watts != nil {
                        metric(battery.rate, battery.rateLabel, size: 31, alignment: .trailing)
                    }
                }
                if battery.watts == nil {
                    Text(battery.onAdapter ? "Not charging · Battery flow unavailable" : "Battery flow unavailable")
                } else if battery.systemWatts != nil {
                    Text("\(battery.rateLabel) · \(battery.rate)").fontWeight(.medium)
                }
                if showChart, let watts = battery.watts, watts > 0, history.samples.count >= 2 {
                    Trace(history: history, date: date).frame(height: 70)
                }
                if !stats.isEmpty {
                    Divider()
                    let available = stats.filter { reading($0, battery: battery).value != nil }
                    let missing = stats.filter { !available.contains($0) }
                    if !available.isEmpty {
                        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), alignment: .leading), count: min(available.count, 3)),
                                  alignment: .leading, spacing: 10) {
                            ForEach(available) { stat in cell(stat, battery: battery) }
                        }
                    }
                    if !missing.isEmpty {
                        Text("Not reported: " + missing.map { $0.title.lowercased() }.joined(separator: ", "))
                            .font(.callout).fixedSize(horizontal: false, vertical: true)
                    }
                }
                Text(battery.source + (details?.millivolts.map { String(format: " · %.2f V", Double($0) / 1000) } ?? ""))
                    .font(.callout).textSelection(.enabled)
            } else {
                Text("No internal battery reported by macOS or the battery sensor.")
            }
            Divider()
            HStack {
                Menu {
                    ForEach(PowerMode.choices, id: \.self) { target in
                        Button(target.rawValue + "…") {
                            guard let name = target.shortcut else { return }
                            shortcut = name
                            requested = target
                        }.disabled(target.shortcut == nil || action.busy || mode == target)
                    }
                    Divider()
                    Button("Configure Shortcuts…", action: openSettings)
                    Button("Battery Settings…", action: PowerMode.openSettings)
                } label: {
                    Text(stats.contains(.mode) && battery != nil && mode != nil && mode != .unknown
                         ? "Change mode…" : mode?.rawValue ?? "Checking mode…")
                }
                .fixedSize()
                Spacer()
                Button("Battery Settings…", action: PowerMode.openSettings)
            }
            if let message = action.message { Text(message).fixedSize(horizontal: false, vertical: true) }
            if showApps {
                Divider()
                apps
            }
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 16)
    }

    private var header: some View {
        HStack(spacing: 8) {
            if let battery {
                Image(systemName: battery.symbol).accessibilityHidden(true)
                Text(battery.level).fontWeight(.semibold)
                Text(battery.state.rawValue).foregroundStyle(.secondary)
            } else {
                Text("Battery unavailable")
            }
            Spacer()
            Menu {
                Button("Wattch Settings…", action: openSettings).keyboardShortcut(",")
                Button("Battery Settings…", action: PowerMode.openSettings)
                Button("Open Activity Monitor") {
                    NSWorkspace.shared.open(URL(fileURLWithPath: "/System/Applications/Utilities/Activity Monitor.app"))
                }
                Divider()
                Button("Quit Wattch") { NSApp.terminate(nil) }.keyboardShortcut("q")
            } label: {
                Image(systemName: "ellipsis.circle").font(.system(size: 17))
                    .frame(width: 28, height: 28)
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            .accessibilityLabel("Wattch options")
        }
    }

    private var apps: some View {
        VStack(alignment: .leading, spacing: 8) {
            Button {
                appsExpanded.toggle()
            } label: {
                HStack {
                    Text("App energy").fontWeight(.semibold)
                    Spacer()
                    Image(systemName: "chevron.right")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .rotationEffect(.degrees(appsExpanded ? 90 : 0))
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityValue(appsExpanded ? "Expanded" : "Collapsed")
            .accessibilityHint("Shows estimated battery use by app from CPU energy")
            if appsExpanded {
                Activity(details: details)
            }
        }
    }

    private func reading(_ stat: Stat, battery: Battery) -> (value: String?, help: String) {
        let value: String?
        let help: String
        switch stat {
        case .health:
            value = details?.capacityPercent.map { "\($0)%" }
            help = details?.reportedHealth == nil ? "Full-charge capacity compared with design capacity." : "Maximum capacity from System Information"
        case .condition:
            value = details?.condition
            help = "Battery condition reported by macOS"
        case .cycles:
            value = details?.cycleCount.map { $0.formatted() }
            help = "Charge cycles reported by the battery"
        case .mode:
            value = mode == .unknown ? nil : mode?.rawValue ?? "Checking…"
            help = mode == .unknown ? "macOS didn’t report a power mode" : "Current macOS power mode"
        case .temperature:
            value = details?.celsius.map {
                Measurement(value: $0, unit: UnitTemperature.celsius)
                    .formatted(.measurement(width: .abbreviated, usage: .weather,
                                            numberFormatStyle: .number.precision(.fractionLength(0))))
            }
            help = "Battery temperature sensor"
        case .charger:
            value = battery.state == .draining ? "Disconnected" : details?.charger.map { "\($0) W" }
            help = "Adapter rating reported by the charger, not power use"
        }
        return (value, help)
    }

    private func cell(_ stat: Stat, battery: Battery) -> some View {
        let (value, help) = reading(stat, battery: battery)
        return VStack(alignment: .leading, spacing: 2) {
            Text(stat == .charger ? "Charger rating" : stat.title).font(.system(size: 12))
            Text(value ?? "").font(.system(size: 14, weight: .semibold)).monospacedDigit()
                .lineLimit(2).fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .combine)
        .help(help)
    }

    private func metric(_ value: String, _ label: String, size: CGFloat, alignment: HorizontalAlignment) -> some View {
        VStack(alignment: alignment, spacing: 4) {
            Text(styled(value, size: size))
                .monospacedDigit().lineLimit(1).minimumScaleFactor(0.55)
            Text(label)
        }
        .accessibilityElement(children: .combine)
    }

    private func styled(_ value: String, size: CGFloat) -> AttributedString {
        var text = AttributedString(value)
        text.font = Font.system(size: size, weight: .medium)
        guard value.first?.isNumber == true else { return text }
        for unit in ["h", "m", "W"] {
            if let range = text.range(of: unit) {
                text[range].font = Font.system(size: (size * 0.62).rounded(), weight: .medium)
            }
        }
        return text
    }
}

private struct Trace: View {
    @Environment(\.colorScheme) private var scheme
    @Environment(\.colorSchemeContrast) private var contrast
    let history: History
    let date: Date

    private var ink: Color {
        if contrast == .increased { return .primary }
        return scheme == .dark ? Color(red: 0.36, green: 0.89, blue: 0.81)
                               : Color(red: 0, green: 0.39, blue: 0.36)
    }

    var body: some View {
        let peak = history.peak
        let scale = max(10, ceil(peak / 10) * 10)
        let count = history.samples.count
        HStack(alignment: .top, spacing: 8) {
            VStack(spacing: 7) {
                Canvas { context, size in
                    var grid = Path()
                    for row in 0...1 {
                        let y = size.height * CGFloat(row) / 2
                        grid.move(to: CGPoint(x: 0, y: y))
                        grid.addLine(to: CGPoint(x: size.width, y: y))
                    }
                    context.stroke(grid, with: .color(.primary.opacity(0.18)),
                                   style: StrokeStyle(lineWidth: 1, dash: [2, 3]))
                    var baseline = Path()
                    baseline.move(to: CGPoint(x: 0, y: size.height))
                    baseline.addLine(to: CGPoint(x: size.width, y: size.height))
                    context.stroke(baseline, with: .color(.primary.opacity(0.18)), lineWidth: 1)

                    func point(_ sample: History.Sample) -> CGPoint {
                        CGPoint(x: size.width * (1 - date.timeIntervalSince(sample.date) / History.window),
                                y: size.height * (1 - sample.watts / scale))
                    }
                    var line = Path()
                    var area = Path()
                    var dots = Path()
                    for run in history.runs {
                        guard let first = run.first, let last = run.last else { continue }
                        if run.count == 1 {
                            let p = point(first)
                            dots.addEllipse(in: CGRect(x: p.x - 1.5, y: p.y - 1.5, width: 3, height: 3))
                            continue
                        }
                        let start = point(first)
                        line.move(to: start)
                        area.move(to: CGPoint(x: start.x, y: size.height))
                        area.addLine(to: start)
                        for sample in run.dropFirst() {
                            let p = point(sample)
                            line.addLine(to: p)
                            area.addLine(to: p)
                        }
                        area.addLine(to: CGPoint(x: point(last).x, y: size.height))
                        area.closeSubpath()
                    }
                    context.fill(area, with: .linearGradient(
                        Gradient(colors: [ink.opacity(0.24), ink.opacity(0)]),
                        startPoint: .zero, endPoint: CGPoint(x: 0, y: size.height)))
                    context.stroke(line, with: .color(ink), style: StrokeStyle(lineWidth: 2, lineJoin: .round))
                    if let end = history.samples.last {
                        let p = point(end)
                        dots.addEllipse(in: CGRect(x: p.x - 3, y: p.y - 3, width: 6, height: 6))
                    }
                    context.fill(dots, with: .color(ink))
                }
                .padding(.top, 7)
                HStack { Text("15 min ago"); Spacer(); Text("Now") }
            }
            VStack(alignment: .trailing) {
                Text("\(Int(scale)) W")
                Spacer()
                Text("0 W")
            }.padding(.bottom, 14)
        }
        .font(.system(size: 12))
        .foregroundStyle(.secondary)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(count == 0 ? "No power readings" :
            "Last 15 minutes, \(count) readings, peak \(peak.formatted(.number.precision(.fractionLength(1)))) watts")
    }
}
