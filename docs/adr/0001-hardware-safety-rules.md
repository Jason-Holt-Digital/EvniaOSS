# Hardware safety rules for monitor access

EvniaOSS talks to one physical monitor over private DDC/CI interfaces. Replies can lag, do not always say which setting they answer, and a send that reports an error may still have reached the monitor. We decided the app follows the rules below. They are deliberate constraints, not caution to tidy away: an architecture review or refactor must keep them, even when they look redundant.

1. **User-initiated changes only.** The app sends a change only because the user just chose it. Refresh, launch, wake, previews and the default tests never write to the real monitor. Hardware tests and the Diagnostic's brightness verification write only when explicitly selected for an approved run.
2. **One operation at a time.** Every read and write for one user action runs as one serialized operation. Nothing else reads or writes the monitor in the middle of it, and an operation that finds a different target stops.
3. **Fresh reads before writing.** Before sending, the app reads every guard setting the change depends on and refuses if one no longer allows it. For a setting, a SmartImage preset or Ambiglow it also reads the value again and refuses if it no longer matches what the user saw; brightness, contrast and volume changes apply to the freshly read value instead. Philips extension reads are separated by reads of a standard setting, whose replies name themselves, so a lagged reply shows up.
4. **Readback after writing.** Every change is confirmed by reading it back, with the same separation between Philips extension reads. A Readback may take several reads within a fixed time limit, and it never resends the change. A mismatch or missing reply is reported as an unconfirmed change, and the uncertain value stays hidden until the user refreshes.
5. **No automatic retry, repair or undo.** The app never resends a change, replays an earlier value, or corrects a dependent setting on its own. The exceptions are runs Jason approves: the Diagnostic's brightness verification, which may resend only the restore to 100, once, and the hardware tests, which put back each value they change.
6. **Settings that can cut the picture or the keyboard stay read-only.** Input, USB-C mode, KVM, MultiView and scaling are never written.
7. **No resets, power-off or firmware.** The app never sends a factory or settings reset, never powers the monitor off, and never touches firmware.
8. **No other display tool at the same time.** Serialization only holds inside the app, so another DDC tool (MonitorControl, BetterDisplay, ddcutil) must not talk to the monitor while EvniaOSS does.

## Considered Options

- **Retry an unconfirmed change once.** Rejected: a send that reported an error can still have changed the monitor, so a retry can apply a change twice or apply it after the user has moved on.
- **Restore the previous Ambiglow effect when a change is not confirmed.** Rejected after a December 2026 trial: a Static Mode to Starry Night return failed with a duplicated reply, and an automatic repair would have acted on a reply that may itself have been stale.
- **Trust two matching Philips extension replies without marker reads.** Rejected: two identical replies can both be lagged, so they show consistency, not freshness.
