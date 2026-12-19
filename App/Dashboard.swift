import SwiftUI

struct Dashboard: View {
    @State private var showActivity = false
    @State private var mode: PowerMode?
    @State private var modeRevision = 0
    let battery: Battery?
    let history: History
    let date: Date
    let showWatts: Bool
    let hidePercentage: Bool
    let configure: (Bool, Bool) -> Void

    var body: some View {
        VStack(spacing: 16) {
            HStack(spacing: 8) {
                if let battery {
                    Image(systemName: battery.symbol).accessibilityHidden(true)
                    Text(battery.level).fontWeight(.semibold)
                    Text("·  \(battery.state.rawValue)").foregroundStyle(.secondary)
                } else {
                    Text("Battery unavailable")
                }
                Spacer()
                if let mode {
                    Text(mode.rawValue).font(.caption)
                        .foregroundStyle(.secondary)
                        .help("Current macOS power mode")
                }
                Menu {
                    Toggle("Show Percentage", isOn: Binding(
                        get: { !hidePercentage }, set: { configure(showWatts, !$0) }))
                    Toggle("Show Watts", isOn: Binding(
                        get: { showWatts }, set: { configure($0, hidePercentage) }))
                    Divider()
                    Button("Battery Settings…") {
                        if let url = URL(string: "x-apple.systempreferences:com.apple.Battery-Settings.extension") {
                            NSWorkspace.shared.open(url)
                        }
                    }.keyboardShortcut(",")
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
            if let battery {
                HStack(alignment: .firstTextBaseline) {
                    metric(battery.duration, battery.estimateLabel, size: 38, alignment: .leading)
                        .help("Time estimate from macOS when available")
                    Spacer(minLength: 10)
                    metric(battery.rate, battery.rateLabel, size: 30, alignment: .trailing)
                        .help("Power entering or leaving the battery, not wall power. A dash means no reliable reading.")
                }
                Picker("Details", selection: $showActivity) {
                    Text("Battery flow").tag(false)
                    Text("Apps").tag(true)
                }.pickerStyle(.segmented).labelsHidden()
                Group {
                    if showActivity {
                        Activity()
                    } else {
                        Trace(samples: history.samples, date: date, unavailable: battery.watts == nil)
                    }
                }.frame(height: 92)
            } else {
                Text("Wattch couldn’t read an internal battery.").foregroundStyle(.secondary)
            }
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 14)
        .frame(width: 336)
        .onReceive(NotificationCenter.default.publisher(for: .NSProcessInfoPowerStateDidChange)) { _ in
            modeRevision += 1
        }
        .onChange(of: battery?.state) { modeRevision += 1 }
        .task(id: modeRevision) {
            mode = nil
            let value = await PowerMode.current()
            if !Task.isCancelled { mode = value }
        }
    }

    private func metric(_ value: String, _ label: String, size: CGFloat, alignment: HorizontalAlignment) -> some View {
        VStack(alignment: alignment, spacing: 5) {
            Text(styled(value, size: size))
                .monospacedDigit().lineLimit(1).minimumScaleFactor(0.55)
            Text(label).foregroundStyle(.secondary)
        }
        .accessibilityElement(children: .combine)
    }

    private func styled(_ value: String, size: CGFloat) -> AttributedString {
        var text = AttributedString(value)
        text.font = Font.system(size: size, weight: .medium)
        for unit in ["h", "m", "W"] {
            if let range = text.range(of: unit) {
                text[range].font = Font.system(size: 23, weight: .medium)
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
