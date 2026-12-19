import AppKit
import IOKit.ps
import SwiftUI

@main
@MainActor
final class Wattch: NSObject, NSApplicationDelegate, NSPopoverDelegate {
    static func main() {
        let app = NSApplication.shared
        let delegate = Wattch()
        app.delegate = delegate
        withExtendedLifetime(delegate) { app.run() }
    }

    private lazy var item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    private var notifications: CFRunLoopSource?
    private var timer: Timer?
    private var popover: NSPopover?
    private var battery: Battery?
    private var history = History()
    private var sampledAt = Date()
    private var sleeping = false
    private var pending = false
    private var reading = false
    private var repeatRead = false
    private var generation = 0
    private var showWatts = UserDefaults.standard.bool(forKey: "showWatts")
    private var hidePercentage = UserDefaults.standard.bool(forKey: "hidePercentage")
    private var lastSymbol: String?

    func applicationDidFinishLaunching(_ notification: Notification) {
        item.button?.target = self
        item.button?.action = #selector(toggle)
        item.button?.imagePosition = .imageLeading
        item.button?.font = .monospacedDigitSystemFont(ofSize: 13, weight: .medium)
        render()

        notifications = IOPSNotificationCreateRunLoopSource({ _ in
            DispatchQueue.main.async { (NSApp.delegate as? Wattch)?.refresh() }
        }, nil)?.takeRetainedValue()
        if let notifications {
            CFRunLoopAddSource(CFRunLoopGetMain(), notifications, .commonModes)
        }
        let center = NSWorkspace.shared.notificationCenter
        center.addObserver(self, selector: #selector(sleep), name: NSWorkspace.willSleepNotification, object: nil)
        center.addObserver(self, selector: #selector(wake), name: NSWorkspace.didWakeNotification, object: nil)
        schedule()
        refresh()
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if popover == nil { toggle() }
        return true
    }

    @objc private func sleep() {
        sleeping = true
        generation += 1
        timer?.invalidate()
        popover?.close()
        battery = nil
        history = History()
        render()
    }

    @objc private func wake() {
        sleeping = false
        schedule()
        refresh()
    }

    private func schedule() {
        timer?.invalidate()
        guard !sleeping, showWatts || popover != nil || notifications == nil else { return }
        let interval: TimeInterval = popover == nil ? 60 : 10
        timer = Timer.scheduledTimer(timeInterval: interval, target: self,
                                     selector: #selector(refresh), userInfo: nil, repeats: true)
        timer?.tolerance = interval / 5
    }

    @objc private func refresh() {
        guard !sleeping, !pending else { return }
        if reading {
            repeatRead = true
            return
        }
        pending = true
        let token = generation
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
            self.pending = false
            guard !self.sleeping else { return }
            guard token == self.generation else { return self.refresh() }
            self.reading = true
            DispatchQueue.global(qos: .utility).async {
                let value = Reader.read(includeFlow: true)
                DispatchQueue.main.async {
                    self.reading = false
                    if self.repeatRead {
                        self.repeatRead = false
                        self.refresh()
                    }
                    guard token == self.generation else { return }
                    self.battery = value
                    self.sampledAt = Date()
                    self.history.record(value, at: self.sampledAt)
                    self.render()
                }
            }
        }
    }

    private func render() {
        guard let button = item.button else { return }
        let symbol = battery?.symbol ?? "battery.0percent"
        if lastSymbol != symbol {
            button.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
            lastSymbol = symbol
        }
        let title = [battery?.state == .plugged || battery?.state == .full ? "AC" : nil,
                     hidePercentage ? nil : battery?.level ?? "—",
                     showWatts ? battery?.rate : nil].compactMap { $0 }.joined(separator: "  ")
        if button.title != title { button.title = title }
        let summary = "Wattch, " + (battery?.summary ?? "Battery unavailable")
        button.setAccessibilityLabel(summary)
        button.toolTip = summary
        if let host = popover?.contentViewController as? NSHostingController<Dashboard> {
            host.rootView = dashboard
        }
    }

    private var dashboard: Dashboard {
        Dashboard(battery: battery, history: history, date: sampledAt,
                  showWatts: showWatts, hidePercentage: hidePercentage) { watts, hidden in
            self.showWatts = watts
            self.hidePercentage = hidden
            UserDefaults.standard.set(watts, forKey: "showWatts")
            UserDefaults.standard.set(hidden, forKey: "hidePercentage")
            self.render()
            self.schedule()
        }
    }

    @objc private func toggle() {
        if let popover {
            popover.performClose(nil)
            return
        }
        guard let button = item.button else { return }
        let panel = NSPopover()
        panel.delegate = self
        panel.behavior = .transient
        panel.animates = false
        panel.contentViewController = NSHostingController(rootView: dashboard)
        popover = panel
        panel.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
        schedule()
        refresh()
    }

    func popoverDidClose(_ notification: Notification) {
        popover = nil
        schedule()
    }
}
