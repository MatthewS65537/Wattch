import SwiftUI

@main
struct Preview {
    @MainActor static func main() throws {
        _ = NSApplication.shared
        let updates = Updates.shared
        updates.start()
        precondition(!updates.verified && !updates.automatic && !updates.previews)
        precondition(updates.version == "0.1.0-alpha.2")
        updates.previews = true
        precondition(UserDefaults.standard.bool(forKey: "includePreviews"))
        updates.previews = false
        updates.automatic = true
        precondition(updates.automatic)
        updates.automatic = false
        precondition(!updates.automatic)
        let host = NSHostingView(rootView: UpdateSettings().padding(24).frame(width: 432)
            .background(Color(nsColor: .windowBackgroundColor)))
        let window = NSWindow(contentRect: CGRect(origin: .zero, size: host.fittingSize),
                              styleMask: [.borderless], backing: .buffered, defer: false)
        window.contentView = host
        window.orderFrontRegardless()
        RunLoop.main.run(until: Date().addingTimeInterval(0.5))
        host.layoutSubtreeIfNeeded()
        let bitmap = host.bitmapImageRepForCachingDisplay(in: host.bounds)!
        host.cacheDisplay(in: host.bounds, to: bitmap)
        try bitmap.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: "updates.png"))
        print("Manual-only build: settings and opt-in checks passed")
    }
}
