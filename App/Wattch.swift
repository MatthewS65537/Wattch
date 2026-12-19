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
    private var lastIcon: StatusBattery?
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
        item.button?.font = .monospacedDigitSystemFont(ofSize: 12, weight: .medium)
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
        let icon = StatusBattery(level: battery?.percent, state: battery?.state ?? .unknown,
                                 digits: preferences[Preference.menuPercent] == true)
        if lastIcon != icon {
            button.image = icon.image
            lastIcon = icon
        }
        let title = battery?.compactTitle(time: preferences[Preference.menuTime] == true,
                                          power: preferences[Preference.menuWatts] == true) ?? ""
        if button.title != title { button.title = title }
        let position: NSControl.ImagePosition = title.isEmpty ? .imageOnly : .imageLeading
        if button.imagePosition != position { button.imagePosition = position }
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

extension Battery {
    func compactTitle(time: Bool, power: Bool) -> String {
        let estimate = clock ?? approximateTime ?? (awaitingTime || state == .charging ? "…" : nil)
        let rate = systemWatts.map { $0.formatted(.number.precision(.fractionLength($0 < 10 ? 1 : 0))) + "W" }
        return [time ? estimate : nil, power ? rate ?? "—W" : nil].compactMap { $0 }.joined(separator: " ")
    }
}

struct StatusBattery: Equatable {
    let level: Int?
    let state: Battery.State
    let digits: Bool

    var image: NSImage {
        let attached = state == .charging || state == .plugged || state == .full
        let width: CGFloat = (digits ? 28 : 22) + (digits && attached ? 7 : 0)
        return NSImage(size: NSSize(width: width + 3, height: 18), flipped: false) { _ in
            let ink = NSColor(srgbRed: 0.04, green: 0.08, blue: 0.12, alpha: 1)
            let tint: NSColor
            switch state {
            case .charging, .full: tint = NSColor(srgbRed: 0.33, green: 0.94, blue: 0.59, alpha: 1)
            case .plugged: tint = NSColor(srgbRed: 0.55, green: 0.75, blue: 1, alpha: 1)
            case .draining where (level ?? 100) <= 20: tint = NSColor(srgbRed: 1, green: 0.46, blue: 0.41, alpha: 1)
            default: tint = NSColor(srgbRed: 0.29, green: 0.85, blue: 0.86, alpha: 1)
            }
            let body = NSRect(x: 0.5, y: 1, width: width - 1, height: 16)
            let shell = NSBezierPath(roundedRect: body, xRadius: 4, yRadius: 4)
            let cap = NSBezierPath(roundedRect: NSRect(x: width - 2, y: 6, width: 4.5, height: 6), xRadius: 2, yRadius: 2)
            ink.setFill()
            cap.fill()
            NSColor.white.setStroke()
            cap.stroke()
            shell.fill()
            shell.stroke()
            NSGraphicsContext.saveGraphicsState()
            let inside = body.insetBy(dx: 1.5, dy: 1.5)
            NSBezierPath(roundedRect: inside, xRadius: 2.5, yRadius: 2.5).addClip()
            let low = state == .draining && (level ?? 100) <= 20
            (low ? NSColor(srgbRed: 1, green: 0.79, blue: 0.77, alpha: 1) : NSColor(white: 0.87, alpha: 1)).setFill()
            inside.fill()
            tint.setFill()
            if let level {
                NSRect(x: inside.minX, y: inside.minY, width: inside.width * CGFloat(level) / 100, height: inside.height).fill()
            }
            NSGraphicsContext.restoreGraphicsState()
            if digits || level == nil {
                let label = NSAttributedString(string: level.map(String.init) ?? "—", attributes: [
                    .font: NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .bold), .foregroundColor: ink
                ])
                label.draw(at: NSPoint(x: (width - label.size().width - (attached ? 8 : 0)) / 2,
                                       y: (18 - label.size().height) / 2))
            }
            if attached {
                let x = digits || level == nil ? width - 6.5 : width / 2
                ink.setFill()
                if state == .charging {
                    let bolt = NSBezierPath()
                    bolt.move(to: NSPoint(x: x + 2, y: 15))
                    for (dx, y) in [(-3, 8), (0, 8), (-2, 3), (3, 10), (0, 10)] {
                        bolt.line(to: NSPoint(x: x + CGFloat(dx), y: CGFloat(y)))
                    }
                    bolt.close()
                    bolt.fill()
                } else {
                    NSBezierPath(roundedRect: NSRect(x: x - 3, y: 6, width: 6, height: 5), xRadius: 2, yRadius: 2).fill()
                    for dx in [-2, 1] { NSRect(x: x + CGFloat(dx), y: 10, width: 1, height: 4).fill() }
                    NSRect(x: x - 1, y: 4, width: 2, height: 3).fill()
                }
            }
            return true
        }
    }
}
