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
    @AppStorage(Preference.menuTime) private var menuTime = true
    @AppStorage(Preference.menuWatts) private var menuWatts = false
    @AppStorage(Preference.chart) private var chart = true
    @AppStorage(Preference.apps) private var apps = true

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Picker("Settings", selection: $page) {
                Text("Display").tag(0)
                Text("Power modes").tag(1)
                Text("Updates").tag(2)
            }.labelsHidden().pickerStyle(.segmented)
            if page == 0 {
                Picker("Appearance", selection: $appearance) {
                    ForEach(WattchAppearance.allCases, id: \.self) { Text($0.rawValue) }
                }.pickerStyle(.segmented)
                section("Menu bar", icon: "menubar.rectangle") {
                    Toggle("Percentage", isOn: $menuPercent)
                    Toggle("Time or status", isOn: $menuTime)
                    Toggle("System watts", isOn: $menuWatts)
                        .help("Checks whole-Mac power about once a minute while shown")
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
            } else if page == 2 {
                UpdateSettings()
            } else {
                Label("Run your own shortcuts", systemImage: "bolt.circle").font(.headline)
                Text("Right-click the menu bar icon to switch modes. Wattch asks for administrator approval for each change to the active power profile. Enter a trusted shortcut name to override a mode, or leave it blank.")
                    .fixedSize(horizontal: false, vertical: true)
                Grid(alignment: .leading, verticalSpacing: 12) {
                    ForEach(PowerMode.choices, id: \.self) { ShortcutField(mode: $0) }
                }
                Text("Wattch asks before running a shortcut and checks the active mode afterward. macOS handles permissions.")
                    .fixedSize(horizontal: false, vertical: true)
                Button("Open Battery Settings…", action: PowerMode.openSettings)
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

private struct ShortcutField: View {
    let mode: PowerMode
    @AppStorage private var name: String

    init(mode: PowerMode) {
        self.mode = mode
        _name = AppStorage(wrappedValue: "", mode.shortcutKey)
    }

    var body: some View {
        GridRow {
            Text(mode.rawValue)
            TextField("Shortcut name", text: $name).accessibilityLabel(mode.rawValue + " shortcut")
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
            message = result == nil ? "Change cancelled or failed. Check Battery Settings." :
                actual == mode && (profile == nil || profile == PowerMode.profile) ? "Verified: \(mode.rawValue)" : "Change not verified. Check Battery Settings."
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
