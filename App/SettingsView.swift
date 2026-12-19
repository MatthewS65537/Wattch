import SwiftUI

struct SettingsView: View {
    @AppStorage(Preference.menuPercent) private var menuPercent = true
    @AppStorage(Preference.menuTime) private var menuTime = false
    @AppStorage(Preference.menuWatts) private var menuWatts = false
    @AppStorage(Preference.chart) private var chart = true
    @AppStorage(Preference.apps) private var apps = true

    var body: some View {
        Form {
            Section("Menu bar") {
                Toggle("Percentage", isOn: $menuPercent)
                Toggle("Time remaining", isOn: $menuTime)
                Toggle("Battery power", isOn: $menuWatts)
                    .help("Checks battery power about once a minute while shown")
            }
            Section("Popover") {
                Toggle("Power history", isOn: $chart)
                Toggle("App energy", isOn: $apps)
                    .help("Measured only while the list is expanded")
                ForEach(Stat.allCases) { StatToggle(stat: $0) }
            }
            Section {
            } footer: {
                Text("Wattch only reads battery information. It never changes system settings.")
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .frame(width: 360)
        .fixedSize()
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
