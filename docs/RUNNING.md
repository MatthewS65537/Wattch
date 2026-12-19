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
pmset -g cap
ioreg -rn AppleSmartBattery | grep -E '"(CycleCount|DesignCapacity|AppleRawMaxCapacity|Voltage|Temperature)"'
pmset -g live | grep -E 'powermode|lowpowermode'
```

Then check **System Settings → Battery → Battery Health**.

## Reading the popover

- **System draw** is the `AppleSmartBattery` → `PowerTelemetryData.SystemLoad` reading in mW divided by 1,000. A missing or invalid value (including zero) falls back to the SMC `PSTR` sensor in watts. Neither is a wall meter, battery flow or the charger's rated output. **System watts** in Settings uses this same source, not net battery flow. Missing system readings show a dash. Use **… → Copy Power Diagnostics** to copy the current readings locally, without serial numbers or process lists.
- **Time or status** shows time left or until full when available, and falls back to the charging or plugged-in state. Disable it for a narrower menu bar item. Temperature follows the locale by default or can be fixed to °C or °F. **Capacity (mAh)** adds independent remaining, full-charge and design readings. Current charge requires a matching raw or absolute-capacity pair, never a percentage paired with a raw maximum.
- **Battery draw / charge rate** uses pack mV × signed mA, divided by 1,000,000. Wattch tries instant current, then averaged current, then the power-source description. An explicit zero while on the adapter without charging means idle. Missing, out-of-range or directionally inconsistent values are not zero. The battery chart requires two readings and is hidden at idle.
- **Health** uses full vs design mAh, not current charge. If health, condition or cycles are absent, the menu app checks `system_profiler SPPowerDataType -json` in the background at most once per ten minutes while open. The sandboxed widget uses only the primary sensors. Temperature needs a readable pack sensor. No Full Disk Access, Accessibility access or administrator password is required for monitoring.
- **App energy** measures two process samples about a second apart initially, then every five seconds while expanded. The popover can take one early baseline. Results up to 15 seconds old may appear with their original time while updating. Estimates use `ri_energy_nj` deltas, with battery percentage points per hour based on current voltage and full-charge mAh, or watts without pack data. These are equivalent rates even on AC, not measured changes in charge. If energy counters do not advance, CPU time is shown instead. Helper counts cover readable direct children inside the app bundle (up to 128 inspected per app); independent services and reparented helpers aren't assigned. Inaccessible processes can make estimates incomplete.
- **GPU** uses a single advancing `GPU Energy` channel from the IOReport Energy Model, divided by elapsed time, or the first positive GPU power sensor (`PG0C`, `PG0R`, `PCGC`). On multi-GPU systems the latter can represent one device only. **Backlight** is the built-in display light (`PBwo` or `PDBR`), not the whole panel or external screens. These system readings aren't added to app estimates. SMC keys and IOReport are private, hardware- and OS-dependent interfaces. Virtual machines, older models and systems with restricted or frozen energy counters may show neither. Wattch omits unavailable readings rather than inferring watts from utilization or brightness. Monitoring does not run `powermetrics` or request privileges.

## Power modes

The picker changes the macOS energy profile, not the charge limit or whether the battery powers the Mac on AC. Wattch checks the current source and advertised features (`pmset -g cap`) against `pmset -g live`. High Power requires a separate `highpowermode` capability and the combined `powermode` profile. See [Apple’s model list](https://support.apple.com/en-us/101613) and [pmset source](https://github.com/apple-oss-distributions/PowerManagement/blob/main/pmset/pmset.m). The mode keys aren't individually listed in every version of the manual.

After confirmation Wattch checks the profile again and asks macOS for administrator authorization for a fixed `pmset` command targeting battery (`-b`) or adapter (`-c`), never both. A successful command alone isn't confirmation: Wattch checks the active mode and source again. No privileged helper is installed. Use **Battery Settings** if unavailable. An exact shortcut name in **Wattch Settings → Power modes** overrides that mode with Apple's `shortcuts` command. Only configure shortcuts you control and have inspected; confirming runs the entire shortcut.

On hardware, compare full AC, charging, discharging and sleep/wake with the commands above. Test switching power source while open, cancelling a shortcut and a shortcut that does nothing. Check the active mode independently in Battery Settings. Use Instruments to measure footprint and wakeups with the popover closed, then expanded.
