# EvniaKit

Native Swift DDC/CI for one Philips Evnia 34M2C5601QA (PHLC461). Requires an Apple silicon Mac, macOS 26 or newer and Swift 6.3 or newer. No package dependencies or installation. Uses private IOKit APIs and the paired `dispextN` / `dcpextN` registry layout. Other Macs, docks and macOS releases may differ.

## Menu bar app

Run `sh build-app.sh` in this directory with Xcode selected and the Swift Build backend. Open the printed `EvniaOSS.app` on this Mac, then click the monitor with a sun in the menu bar. This locally ad-hoc-signed build is not notarized. There is no Dock icon or automatic installation, and Open at login is off by default.

The three sliders request a change immediately on user interaction. Arrow keys work on focused sliders. Changes are coalesced, bound to the same display and checked by reading the value back. A failed verification hides the stale value until refresh (⌘R). The input is read-only. Quit from the panel with ⌘Q.

Settings (⌘,) lets you opt into five-point brightness steps on the display containing the active window. Off by default. Allow EvniaOSS in System Settings → Privacy & Security → Accessibility only if you want this feature. The app uses that access to find the focused window and intercept unmodified system brightness events. It does not record typed text. Other displays, ambiguous focus, unavailable brightness and modified shortcuts keep their normal behavior. An accepted key cannot be replayed if a later monitor operation fails. Turn the switch off to remove the filter; permission stays in macOS. A new ad-hoc build may need authorization again.

### SmartImage

Choose SmartImage under the screen brightness slider or in Picture. The menu lists eleven SDR presets. HDR and unrecognized modes stay read-only. A change waits for confirmation, then reads the new levels and locks instead of restoring the previous ones. Sliders, brightness keys and shortcuts cannot change levels during the switch. Refresh if the monitor cannot confirm the preset.

### Ambiglow

On launch, the menu opens under the monitor-and-sun icon. Select Ambiglow (⌘L) or open All controls → Ambiglow. Choose Follow Video, Color Shift, Color Wave, Color Breathing, Starry Night, Static Mode or Off. When Off, choose an effect explicitly to turn the lights on. The app does not copy settings between effects.

Rear brightness (Bright, Brighter or Brightest) controls the lights behind the display. Follow Video uses only this setting. Static Mode also offers the fourteen stored colors. The other four effects add Low, Normal and High speed. A stored color may not match the emitted light. Some effects pulse or change with video. The selectors reflect the monitor catalogue, not hardware verification of every transition.

The app reads all active settings twice before and after each lighting change. It skips speed in Static and reads only the effect while Off. It interleaves ordinary brightness and volume reads with repeated mode checks around each effect switch. If readings drift or verification fails, refresh before editing again. Evnia never tries to undo or repair a lighting change. Philips replies omit the item identifier. Matching replies test consistency, not freshness or physical appearance, particularly when brightness and speed report identical values. Effect artwork is illustrative.

### All controls

Choose All controls (⌘O) to open the full window. Picture shares brightness and contrast with the menu and adds SDR sharpness. Sound has volume and mute, with confirmation before unmuting. Gaming offers SmartResponse outside MultiView. On-screen menu offers the indicator light and resolution notice. Text-only settings are read-only. Smart MBR may lock brightness; EasyRead locks contrast. Use the monitor for source, USB, KVM and other unsupported changes. Firmware shows historical versions only. Use Precision Center on Windows to check for updates.

### Shortcuts

The bundle includes Get Evnia Brightness and Set Evnia Brightness. Set requires authentication and an explicit whole percentage from 0 to 100. Both return the confirmed reading. App Intents metadata does not guarantee indexing of a local ad-hoc build. No shortcut or automation is installed.

### App icon

Put an Icon Composer file at `Icon/AppIcon.icon` (preferred) or a classic `Icon/AppIcon.icns`. `build-app.sh` compiles or copies it into the bundle and sets the icon keys in the bundle's `Info.plist`. Without either file the app builds with the default icon.

### Development previews

`sh build-app.sh debug` builds the same panel with optional `--simulated`, `--offline` and `--preview-live` (read-only) launch arguments. Add `--details`, `--settings` or `--light`/`--dark` to inspect appearances. These previews disable live key routing and exit automatically. `--simulated --test-window` hosts the same view in an accessible test window. Add `--no-lighting` to simulate unavailable Ambiglow while daily controls still work, or `--unconfirmed` to simulate a 34M2C8600, an Unconfirmed model. The release app does not expose preview modes. Debug builds never check for App updates unless launched with `--updates`.

## Read-only use

```sh
swift test
swift run evnia
```

Default tests use simulated displays only. The hardware integration cases require a separate verification build and explicit test selection. The diagnostic reads brightness, contrast, speaker volume and input. It prints decimal current and maximum values plus the 11-byte VCP reply in hex. Input is a packed value: keep both bytes. For example, `8725` is `0x2215`, not an input index or percentage.

From a SwiftUI client, add the local package's EvniaKit product:

```swift
import EvniaKit

let measurements = try await Evnia.shared.snapshot()
for item in measurements {
    switch item.value {
    case .success(let reading): print(item.feature, reading.current)
    case .failure(let reason): print(item.feature, "unavailable", reason)
    }
}
```

The shared actor serializes complete operations within the process. Do not run competing display tools. A missing, ambiguous or changed target throws. Individual failures stay separate from a valid zero. The public API is read-only.

## Display report

`swift run evnia --report` (or `EvniaOSS.app/Contents/Helpers/evnia --report` in a built app) prints a Markdown report for the "Another Evnia model" issue template. It lists every external display with its EDID name, manufacturer and product ID (no serial numbers or EDID UUID) and whether EvniaOSS supports it. For Philips displays with a DDC service it reads the capabilities string, every standard VCP code in the app's catalogue, and every Philips extension code the app uses, each twice after rotating Marker reads. It sends only Get and Capabilities requests (`ReportRequest` has no Set case, and `DisplayReportTests` fails on any other frame) and nothing at all to other brands. It refuses to start while EvniaOSS, MonitorControl, BetterDisplay or Lunar is running. Codes outside the app's catalogue, such as the OLED panel-care codes of other models, are never read; the capabilities string shows which exist.

## One-time brightness verification

**Changes the physical display. Do not repeat without permission.** Only `swift run evnia --verify-brightness=100:95:100` opts in. There is no arbitrary setting command. It requires all four reads and stable brightness of 100/100, sends a single 95 request, reads it back and immediately restores 100. It verifies the original twice on the same connection. Cancellation or an error after the attempt still triggers restoration. Only restoration can retry, once.

Exit 1 indicates an unavailable reading or failed check. Exit 2 means invalid arguments. Exit 3 means the original could not be confirmed. In that case check the monitor's own menu and restore brightness to 100 if needed. Do not rerun the dip. Keep the display connected: a disconnect, crash, forced kill or power loss can interrupt recovery.

See [third-party notices](../NOTICE.md) for the DDC transport reference and license.
