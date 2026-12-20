import Sparkle
import SwiftUI

@MainActor
final class Updates: NSObject, ObservableObject, SPUUpdaterDelegate, @preconcurrency SPUStandardUserDriverDelegate {
    static let shared = Updates()
    static let releases = URL(string: "https://github.com/MatthewS65537/Wattch/releases")!
    let version = Bundle.main.object(forInfoDictionaryKey: "WattchVersion") as? String ?? "Development"
    private var controller: SPUStandardUpdaterController?
    var dismissPopover: (() -> Void)?
    private var manualCheck = false
    private var timer: Timer?
    private let defaults = UserDefaults.standard
    @Published private(set) var ready = true
    @Published private(set) var status = ""
    @Published private(set) var lastCheck: Date?
    @Published var previews = UserDefaults.standard.bool(forKey: "includePreviews") {
        didSet {
            defaults.set(previews, forKey: "includePreviews")
            status = ""
        }
    }
    var verified: Bool { controller != nil }
    var automatic: Bool {
        get { controller?.updater.automaticallyChecksForUpdates ?? defaults.bool(forKey: "SUEnableAutomaticChecks") }
        set {
            objectWillChange.send()
            if let controller {
                controller.updater.automaticallyChecksForUpdates = newValue
            } else {
                defaults.set(newValue, forKey: "SUEnableAutomaticChecks")
                schedule()
            }
        }
    }

    func start() {
        guard let key = Bundle.main.object(forInfoDictionaryKey: "SUPublicEDKey") as? String,
              Data(base64Encoded: key)?.count == 32 else {
            lastCheck = defaults.object(forKey: "lastReleaseCheck") as? Date
            schedule()
            return
        }
        let sparkle = SPUStandardUpdaterController(startingUpdater: true, updaterDelegate: self, userDriverDelegate: self)
        controller = sparkle
        sparkle.updater.publisher(for: \.canCheckForUpdates).assign(to: &$ready)
        sparkle.updater.publisher(for: \.lastUpdateCheckDate).assign(to: &$lastCheck)
    }

    func allowedChannels(for updater: SPUUpdater) -> Set<String> {
        previews ? ["preview"] : []
    }

    private func bringUpdateForward() {
        guard let window = NSApp.windows.first(where: { window in
            guard window.isVisible, let controller = window.windowController else { return false }
            return Bundle(for: type(of: controller)) == Bundle(for: SPUUpdater.self)
        }) else { return }
        window.makeKeyAndOrderFront(nil)
        window.orderFrontRegardless()
    }

    func standardUserDriverWillHandleShowingUpdate(_ handleShowingUpdate: Bool, forUpdate update: SUAppcastItem, state: SPUUserUpdateState) {
        guard handleShowingUpdate, state.userInitiated else { return }
        DispatchQueue.main.async { self.bringUpdateForward() }
    }

    func standardUserDriverWillShowModalAlert() {
        if manualCheck && !NSApp.isActive { NSApp.activate(ignoringOtherApps: true) }
    }

    func standardUserDriverWillFinishUpdateSession() {
        manualCheck = false
    }

    private func schedule() {
        timer?.invalidate()
        guard automatic else { return }
        let delay = max(5, 86400 + (lastCheck ?? .distantPast).timeIntervalSinceNow)
        timer = Timer.scheduledTimer(withTimeInterval: delay, repeats: false) { _ in
            Task { @MainActor in
                if self.automatic { self.check(background: true) }
            }
        }
        timer?.tolerance = min(600, delay / 10)
    }

    func check(background: Bool = false) {
        guard ready else { return }
        if let controller {
            guard !background else {
                controller.updater.checkForUpdatesInBackground()
                return
            }
            dismissPopover?()
            DispatchQueue.main.async {
                guard self.ready else { return }
                self.manualCheck = true
                NSApp.activate()
                controller.checkForUpdates(nil)
                self.bringUpdateForward()
            }
            return
        }
        ready = false
        status = "Checking GitHub…"
        Task {
            defer {
                ready = true
                lastCheck = Date()
                defaults.set(lastCheck, forKey: "lastReleaseCheck")
                schedule()
            }
            do {
                let url = URL(string: "https://api.github.com/repos/MatthewS65537/Wattch/releases?per_page=100")!
                let (data, response) = try await URLSession.shared.data(for: URLRequest(url: url, timeoutInterval: 20))
                guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }
                let releases = try JSONDecoder().decode([Release].self, from: data)
                guard let tag = Release.newest(in: releases, after: version, previews: previews) else {
                    status = "No newer matching release found."
                    return
                }
                status = "Wattch \(tag) is available."
                if background && automatic && defaults.string(forKey: "announcedRelease") != tag {
                    defaults.set(tag, forKey: "announcedRelease")
                    let alert = NSAlert()
                    alert.messageText = status
                    alert.informativeText = "This build can only open GitHub Releases. No files have been downloaded."
                    alert.addButton(withTitle: "View Releases")
                    alert.addButton(withTitle: "Later")
                    if alert.runModal() == .alertFirstButtonReturn { NSWorkspace.shared.open(Self.releases) }
                }
            } catch {
                status = "Couldn’t check GitHub. Try again later or open Releases."
            }
        }
    }
}

struct UpdateSettings: View {
    var body: some View {
        Form { UpdateSections() }
            .formStyle(.grouped)
            .scrollDisabled(true)
            .fixedSize(horizontal: false, vertical: true)
    }
}

struct UpdateSections: View {
    @ObservedObject private var updates = Updates.shared

    var body: some View {
        Section {
            Toggle("Check automatically each day", isOn: $updates.automatic)
            Toggle("Include prereleases", isOn: $updates.previews)
                .disabled(!updates.ready)
            LabeledContent {
                Button("Check for Updates…") { updates.check() }.disabled(!updates.ready)
            } label: {
                Text(updates.lastCheck.map { "Last checked " + $0.formatted(date: .abbreviated, time: .shortened) } ?? "Not checked yet")
                if !updates.status.isEmpty { Text(updates.status) }
            }
        } footer: {
            VStack(alignment: .leading, spacing: 4) {
                Text(updates.verified
                     ? "Sparkle verifies updates from GitHub and asks before installing and restarting Wattch."
                     : "This build has no update key. Wattch checks GitHub for newer versions, but you’ll need to install them manually.")
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Link("GitHub Releases", destination: Updates.releases)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}
