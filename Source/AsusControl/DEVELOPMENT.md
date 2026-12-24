# ASUS Control development

## Version sources

- `VERSION`: pane, CLI and login helper release. `build.sh` uses it for the
  bundle metadata, binaries and displayed app version.
- `Driver/Upstream.json`: pinned AsusSMC revision, upstream module version,
  settings API and feature revision. Keep the upstream identifier and version.
- README titles and links stay version-neutral. Release changes belong in Git history.

The pane uses the bounded device-control API. Compatibility depends on that
interface and its capabilities, rather than matching app/driver version numbers.

## Build and verification

```sh
bash build.sh
bash test.sh
bash build-driver.sh
```

The pane build is universal (Intel and Apple silicon); the Hackintosh driver is
Intel. Command Line Tools are sufficient. Driver dependencies are pinned in
`build-device-settings.sh` inside the exported source patch. Builds use ad-hoc
signatures. Local tests use pure policies, a fake driver and offscreen windows;
they do not validate physical firmware behavior. The build scripts repeat the
checks. Refresh the README screenshot from `build/previews/ASUS-Control.png`
after layout changes.

## Driver source

`Driver/AsusSMC-device-settings.patch` applies to the upstream commit in
`Driver/Upstream.json`. Regenerate it from the separate driver checkout:

```sh
bash Tools/export-driver.sh /path/to/AsusSMC
```

Keep upstream licensing and `com.hieplpvip.AsusSMC`. Hardware-specific addresses,
polarity and restrictions live in `AsusSMC/Models/X1405ZA.hpp`. The driver uses
the native WMI fan/thermal/Fn/charge endpoints and the four-level WMI keyboard
backlight (`0x00050021`); the X1405ZA DSDT has no `GKPC`/`SKPC`. The panel
backlight helper resolves the `PC00` PCI root
(`IOService:/AppleACPIPlatformExpert/PC00@0/...`), matching `_SB.PC00`. Driver
writes are queued on its workloop; added settings queries do not run at startup.

Fn+Esc is `_QD5` -> `ATKD.IANE(0x4E)`. DSTS `0x00100023` bit 0 is the BIOS Fn
Lock Option flag, not the current row, so the driver tracks F1–F12/printed
hotkeys itself and publishes the firmware mirror only as `FnLockMirrorHotkeys`.
Pane commands 3/4 and Fn+Esc both go through the inverted DEVS value, and the
last known mode is re-applied after wake by the power-management hook.

The EC also drops the row on a cold boot, so the driver writes the
printed-hotkey default once during `start` on the command gate. That is the
only pre-login firmware write, it runs only when the cached DSDT matched the
X1405ZA wiring, and it is a no-op when the BIOS Fn Lock Option is disabled or
the pane/helper already set a mode. A saved F1–F12 selection still wins after
login because it sets `FnManaged` and re-applies through the agent.

The MyASUS key is `_Q18` -> `ATKD.IANE(0x86)`. When `\_SB.ATKD.BKEY` is One it
steps the charge limit `100 → 80 → 60 → 100` through DEVS `0x00120057`.

F9 is `_Q16` -> `ATKD.IANE(0x7C)` and F10 is `_Q17`/`_Q78` -> `ATKD.IANE(0x85)`.
This firmware exposes only an indicator for each key: the mic-mute LED at DEVS
`0x00040017` and the camera LED at DEVS `0x00060079`. The driver flips the
logical LED bit and publishes `MicMuteLED`/`CameraLED`, the `*Available` and
`*WriteAcknowledged` results, the `*ToggleCount` counters and
`MediaKeyLastEvent`. There is no ACPI mute or camera-power device, so muting
microphone audio and disabling the camera stay in userspace.

`asuscontrol-mediakeys` is a dedicated per-user LaunchAgent
(`com.samuelnotfound.AsusControl.MediaKeys`) installed with the pane and kept
independent of the opt-in fan/Fn/charge/backlight policies. It samples
`MicMuteToggleCount` once per second; when the counter moves it sets
`kAudioDevicePropertyMute` on the default input device to the `MicMuteLED`
state. The first run only records the counter, so login never mutes the
microphone, and a manual mute change in System Settings is not overridden. The
observation lives in `media-state.json`, separate from the policy agent's
`agent-state.json`. Camera muting is intentionally not claimed.

## Charge limit synchronization

One owner per direction: the driver writes firmware, the pane stores the user's
target, the helper re-applies it. No layer invents a hardware state.

1. **Write (pane/CLI -> driver).** The saved `ChargeLimit` value (60, 80 or 100)
   is the target. The EC threshold is a percentage of the pack's ACPI full
   capacity, but macOS displays its own percentage scale: an 80% threshold
   stops at 79.5% of the full capacity while the menu bar shows 83%. The policy
   therefore measures the displayed scale from the live IOPS percentage and
   the ACPI current/full capacities and sends a calibrated command (bit 31,
   logical limit in bits 15..8, measured EC threshold in bits 7..0) that aims
   one point below the selection like Windows (59/79). The EC stops about half
   a point below the written threshold (a 75% request stopped at 74.5% of the
   full capacity), so the measured target is rounded up; rounding down showed
   78% instead of 79% on the target. When the sample is
   missing or the driver is older than revision 8, commands 12/13/14 keep the
   explicit meaning and the raw selection is written. The driver calls DEVS
   `0x00120057`, caches the logical value as `ChargeLimitRequested`, the raw
   byte as `ChargeLimitFirmware`, and the measured scale as
   `ChargeLimitScalePermille` for F12 and wake/AC restore. It also publishes
   `BatteryConservativeMode = (limit != 100)`.
2. **Read (driver -> pane).** `DeviceClient` copies `ChargeLimitAvailable`,
   `ChargeLimitRequested`, `ChargeLimitFirmware`, `ChargeLimitScalePermille`,
   `BatteryConservativeMode`, `ChargeLimitHotkeyCount` and
   `ChargeLimitLastEvent` from ioreg. DSTS has no numeric threshold, so this
   cache is the only readback; it is an acknowledgement, not a measurement.
3. **External change (F12 -> driver -> pane/helper).** `_Q18` raises ATK `0x86`;
   the driver steps the limit and increments `ChargeLimitHotkeyCount`. The pane
   adopts `ChargeLimitRequested` into the saved `ChargeLimit` preference via
   `AsusConfigureAgent` when the counter moved, or when the helper has already
   applied the current preference revision and the driver still reports another
   value. The revision guard keeps a pane change in flight from being undone.
4. **Enforcement (helper).** 60/80 keeps the helper alive, 100 does not. The
   last acknowledged limit is re-sent after wake and on AC reconnect, and
   macOS Battery Health `BDVT` cannot lift an acknowledged 60/80 target
   (`ChargeLimitSource=pane-priority`).

`AsusChargeLimitAdoptable` holds that decision as a pure function so it is
covered without firmware. After a driver restart `ChargeLimitRequested` is
absent until the helper or the pane writes again; the pane keeps its saved
preference in that window rather than showing a guessed value, and a changed
`DriverSessionID` restarts the hotkey counter comparison.

Fn+F6 is `_Q12` -> `ATKD.IANE(0x6B)`; it does not change `TPIF` or `ETPD._STA`.
The driver resolves the built-in VoodooI2C event driver directly, reads its
state and sends the inverted state back on the workloop. It does not depend on
`RM,deliverNotifications`: the failing boot had zero registered consumers, so
the property-match notification path is diagnostic only. `NotificationServiceCount`
in ioreg reports that consumer count.

## ACPI

`ACPI/DSDT_X1405ZA.dsl` is the verified target firmware for this machine. It
already provides `ATKD`, `ALS0` and the EC `_Q0A`–`_QC1` handlers used by
AsusSMC. Do not replace it with a generic X1405ZA dump. The driver matches the
cached DSDT's fan, thermal, Fn and keyboard wiring; no control SSDT is added.

## Policies and state

Pane actions and the login helper share a transaction lock. Foreground changes
send the selected control only. The pane's one-second status refresh is
best-effort: it takes the same lock without waiting and skips a tick when the
agent or another transaction owns the driver. This is required because the
driver exposes one pending-command slot and one completion register; concurrent
clients can overwrite a completion before its owner polls it and then report a
false timeout. CLI command paths also take the lock. The boot/session identity
comes from `kern.bootsessionuuid`, never the microsecond field of
`kern.boottime`: a clock adjustment changes that field and would make the agent
reapply charge and reset policies as if the driver had reloaded. Performance
resets to Standard after a new boot or a drop below 30% on battery; the retired
preference is not restored on reconnect.
Fn commands and status are normalized for the known firmware's inverted mapping.
Its stale Fn mirror is kept in diagnostics separately from accepted mode state.

Files live in `~/Library/Application Support/AsusControl`; the launch entry is
`~/Library/LaunchAgents/com.samuelnotfound.AsusControl.Agent.plist`.

The battery charge limit is a current 60%, 80% or 100% control. It writes ASUS
WMI `0x00120057` (`EC0.SRSC`) and is persisted as `ChargeLimit`; the login
helper reapplies a 60% or 80% selection once per driver session. A 100% choice
is sent when explicitly selected (or to clear an older limit) and does not keep
the helper alive by itself. The displayed stop point is calibrated from the
live pack instead of a hardcoded margin: `AsusChargeLimitFirmwareTarget` derives
the EC threshold from the IOPS percentage and the ACPI capacities, so a 60% or
80% selection shows 59%/79% like the Windows app. The DSDT exposes capability
flags but no numeric limit readback, so the driver publishes
`ChargeLimitRequested` as an acknowledgement cache only. There is no 24-hour
full-charge timer. Legacy `BatteryManaged`, `BatteryCare` and `FullChargeUntil`
keys are dropped; an old `BatteryCare=true` selection migrates once to 80%.

Current clients use device commands 12/13/14 for 60/80/100 and require driver
feature revision 6. Calibrated requests require revision 8. Commands 1/2
remain as legacy 80/100 endpoints for older clients.

CPU package limits are managed by default (`CPUManaged` is YES, with
`CPUSustainedWatts` 45 W and `CPUPeakWatts` 55 W). The pane writes both through
`AsusControlSetCPUPower`, which submits `CPUSustainedWatts` and `CPUPeakWatts`
as two administrator requests and waits for the driver's shared completion IDs.
The driver updates Intel RAPL `MSR_PKG_POWER_LIMIT` (`0x610`) as one
read-modify-write, using the exponent from `MSR_RAPL_POWER_UNIT` (`0x606`),
keeping both time windows and clamp bits, enabling PL1/PL2 and refusing to write
when a package lock bit is set. Both limits are clamped to 15–157 W and the
turbo power is raised to at least the base power. Package temperature is read from
`MSR_IA32_PACKAGE_THERM_STATUS` (`0x1B1`), falling back to `0x19C`; the DPTF
`NPCC` package and the EC `_TZ.THRM` sensor are not suitable substitutes. The
driver only reads the registers at load and publishes them; it writes only on an
explicit pane/CLI request and re-applies a requested pair after wake. A locked
or unavailable interface is reported as unavailable rather than forced. This
control requires feature revision 7, and the CLI exposes it as
`asusctl cpu <base-watts> <turbo-watts>`.

Architecture references: [YogaSMC](https://github.com/zhen-zen/YogaSMC) and
[G-Helper](https://github.com/seerge/g-helper). Preserve the independent ASUS
implementation and the licenses of any code actually reused.
