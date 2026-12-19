import SwiftUI

struct PanelColors {
    let dark: Bool
    let increased: Bool

    var surface: Color { Color(white: increased ? (dark ? 0 : 1) : (dark ? 0.13 : 0.97)) }
    var text: Color { Color(white: dark ? 1 : 0.06) }
    var detail: Color { increased ? text : Color(white: dark ? 0.79 : 0.32) }
    var track: Color { Color(white: dark ? 0.21 : 0.89) }
    var selection: Color { Color(white: dark ? 0.08 : 1) }
    var outline: Color { increased ? text : Color(white: dark ? 0.66 : 0.45) }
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
    @AppStorage(Preference.appsExpanded) private var appsExpanded = false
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
        .task { if showApps && !appsExpanded { await Activity.prepare() } }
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
            .padding(3)
            .background(colors.track, in: RoundedRectangle(cornerRadius: 9))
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
                .frame(maxWidth: .infinity, minHeight: 24)
                .contentShape(Rectangle())
                .background {
                    if selected {
                        RoundedRectangle(cornerRadius: 6).fill(colors.selection)
                            .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(colors.outline, lineWidth: colors.increased ? 2 : 1))
                    }
                }
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private func settingsLink(_ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title).underline().foregroundStyle(colors.link)
        }.buttonStyle(.plain)
    }

    private var everyday: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let battery {
                HStack(alignment: .firstTextBaseline) {
                    metric(battery.approximateTime ?? (battery.minutes == nil ? battery.statusTime : battery.duration),
                           battery.approximateTime != nil ? "At recent draw" :
                            battery.minutes != nil ? (battery.state == .charging ? "Until full" : "Time left") :
                            battery.onAdapter ? "Power adapter" : battery.state == .charging ? "Time to full pending" : "Battery status",
                           size: 31, alignment: .leading)
                    Spacer(minLength: 8)
                    if let rate = battery.systemRate {
                        metric(rate, "System draw", size: 31, alignment: .trailing)
                            .help("\(battery.systemSource), not adapter rating or app power")
                    } else if let watts = battery.watts, watts > 0 {
                        metric(battery.rate, battery.rateLabel, size: 31, alignment: .trailing)
                    } else {
                        metric("—", "System draw", size: 31, alignment: .trailing)
                    }
                }
                if battery.watts == nil {
                    Text("Battery flow unavailable")
                } else if battery.watts == 0 {
                    Text("Battery idle · 0 W net").foregroundStyle(colors.detail)
                } else if battery.systemWatts != nil {
                    Text("\(battery.rateLabel) · \(battery.rate)").fontWeight(.medium)
                }
                if showChart, !history.samples.isEmpty {
                    Trace(colors: colors, history: history, date: date).frame(height: 70)
                }
            } else {
                Text("No internal battery reported by macOS or the battery sensor.")
            }
            HStack {
                Label(display.label, systemImage: "display")
                Spacer()
                Text(display.value).monospacedDigit().foregroundStyle(colors.detail)
            }
            .font(.callout)
            .help("Built-in backlight or chip display controller only, not total panel power. " + display.diagnostics)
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
                apps
            }
        }
    }

    private var health: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let battery {
                if !stats.isEmpty {
                    VStack(spacing: 9) {
                        if stats.contains(.health), let percent = details?.capacityPercent {
                            HStack(spacing: 16) {
                                ZStack {
                                    Circle().stroke(colors.outline, lineWidth: 2)
                                    Circle().trim(from: 0, to: min(1, CGFloat(percent) / 100))
                                        .stroke(colors.link, style: StrokeStyle(lineWidth: 7, lineCap: .round))
                                        .rotationEffect(.degrees(-90))
                                    Text("\(percent)%").font(.system(size: 20, weight: .semibold)).monospacedDigit()
                                }
                                .frame(width: 78, height: 78)
                                .padding(4)
                                VStack(alignment: .leading, spacing: 5) {
                                    Text("Maximum capacity").font(.headline)
                                    Text(details?.reportedHealth == nil ? "Full charge vs. design" : "Compared with new")
                                        .font(.callout).foregroundStyle(colors.detail)
                                }
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .accessibilityElement(children: .ignore)
                            .accessibilityLabel("Maximum capacity")
                            .accessibilityValue("\(percent)%")
                            .help(reading(.health, battery: battery).help)
                        }
                        let rows = stats.filter { $0 != .health || details?.capacityPercent == nil }
                        let maximum = [details?.remainingCapacity, details?.fullCapacity, details?.designCapacity]
                            .compactMap { $0 }.max() ?? 0
                        ForEach(rows) { stat in
                            let item = reading(stat, battery: battery)
                            VStack(spacing: 5) {
                                HStack(alignment: .firstTextBaseline) {
                                    Text(stat == .health ? "Maximum capacity" : stat == .charger ? "Charger rating" : stat.title)
                                    Spacer()
                                    Text(item.value ?? "Not reported").fontWeight(.medium).monospacedDigit()
                                        .multilineTextAlignment(.trailing)
                                }
                                if maximum > 0, let amount = capacity(stat) {
                                    GeometryReader { proxy in
                                        Capsule().fill(colors.selection).overlay(alignment: .leading) {
                                            Capsule().fill(colors.link)
                                                .frame(width: proxy.size.width * CGFloat(amount) / CGFloat(maximum))
                                        }
                                    }
                                    .frame(height: 5)
                                    .accessibilityHidden(true)
                                }
                            }
                            .help(item.help)
                            .accessibilityElement(children: .combine)
                        }
                    }
                    .padding(12)
                    .background(colors.track, in: RoundedRectangle(cornerRadius: 12))
                } else {
                    settingsLink("Choose battery details…", action: openSettings)
                }
                Text(battery.source + (details?.millivolts.map { String(format: " · %.2f V", Double($0) / 1000) } ?? ""))
                    .font(.callout).foregroundStyle(colors.detail).textSelection(.enabled)
            } else {
                Text("No internal battery reported.")
            }
            Divider()
            Label("Optimized Battery Charging", systemImage: "bolt.circle").font(.headline)
            Text(details?.optimizedStatus ?? "Not reported")
            Text("macOS can delay a full charge to reduce battery aging. Check whether it’s enabled in Battery Settings.")
                .font(.callout).foregroundStyle(colors.detail).fixedSize(horizontal: false, vertical: true)
            settingsLink("Open Battery Settings…", action: PowerMode.openSettings)
        }
    }

    private func capacity(_ stat: Stat) -> Int? {
        switch stat {
        case .remaining: return details?.remainingCapacity
        case .fullCharge: return details?.fullCapacity
        case .design: return details?.designCapacity
        default: return nil
        }
    }

    private var modeControls: some View {
        VStack(spacing: 8) {
            HStack {
                Text("Power mode").fontWeight(.semibold)
                Spacer()
                settingsLink("Battery Settings…", action: PowerMode.openSettings)
            }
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
        HStack(spacing: 8) {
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
                        .foregroundStyle(colors.detail)
                        .rotationEffect(.degrees(appsExpanded ? 90 : 0))
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityValue(appsExpanded ? "Expanded" : "Collapsed")
            .accessibilityHint("Shows estimated battery use by app from CPU energy")
            if appsExpanded {
                Activity(colors: colors, details: details)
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
            value = details?.celsius.map { scale.display($0) }
            help = "Battery temperature sensor"
        case .remaining:
            value = details?.remainingCapacity.map { $0.formatted() + " mAh" }
            help = "Charge currently stored in the battery"
        case .fullCharge:
            value = details?.fullCapacity.map { $0.formatted() + " mAh" }
            help = "Charge the battery can hold now"
        case .design:
            value = details?.designCapacity.map { $0.formatted() + " mAh" }
            help = "Original rated battery capacity"
        case .charger:
            value = battery.state == .draining ? "Disconnected" : details?.charger.map { "\($0) W" }
            help = "Adapter rating reported by the charger, not power use"
        }
        return (value, help)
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
            let inset: CGFloat = 32
            let width = max(1, proxy.size.width - 2 * inset)
            let spacing = width / CGFloat(choices.count - 1)
            let current = mode.flatMap { choices.firstIndex(of: $0) }
            let position = drag ?? current.map { CGFloat($0) * spacing }
            let ink = colors.link
            let logicalX: (CGFloat) -> CGFloat = { x in
                min(width, max(0, (direction == .rightToLeft ? proxy.size.width - x : x) - inset))
            }
            ZStack(alignment: .topLeading) {
                Capsule().fill(colors.outline).frame(width: width, height: 5)
                    .offset(x: inset, y: 12)
                if let position {
                    Capsule().fill(ink).frame(width: position, height: 5)
                        .offset(x: inset, y: 12)
                }
                ForEach(choices.indices, id: \.self) { index in
                    let choice = choices[index]
                    let x = CGFloat(index) * spacing
                    let active = position.map { Int(($0 / spacing).rounded()) == index } ?? false
                    Circle().fill(x <= (position ?? -1) ? ink : colors.outline)
                        .frame(width: 9, height: 9).offset(x: inset + x - 4.5, y: 10)
                    Text(choice == .low ? "Low" : choice == .high ? "High" : "Automatic")
                        .font(.callout.weight(active ? .semibold : .regular))
                        .foregroundStyle(active ? colors.text : colors.detail)
                        .frame(width: 88).offset(x: inset + x - 44, y: 30)
                }
                if let position {
                    Circle().fill(.white)
                        .overlay(Circle().strokeBorder(ink, lineWidth: 3))
                        .shadow(color: .black.opacity(0.22), radius: 2, y: 1)
                        .frame(width: 22, height: 22)
                        .background {
                            if focused && keyboard {
                                Circle().stroke(ink.opacity(colors.increased ? 1 : 0.45), lineWidth: 3)
                                    .frame(width: 30, height: 30)
                            }
                        }
                        .offset(x: inset + position - 11, y: 3.5)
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
        .frame(height: 48)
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

    private var ink: Color {
        if colors.increased { return colors.text }
        return colors.dark ? Color(red: 0.36, green: 0.89, blue: 0.81)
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
                        let y = 4 + (size.height - 8) * CGFloat(row) / 2
                        grid.move(to: CGPoint(x: 0, y: y))
                        grid.addLine(to: CGPoint(x: size.width, y: y))
                    }
                    context.stroke(grid, with: .color(colors.text.opacity(0.12)),
                                   style: StrokeStyle(lineWidth: 1, dash: [2, 3]))
                    var baseline = Path()
                    baseline.move(to: CGPoint(x: 0, y: size.height - 4))
                    baseline.addLine(to: CGPoint(x: size.width, y: size.height - 4))
                    context.stroke(baseline, with: .color(colors.text.opacity(0.12)), lineWidth: 1)

                    func point(_ sample: History.Sample) -> CGPoint {
                        CGPoint(x: 4 + (size.width - 8) * (1 - date.timeIntervalSince(sample.date) / History.window),
                                y: 4 + (size.height - 8) * (1 - sample.watts / scale))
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
                    context.fill(area, with: .linearGradient(
                        Gradient(colors: [ink.opacity(0.14), ink.opacity(0)]),
                        startPoint: .zero, endPoint: CGPoint(x: 0, y: size.height)))
                    context.stroke(line, with: .color(ink), style: StrokeStyle(lineWidth: 2, lineJoin: .round))
                    if let end = history.samples.last {
                        let p = point(end)
                        dots.addEllipse(in: CGRect(x: p.x - 3, y: p.y - 3, width: 6, height: 6))
                    }
                    context.fill(dots, with: .color(ink))
                }
                .padding(.top, 7)
                HStack {
                    Text("15 min ago")
                    Spacer()
                    Text(history.label).fontWeight(.medium)
                    Spacer()
                    Text("Now")
                }
            }
            VStack(alignment: .trailing) {
                Text("\(Int(scale)) W")
                Spacer()
                Text("0 W")
            }.padding(.bottom, 14)
        }
        .font(.system(size: 12))
        .foregroundStyle(colors.detail)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(count == 0 ? "No power readings" :
            "\(history.label), last 15 minutes, \(count) readings, peak \(peak.formatted(.number.precision(.fractionLength(1)))) watts")
    }
}
