import SwiftUI

@main
struct Panel {
    @MainActor static func main() throws {
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.regular)
        UserDefaults.standard.register(defaults: Preference.defaults)
        UserDefaults.standard.set(true, forKey: Preference.appsExpanded)
        UserDefaults.standard.set(true, forKey: "preview")
        let date = Date()
        var history = History()
        var battery = Battery(current: 100, maximum: 100, onAC: true, charging: false, charged: true, emptyMinutes: nil, fullMinutes: nil, milliamps: 0)
        for i in 0...30 {
            battery.systemWatts = 21.6 + 6 * sin(Double(i-30)/2) + (i % 7 == 0 ? 17 : 0)
            history.record(battery, at: date.addingTimeInterval(Double(i-30)*30))
        }
        let details = Details(cycles: 128, designCapacity: 5600, fullCapacity: 5375, remainingCapacity: 5375, millivolts: 12000, health: "Normal", temperature: 3100, adapterWatts: 96, reportedHealth: 96, optimizedEngaged: true)
        for dark in [false,true] {
            for increased in [false,true] {
                UserDefaults.standard.set(increased, forKey: "fixtureContrast")
                let normal: NSAppearance.Name = dark ? .darkAqua : .aqua
                let high: NSAppearance.Name = dark ? .accessibilityHighContrastDarkAqua : .accessibilityHighContrastAqua
                NSApp.appearance = NSAppearance(named: increased ? high : normal)!
                for health in [false,true] {
                    UserDefaults.standard.set(health, forKey: "showHealth")
                    var reference: Data?
                    for background in ["white","black","busy"] {
                        PowerMode.profile = ModeProfile(capabilities: "Capabilities for AC Power:\nlowpowermode\nhighpowermode", live: "powermode 0")
                        PowerMode.cache.store(.automatic, for: "false-\(ProcessInfo.processInfo.isLowPowerModeEnabled)", at: ProcessInfo.processInfo.systemUptime)
                        let panel = Dashboard(battery: battery, details: details, history: history, date: date, stats: Stat.allCases, showChart: true, showApps: true, openSettings: {})
                        let host = NSHostingView(rootView: panel.background {
                            if background == "busy" {
                                Canvas { ctx, size in
                                    for x in stride(from: 0, to: Int(size.width), by: 4) {
                                        ctx.fill(Path(CGRect(x: CGFloat(x), y: 0, width: 4, height: size.height)), with: .color(x % 8 == 0 ? .yellow : .purple))
                                    }
                                }
                            } else {
                                background == "white" ? Color.white : Color.black
                            }
                        })
                        let window = NSWindow(contentRect: CGRect(origin: .zero, size: host.fittingSize), styleMask: [.borderless], backing: .buffered, defer: false)
                        window.isReleasedWhenClosed = false
                        window.appearance = NSApp.appearance
                        window.contentView = host
                        window.orderFrontRegardless()
                        RunLoop.main.run(until: Date().addingTimeInterval(0.25))
                        window.setContentSize(host.fittingSize)
                        RunLoop.main.run(until: Date().addingTimeInterval(0.1))
                        host.layoutSubtreeIfNeeded()
                        let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds)!
                        host.cacheDisplay(in: host.bounds, to: rep)
                        let pixels = Data(bytes: rep.bitmapData!, count: rep.bytesPerRow * rep.pixelsHigh)
                        if let reference { precondition(reference == pixels, "Backdrop affects dashboard") }
                        reference = pixels
                        let shade = rep.colorAt(x: 4, y: 4)!.usingColorSpace(.sRGB)!.redComponent
                        if increased { precondition(dark ? shade < 0.01 : shade > 0.99) }
                        let name = [dark ? "dark" : "light", health ? "health" : "everyday", increased ? "high" : "normal", background].joined(separator: "-")
                        try rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: "\(name).png"))
                        window.orderOut(nil)
                        window.contentView = nil
                    }
                }
            }
        }
    }
}
