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

## Reading the popover

- **System load** is the `PowerTelemetryData.SystemLoad` reading in mW divided by 1,000, when available. It covers more than the CPU. It is neither a wall meter nor the charger's rated output.
- **Battery draw / charge rate** uses pack mV × signed mA, divided by 1,000,000. Wattch tries instant current, then averaged current, then the power-source description. An explicit zero while on the adapter without charging means idle. Missing, out-of-range or directionally inconsistent values are not zero. The battery chart requires two readings and is hidden at idle.
- **Health** uses full vs design mAh, not current charge. If health, condition or cycles are absent, the menu app checks `system_profiler SPPowerDataType -json` in the background at most once per ten minutes while open. The sandboxed widget uses only the primary sensors. Temperature needs a readable pack sensor. No Full Disk Access, Accessibility access or administrator password is required for monitoring.
- **App energy** measures two process samples about a second apart initially, then every five seconds while expanded. The popover can take one early baseline. Results up to 15 seconds old may appear with their original time while updating. Estimates use `ri_energy_nj` deltas, with battery percentage points per hour based on current voltage and full-charge mAh, or watts without pack data. These are equivalent rates even on AC, not measured changes in charge. If energy counters do not advance, CPU time is shown instead. `+N` counts readable direct child processes with executables inside the app bundle (up to 128 direct children inspected per app); independent services and reparented helpers aren't assigned. Inaccessible processes can make estimates incomplete.
- **GPU** is utilization for the first reporting accelerator, not watts. Display count is the number of logical screens macOS exposes. Neither signal is allocated to apps.

## Power modes

The mode menu reads the active macOS mode. Use **Battery Settings** for Apple's controls. Wattch never writes undocumented `pmset` flags. If you have a trusted shortcut for a mode, enter its exact name in **Wattch Settings → Power modes**. Leave unsupported modes blank. Confirming a choice runs the entire named shortcut through Apple's `shortcuts` command, not just a single action. Only configure shortcuts you control and have inspected. Wattch reads the active mode again and reports if it cannot verify the change.

On hardware, compare full AC, charging, discharging and sleep/wake with the commands above. Test switching power source while open, cancelling a shortcut and a shortcut that does nothing. Check the active mode independently in Battery Settings. Use Instruments to measure footprint and wakeups with the popover closed, then expanded.
