import AppKit
import IOKit.ps
import SwiftUI

@main
@MainActor
final class Wattch: NSObject, NSApplicationDelegate, NSPopoverDelegate, NSWindowDelegate {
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
    private var preparingMenu = false
    private var battery: Battery?
    private var details: Details?
    private var settings: NSWindow?
    private var history = History()
    private var sampledAt = Date()
    private var sleeping = false
    private var pending = false
    private var reading = false
    private var repeatRead = false
    private var generation = 0
    private var lastSymbol: String?
    private var lastSummary: String?
    private var needsDetails = true
    private var profile: Details?
    private var profileDate = Date.distantPast
    private let defaults = UserDefaults.standard
    private var preferences: [String: Bool] = [:]

    func applicationDidFinishLaunching(_ notification: Notification) {
        defaults.register(defaults: Preference.defaults)
        Updates.shared.start()
        preferences = Preference.snapshot(defaults)
        item.button?.target = self
        item.button?.action = #selector(statusClick)
        item.button?.sendAction(on: [.leftMouseUp, .rightMouseUp])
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
        center.addObserver(self, selector: #selector(applyAppearance),
                           name: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification, object: nil)
        center.addObserver(self, selector: #selector(sleep), name: NSWorkspace.willSleepNotification, object: nil)
        center.addObserver(self, selector: #selector(wake), name: NSWorkspace.didWakeNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(preferencesChanged),
                                               name: UserDefaults.didChangeNotification, object: defaults)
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

    private var appearance: NSAppearance? {
        let choice = WattchAppearance(rawValue: defaults.string(forKey: WattchAppearance.key) ?? "") ?? .system
        return choice.native(increasedContrast: NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast)
    }

    @objc private func applyAppearance() {
        settings?.appearance = appearance
        popover?.appearance = appearance
    }

    @objc private func preferencesChanged() {
        applyAppearance()
        let current = Preference.snapshot(defaults)
        guard current != preferences else { return }
        preferences = current
        render()
        schedule()
    }

    private func schedule() {
        timer?.invalidate()
        let waiting = preferences[Preference.menuTime] == true && battery?.awaitingTime == true
        guard !sleeping, waiting || preferences[Preference.menuWatts] == true || popover != nil || notifications == nil else { return }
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
            let includeDetails = self.needsDetails || self.popover != nil
            DispatchQueue.global(qos: .utility).async {
                let (value, details) = Reader.snapshot(includeFlow: true, includeDetails: includeDetails)
                DispatchQueue.main.async {
                    self.reading = false
                    if self.repeatRead {
                        self.repeatRead = false
                        self.refresh()
                    }
                    guard token == self.generation else { return }
                    if includeDetails {
                        self.details = details
                        self.needsDetails = false
                        self.fillMissingHealth()
                    }
                    if !includeDetails, value?.state != self.battery?.state { self.needsDetails = true }
                    let wasWaiting = self.battery?.awaitingTime
                    self.sampledAt = Date()
                    self.battery = self.history.record(value, at: self.sampledAt)
                    if wasWaiting != value?.awaitingTime { self.schedule() }
                    if wasWaiting != true, value?.awaitingTime == true, self.battery?.approximateTime == nil {
                        let first = self.sampledAt
                        DispatchQueue.main.asyncAfter(deadline: .now() + 2) {
                            if self.sampledAt == first, token == self.generation { self.refresh() }
                        }
                    }
                    self.render()
                }
            }
        }
    }

    private func fillMissingHealth() {
        guard popover != nil, var value = details,
              value.capacityPercent == nil || value.condition == nil || value.cycleCount == nil else { return }
        if Date().timeIntervalSince(profileDate) >= 600 {
            profileDate = Date()
            Task {
                let data = await outputOf("/usr/sbin/system_profiler", ["SPPowerDataType", "-json", "-timeout", "5"])
                profile = data.flatMap(Details.profile)
                fillMissingHealth()
                render()
            }
        }
        if value.capacityPercent == nil { value.reportedHealth = profile?.capacityPercent }
        if value.condition == nil { value.health = profile?.health }
        if value.cycleCount == nil { value.cycles = profile?.cycleCount }
        details = value
    }

    private func render() {
        guard let button = item.button else { return }
        let symbol = battery?.symbol ?? "battery.0percent"
        let plug = battery?.onAdapter == true
        if lastSymbol != symbol + "\(plug)" {
            button.image = Self.icon(symbol, plug: plug)
            lastSymbol = symbol + "\(plug)"
        }
        let title = battery?.menuTitle(percent: preferences[Preference.menuPercent] == true,
                                       time: preferences[Preference.menuTime] == true,
                                       power: preferences[Preference.menuWatts] == true) ?? "—"
        if button.title != title {
            button.title = title
            button.imagePosition = title.isEmpty ? .imageOnly : .imageLeading
        }
        let summary = "Wattch, " + (battery?.summary ?? "Battery unavailable")
        if summary != lastSummary {
            button.setAccessibilityLabel(summary)
            button.toolTip = summary
            lastSummary = summary
        }
        if let host = popover?.contentViewController as? NSHostingController<Dashboard> {
            host.rootView = dashboard
        }
    }

    private var dashboard: Dashboard {
        Dashboard(battery: battery, details: details, history: history, date: sampledAt,
                  stats: Stat.allCases.filter { preferences[$0.key] == true },
                  showChart: preferences[Preference.chart] == true,
                  showApps: preferences[Preference.apps] == true) { [weak self] in
            self?.openSettings()
        }
    }

    private static func icon(_ name: String, plug: Bool) -> NSImage? {
        guard let battery = NSImage(systemSymbolName: name, accessibilityDescription: nil) else { return nil }
        guard plug, let adapter = NSImage(systemSymbolName: "powerplug.fill", accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: 9, weight: .semibold)) else { return battery }
        let size = NSSize(width: battery.size.width + adapter.size.width + 2,
                          height: max(battery.size.height, adapter.size.height))
        let image = NSImage(size: size, flipped: false) { _ in
            battery.draw(at: NSPoint(x: 0, y: (size.height - battery.size.height) / 2),
                         from: .zero, operation: .sourceOver, fraction: 1)
            adapter.draw(at: NSPoint(x: battery.size.width + 2, y: (size.height - adapter.size.height) / 2),
                         from: .zero, operation: .sourceOver, fraction: 1)
            return true
        }
        image.isTemplate = true
        return image
    }

    @objc private func openSettings() {
        popover?.performClose(nil)
        if settings == nil {
            let host = NSHostingController(rootView: SettingsView())
            host.sizingOptions = [.preferredContentSize, .intrinsicContentSize]
            let window = NSWindow(contentViewController: host)
            window.appearance = appearance
            window.title = "Wattch Settings"
            window.styleMask = [.titled, .closable]
            window.isReleasedWhenClosed = false
            window.delegate = self
            window.center()
            settings = window
        }
        NSApp.activate()
        settings?.makeKeyAndOrderFront(nil)
    }

    func windowWillClose(_ notification: Notification) {
        if notification.object as? NSWindow === settings { settings = nil }
    }

    @objc private func statusClick() {
        guard let event = NSApp.currentEvent,
              event.type == .rightMouseUp || (event.type == .leftMouseUp && event.modifierFlags.contains(.control)) else {
            toggle()
            return
        }
        guard !preparingMenu else { return }
        popover?.close()
        preparingMenu = true
        Task {
            defer { preparingMenu = false }
            let mode = await PowerMode.current()
            guard !sleeping, popover == nil, let button = item.button else { return }
            let menu = powerMenu(mode: mode, profile: PowerMode.profile)
            let bottom = button.isFlipped ? button.bounds.maxY : button.bounds.minY
            menu.popUp(positioning: nil, at: NSPoint(x: 0, y: bottom), in: button)
        }
    }

    private struct ModeSelection {
        let mode: PowerMode
        let profile: ModeProfile
        let shortcut: String
    }

    private func powerMenu(mode: PowerMode, profile: ModeProfile?) -> NSMenu {
        let menu = NSMenu()
        menu.autoenablesItems = false
        menu.addItem(.sectionHeader(title: profile.map { "Power mode · \($0.source)" } ?? "Power mode"))
        if let profile {
            for target in PowerMode.choices where profile.command(target) != nil {
                let entry = menu.addItem(withTitle: target.rawValue, action: #selector(selectMode), keyEquivalent: "")
                entry.target = self
                entry.state = target == mode ? .on : .off
                entry.isEnabled = target != mode && !ModeAction.shared.busy
                entry.representedObject = ModeSelection(mode: target, profile: profile, shortcut: target.shortcut ?? "")
            }
        } else {
            let current = menu.addItem(withTitle: mode.rawValue, action: nil, keyEquivalent: "")
            current.state = mode == .unknown ? .off : .on
            current.isEnabled = false
        }
        if let message = ModeAction.shared.message {
            menu.addItem(withTitle: message, action: nil, keyEquivalent: "").isEnabled = false
        }
        menu.addItem(.separator())
        menu.addItem(withTitle: "Battery Settings…", action: #selector(batterySettings), keyEquivalent: "").target = self
        menu.addItem(withTitle: "Wattch Settings…", action: #selector(openSettings), keyEquivalent: ",").target = self
        return menu
    }

    @objc private func batterySettings() { PowerMode.openSettings() }

    @objc private func selectMode(_ sender: NSMenuItem) {
        guard sender.isEnabled, let selection = sender.representedObject as? ModeSelection,
              !ModeAction.shared.busy else { return }
        let alert = NSAlert()
        alert.messageText = "Switch to \(selection.mode.rawValue)?"
        alert.informativeText = selection.shortcut.isEmpty
            ? "Change the \(selection.profile.source) profile only. macOS will ask for administrator authorization."
            : "Run all actions in the shortcut “\(selection.shortcut)”. macOS may request permissions."
        alert.addButton(withTitle: selection.shortcut.isEmpty ? "Continue" : "Run Shortcut")
        alert.addButton(withTitle: "Cancel")
        alert.window.appearance = appearance
        NSApp.activate()
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        ModeAction.shared.run(selection.mode, shortcut: selection.shortcut, profile: selection.profile)
    }

    private func toggle() {
        if let popover {
            popover.performClose(nil)
            return
        }
        guard let button = item.button else { return }
        let panel = NSPopover()
        panel.appearance = appearance
        panel.delegate = self
        panel.behavior = .transient
        panel.animates = false
        let host = NSHostingController(rootView: dashboard)
        host.sizingOptions = .preferredContentSize
        panel.contentViewController = host
        popover = panel
        panel.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
        needsDetails = true
        schedule()
        refresh()
    }

    func popoverDidClose(_ notification: Notification) {
        popover = nil
        schedule()
    }
}
