import SwiftUI
import AppKit

final class TestWindow: NSWindow {
    override var isKeyWindow: Bool { true }
    override var isMainWindow: Bool { true }
}
@main
struct Preview {
    @MainActor static func main() throws {
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.regular)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
            NSApp.activate(ignoringOtherApps: true)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
                do { try runTests() } catch { print(error); exit(1) }
                exit(0)
            }
        }
        NSApp.run()
    }
    @MainActor static func runTests() throws {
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
        var requests: [PowerMode] = []
        let slider = NSHostingView(rootView: ModeSlider(choices: [.low, .automatic, .high], mode: .automatic) {
            requests.append($0)
        }.frame(width: 330, height: 40))
        let test = TestWindow(contentRect: CGRect(x: 0, y: 0, width: 330, height: 40), styleMask: [.titled], backing: .buffered, defer: false)
        test.contentView = slider
        test.center()
        test.makeKeyAndOrderFront(nil)
        test.makeKey()
        spin(0.3)
        func mouse(_ type: NSEvent.EventType, _ x: CGFloat) {
            print("window",test.isKeyWindow,NSApp.isActive,slider.bounds,slider.hitTest(NSPoint(x:x,y:20)) as Any)
            test.sendEvent(NSEvent.mouseEvent(with: type, location: NSPoint(x: x, y: 20), modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: test.windowNumber, context: nil, eventNumber: 1, clickCount: 1, pressure: 1)!)
            spin(0.08)
            print("slider",type.rawValue,requests)
        }
        mouse(.leftMouseDown, 165)
        mouse(.leftMouseDragged, 280)
        precondition(requests.isEmpty)
        mouse(.leftMouseUp, 280)
        mouse(.leftMouseDown, 45)
        mouse(.leftMouseUp, 45)
        print("drag and click verified",requests == [.high,.low])
        test.orderOut(nil)
        var full = Battery(current: 100, maximum: 100, onAC: true, charging: false, charged: true, emptyMinutes: nil, fullMinutes: nil, millivolts: 12600, milliamps: 0)
        full.systemWatts = 16.85
        full.source = "Instant · 0 mA"
        let pack = Details(cycles: 232, designCapacity: 6000, fullCapacity: 5580, remainingCapacity: 5580, millivolts: 12600, health: "Good", temperature: 3010, adapterWatts: 94)
        var history = History()
        let date = Date()
        func dashboard(_ battery: Battery, _ details: Details) -> some View {
            Dashboard(battery: battery, details: details, history: history, date: date, stats: Stat.allCases, showChart: true, showApps: true, openSettings: {})
        }
        PowerMode.profile = ModeProfile(capabilities: "Capabilities for AC Power:\n lowpowermode\n highpowermode", live: "powermode 2")
        PowerMode.cache.store(.high, for: "false-\(ProcessInfo.processInfo.isLowPowerModeEnabled)", at: ProcessInfo.processInfo.systemUptime)
        UserDefaults.standard.set(true, forKey: Preference.appsExpanded)
        for stat in Stat.allCases { UserDefaults.standard.set(true, forKey: stat.key) }
        UserDefaults.standard.set("°C", forKey: Preference.temperatureScale)
        UserDefaults.standard.set(true, forKey: "showHealth")
        var held = pack
        held.optimizedEngaged = false
        try render(dashboard(full,held), "health", false)
        try render(dashboard(full,pack), "health-dark", true)
        UserDefaults.standard.set(false, forKey: "showHealth")
        try render(dashboard(full,pack), "cold", false, 1.8)
        UserDefaults.standard.set(true, forKey: "previewEnergy")
        UserDefaults.standard.set("°F", forKey: Preference.temperatureScale)
        try render(dashboard(full,pack), "energy", true)
        UserDefaults.standard.set(false, forKey: Preference.appsExpanded)
        try render(dashboard(full,pack), "full", true)
        var charging = Battery(current: 72, maximum: 100, onAC: true, charging: true, charged: false, emptyMinutes: nil, fullMinutes: 85, millivolts: 12600, milliamps: 2150)
        charging.systemWatts = 11.4
        charging.source = "Instant · 2150 mA"
        var partial = pack
        partial.remainingCapacity = 4018
        try render(dashboard(charging,partial), "charging", false)
        var missing = Battery(current: 100, maximum: 100, onAC: true, charging: false, charged: true, emptyMinutes: nil, fullMinutes: nil)
        missing.source = "No battery voltage"
        UserDefaults.standard.set(false, forKey: "previewEnergy")
        try render(dashboard(missing,Details(cycles:232,adapterWatts:94)), "missing", false)
        try render(SettingsView(), "settings", false)
        UserDefaults.standard.set(1, forKey: "previewPage")
        try render(SettingsView(), "modes", true)
        UserDefaults.standard.set(true, forKey: "previewEnergy")
        var drain = full
        for n in 0...90 {
            drain = Battery(current: 72, maximum: 100, onAC: false, charging: false, charged: false, emptyMinutes: 320, fullMinutes: nil, millivolts: 12600, milliamps: -700 + Int64(250 * sin(Double(n)/3)) + Int64(n%5)*20)
            history.record(drain, at: date.addingTimeInterval(Double(n-90)*10))
        }
        drain.source = "Average"
        UserDefaults.standard.set(true, forKey: Preference.appsExpanded)
        PowerMode.cache.store(.automatic, for: "true-\(ProcessInfo.processInfo.isLowPowerModeEnabled)", at: ProcessInfo.processInfo.systemUptime)
        var portable = pack
        portable.adapterWatts = nil
        portable.remainingCapacity = 4018
        try render(dashboard(drain,portable), "chart", false, 2.0)
        drain.systemWatts = 11.9
        let samples = [full, charging, drain, missing]
        try render(VStack(alignment: .leading, spacing: 16) {
            ForEach(samples.indices, id: \.self) { index in
                let sample = samples[index]
                HStack(spacing: 5) {
                    Image(systemName: sample.symbol)
                    if sample.onAdapter { Image(systemName: "powerplug.fill").font(.caption2) }
                    Text(sample.menuTitle(percent: true, time: true, power: true))
                        .font(.system(size: 13, weight: .medium)).monospacedDigit()
                }
            }
        }.padding(), "menu", true)
    }
}
