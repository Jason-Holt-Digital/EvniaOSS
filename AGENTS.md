# EvniaOSS

A SwiftUI menu bar app that controls one Philips Evnia monitor over DDC/CI: the 34M2C5601QA (the Confirmed model) fully, and any other Evnia in the limited way ADR 0004 sets. Swift package whose one dependency is Sparkle (App updates), Apple silicon, macOS 26+, Swift 6.3+.

- Domain words: [GLOSSARY.md](GLOSSARY.md). Use those terms in new names, comments, commits and PRs. Existing identifiers keep their names until a pull request renames them on purpose.
- Decisions not to re-open: [docs/adr/](docs/adr/). [ADR 0001](docs/adr/0001-hardware-safety-rules.md) holds the hardware safety rules. [ADR 0002](docs/adr/0002-ddc-transport-port.md) puts all Monitor I/O behind one transport port. [ADR 0003](docs/adr/0003-sparkle-app-updates.md) sets how App updates are found, signed and shipped. [ADR 0004](docs/adr/0004-other-evnia-models.md) sets what the app does on an Unconfirmed model and holds the Never-write list.
- User docs: [README.md](README.md). Contributors: [CONTRIBUTING.md](CONTRIBUTING.md). Previews and the Diagnostic: [docs/DEVELOPMENT.md](docs/DEVELOPMENT.md). Releases: [docs/RELEASING.md](docs/RELEASING.md).

## Safety

- Keep every rule in ADR 0001 when you change code. A refactor that seems to make one redundant still keeps it.
- Write to the real Monitor only when Jason has approved that specific run. Everything else uses a Simulated monitor.

## Where things live

| Concern | Files |
| --- | --- |
| C shim for the private IOAVService I2C calls | `Sources/CDisplay/` |
| DDC/CI frames and reply decoding, `MonitorError` | `Sources/EvniaKit/DDC.swift` |
| Finding the one Monitor and its Target in the IORegistry; listing every external display for the Display report | `Sources/EvniaKit/Display.swift` |
| The `Evnia` actor (serializes Operations, the only one on the IOKit transport), Brightness verification, the read-only probe | `Sources/EvniaKit/Evnia.swift` |
| The DDC transport port (`DDCTransport`, `DDCLink`) and its IOKit adapter | `Sources/EvniaKit/Transport.swift` |
| `ConnectedMonitor`: one Operation's link to its Target, Target checks, Settle waits around Readings; the Never-write list it checks before every Set | `Sources/EvniaKit/ConnectedMonitor.swift` |
| Refused and unconfirmed Changes: `ChangeFailure`, `Refusal`, and the rule that sorts a step's error by whether a Set write was attempted | `Sources/EvniaKit/ChangeFailure.swift` |
| `SimulatedMonitor` (DEBUG only): the transport adapter for tests and previews, with stored Settings, wire transcript and faults | `Sources/EvniaKit/SimulatedMonitor.swift` |
| Levels, `Edit`, `PanelSnapshot`, the `PanelDevice` protocol | `Sources/EvniaKit/Controls.swift` |
| Parsing the Capabilities string; `ModelSupport`, what the app reads on the Confirmed and an Unconfirmed model | `Sources/EvniaKit/Capabilities.swift` |
| `SimulatedModel` (DEBUG only): Simulated monitors that stand for Unconfirmed models, with their Capabilities strings | `Sources/EvniaKit/SimulatedModels.swift` |
| Setting catalogue (VCP codes, accepted replies), Locks, SmartImage preset Changes, Setting Changes and their Guard reads | `Sources/EvniaKit/MonitorDetails.swift` |
| Ambiglow values and reply checks; the `Ambiglow` module that reads a snapshot and applies one Change (read order, Marker reads, Pre-read, Effect confirmation, Settle waits after a Set, Readback, logging) | `Sources/EvniaKit/Ambiglow.swift` |
| Ambiglow Change values: which Changes an Effect allows, the Set frame, what the Readback must match | `Sources/EvniaKit/LightingChange.swift` |
| App state: coalesced Level Changes, Refresh, disconnect, Ambiglow snapshot | `Sources/EvniaKit/PanelModel.swift` |
| Which Operations may run together; failure classes (Disconnected, refused, unconfirmed) and the `ChangeNotice` the views show ("Not changed", "Couldn't confirm") | `Sources/EvniaKit/OperationGate.swift` |
| Previews (DEBUG only): `PreviewDevice` runs `--simulated` on a `SimulatedMonitor`; its `--preview-live` mode only reads the real Monitor | `Sources/EvniaApp/App.swift` |
| App entry, menu bar item, wake and sleep handling | `Sources/EvniaApp/App.swift` |
| Menu panel and SmartImage menu | `Sources/EvniaApp/Panel.swift` |
| The Menu panel's window: key without activating the app, placed under the menu bar icon | `Sources/EvniaApp/MenuPanelWindow.swift` |
| All controls window and its pages | `Sources/EvniaApp/ControlCenter.swift` |
| Ambiglow views | `Sources/EvniaApp/LightingView.swift` |
| Display names for Settings and values | `Sources/EvniaApp/Labels.swift` |
| Settings view, Brightness keys opt-in, Open at login, Check for Updates | `Sources/EvniaApp/KeyPreferences.swift` |
| Brightness keys: event tap and focused-window lookup | `Sources/EvniaApp/BrightnessKeyRouter.swift`, `Sources/EvniaApp/EvniaWindowFocus.swift` |
| Shortcuts actions | `Sources/EvniaApp/BrightnessIntents.swift` |
| App updates: the Sparkle updater and bringing its windows to the front | `Sources/EvniaApp/AppUpdates.swift` |
| Embedding Sparkle.framework; signing it, notarizing and the appcast | `build-app.sh`; `scripts/release.sh` |
| Release notes, one file per version | `docs/release-notes/` |
| The Display report: `ReportRequest` (Get and Capabilities frames only), the reads and their Markdown | `Sources/EvniaKit/DisplayReport.swift` |
| The `evnia` Diagnostic; `build-app.sh` embeds it as `Contents/Helpers/evnia` | `Sources/Diagnostic/main.swift` |
| Issue forms: "Another Evnia model" and "Bug report" | `.github/ISSUE_TEMPLATE/` |
| Contributor guide, pull request template, code owners | `CONTRIBUTING.md`, `.github/pull_request_template.md`, `.github/CODEOWNERS` |
| Swift style and the opt-in pre-commit lint; commits `git blame` skips | `.swift-format`, `.githooks/pre-commit`; `.git-blame-ignore-revs` |
| Dependency update PRs for SwiftPM and GitHub Actions | `.github/dependabot.yml` |

## Build and test

- `swift test --jobs 3` runs every default test against Simulated monitors. CI steps are in `.github/workflows/ci.yml`.
- CI runs `swift format lint --strict` with `.swift-format`; the command that formats is in CONTRIBUTING.md. `.githooks/pre-commit` runs the same lint on staged files.
- `sh build-app.sh debug` builds the app; `sh build-app.sh fixture` builds one that cannot reach the Monitor. Preview launch arguments are in docs/DEVELOPMENT.md.
- Kit tests: `Tests/EvniaKitTests` (frames, Level Changes and Brightness verification, refused vs unconfirmed Changes, Settings, Ambiglow through the `Ambiglow` module on a Simulated monitor (`AmbiglowTests`), the Operation gate table, what `PanelModel` shows after a refused or unconfirmed Change (`ChangeNoticeTests`), golden wire logs (`AmbiglowWireTests` and per operation), Simulated monitor faults). App tests: `Tests/EvniaAppTests` (`PanelModel` races, Brightness keys, Shortcuts).
- Code under `#if EVNIA_VERIFY` (`ControlTrial.swift`, `LightingIntegration.swift`) writes to the real Monitor. Run that code only after Jason approves that specific run. Building it without running it (`swift build --build-tests -Xswiftc -DEVNIA_VERIFY`) needs no approval.
- Don't name a worktree folder `sparkle`: SwiftPM takes the root package's identity from the folder name, and it then clashes with the Sparkle dependency.
- `swift run evnia`, `evnia --read`, `evnia --probe` and `evnia --report` only read. `DisplayReportTests` (Kit tests) fail if the Display report builds any frame but a Get of a catalogue code or a Capabilities Request. `evnia --verify-brightness=100:95:100` writes and needs the same approval.

## Working rules

- When a change moves a concern to another file, update the table above in the same pull request.
- Name new types after GLOSSARY.md terms. If a new concept has no term, add it to GLOSSARY.md in the same pull request.
- Record a decision in `docs/adr/` (next number, kept short) only when it is hard to reverse, surprising without context and the result of a real trade-off.
