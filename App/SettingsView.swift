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

struct SettingsView: View {
    @State private var page = 0
    @AppStorage(WattchAppearance.key) private var appearance = WattchAppearance.system
    @AppStorage(Preference.temperatureScale) private var scale = TemperatureScale.system
    @AppStorage(Preference.menuPercent) private var menuPercent = true
    @AppStorage(Preference.menuFull) private var menuFull = true
    @AppStorage(Preference.menuUntilFull) private var menuUntilFull = true
    @AppStorage(Preference.menuTimeLeft) private var menuTimeLeft = true
    @AppStorage(Preference.menuWatts) private var menuWatts = false
    @AppStorage(Preference.chart) private var chart = true
    @AppStorage(Preference.apps) private var apps = true

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Picker("Settings", selection: $page) {
                Text("Display").tag(0)
                Text("Updates").tag(1)
            }.labelsHidden().pickerStyle(.segmented)
            if page == 0 {
                Picker("Appearance", selection: $appearance) {
                    ForEach(WattchAppearance.allCases, id: \.self) { Text($0.rawValue) }
                }.pickerStyle(.segmented)
                section("Menu bar", icon: "menubar.rectangle") {
                    Toggle("Percentage", isOn: $menuPercent)
                    Toggle("System watts", isOn: $menuWatts)
                        .help("Checks whole-Mac power about once a minute while shown")
                    Toggle("Time left on battery", isOn: $menuTimeLeft)
                    Toggle("Time until full", isOn: $menuUntilFull)
                        .help("Shows Not charging when plugged in but not charging")
                    Toggle("Full when charged", isOn: $menuFull)
                }
                section("Everyday", icon: "chart.xyaxis.line") {
                    Toggle("Power history", isOn: $chart)
                    Toggle("App energy", isOn: $apps)
                }
                section("Battery Health", icon: "battery.75percent") {
                    ForEach(Stat.allCases.filter { !Stat.capacities.contains($0) }) { StatToggle(stat: $0) }
                }
                Picker("Temperature unit", selection: $scale) {
                    ForEach(TemperatureScale.allCases, id: \.self) { Text($0.rawValue) }
                }.pickerStyle(.segmented)
                section("Capacity (mAh)", icon: "battery.100percent") {
                    ForEach(Stat.capacities) { StatToggle(stat: $0) }
                }
            } else {
                UpdateSettings()
            }
            Divider()
            HStack {
                Text("Wattch").fontWeight(.semibold)
                Text(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "")
                Spacer()
                Link("GitHub", destination: URL(string: "https://github.com/MatthewS65537/Wattch")!)
                Link("MIT License", destination: URL(string: "https://github.com/MatthewS65537/Wattch/blob/main/LICENSE")!)
            }
            Text("© 2026 Matthew Su").font(.callout)
        }
        .toggleStyle(.checkbox)
        .padding(24)
        .frame(width: 432)
        .fixedSize(horizontal: false, vertical: true)
    }

    private func section<Content: View>(_ title: String, icon: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Label(title, systemImage: icon).font(.headline)
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), alignment: .leading), count: 2),
                      spacing: 10, content: content)
        }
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
    @AppStorage private var enabled: Bool

    init(stat: Stat) {
        self.stat = stat
        _enabled = AppStorage(wrappedValue: stat.enabledByDefault, stat.key)
    }

    var body: some View {
        Toggle(stat.title, isOn: $enabled)
    }
}
