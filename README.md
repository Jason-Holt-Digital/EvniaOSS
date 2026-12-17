<p align="center"><img src="docs/icon.png" alt="EvniaOSS icon" width="128"></p>

# EvniaOSS

An open-source menu bar app for Philips Evnia monitors on macOS. It controls brightness, contrast, volume, SmartImage picture modes, colour, gaming overlays and Ambiglow rear lighting, without the Windows-only Precision Center.

<img src="docs/screenshots/menu-panel.png" alt="EvniaOSS menu bar panel" width="346">

> **Unofficial.** EvniaOSS is an independent project. It is not made, endorsed or supported by Philips, MMD or TPV. Philips, Evnia, Ambiglow and SmartImage are trademarks of their owners.
>
> **Tested on one monitor:** the Philips Evnia 34M2C5601QA, connected over USB-C to a MacBook Pro (M2 Max) on macOS 27. Other Evnia models, cables, docks and Macs may behave differently or not work at all.

## What it does

Click the monitor icon in the menu bar to open the panel.

- **Brightness, contrast and volume sliders.** Drag a slider or use the arrow keys. Each change is read back from the monitor, so the panel shows what the monitor actually reports.
- **SmartImage picture modes.** Pick any of the eleven standard modes, such as Standard, FPS, Movie, Economy, LowBlue, EasyRead and Smart Uniformity. HDR modes are shown but not changed.
- **Ambiglow rear lighting.** Turn the lights off or choose an effect (Follow Video, Color Shift, Color Wave, Color Breathing, Starry Night or Static Mode), then set rear brightness, colour and speed where the effect supports them.
- **All controls window** (⌘O) with more settings:
  - Picture: sharpness, Smart Contrast, colour temperature (Native or 5000–11500 K) and sRGB colour space
  - Sound: volume and mute
  - Gaming: SmartResponse, Crosshair and ShadowBoost
  - On-screen menu: the power light, resolution notice, menu transparency and menu timeout
  - About: model, firmware version, usage hours, resolution, refresh rate and current input

  Settings the app can't change, such as input, USB and KVM, are shown read-only so you can see the current value. Each picker checks first whether the monitor's current mode allows the change (EasyRead and LowBlue lock colour, for example).

  <img src="docs/screenshots/all-controls-ambiglow.png" alt="All controls, Ambiglow page" width="813">

  <img src="docs/screenshots/all-controls-picture.png" alt="All controls, Picture page" width="405"> <img src="docs/screenshots/all-controls-gaming.png" alt="All controls, Gaming page" width="405">
- **Brightness keys (optional).** Turn this on in Settings and your keyboard's brightness keys adjust the Evnia in 5% steps whenever the active window is on it. Your other displays keep their normal behaviour.
- **Open at login (optional)**, off by default.

  <img src="docs/screenshots/settings.png" alt="Settings: brightness keys and open at login" width="346">
- **Shortcuts.** Get Evnia Brightness and Set Evnia Brightness actions for the Shortcuts app.

<img src="docs/screenshots/ambiglow-effect-menu.png" alt="Ambiglow effect menu in the menu bar panel" width="347">

### How well each feature is tested

| Confirmed on the 34M2C5601QA | In the app, not yet confirmed on the monitor |
|---|---|
| Brightness, contrast, sharpness, volume and mute | Changing SmartImage mode (reading the current mode is confirmed) |
| Smart Contrast, colour temperature and sRGB colour space | Ambiglow Follow Video, Color Wave and Color Breathing |
| Crosshair and ShadowBoost | Ambiglow colour and speed |
| Menu transparency, menu timeout, power light and resolution notice | SmartResponse |
| Ambiglow Off, Color Shift, Starry Night and switching into Static Mode | Open at login |
| Rear brightness levels (tested with the diagnostic tool) | Brightness keys and Shortcuts in day-to-day use |
| Reading the panel and the About page | |

"Confirmed" means the setting was changed in the app, read back from the monitor and restored. The untested features use the same codes the monitor reports and pass simulated tests. If one doesn't behave as expected, please open an issue.

## Install

1. Download `EvniaOSS-<version>.dmg` from the [latest release](https://github.com/Jason-Holt-Digital/EvniaOSS/releases/latest).
2. Open the DMG and drag **EvniaOSS** into **Applications**.
3. Open EvniaOSS from Applications. It has no Dock icon; look for the monitor icon in the menu bar.

The app is signed with a Developer ID and notarized by Apple. The first time you open it, macOS asks you to confirm that you want to open an app downloaded from the internet.

**Updates.** From version 0.4.1, EvniaOSS asks on its second launch whether to check for updates automatically, and Settings has a **Check for Updates…** button. Updates are signed and installed with [Sparkle](https://sparkle-project.org). Version 0.4.0 has no updater, so install 0.4.1 from the release page once.

**Accessibility permission is only needed for brightness keys.** If you turn that option on, macOS asks you to allow EvniaOSS under System Settings → Privacy & Security → Accessibility. EvniaOSS uses it to find which display the active window is on and to handle the brightness keys. It does not record what you type. Everything else works without it.

## Requirements

- A Mac with Apple silicon (M1 or newer)
- macOS 26 or newer
- A Philips Evnia 34M2C5601QA with DDC/CI turned on in the monitor's menu. Other Evnia models get [experimental, limited support](#other-evnia-models-experimental).

## Other Evnia models (experimental)

EvniaOSS is confirmed on one model, the Philips Evnia 34M2C5601QA. It also finds other Philips Evnia monitors, such as the 42M2N8900, 49M2C8900L or 34M2C8600, and gives them limited support:

- The panel shows the model's name with an **Experimental** badge.
- Only the settings the monitor lists in its own capabilities string are shown.
- Only brightness, contrast and volume can be changed, and each change is read back.
- Everything else, including SmartImage, Ambiglow and the All controls pages, is view-only.
- The monitor's locks are unknown. If the monitor blocks a change, the app says "Couldn't confirm".
- The settings listed under [Safety](#safety) and OLED care such as Pixel Refresh and Panel Refresh are never sent.

> **Support for other models is experimental and untested on real hardware.** It has only been tested against simulated monitors. It is provided as is, without warranty of any kind, under the [MIT license](LICENSE). Use it at your own risk.

Full support for a model needs a report from a real monitor. To ask for one, open an [Another Evnia model](https://github.com/Jason-Holt-Digital/EvniaOSS/issues/new?template=another-evnia-model.yml) issue with a display report. Releases after 0.4.0 include a read-only report tool. Quit EvniaOSS and any other display tool, then run:

```sh
/Applications/EvniaOSS.app/Contents/Helpers/evnia --report | pbcopy
```

The report only reads. It sends DDC/CI Get and Capabilities requests to Philips displays and nothing to other displays, and it changes no setting. It lists each external display's EDID name and product ID, without serial numbers, and copies the report to the clipboard for the issue.

## Safety

- EvniaOSS never updates firmware, never sends a factory or settings reset, never powers the monitor off, and never starts OLED care such as Pixel Refresh or Panel Refresh.
- It does not change input, USB-C mode, KVM, MultiView or scaling, because a wrong value there can drop the picture or your keyboard. Use the monitor's own menu for those.
- After every change EvniaOSS reads the setting back. If the monitor doesn't confirm, the app says so and hides the uncertain value until you refresh (⌘R). It does not retry or try to undo the change.
- Don't run another display control tool (such as MonitorControl or BetterDisplay) on the same monitor at the same time.

## Build from source

Requires Xcode 27 and Swift 6.3 or newer.

```sh
sh build-app.sh
```

This prints the path to an ad-hoc signed `EvniaOSS.app`. See [docs/DEVELOPMENT.md](docs/DEVELOPMENT.md) for previews, tests and the read-only diagnostic, and [docs/RELEASING.md](docs/RELEASING.md) for building a signed release. To contribute, read [CONTRIBUTING.md](CONTRIBUTING.md).

## Licence

[MIT](LICENSE), © Jason Holt Digital, LLC. The DDC/CI transport was informed by [m1ddc](https://github.com/waydabber/m1ddc) (MIT); see [NOTICE.md](NOTICE.md).
