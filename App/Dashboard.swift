import SwiftUI

struct PanelColors {
    let dark: Bool
    let increased: Bool

    var surface: Color { Color(white: increased ? (dark ? 0 : 1) : (dark ? 0.13 : 0.97)) }
    var text: Color { Color(white: dark ? 1 : 0.06) }
    var detail: Color { increased ? text : Color(white: dark ? 0.79 : 0.32) }
    var track: Color { Color(white: dark ? 0.21 : 0.89) }
    var selection: Color { Color(white: dark ? 0.36 : 1) }
    var outline: Color { increased ? text : Color(white: dark ? 0.45 : 0.55) }
    var data: Color {
        if increased { return text }
        return dark ? Color(red: 0.36, green: 0.89, blue: 0.81) : Color(red: 0, green: 0.39, blue: 0.36)
    }
    var link: Color {
        if increased { return text }
        return dark ? Color(red: 0.45, green: 0.78, blue: 1) : Color(red: 0, green: 0.31, blue: 0.68)
    }
}

struct Dashboard: View {
    @Environment(\.colorScheme) private var scheme
    @Environment(\.colorSchemeContrast) private var contrast
    private var colors: PanelColors { PanelColors(dark: scheme == .dark, increased: contrast == .increased) }
    @AppStorage(Preference.temperatureScale) private var scale = TemperatureScale.system
    @State private var healthPage = false
    @State private var display = DisplayReading()
    @State private var mode: PowerMode?
    @State private var modeRevision = 0
    @ObservedObject private var action = ModeAction.shared
    @ObservedObject private var updates = Updates.shared
    @State private var requested: PowerMode?
    @State private var profile: ModeProfile?
    @State private var pendingProfile: ModeProfile?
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
        .foregroundStyle(colors.text)
        .background(colors.surface.ignoresSafeArea())
        .onChange(of: action.revision) { modeRevision += 1 }
        .alert(shortcut.isEmpty ? "Change power mode?" : "Run “\(shortcut)” in Shortcuts?", isPresented: Binding(get: { requested != nil }, set: { if !$0 { requested = nil } }), presenting: requested) { target in
            Button(shortcut.isEmpty ? "Continue" : "Run Shortcut") { action.run(target, shortcut: shortcut, profile: pendingProfile) }
            Button("Cancel", role: .cancel) {}
        } message: { target in
            if let pendingProfile, shortcut.isEmpty {
                Text("Set \(target.rawValue) for the \(pendingProfile.source) profile only. macOS will ask for administrator authorization.")
            } else {
                Text("This runs all actions in your shortcut for \(target.rawValue). macOS may request authorization.")
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: .NSProcessInfoPowerStateDidChange)) { _ in
            PowerMode.cache = ModeCache()
            modeRevision += 1
        }
        .onChange(of: battery?.state) { modeRevision += 1 }
        .task(id: modeRevision) {
            let key = "\(battery?.state == .draining)-\(ProcessInfo.processInfo.isLowPowerModeEnabled)"
            let now = ProcessInfo.processInfo.systemUptime
            if let cached = PowerMode.cache.mode(for: key, at: now) {
                profile = PowerMode.profile
                mode = cached
                return
            }
            let value = await PowerMode.current()
            guard !Task.isCancelled else { return }
            PowerMode.cache.store(value, for: key, at: ProcessInfo.processInfo.systemUptime)
            profile = PowerMode.profile
            mode = value
        }
    }

    private var content: some View {
        VStack(alignment: .leading, spacing: 12) {
            header
            HStack(spacing: 0) {
                pageButton("Everyday", health: false)
                pageButton("Battery Health", health: true)
            }
            .padding(2)
            .background(colors.track, in: RoundedRectangle(cornerRadius: 7))
            .padding(.bottom, 4)
            .accessibilityElement(children: .contain)
            .accessibilityLabel("Page")
            if healthPage {
                health
            } else {
                everyday
            }
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 16)
    }

    private func pageButton(_ title: String, health: Bool) -> some View {
        let selected = healthPage == health
        return Button {
            healthPage = health
        } label: {
            Text(title)
                .fontWeight(selected ? .semibold : .regular)
                .frame(maxWidth: .infinity, minHeight: 22)
                .contentShape(Rectangle())
                .background {
                    if selected {
                        RoundedRectangle(cornerRadius: 5).fill(colors.selection)
                            .shadow(color: .black.opacity(0.16), radius: 1, y: 0.5)
                            .overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(colors.outline, lineWidth: colors.increased ? 2 : 0))
                    }
                }
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private func settingsLink(_ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title).underline(colors.increased).foregroundStyle(colors.link)
        }.buttonStyle(.link)
    }

    private var everyday: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let battery {
                liveReadings(battery)
                if showChart, !history.samples.isEmpty {
                    Trace(colors: colors, history: history, date: date).frame(height: 66)
                }
            } else {
                Text("No internal battery reported by macOS or the battery sensor.")
            }
            VStack(spacing: 2) {
                if let battery {
                    if let watts = battery.watts, watts > 0 {
                        if battery.systemWatts != nil {
                            powerRow("minus.plus.batteryblock", battery.rateLabel,
                                     watts.formatted(.number.precision(.fractionLength(1))) + " W")
                                .help(battery.source)
                        }
                    } else {
                        powerRow("minus.plus.batteryblock", "Battery", battery.watts == nil ? "Unavailable" : "Idle")
                            .help(battery.source)
                    }
                }
                powerRow("display", display.label, display.value)
                    .help("Built-in backlight or chip display controller only, not total panel power. " + display.diagnostics)
            }
            .task {
                var controller: EnergyCounter?
                var attempted = false
                while !Task.isCancelled {
                    let first = !attempted
                    let sample = await DisplayReading.sample(controller: &controller, attempted: &attempted)
                    guard !Task.isCancelled else { return }
                    display = sample
                    try? await Task.sleep(for: .seconds(first && controller != nil ? 2 : 10))
                }
            }
            Divider()
            modeControls
            if let message = action.message { Text(message).fixedSize(horizontal: false, vertical: true) }
            if showApps {
                Divider()
                Activity(colors: colors, details: details)
            }
        }
    }

    private func powerRow(_ symbol: String, _ label: String, _ value: String) -> some View {
        HStack(spacing: 8) {
            Image(systemName: symbol).foregroundStyle(colors.detail).frame(width: 16).accessibilityHidden(true)
            Text(label)
            Spacer(minLength: 8)
            let measured = value.hasSuffix(" W")
            Text(value).monospacedDigit().fontWeight(measured ? .medium : .regular)
                .foregroundStyle(measured ? colors.text : colors.detail)
        }
        .frame(minHeight: 20)
        .accessibilityElement(children: .combine)
    }

    private struct Aging {
        var percent: Int?
        var condition: String?
        var cycles: Int?
        var full: Int?
        var design: Int?

        var isEmpty: Bool { percent == nil && condition == nil && cycles == nil && full == nil && design == nil }
        var fraction: Double? {
            if let percent { return Double(percent) / 100 }
            guard let full, let design, design > 0 else { return nil }
            return Double(full) / Double(design)
        }
    }

    private var aging: Aging {
        func shown(_ stat: Stat) -> Bool { stats.contains(stat) }
        return Aging(percent: shown(.health) ? details?.capacityPercent : nil,
                     condition: shown(.condition) ? details?.condition : nil,
                     cycles: shown(.cycles) ? details?.cycleCount : nil,
                     full: shown(.fullCharge) ? details?.fullCapacity : nil,
                     design: shown(.design) ? details?.designCapacity : nil)
    }

    private var health: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let battery {
                let summary = aging
                if stats.isEmpty {
                    settingsLink("Choose battery details…", action: openSettings)
                } else if !summary.isEmpty {
                    agingSummary(summary, battery: battery)
                }
                let rows = liveRows(battery)
                if !rows.isEmpty {
                    if !summary.isEmpty { Divider() }
                    VStack(spacing: 6) {
                        ForEach(rows, id: \.label) { row in
                            HStack(alignment: .firstTextBaseline) {
                                Text(row.label)
                                Spacer(minLength: 8)
                                Text(row.value).fontWeight(.medium).monospacedDigit()
                                    .multilineTextAlignment(.trailing).textSelection(.enabled)
                            }
                            .frame(minHeight: 20)
                            .help(row.help)
                            .accessibilityElement(children: .combine)
                        }
                    }
                }
                let missing = unreported(battery)
                if !missing.isEmpty {
                    Text("Not reported by this Mac: " + ListFormatter.localizedString(byJoining: missing) + ".")
                        .font(.callout).foregroundStyle(colors.detail)
                        .fixedSize(horizontal: false, vertical: true)
                        .help("macOS or the battery didn’t provide these readings. Choose which readings appear in Wattch Settings → Battery Health.")
                }
            } else {
                Text("No internal battery reported.")
            }
            Divider()
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .firstTextBaseline, spacing: 8) { chargingStatus }
                VStack(alignment: .leading, spacing: 4) { chargingStatus }
            }
            .help("macOS can delay a full charge to reduce battery aging. Battery Settings shows whether Optimized Battery Charging is on.")
        }
    }

    private func agingSummary(_ summary: Aging, battery: Battery) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            if summary.percent != nil || summary.condition != nil || summary.cycles != nil {
                HStack(alignment: .firstTextBaseline) {
                    if let percent = summary.percent {
                        figure("\(percent)%", caption: "Maximum capacity", size: 34, alignment: .leading)
                            .help(reading(.health, battery: battery).help)
                            .accessibilityElement(children: .ignore)
                            .accessibilityLabel("Maximum capacity")
                            .accessibilityValue("\(percent)%")
                        Spacer(minLength: 8)
                    }
                    if let verdict = summary.condition ?? summary.cycles?.formatted() {
                        let count = summary.cycles.map { $0 == 1 ? "1 cycle" : "\($0.formatted()) cycles" }
                        let label = summary.condition == nil ? "Cycle count" : "Condition"
                        figure(verdict, caption: summary.condition == nil ? label : count ?? label, size: 22,
                               alignment: summary.percent == nil ? .leading : .trailing)
                            .help(reading(summary.condition == nil ? .cycles : .condition, battery: battery).help)
                            .accessibilityElement(children: .ignore)
                            .accessibilityLabel(label)
                            .accessibilityValue(summary.condition.map { [$0, count].compactMap { $0 }.joined(separator: ", ") } ?? verdict)
                    }
                    if summary.percent == nil { Spacer(minLength: 0) }
                }
            }
            if let fraction = summary.fraction {
                GeometryReader { proxy in
                    Capsule().fill(colors.increased ? colors.surface : colors.track)
                        .overlay(alignment: .leading) {
                            Capsule().fill(colors.data).frame(width: proxy.size.width * min(1, max(0, fraction)))
                        }
                        .overlay {
                            if colors.increased { Capsule().strokeBorder(colors.outline, lineWidth: 1) }
                        }
                }
                .frame(height: 6)
                .accessibilityHidden(true)
            }
            if summary.full != nil || summary.design != nil {
                HStack(alignment: .firstTextBaseline) {
                    if let full = summary.full {
                        capacityCaption("Full charge", full).help(reading(.fullCharge, battery: battery).help)
                    }
                    Spacer(minLength: 8)
                    if let design = summary.design {
                        capacityCaption("Design", design).help(reading(.design, battery: battery).help)
                    }
                }
                .font(.callout)
            }
        }
    }

    private func figure(_ value: String, caption: String, size: CGFloat, alignment: HorizontalAlignment) -> some View {
        VStack(alignment: alignment, spacing: 0) {
            Text(styled(value, size: size, units: ["%"]))
                .monospacedDigit().lineLimit(1).minimumScaleFactor(0.65)
            Text(caption).font(.callout).foregroundStyle(colors.detail)
        }
    }

    private func capacityCaption(_ label: String, _ milliampHours: Int) -> some View {
        (Text(label + " ").foregroundStyle(colors.detail) + Text(milliampHours.formatted() + " mAh").fontWeight(.medium))
            .monospacedDigit()
            .accessibilityLabel(label == "Design" ? "Design capacity" : "Full charge capacity")
            .accessibilityValue(milliampHours.formatted() + " mAh")
    }

    private func liveRows(_ battery: Battery) -> [(label: String, value: String, help: String)] {
        var rows: [(label: String, value: String, help: String)] = []
        if let voltage = details?.millivolts {
            rows.append(("Voltage", String(format: "%.2f V", Double(voltage) / 1000), battery.source))
        }
        for stat in Stat.popoverOrder where stats.contains(stat) && [.charger, .mode, .temperature, .remaining].contains(stat) {
            let item = reading(stat, battery: battery)
            if let value = item.value { rows.append((stat.title, value, item.help)) }
        }
        return rows
    }

    private func unreported(_ battery: Battery) -> [String] {
        let known = details ?? Details()
        var names = Stat.popoverOrder.filter { stat in
            guard stats.contains(stat) else { return false }
            if stat == .mode { return mode == .unknown }
            return stat.reported(by: known, state: battery.state) == false
        }.map { $0.title.lowercased() }
        if known.optimizedEngaged == nil, battery.onAdapter || battery.state == .charging {
            names.append("Optimized Battery Charging status")
        }
        return names
    }

    @ViewBuilder private var chargingStatus: some View {
        if let battery {
            Text(battery.chargingStatus(holding: details?.optimizedEngaged == true))
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        settingsLink("Battery Settings…", action: PowerMode.openSettings)
    }

    private var modeControls: some View {
        VStack(spacing: 6) {
            Text("Power mode").fontWeight(.semibold).frame(maxWidth: .infinity, alignment: .leading)
            let choices = PowerMode.choices.filter { profile?.command($0) != nil || $0.shortcut != nil || $0 == mode }
            if choices.count > 1 {
                ModeSlider(colors: colors, choices: choices, mode: requested ?? mode) { target in
                    guard mode != target, !action.busy else { return }
                    shortcut = target.shortcut ?? ""
                    pendingProfile = profile
                    requested = target
                }.disabled(action.busy)
            } else if let mode, mode != .unknown {
                Text("\(mode.rawValue) · Change in Battery Settings").font(.callout)
            } else {
                Text(mode?.rawValue ?? "Checking mode…").font(.callout).foregroundStyle(colors.detail)
            }
        }
    }

    private var header: some View {
        HStack(spacing: 6) {
            if let battery {
                Image(systemName: battery.symbol).accessibilityHidden(true)
                Text(battery.level).fontWeight(.semibold)
                if battery.state != .full { Text(battery.state.rawValue).foregroundStyle(colors.detail) }
            } else {
                Text("Battery unavailable")
            }
            Spacer()
            Menu {
                Button("Wattch Settings…", action: openSettings).keyboardShortcut(",")
                Button("Check for Updates…") { updates.check() }.disabled(!updates.ready)
                Button("Battery Settings…", action: PowerMode.openSettings)
                Group {
                    Button("Copy Power Diagnostics") {
                        let text = """
                        \(battery?.summary ?? "No battery")
                        Battery: \(battery?.source ?? "—"), \(details?.millivolts.map(String.init) ?? "—") mV
                        SystemLoad: \(battery?.telemetryMW.map(String.init) ?? "—") mW
                        System source: \(battery?.systemWatts == nil ? "unavailable" : battery?.systemSource ?? "—")
                        \(display.label): \(display.value) (last Everyday sample); \(display.diagnostics)
                        Optimized charging: \(details?.optimizedStatus ?? "Not reported")
                        Adapter rating: \(details?.charger.map(String.init) ?? "—") W
                        Mode: \(mode?.rawValue ?? "—"), profile: \(profile?.source ?? "—"), high supported: \(profile?.high == true)
                        """
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(text, forType: .string)
                    }
                }
                Button("Open Activity Monitor") {
                    NSWorkspace.shared.open(URL(fileURLWithPath: "/System/Applications/Utilities/Activity Monitor.app"))
                }
                Divider()
                Button("Quit Wattch") { NSApp.terminate(nil) }.keyboardShortcut("q")
            } label: {
                Image(systemName: "ellipsis.circle").font(.system(size: 17))
                    .frame(width: 28, height: 28, alignment: .trailing)
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            .accessibilityLabel("Wattch options")
        }
    }

    private func reading(_ stat: Stat, battery: Battery) -> (value: String?, help: String) {
        let value: String?
        let help: String
        switch stat {
        case .health:
            value = details?.capacityPercent.map { "\($0)%" }
            help = details?.reportedHealth == nil ? "Full charge capacity compared with design capacity, not current charge"
                : "Maximum capacity compared with new, from System Information, not current charge"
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
            value = details?.celsius.map { scale.display($0) }
            help = "Battery temperature sensor"
        case .remaining:
            value = details?.remainingCapacity.map { $0.formatted() + " mAh" }
            help = "Charge stored in the battery now, in mAh"
        case .fullCharge:
            value = details?.fullCapacity.map { $0.formatted() + " mAh" }
            help = "Charge the battery can hold when full"
        case .design:
            value = details?.designCapacity.map { $0.formatted() + " mAh" }
            help = "Original rated battery capacity"
        case .charger:
            value = battery.state == .draining ? "Disconnected" : details?.charger.map { "\($0) W" }
            help = "Adapter rating reported by the charger, not power use"
        }
        return (value, help)
    }

    private func liveReadings(_ battery: Battery) -> some View {
        let time = battery.approximateTime ?? (battery.minutes == nil ? battery.statusTime : battery.duration)
        let timeLabel = battery.approximateTime != nil ? "At recent draw" :
            battery.minutes != nil ? (battery.state == .charging ? "Until full" : "Time left") :
            battery.onAdapter ? "Power adapter" : battery.state == .charging ? "Time to full pending" : "Battery status"
        let hasTime = battery.approximateTime != nil || battery.minutes != nil
        let useBattery = battery.systemWatts == nil && (battery.watts ?? 0) > 0
        let rate = useBattery ? battery.rate : battery.systemRate ?? "—"
        let rateLabel = useBattery ? battery.rateLabel : "System draw"
        return VStack(spacing: 0) {
            HStack(alignment: .firstTextBaseline) {
                Text(styled(time, size: hasTime ? 34 : 22))
                Spacer(minLength: 8)
                Text(styled(rate, size: 22))
                    .foregroundStyle(rate == "—" ? colors.detail : colors.text)
                    .help(useBattery ? battery.source : "\(battery.systemSource), not adapter rating or app power")
            }
            .monospacedDigit().lineLimit(1).minimumScaleFactor(0.65)
            HStack {
                Text(timeLabel)
                Spacer()
                Text(rateLabel)
            }
            .font(.callout).foregroundStyle(colors.detail)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(timeLabel), \(time). \(rateLabel), \(rate)")
    }

    private func styled(_ value: String, size: CGFloat, units: [String] = ["h", "m", "W"]) -> AttributedString {
        var text = AttributedString(value)
        text.font = Font.system(size: size, weight: .medium)
        guard value.first?.isNumber == true || value.hasPrefix("≈") || value.hasPrefix("<") else { return text }
        for unit in units {
            if let range = text.range(of: unit) {
                text[range].font = Font.system(size: (size * 0.62).rounded(), weight: .medium)
            }
        }
        return text
    }
}

struct ModeSlider: View {
    let colors: PanelColors
    let choices: [PowerMode]
    let mode: PowerMode?
    let select: (PowerMode) -> Void
    @GestureState private var drag: CGFloat?
    @FocusState private var focused: Bool
    @State private var keyboard = false
    @Environment(\.layoutDirection) private var direction
    @Environment(\.isEnabled) private var enabled

    private func step(_ delta: Int) {
        guard enabled, let mode, let current = choices.firstIndex(of: mode),
              choices.indices.contains(current + delta) else { return }
        select(choices[current + delta])
    }

    var body: some View {
        GeometryReader { proxy in
            let inset: CGFloat = choices.count == 2 ? 32 : 24
            let width = max(1, proxy.size.width - 2 * inset)
            let spacing = width / CGFloat(choices.count - 1)
            let current = mode.flatMap { choices.firstIndex(of: $0) }
            let position = drag ?? current.map { CGFloat($0) * spacing }
            let ink = colors.increased ? colors.text : Color(nsColor: .controlAccentColor)
            let logicalX: (CGFloat) -> CGFloat = { x in
                min(width, max(0, (direction == .rightToLeft ? proxy.size.width - x : x) - inset))
            }
            ZStack(alignment: .topLeading) {
                Capsule().fill(colors.outline).frame(width: width, height: 4)
                    .offset(x: inset, y: 11)
                if let position {
                    Capsule().fill(ink).frame(width: position, height: 4)
                        .offset(x: inset, y: 11)
                }
                ForEach(choices.indices, id: \.self) { index in
                    let choice = choices[index]
                    let x = CGFloat(index) * spacing
                    let active = position.map { Int(($0 / spacing).rounded()) == index } ?? false
                    Circle().fill(x <= (position ?? -1) ? ink : colors.outline)
                        .frame(width: 6, height: 6).offset(x: inset + x - 3, y: 10)
                    Text(choice == .low ? "Low" : choice == .high ? "High" : "Automatic")
                        .font(.callout.weight(active ? .semibold : .regular))
                        .foregroundStyle(active ? colors.text : colors.detail)
                        .frame(width: 88).offset(x: inset + x - 44, y: 28)
                }
                if let position {
                    Circle().fill(.white)
                        .overlay(Circle().strokeBorder(Color.black.opacity(colors.increased ? 1 : 0.32),
                                                       lineWidth: colors.increased ? 2 : 1))
                        .shadow(color: .black.opacity(0.22), radius: 2, y: 1)
                        .frame(width: 20, height: 20)
                        .background {
                            if focused && keyboard {
                                Circle().stroke(ink.opacity(colors.increased ? 1 : 0.45), lineWidth: 3)
                                    .frame(width: 26, height: 26)
                            }
                        }
                        .offset(x: inset + position - 10, y: 3)
                }
            }
            .frame(width: proxy.size.width, height: proxy.size.height, alignment: .topLeading)
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0)
                .updating($drag) { value, state, _ in state = logicalX(value.location.x) }
                .onChanged { _ in keyboard = false }
                .onEnded { value in
                    guard enabled, let target = PowerMode.snap(logicalX(value.location.x), width: width, choices: choices),
                          target != mode else { return }
                    select(target)
                })
        }
        .frame(height: 46)
        .focusable()
        .focusEffectDisabled()
        .focused($focused)
        .onChange(of: focused) { _, now in
            let event = NSApp.currentEvent?.type
            keyboard = now && (event == .keyDown || event == .keyUp)
        }
        .onMoveCommand { move in
            keyboard = true
            switch move {
            case .left: step(direction == .leftToRight ? -1 : 1)
            case .right: step(direction == .leftToRight ? 1 : -1)
            case .up: step(1)
            case .down: step(-1)
            default: break
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityIdentifier("Everyday.PowerModeSlider")
        .accessibilityLabel("Power mode")
        .accessibilityValue(mode?.rawValue ?? "Checking mode")
        .accessibilityAdjustableAction { step($0 == .increment ? 1 : -1) }
    }
}

private struct Trace: View {
    let colors: PanelColors
    let history: History
    let date: Date

    var body: some View {
        let ink = colors.data
        let peak = history.peak
        let scale = max(10, ceil(peak * 1.2 / 10) * 10)
        let count = history.samples.count
        VStack(spacing: 4) {
            Canvas { context, size in
                let label = context.resolve(Text("\(Int(scale)) W").font(.system(size: 10, weight: .medium)))
                context.draw(label, at: CGPoint(x: 0, y: 7), anchor: .leading)
                var grid = Path()
                grid.move(to: CGPoint(x: label.measure(in: size).width + 4, y: 7))
                grid.addLine(to: CGPoint(x: size.width, y: 7))
                context.stroke(grid, with: .color(colors.text.opacity(0.12)),
                               style: StrokeStyle(lineWidth: 1, dash: [2, 3]))
                var baseline = Path()
                baseline.move(to: CGPoint(x: 0, y: size.height - 4))
                baseline.addLine(to: CGPoint(x: size.width, y: size.height - 4))
                context.stroke(baseline, with: .color(colors.text.opacity(0.12)), lineWidth: 1)

                func point(_ sample: History.Sample) -> CGPoint {
                    CGPoint(x: 4 + (size.width - 8) * (1 - date.timeIntervalSince(sample.date) / History.window),
                            y: 7 + (size.height - 11) * (1 - sample.watts / scale))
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
                    area.move(to: CGPoint(x: start.x, y: size.height - 4))
                    area.addLine(to: start)
                    for sample in run.dropFirst() {
                        let p = point(sample)
                        line.addLine(to: p)
                        area.addLine(to: p)
                    }
                    area.addLine(to: CGPoint(x: point(last).x, y: size.height - 4))
                    area.closeSubpath()
                }
                context.fill(area, with: .color(ink.opacity(0.10)))
                context.stroke(line, with: .color(ink), style: StrokeStyle(lineWidth: colors.increased ? 2 : 1.5, lineJoin: .round))
                if let end = history.samples.last {
                    let p = point(end)
                    context.fill(Path(ellipseIn: CGRect(x: p.x - 4, y: p.y - 4, width: 8, height: 8)), with: .color(colors.surface))
                    dots.addEllipse(in: CGRect(x: p.x - 3, y: p.y - 3, width: 6, height: 6))
                }
                context.fill(dots, with: .color(ink))
            }
            HStack {
                Text("15 min ago")
                Spacer()
                Text("Now")
            }
        }
        .font(.system(size: 11))
        .foregroundStyle(colors.detail)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(count == 0 ? "No power readings" :
            "\(history.label), last 15 minutes, \(count) readings, peak \(peak.formatted(.number.precision(.fractionLength(1)))) watts")
    }
}
