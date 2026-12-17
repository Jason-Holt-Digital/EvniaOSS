# EvniaOSS

EvniaOSS controls one Philips Evnia monitor from a Mac over DDC/CI: picture levels, SmartImage presets, monitor settings and Ambiglow rear lighting. This glossary names the things a user, the monitor and the code all talk about.

## The monitor and its connection

**Monitor**:
The one Philips Evnia the app controls: the **Confirmed model** when one is connected, otherwise one **Unconfirmed model**.
_Avoid_: display, screen, panel, device

**Confirmed model**:
The Evnia 34M2C5601QA (PHLC461), whose **Settings**, **Locks** and replies were checked on a real unit. The app can change everything it offers.
_Avoid_: supported model (alone)

**Unconfirmed model**:
Any other Evnia: an EDID from PHL whose name follows the Evnia pattern of generation M2 or later, such as 42M2N8900 or 49M2C8900L. The app shows only the **Settings** its **Capabilities string** lists and changes only **Levels**. Users see it labelled "Experimental".
_Avoid_: other model, limited model, unsupported model

**Capabilities string**:
The **Monitor**'s own list of the **VCP codes** it supports, with the values some of them take, read with Capabilities requests.
_Avoid_: caps, feature list

**Target**:
The **Monitor** as found on one specific connection of this Mac. Any operation that started on one **Target** stops if the **Target** it finds is different.
_Avoid_: connection, service, display ID

**DDC/CI**:
The protocol the Mac uses to read and write **Monitor** settings over the video cable.
_Avoid_: I2C (the wire underneath), MCCS (the standard that numbers the settings)

**VCP code**:
The number that identifies one **Setting** in a **DDC/CI** message.
_Avoid_: feature, opcode, register

**Philips extension**:
A Philips-only **Setting** outside the standard **VCP codes**. Its replies do not say which **Setting** they answer.
_Avoid_: extended code, TPV item

## Settings and readings

**Setting**:
One value the **Monitor** stores and reports, such as contrast, sRGB or menu timeout.
_Avoid_: item, detail, control, feature

**Level**:
One of the three **Settings** shown as sliders: brightness, contrast and volume.
_Avoid_: slider value, percent

**SmartImage preset**:
The **Monitor**'s picture mode, such as Standard, EasyRead or Smart Uniformity, either SDR or HDR.
_Avoid_: profile, picture mode, mode

**Lock**:
A **Setting** that the current **SmartImage preset** or another **Setting** makes read-only, with a reason the user can see. For example, Smart MBR locks brightness and EasyRead locks contrast.
_Avoid_: restriction, disabled

**View-only**:
A **Setting** the app shows but never changes, because the **Monitor** is an **Unconfirmed model**. Its **Locks** are unknown, so it is not shown as locked. **Levels** are never view-only.
_Avoid_: read-only, locked, disabled

**Reading**:
One reply from the **Monitor** for one **Setting**: its current value and its maximum.
_Avoid_: measurement, readout, value

**Lagged reply**:
A **Reading** that belongs to an earlier request but arrives as the answer to a later one.
_Avoid_: stale reply, echo

**Settle wait**:
The pause after sending a request before the **Monitor**'s reply or new state can be trusted.
_Avoid_: delay, sleep

**Marker read**:
A **Reading** of a standard **Setting**, whose reply names itself, placed between **Philips extension** reads so a **Lagged reply** shows up as a wrong name. **Ambiglow** reads use brightness and volume.
_Avoid_: anchor, probe, separator

## Changing the monitor

**Change**:
One user-chosen new value for one **Setting**, **Level**, **SmartImage preset** or **Ambiglow** parameter.
_Avoid_: edit, write, update, adjustment

**Baseline**:
The **Readings** the user was looking at when they chose a **Change**. A **Setting**, **SmartImage preset** or **Ambiglow** **Change** is refused if a fresh read no longer matches it; a **Level** **Change** applies to the fresh value instead.
_Avoid_: snapshot (alone), previous value

**Pre-read**:
A fresh **Reading** of the **Setting**, **SmartImage preset** or **Ambiglow** state being changed, taken just before sending. It must match the **Baseline**.
_Avoid_: fresh read, check read

**Guard read**:
A fresh **Reading** of another **Setting** that decides whether a **Change** is allowed, such as the **SmartImage preset** before a colour **Change**.
_Avoid_: precondition, check

**Readback**:
The **Reading**, or a few **Readings** within a fixed time, taken after a **Change** is sent, to see what the **Monitor** now reports.
_Avoid_: verify, confirmation read

**Confirmed change**:
A **Change** whose **Readback** matches the requested value.
_Avoid_: successful write

**Never-write list**:
The **VCP codes** the app never sends a Set for on any model: **Settings** that can cut the picture or the keyboard, resets and power, and OLED panel care such as Pixel Refresh.
_Avoid_: blocklist, denylist

**Refused change**:
A **Change** the app stopped before any Set write was attempted: it was not allowed or out of range, a **Pre-read** or **Guard read** did not match, a read failed, or it was cancelled. The **Monitor** is known to be unchanged, so the app says "Not changed" and keeps showing the last **Reading**. If the **Monitor** was **Disconnected**, the app says "Display disconnected" instead.
_Avoid_: not sent, rejected, blocked

**Unconfirmed change**:
A **Change** whose Set write was attempted, even one that reported an error, but whose **Readback** did not match or never arrived. The app says "Couldn't confirm" and asks for a **Refresh**; it never retries or undoes the **Change**.
_Avoid_: failed write, error

**Operation**:
One **Refresh** or one **Change**, with everything the app sends and reads for it, from the first read to the last **Readback**. The **Monitor** is talked to by one **Operation** at a time; others wait their turn.
_Avoid_: transaction, task, job

**Operation gate**:
The rule for which **Operations** may run at the same time in the app. A new **Operation** that would make another one's **Baseline** stale is refused before it reads or sends anything. A **Level** change or the brightness shortcut replaces a running **Refresh**; SmartImage preset, **Ambiglow** and **Setting** changes are refused during a **Refresh** instead.
_Avoid_: busy flag, lock (a **Lock** is something else)

**Disconnected**:
The state after the **Target** goes away or turns out to be a different one, or the Mac sleeps, wakes or changes its displays. All waiting work stops, and the app says "Display disconnected" until it finds the **Monitor** again.
_Avoid_: connection lost, offline, unavailable

**Refresh**:
A read-only **Operation** that replaces everything shown with fresh **Readings**.
_Avoid_: reload, poll

## Ambiglow

**Ambiglow**:
The **Monitor**'s rear lighting.
_Avoid_: rear lights, LEDs, lighting

**Effect**:
What **Ambiglow** is doing: Off, Follow Video, Color Shift, Color Wave, Color Breathing, Starry Night or Static Mode.
_Avoid_: mode, rear mode

**Rear brightness**:
How bright **Ambiglow** is: Bright, Brighter or Brightest. The **Monitor** keeps one **Rear brightness** for **Ambiglow**, shared by every **Effect** that uses it.
_Avoid_: lighting brightness (it is not the screen brightness **Level**)

**Stored color**:
The **Ambiglow** colour the **Monitor** keeps for the **Effects** that use one. It may not match the light the user sees.
_Avoid_: colour, hue

**Speed**:
How fast an animated **Effect** moves: Low, Normal or High. The **Monitor** keeps one **Speed** for **Ambiglow**, shared by every **Effect** that uses it.

**Ambiglow snapshot**:
One consistent read of the **Effect** together with the **Rear brightness**, **Stored color** and **Speed** that **Effect** uses.
_Avoid_: lighting state

**Effect confirmation**:
The alternating **Marker reads** and **Effect** reads around an **Effect** Set that make a one- or two-reply lag visible. Before the Set they must show the **Baseline** **Effect**; after it, the requested **Effect**.
_Avoid_: effect verification, mode probe

## Around the app

**Menu panel**:
The window that opens from the menu bar icon.
_Avoid_: popover, panel (alone)

**All controls window**:
The full settings window, opened with ⌘O.
_Avoid_: control center, details window

**Brightness keys**:
The optional feature that sends the keyboard's brightness keys to the **Monitor** when the focused window is on it.
_Avoid_: hotkeys, media keys

**App update**:
A newer EvniaOSS version that Sparkle finds in the release feed, downloads, checks and installs.
_Avoid_: upgrade, update (alone; a **Change** to the **Monitor** is never an update)

**Simulated monitor**:
An in-process stand-in for the **Monitor**, used by previews and tests. It never touches the real **Monitor**.
_Avoid_: fake monitor, demo, fixture, preview device

**Diagnostic**:
The `evnia` command-line tool. It reads the **Monitor** and, only when asked explicitly, runs the one-time **Brightness verification**.
_Avoid_: CLI, probe tool

**Display report**:
The **Diagnostic**'s read-only report on every external display, for asking support for another Evnia model: EDID name and IDs, whether EvniaOSS supports it, and for Philips displays the capabilities string and **Readings** of every **VCP code** the app uses. It sends only Get and Capabilities requests.
_Avoid_: probe (the Diagnostic's `--probe` is a different, older read), model report

**Brightness verification**:
The **Diagnostic**'s one-time check that dims brightness from 100 to 95 and restores it.
_Avoid_: dip test
