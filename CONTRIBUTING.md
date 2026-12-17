# Contributing to EvniaOSS

Thanks for helping. Most changes can be built and tested without the monitor.

## What you need

- A Mac with Apple silicon, macOS 26 or newer
- Xcode 27 (Swift 6.3 or newer), selected with `xcode-select`

A Philips Evnia monitor is optional. Tests and previews run against a Simulated monitor.

## Build and test without a monitor

```sh
swift test --jobs 3          # every default test, on Simulated monitors
sh build-app.sh fixture      # an app that cannot reach any monitor
sh build-app.sh debug        # a debug app; launch it with --simulated for previews
```

`sh build-app.sh` prints the path of the built `.app`. Preview launch arguments (`--simulated`, `--details`, `--settings`, `--light`/`--dark`, `--test-window`) are listed in [docs/DEVELOPMENT.md](docs/DEVELOPMENT.md#development-previews).

Don't name your checkout or worktree folder `sparkle`. SwiftPM takes the package identity from the folder name, which then clashes with the Sparkle dependency.

## Formatting

`.swift-format` sets the style, and CI fails on any difference. Format before you push:

```sh
swift format format --in-place --parallel --recursive Sources Tests Package.swift scripts/front-window.swift
```

To check staged Swift files on every commit, run `git config core.hooksPath .githooks` once. To make `git blame` skip the one-time reformat, as GitHub already does, run `git config blame.ignoreRevsFile .git-blame-ignore-revs`.

## Hardware safety

EvniaOSS writes to a real monitor over DDC/CI, where a failed send may still have changed a setting. [ADR 0001](docs/adr/0001-hardware-safety-rules.md) lists the rules every change must keep: only changes the user just chose, one operation at a time, fresh reads before writing, readback after, no automatic retry or undo. It never writes input, USB-C mode, KVM, MultiView or scaling, and never sends a reset, power-off or firmware command. Don't run another DDC tool (MonitorControl, BetterDisplay, Lunar, ddcutil) while EvniaOSS or evnia talks to the monitor. A refactor that makes a rule look redundant still keeps it.

These change a real monitor's settings. Don't run them unless a maintainer asks for a hardware run in your pull request:

- code under `#if EVNIA_VERIFY` (`Tests/EvniaAppTests/ControlTrial.swift`, `LightingIntegration.swift`). Building it is fine; running it needs a maintainer's request.
- `evnia --verify-brightness=100:95:100`

`swift run evnia`, `evnia --read`, `evnia --probe` and `evnia --report` only read.

## Making a change

- Use the domain terms in [GLOSSARY.md](GLOSSARY.md) for new names, and add a term when a new concept has none.
- Decisions in [docs/adr/](docs/adr/) are settled. Open an issue before proposing to change one.
- When a change moves a concern to another file, update the file table in [AGENTS.md](AGENTS.md).
- Add or update tests on the Simulated monitor for behaviour you change.

## Pull requests

Branch from `main` and open a pull request; the template asks what changed and how you tested it. Pull requests are squash-merged once the branch is up to date with `main` and passes the **Test and build** check, which runs `swift test` and a release build.

## Issues

- **Bug report:** something doesn't work on a supported monitor.
- **Another Evnia model:** support for a different Evnia monitor, with a read-only display report.
