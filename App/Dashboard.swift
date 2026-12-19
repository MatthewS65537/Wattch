import SwiftUI

struct Dashboard: View {
    @AppStorage(Preference.appsExpanded) private var appsExpanded = false
    @State private var mode: PowerMode?
    @State private var modeRevision = 0
    let battery: Battery?
    let details: Details?
    let history: History
    let date: Date
    let stats: [Stat]
    let showChart: Bool
    let showApps: Bool
    let openSettings: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            header
            if let battery {
                HStack(alignment: .firstTextBaseline) {
                    metric(battery.duration, battery.estimateLabel, size: 34, alignment: .leading)
                        .help("Time estimate from macOS when available")
                    Spacer(minLength: 10)
                    metric(battery.rate, battery.rateLabel, size: 26, alignment: .trailing)
                        .help("Power entering or leaving the battery, not wall power. A dash means no reliable reading.")
                }
                if showChart {
                    Trace(samples: history.samples, date: date, unavailable: battery.watts == nil)
                        .frame(height: 80)
                }
                if !stats.isEmpty {
                    Divider()
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), alignment: .leading), count: 3),
                              alignment: .leading, spacing: 10) {
                        ForEach(stats) { stat in cell(stat, battery: battery) }
                    }
                }
                if showApps {
                    Divider()
                    apps
                }
            } else {
                Text("Wattch couldn’t read an internal battery.").foregroundStyle(.secondary)
            }
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 16)
        .frame(width: 320)
        .onReceive(NotificationCenter.default.publisher(for: .NSProcessInfoPowerStateDidChange)) { _ in
            modeRevision += 1
        }
        .onChange(of: battery?.state) { modeRevision += 1 }
        .task(id: modeRevision) {
            let value = await PowerMode.current()
            if !Task.isCancelled { mode = value }
        }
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
            if let mode, mode == .low || mode == .high {
                Text(mode.rawValue)
                    .font(.system(size: 11, weight: .medium))
                    .padding(.horizontal, 7)
                    .padding(.vertical, 2)
                    .overlay(Capsule().strokeBorder(.secondary.opacity(0.5)))
                    .foregroundStyle(.secondary)
                    .help("Current macOS power mode")
            }
            Menu {
                Button("Wattch Settings…", action: openSettings).keyboardShortcut(",")
                Button("Battery Settings…") {
                    if let url = URL(string: "x-apple.systempreferences:com.apple.Battery-Settings.extension") {
                        NSWorkspace.shared.open(url)
                    }
                }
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
                    Text("App energy")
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

    private func cell(_ stat: Stat, battery: Battery) -> some View {
        let value: String
        let help: String
        switch stat {
        case .health:
            value = details?.capacityPercent.map { "\($0)%" } ?? "—"
            help = "Full-charge capacity compared with design capacity. May differ slightly from Maximum Capacity in System Settings."
        case .condition:
            value = details?.condition ?? "—"
            help = "Battery condition reported by macOS"
        case .cycles:
            value = details?.cycleCount.map { $0.formatted() } ?? "—"
            help = "Charge cycles reported by the battery"
        case .mode:
            value = mode.map { $0 == .unknown ? "—" : $0.rawValue } ?? "—"
            help = mode == .unknown ? "macOS didn’t report a power mode" : "Current macOS power mode"
        case .temperature:
            value = details?.celsius.map {
                Measurement(value: $0, unit: UnitTemperature.celsius)
                    .formatted(.measurement(width: .abbreviated, usage: .weather,
                                            numberFormatStyle: .number.precision(.fractionLength(0))))
            } ?? "—"
            help = "Battery temperature sensor"
        case .charger:
            value = details?.charger.map { "\($0) W" } ?? "—"
            help = "Adapter rating reported by the charger, not power use"
        }
        return VStack(alignment: .leading, spacing: 2) {
            Text(stat.title).font(.system(size: 11)).foregroundStyle(.secondary)
            Text(value).font(.system(size: 13, weight: .medium)).monospacedDigit()
                .lineLimit(1).minimumScaleFactor(0.75)
        }
        .accessibilityElement(children: .combine)
        .help(help)
    }

    private func metric(_ value: String, _ label: String, size: CGFloat, alignment: HorizontalAlignment) -> some View {
        VStack(alignment: alignment, spacing: 4) {
            Text(styled(value, size: size))
                .monospacedDigit().lineLimit(1).minimumScaleFactor(0.55)
            Text(label).foregroundStyle(.secondary)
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
    let samples: [History.Sample]
    let date: Date
    let unavailable: Bool

    private var peak: Double { samples.map(\.watts).max() ?? 0 }
    private var scale: Double { max(10, ceil(peak / 10) * 10) }
    private var ink: Color {
        if contrast == .increased { return .primary }
        return scheme == .dark ? Color(red: 0.36, green: 0.89, blue: 0.81)
                               : Color(red: 0, green: 0.39, blue: 0.36)
    }

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            VStack(spacing: 7) {
                Canvas { context, size in
                    for row in 0...2 {
                        let y = size.height * CGFloat(row) / 2
                        var line = Path()
                        line.move(to: CGPoint(x: 0, y: y))
                        line.addLine(to: CGPoint(x: size.width, y: y))
                        context.stroke(line, with: .color(.primary.opacity(0.18)),
                                       style: StrokeStyle(lineWidth: 1, dash: row == 2 ? [] : [2, 3]))
                    }
                    var previous: History.Sample?
                    var trace = Path()
                    for sample in samples {
                        let point = CGPoint(x: size.width * (1 - date.timeIntervalSince(sample.date) / 900),
                                            y: size.height * (1 - sample.watts / scale))
                        if let previous, sample.date.timeIntervalSince(previous.date) <= 120 {
                            var area = Path()
                            if let start = trace.currentPoint {
                                area.move(to: start)
                                area.addLine(to: point)
                                area.addLine(to: CGPoint(x: point.x, y: size.height))
                                area.addLine(to: CGPoint(x: start.x, y: size.height))
                                area.closeSubpath()
                                context.fill(area, with: .linearGradient(
                                    Gradient(colors: [ink.opacity(0.24), ink.opacity(0)]),
                                    startPoint: .zero, endPoint: CGPoint(x: 0, y: size.height)))
                            }
                            trace.addLine(to: point)
                        } else {
                            trace.move(to: point)
                        }
                        let radius: CGFloat = sample.date == samples.last?.date ? 3 : 1
                        context.fill(Path(ellipseIn: CGRect(x: point.x - radius, y: point.y - radius,
                                                            width: radius * 2, height: radius * 2)), with: .color(ink))
                        previous = sample
                    }
                    context.stroke(trace, with: .color(ink), style: StrokeStyle(lineWidth: 2, lineJoin: .round))
                }
                .overlay {
                    if samples.count < 2 {
                        Text(unavailable ? "Power reading unavailable" : "Collecting readings…")
                    }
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
        .accessibilityLabel(samples.isEmpty ? "No power readings" :
            "Last 15 minutes, \(samples.count) readings, peak \(peak.formatted(.number.precision(.fractionLength(1)))) watts")
    }
}
