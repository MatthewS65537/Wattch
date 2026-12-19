import SwiftUI
import AppKit

@main
struct Preview {
    @MainActor static func main() throws {
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.regular)
        UserDefaults.standard.register(defaults: Preference.defaults)
        func spin(_ interval: Double) {
            RunLoop.main.run(until: Date().addingTimeInterval(interval))
        }
        func render<V: View>(_ view: V, _ name: String, _ dark: Bool, _ delay: Double = 0.25) throws {
            let appearance = NSAppearance(named: dark ? .darkAqua : .aqua)!
            NSApp.appearance = appearance
            let host = NSHostingView(rootView: view.background(Color(nsColor: .windowBackgroundColor)).environment(\.colorScheme, dark ? .dark : .light))
            let window = NSWindow(contentRect: CGRect(origin: .zero, size: host.fittingSize), styleMask: [.borderless], backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.contentView = host
            window.appearance = appearance
            window.orderFrontRegardless()
            spin(delay)
            window.setContentSize(host.fittingSize)
            spin(0.1)
            host.layoutSubtreeIfNeeded()
            let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds)!
            host.cacheDisplay(in: host.bounds, to: rep)
            try rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: "\(name).png"))
            print(name,host.bounds)
            window.orderOut(nil)
            window.contentView = nil
        }
        var history = History()
        let date = Date()
        let pack = Details(fullCapacity: 5375, remainingCapacity: 5375, millivolts: 12000)
        func dashboard(_ battery: Battery) -> some View {
            Dashboard(battery: battery, details: pack, history: history, date: date, stats: Stat.allCases, showChart: true, showApps: true, openSettings: {})
        }
        PowerMode.profile = ModeProfile(capabilities: "Capabilities for Battery Power:\n lowpowermode\n highpowermode", live: "powermode 2")
        PowerMode.cache.store(.high, for: "true-\(ProcessInfo.processInfo.isLowPowerModeEnabled)", at: ProcessInfo.processInfo.systemUptime)
        UserDefaults.standard.set(true, forKey: Preference.appsExpanded)
        UserDefaults.standard.set(true, forKey: "previewEnergy")
        var battery = Battery(current: 100, maximum: 100, onAC: false, charging: false, charged: false, emptyMinutes: nil, fullMinutes: nil)
        battery.systemWatts = 12.9
        let start = ProcessInfo.processInfo.systemUptime
        battery.remainingWh = Details.remainingEnergy(["AppleRawCurrentCapacity":5375,"AppleRawMaxCapacity":5375], percent:100, millivolts:12000)
        let first = history.record(battery, at: date)!
        print("First synthetic estimate ms",(ProcessInfo.processInfo.systemUptime-start)*1000,first.statusTime)
        try render(dashboard(first), "first", true)
        history = History()
        var sample = first
        for i in 0...90 {
            battery.systemWatts = 12.9 + 3 * sin(Double(i-90)/3) + Double(i%5)
            sample = history.record(battery, at: date.addingTimeInterval(Double(i-90)*10))!
        }
        try render(dashboard(sample), "history", false)
        battery.remainingWh = nil
        try render(dashboard(history.record(battery, at: date)!), "unknown", true)
    }
}
