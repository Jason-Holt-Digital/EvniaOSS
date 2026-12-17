# Monitor I/O goes through a DDC transport port

Every frame EvniaOSS sends to or reads from the monitor passes through one port, `DDCTransport`, which only moves raw DDC/CI bytes: find the target, write a frame, read an 11-byte reply. The read-only Display report also lists every external display through the port and reads longer Capabilities Replies with `read(length:settle:)`. Everything that makes a change safe (target checks, guard and marker reads, echo checks, settle waits, readback) lives above the port in the monitor module, so it runs the same way against either adapter: `IOKitTransport` for the real monitor and `SimulatedMonitor` (DEBUG builds only) for tests. `Evnia.shared` is the only actor on `IOKitTransport`; the simulated initializer does not exist in release builds.

Settle waits are a parameter of the wire step they follow (`write(frame, settle:)`, `read(settle:)`), not free-standing sleeps. The IOKit adapter sleeps; the simulated monitor records the wait and skips it, so tests run fast and can tell whether a wait is long enough. The wait runs even when the step reports an error, because a failed write may still have reached the monitor (ADR 0001). Before this decision, a failed read request skipped its 60 ms or 150 ms wait, and a failed level, setting, SmartImage or Ambiglow write skipped its settle wait. Brightness verification writes and the 50 ms after an extended read already waited on failure. Those pauses on error paths are the only timing change; frames and their order did not change.

## Considered Options

- **Keep the IOKit code private and test the pure steps through closures.** Rejected: the steps were tested, but whether the real code passed the right closure, in the right order and with the right waits was only checked on the monitor. The 0.3.0 early "Lights unavailable" refusal hid in that wiring.
- **Settle waits as a separate `settle(Duration)` call on the link.** Rejected: a wait could drift away from the step it belongs to, and a caller could forget it.
- **Keep the exact pre-port timing on failed writes.** Rejected: skipping the wait after a failed write assumes the write did nothing, which ADR 0001 says we cannot assume.
