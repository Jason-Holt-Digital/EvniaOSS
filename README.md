# EvniaOSS

An open-source menu bar app for Philips Evnia monitors on macOS. It controls brightness, contrast, volume, SmartImage picture modes and Ambiglow rear lighting, without the Windows-only Precision Center.

![EvniaOSS menu bar panel](docs/screenshots/menu.png)

> **Unofficial.** EvniaOSS is an independent project. It is not made, endorsed or supported by Philips, MMD or TPV. Philips, Evnia, Ambiglow and SmartImage are trademarks of their owners.
>
> **Tested on one monitor:** the Philips Evnia 34M2C5601QA, connected over USB-C to a MacBook Pro (M2 Max) on macOS 27. Other Evnia models, cables, docks and Macs may behave differently or not work at all.

## What it does

Click the monitor icon in the menu bar to open the panel.

- **Brightness, contrast and volume sliders.** Drag a slider or use the arrow keys. Each change is read back from the monitor, so the panel shows what the monitor actually reports.
- **Mute** from the Sound page.
- **SmartImage picture modes.** Pick any of the eleven standard modes, such as Standard, FPS, Movie, Economy, LowBlue, EasyRead and Smart Uniformity. HDR modes are shown but not changed.
- **Ambiglow rear lighting.** Turn the lights off or choose an effect (Follow Video, Color Shift, Color Wave, Color Breathing, Starry Night or Static Mode), then set rear brightness, colour and speed where the effect supports them.
- **All controls window.** Picture, Sound, Gaming and On-screen menu pages with sharpness, SmartResponse, the power light and the resolution notice. Settings the app can't change yet, such as input, USB and KVM, are shown read-only so you can see the current value.

  ![All controls, Picture page](docs/screenshots/all-controls-picture.png)
  ![All controls, Ambiglow page](docs/screenshots/all-controls-ambiglow.png)
- **Brightness keys (optional).** Turn this on in Settings and your keyboard's brightness keys adjust the Evnia in 5% steps whenever the active window is on it. Your other displays keep their normal behaviour.
- **Shortcuts.** Get Evnia Brightness and Set Evnia Brightness actions for the Shortcuts app.

![SmartImage modes](docs/screenshots/smartimage.png) ![Ambiglow effects](docs/screenshots/ambiglow-effects.png)

### How well each feature is tested

| Confirmed on the 34M2C5601QA | In the app, not yet confirmed on the monitor |
|---|---|
| Brightness, contrast, sharpness, volume and mute | Changing SmartImage mode (only reading the current mode is confirmed) |
| Power light and resolution notice | Ambiglow Follow Video, Color Wave and Color Breathing |
| Ambiglow Off, Color Shift, Starry Night and switching into Static Mode | Ambiglow colour and speed |
| Rear brightness levels (tested with the diagnostic tool) | SmartResponse |
| Reading the values in the menu bar panel | Brightness keys and Shortcuts in day-to-day use |

The untested features use the same codes the monitor reports and pass simulated tests. If one doesn't behave as expected, please open an issue.

## Install

1. Download `EvniaOSS-<version>.dmg` from the [latest release](https://github.com/Jason-Holt-Digital/EvniaOSS/releases/latest).
2. Open the DMG and drag **EvniaOSS** into **Applications**.
3. Open EvniaOSS from Applications. It has no Dock icon; look for the monitor icon in the menu bar.

The app is signed with a Developer ID and notarized by Apple, so macOS opens it without warnings.

**Accessibility permission is only needed for brightness keys.** If you turn that option on, macOS asks you to allow EvniaOSS under System Settings → Privacy & Security → Accessibility. EvniaOSS uses it to find which display the active window is on and to handle the brightness keys. It does not record what you type. Everything else works without it.

<img src="docs/screenshots/brightness-keys.png" alt="Brightness keys setting" width="370">

## Requirements

- A Mac with Apple silicon (M1 or newer)
- macOS 26 or newer
- A Philips Evnia 34M2C5601QA with DDC/CI turned on in the monitor's menu

## Safety

- EvniaOSS never updates firmware, never sends a factory or settings reset, and never powers the monitor off.
- It does not change input, USB-C mode, KVM, MultiView or scaling, because a wrong value there can drop the picture or your keyboard. Use the monitor's own menu for those.
- After every change EvniaOSS reads the setting back. If the monitor doesn't confirm, the panel hides the uncertain value until you refresh (⌘R). It does not retry or try to undo the change.
- Don't run another display control tool (such as MonitorControl or BetterDisplay) on the same monitor at the same time.

## Build from source

Requires Xcode 27 and Swift 6.3 or newer.

```sh
sh build-app.sh
```

This prints the path to an ad-hoc signed `EvniaOSS.app`. See [docs/DEVELOPMENT.md](docs/DEVELOPMENT.md) for previews, tests and the read-only diagnostic, and [docs/RELEASING.md](docs/RELEASING.md) for building a signed release.

## Licence

[MIT](LICENSE), © Jason Holt Digital, LLC. The DDC/CI transport was informed by [m1ddc](https://github.com/waydabber/m1ddc) (MIT); see [NOTICE.md](NOTICE.md).
