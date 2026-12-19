# Running Wattch locally

Requirements: a Mac laptop with macOS 14 or later and Xcode 16 or later.

## Menu bar app

1. Open `Wattch.xcodeproj`.
2. In **Signing & Capabilities**, choose your team for both the **Wattch** and **WattchWidget** targets. A free Personal Team works for local runs. If Xcode reports a bundle identifier conflict, change the prefix on both targets and keep the widget as `<app id>.Widget`.
3. Select the **Wattch** scheme and **My Mac**, then press ⌘R. Wattch runs as a menu bar item and has no Dock icon.
4. Click the battery item. Choose **⋯ → Wattch Settings…** to pick menu bar and popover stats. Quit from **⋯ → Quit Wattch**.

## Desktop widget

1. Run the app once so macOS registers the embedded widget.
2. Control-click the desktop, choose **Edit Widgets…**, search for **Wattch**, and add the small or medium size.
3. Control-click the medium widget and choose **Edit "Wattch"** to pick the detail: time estimate, health, condition or cycle count.
4. If the widget doesn't appear, open **Product → Show Build Folder in Finder**, copy `Wattch.app` to `/Applications`, open it once, and look again. To debug the timeline, run the **WattchWidget** scheme. Xcode creates it automatically when it opens the project.

The widget reads battery state on each timeline refresh, which WidgetKit schedules about every 15 minutes. After 30 minutes it switches to "Reading expired" until macOS refreshes it.

## Checks

```sh
swiftc Shared/Battery.swift Shared/Details.swift Shared/Preferences.swift \
  App/History.swift App/PowerMetrics.swift Tests/main.swift -o /tmp/wattch-check && /tmp/wattch-check
xcodebuild -project Wattch.xcodeproj -scheme Wattch -configuration Release \
  -destination 'platform=macOS' CODE_SIGNING_ALLOWED=NO build
```

The unsigned build only checks that the code compiles. macOS won't load an unsigned widget.

To compare readings with macOS, run:

```sh
pmset -g batt
ioreg -rn AppleSmartBattery | grep -E '"(CycleCount|DesignCapacity|AppleRawMaxCapacity|Voltage|Temperature)"'
pmset -g live | grep -E 'powermode|lowpowermode'
```

Then check **System Settings → Battery → Battery Health**.
