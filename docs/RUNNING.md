# Running Wattch locally

Requirements: a Mac laptop with macOS 14 or later and Xcode 16 or later.

Xcode resolves the pinned Sparkle package on first build. See [Updates](UPDATES.md) for GitHub checks, manual-only development builds and signed release packaging.

## Menu bar app

1. Open `Wattch.xcodeproj`.
2. In **Signing & Capabilities**, choose your team for both the **Wattch** and **WattchWidget** targets. A free Personal Team works for local runs. If Xcode reports a bundle identifier conflict, change the prefix on both targets and keep the widget as `<app id>.Widget`.
3. Select the **Wattch** scheme and **My Mac**, then press ⌘R. Wattch runs as a menu bar item and has no Dock icon.
4. Click the battery item. Choose **⋯ → Wattch Settings…** to pick menu bar readings and popover details. Settings has **General**, **Menu Bar**, **Battery Health** and **Updates** tabs; **Menu Bar** previews the item for on-battery, charging and charged samples as you change it. Quit from **⋯ → Quit Wattch**.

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

The menu bar battery turns red at 20% or below while discharging. Otherwise it uses yellow for macOS Low Power Mode, green for active charging and a neutral fill for ordinary use. The bolt means charging; a plug means attached but not charging.

**Everyday** shows live power, history, power mode and app energy. **Battery Health** leads with maximum capacity (full charge vs. design, not current charge) beside condition and cycle count, then one bar comparing full-charge and design mAh. Voltage, charger rating, power mode, temperature and stored charge follow as live readings. Unavailable readings are omitted; **Settings → Battery Health** marks missing readings as **Not reported by this Mac**. When plugged in and not charging, an active `Optimized Battery Charging Engaged` flag adds an **Optimized Battery Charging** row showing **On hold**. An inactive or absent flag doesn't mean the feature is off; check **⋯ → Battery Settings…**. Wattch does not change charging policy.

- **Total draw** uses one reading for the menu, Everyday and history. On AC, **Mac input** is measured DC input including charging (SMC `PDTR` in W, then `PowerTelemetryData.SystemPowerIn` in mW). It is not wall power or the charger rating. On battery, **Battery draw** is pack output. If the source reading is unavailable, **System draw** (`load` in the menu) shows operating load only: `PSTR` in W, then `SystemLoad` in mW. Never add app estimates or battery flow to these readings. Sensors refresh independently; load and charge rate may not sum to input. No usable source shows a dash. **… → Copy Power Diagnostics** copies the sources locally without serial numbers or process lists.
- In **Settings → Menu Bar**, choose **Time left on battery** and **Time until full** independently. Each inherits your previous time preference. Only available estimates appear beside the icon. When the battery is full, charging is paused or no estimate is available, only the icon and optional watts remain.
- The battery contains the optional percentage digits and shows a bolt while charging or a plug on external power. Temperature follows the locale by default or can be fixed to °C or °F. **Full charge capacity**, **Design capacity** and **Stored charge** add independent mAh readings. Current charge requires a matching raw or absolute-capacity pair, never a percentage paired with a raw maximum.
- **Battery draw / charge rate** uses pack mV × signed mA, divided by 1,000,000. Wattch tries instant current, then averaged current, then the power-source description. An explicit zero while on the adapter without charging means idle. Missing, out-of-range or directionally inconsistent values are not zero. Registry readings with an UpdateTime over 90 seconds old are ignored. Some Macs refresh these only once per minute.
- **Power history** starts with a dot for the first reading, then plots up to 15 minutes of the displayed draw. Changing sensor or battery state starts a new series. Gaps over two minutes break the line.
- **At recent draw** is a rough projection while macOS is estimating on battery. Wattch converts remaining mAh (or full-charge mAh scaled by percentage) and current pack voltage to Wh, then divides by mean draw over the last minute, starting with one reading. Load and voltage can change. The menu and Everyday round to 15 minutes and switch to macOS time when available. Missing energy or usable draw leaves the estimate pending.
- **Maximum capacity** uses full vs design mAh, not current charge. If health, condition or cycles are absent, the menu app checks `system_profiler SPPowerDataType -json` in the background at most once per ten minutes while open. The sandboxed widget uses only the primary sensors. Temperature needs a readable pack sensor. No Full Disk Access, Accessibility access or administrator password is required for monitoring.
- **App energy** opens expanded on Everyday. It measures two process samples about a second apart initially, then every five seconds only while the section is visible. Results up to 15 seconds old may appear with their original time while updating. Estimates use `ri_energy_nj` deltas, with battery percentage points per hour based on current voltage and full-charge mAh, or watts without pack data. These are equivalent rates even on AC, not measured changes in charge. If energy counters do not advance, CPU time is shown instead. Helper counts cover readable direct children inside the app bundle (up to 128 inspected per app); independent services and reparented helpers aren't assigned. Inaccessible processes can make estimates incomplete.
- **GPU** uses a single advancing `GPU Energy` channel from the IOReport Energy Model, divided by elapsed time, or the first positive GPU power sensor (`PG0C`, `PG0R`, `PCGC`). On multi-GPU systems the latter can represent one device only.
- **Display backlight** is a positive reading from `PBwo`, `PDBR`, `PBLR` or `PBLC`. Without one, **Display controller** shows the SoC controller energy rate only if a single `DISP` or `DISP0` Energy Model counter advances with known units. Neither measures the complete screen or external monitors. These readings are alternatives, not additive. Wattch never estimates power from brightness, utilization or charger size. Display sampling runs only on Everyday, independently of App energy. It checks every ten seconds with a two-second initial interval for the controller fallback. **… → Copy Power Diagnostics** includes the last sample and sensor attempts. SMC and IOReport are private interfaces: hardware coverage, permissions and frozen counters can prevent a reading. Monitoring does not run `powermetrics` or request privileges.

## Power modes

Click a mode, drag and release, or focus the slider and use the arrow keys or VoiceOver adjustable actions. Dragging only previews the selection. Keyboard focus shows a ring around the thumb; opening the popover, clicking and dragging don't. The picker changes the macOS energy profile, not the charge limit or whether the battery powers the Mac on AC. Wattch checks the current source and advertised features (`pmset -g cap`) against `pmset -g live`. High Power requires a separate `highpowermode` capability and the combined `powermode` profile. See [Apple’s model list](https://support.apple.com/en-us/101613) and [pmset source](https://github.com/apple-oss-distributions/PowerManagement/blob/main/pmset/pmset.m). The mode keys aren't individually listed in every version of the manual.

After confirmation Wattch checks the profile again and asks macOS for administrator authorization for a fixed `pmset` command targeting battery (`-b`) or adapter (`-c`), never both. A successful command alone isn't confirmation: Wattch checks the active mode and source again. The slider then shows the mode macOS reports, and VoiceOver announces it. A note appears only if the change was cancelled, failed or couldn't be verified. No privileged helper is installed. Use **Battery Settings** if unavailable. Shortcut overrides saved in earlier versions still work. Confirming runs the entire shortcut, so only approve shortcuts you trust.

On hardware, compare full AC, charging, discharging and sleep/wake with the commands above. Test switching power source while open, cancelling a shortcut and a shortcut that does nothing. Check the active mode independently in Battery Settings. Use Instruments to measure footprint and wakeups with the popover closed, then expanded.
