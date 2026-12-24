import SwiftUI

enum WattchAppearance: String, CaseIterable {
    case system = "System"
    case light = "Light"
    case dark = "Dark"

    static let key = "display.appearance"

    func native(increasedContrast: Bool) -> NSAppearance? {
        switch self {
        case .system: return nil
        case .light: return NSAppearance(named: increasedContrast ? .accessibilityHighContrastAqua : .aqua)
        case .dark: return NSAppearance(named: increasedContrast ? .accessibilityHighContrastDarkAqua : .darkAqua)
        }
    }
}

enum SettingsPane: Int, CaseIterable {
    case general, menuBar, health, updates

    var title: String {
        switch self {
        case .general: return "General"
        case .menuBar: return "Menu Bar"
        case .health: return "Battery Health"
        case .updates: return "Updates"
        }
    }

    var symbol: String {
        switch self {
        case .general: return "gearshape"
        case .menuBar: return "menubar.rectangle"
        case .health: return "battery.75percent"
        case .updates: return "arrow.triangle.2.circlepath"
        }
    }

    @MainActor static func controller(unreported: Set<Stat>) -> NSTabViewController {
        let tabs = NSTabViewController()
        tabs.tabStyle = .toolbar
        for pane in allCases {
            let host = NSHostingController(rootView: SettingsView(pane: pane, unreported: unreported))
            host.sizingOptions = .preferredContentSize
            host.title = pane.title
            let item = NSTabViewItem(viewController: host)
            item.label = pane.title
            item.image = NSImage(systemSymbolName: pane.symbol, accessibilityDescription: nil)
            tabs.addTabViewItem(item)
        }
        return tabs
    }
}

struct SettingsView: View {
    let pane: SettingsPane
    var unreported: Set<Stat> = []
    @AppStorage(WattchAppearance.key) private var appearance = WattchAppearance.system
    @AppStorage(Preference.temperatureScale) private var scale = TemperatureScale.system
    @AppStorage(Preference.menuPercent) private var menuPercent = true
    @AppStorage(Preference.menuUntilFull) private var menuUntilFull = true
    @AppStorage(Preference.menuTimeLeft) private var menuTimeLeft = true
    @AppStorage(Preference.menuWatts) private var menuWatts = false
    @AppStorage(Preference.chart) private var chart = true
    @AppStorage(Preference.apps) private var apps = true
    @AppStorage(Stat.temperature.key) private var temperature = Stat.temperature.enabledByDefault

    var body: some View {
        Form {
            switch pane {
            case .general: general
            case .menuBar: menuBar
            case .health: health
            case .updates:
                UpdateSections()
                about
            }
        }
        .formStyle(.grouped)
        .scrollDisabled(true)
        .frame(width: 460)
        .fixedSize(horizontal: false, vertical: true)
    }

    @ViewBuilder private var menuBar: some View {
        Section {
            MenuBarPreview(percent: menuPercent, timeLeft: menuTimeLeft, untilFull: menuUntilFull, watts: menuWatts)
        }
        Section {
            Toggle("Percentage in battery icon", isOn: $menuPercent)
            Toggle("Time left on battery", isOn: $menuTimeLeft)
            Toggle("Time until full", isOn: $menuUntilFull)
            Toggle(isOn: $menuWatts) {
                Text("Total draw")
                Text("Mac input including charging, or battery draw. “Load” means system use only.")
            }
        } footer: {
            Text("Times appear only while an estimate is available.")
                .foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    @ViewBuilder private var general: some View {
        Section {
            Picker("Appearance", selection: $appearance) {
                ForEach(WattchAppearance.allCases, id: \.self) { Text($0.rawValue) }
            }
            .pickerStyle(.segmented)
            .fixedSize()
        } footer: {
            Text("Applies to the Wattch popover and this window.")
                .foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .leading)
        }
        Section("Everyday") {
            Toggle("Power history", isOn: $chart)
            Toggle("App energy", isOn: $apps)
        }
    }

    @ViewBuilder private var health: some View {
        Section {
            ForEach(Stat.popoverOrder.prefix(5)) { StatToggle(stat: $0, unreported: unreported.contains($0)) }
        } header: {
            Text("Capacity and condition")
        }
        Section {
            ForEach(Stat.popoverOrder.dropFirst(5)) { stat in
                StatToggle(stat: stat, unreported: unreported.contains(stat))
                if stat == .temperature {
                    Picker("Temperature unit", selection: $scale) {
                        ForEach(TemperatureScale.allCases, id: \.self) { Text($0.rawValue) }
                    }
                    .pickerStyle(.segmented)
                    .fixedSize()
                    .disabled(!temperature)
                }
            }
        } header: {
            Text("Live readings")
        } footer: {
            Text("Voltage and charging status always appear when reported.")
                .foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var about: some View {
        Section("About") {
            LabeledContent("Wattch", value: Updates.shared.version)
            HStack(spacing: 16) {
                Link("GitHub", destination: URL(string: "https://github.com/MatthewS65537/Wattch")!)
                Link("MIT License", destination: URL(string: "https://github.com/MatthewS65537/Wattch/blob/main/LICENSE")!)
                Spacer()
                Text("© 2026 Matthew Su").foregroundStyle(.secondary)
            }
        }
    }
}

private struct MenuBarPreview: View {
    let percent: Bool
    let timeLeft: Bool
    let untilFull: Bool
    let watts: Bool

    private static let samples: [(caption: String, battery: Battery)] = {
        let draining = Battery(current: 72, maximum: 100, onAC: false, charging: false, charged: false,
                               emptyMinutes: 155, fullMinutes: nil, millivolts: 12000, milliamps: -800)
        var charging = Battery(current: 41, maximum: 100, onAC: true, charging: true, charged: false,
                               emptyMinutes: nil, fullMinutes: 65)
        charging.inputWatts = 42.2
        var full = Battery(current: 100, maximum: 100, onAC: true, charging: false, charged: true,
                           emptyMinutes: nil, fullMinutes: nil)
        full.inputWatts = 6.3
        return [("On battery", draining), ("Charging", charging), ("Charged", full)]
    }()

    var body: some View {
        let preferences = [Preference.menuPercent: percent, Preference.menuTimeLeft: timeLeft,
                           Preference.menuUntilFull: untilFull, Preference.menuWatts: watts]
        HStack(alignment: .top, spacing: 0) {
            ForEach(Self.samples, id: \.caption) { sample in
                let icon = StatusBattery(level: sample.battery.percent, state: sample.battery.state, digits: percent, lowPower: false)
                let title = sample.battery.compactTitle(preferences: preferences)
                VStack(spacing: 6) {
                    HStack(spacing: 0) {
                        Image(nsImage: icon.image)
                        if !title.isEmpty {
                            Text(" " + title).font(.system(size: 12, weight: .medium)).monospacedDigit()
                        }
                    }
                    .frame(height: 22)
                    .padding(.horizontal, 8)
                    .background(.bar, in: RoundedRectangle(cornerRadius: 5))
                    .overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(.separator))
                    Text(sample.caption).font(.callout).foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(sample.caption)
                .accessibilityValue(title.isEmpty ? "Icon only" : title)
            }
        }
        .padding(.vertical, 4)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Menu bar preview")
    }
}

extension PowerMode {
    static var choices: [Self] { [.low, .automatic, .high] }
    var shortcutKey: String { "shortcut." + rawValue }
    var shortcut: String? {
        guard let name = UserDefaults.standard.string(forKey: shortcutKey)?.trimmingCharacters(in: .whitespacesAndNewlines),
              !name.isEmpty, !name.hasPrefix("-"), !name.contains("\n") else { return nil }
        return name
    }
    @MainActor static func openSettings() {
        cache = ModeCache()
        ModeAction.shared.message = nil
        if !NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.Battery-Settings.extension")!) {
            ModeAction.shared.message = "Open System Settings → Battery to change power mode."
        }
    }
}

@MainActor
final class ModeAction: ObservableObject {
    static let shared = ModeAction()
    @Published var busy = false
    @Published var message: String?
    @Published var revision = 0

    func run(_ mode: PowerMode, shortcut: String, profile: ModeProfile?) {
        guard !busy else { return }
        busy = true
        message = shortcut.isEmpty ? "Requesting authorization…" : "Running shortcut…"
        Task {
            defer {
                PowerMode.cache = ModeCache()
                busy = false
                revision += 1
            }
            let result: Data?
            if shortcut.isEmpty {
                _ = await PowerMode.current()
                guard let profile, profile == PowerMode.profile, let command = profile.command(mode) else {
                    message = "Power profile changed. Choose a mode again."
                    return
                }
                result = await outputOf("/usr/bin/osascript", ["-e", "do shell script \"\(command)\" with administrator privileges"], capture: false)
            } else {
                result = await outputOf("/usr/bin/shortcuts", ["run", shortcut], capture: false)
            }
            var actual = await PowerMode.current()
            for _ in 0..<3 where result != nil && actual != mode {
                try? await Task.sleep(for: .milliseconds(500))
                actual = await PowerMode.current()
            }
            guard result != nil, actual == mode, profile == nil || profile == PowerMode.profile else {
                message = result == nil ? "Change cancelled or failed. Check Battery Settings." : "Change not verified. Check Battery Settings."
                return
            }
            message = nil
            NSAccessibility.post(element: NSApp as Any, notification: .announcementRequested,
                                 userInfo: [.announcement: "Power mode: \(mode.rawValue)", .priority: NSAccessibilityPriorityLevel.high.rawValue])
        }
    }
}

private struct StatToggle: View {
    let stat: Stat
    let unreported: Bool
    @AppStorage private var enabled: Bool

    init(stat: Stat, unreported: Bool) {
        self.stat = stat
        self.unreported = unreported
        _enabled = AppStorage(wrappedValue: stat.enabledByDefault, stat.key)
    }

    var body: some View {
        Toggle(isOn: $enabled) {
            Text(stat.title)
            if unreported { Text("Not reported by this Mac") }
        }
    }
}
