# ASUS Control

ASUS laptop controls, right in **macOS System Settings**.

Choose a cooling profile, check fan speed, tune CPU power limits, switch
function-key behavior and manage your battery charging, touchpad and keyboard
backlight from one native preference pane.

![ASUS Control](Assets/ASUS-Control.png)

## Features

| Control | What it does |
| --- | --- |
| **Standard · Whisper · Performance** | Choose how firmware balances cooling and fan noise. |
| **Full Speed** | Override the selected profile on AC power or on battery at 30% or more. |
| **Live fan speed** | View the current RPM. |
| **Battery charge limit** | F12 Limit charging to 60%, 80% or 100% to help preserve battery health. |
| **CPU power limits** | Set Processor Base Power (PL1) and Maximum Turbo Power (PL2) package limits and read the package temperature. |
| **Touchpad** | F7 Enable or disable it, with a shortcut reminder to turn it back on. |
| **Function keys** | Choose printed hotkeys or F1–F12 as the primary action. |
| **Mic mute key** | F9 mutes or unmutes the default audio input and drives the microphone LED. |
| **Camera key** | F10 drives the camera indicator LED; this firmware has no camera power control. |
| **Keyboard backlight** | Turn the light off after inactivity (never, on battery, or on any power source) and restore it when you return. |

**Full Speed and Performance are available on AC power at any charge level and
on battery at 30% or more.** Performance returns to Standard after a restart or
when the battery drops below 30% while unplugged. Firmware regulates fan speed
within each profile.

The charge limit is applied through the firmware's ASUS WMI/EC interface. The
firmware acknowledges the request but does not report the active limit; the
saved selection is reapplied after login when a limit below 100% is selected.
The driver calibrates the EC threshold from the pack's live displayed
percentage, so a 60% or 80% selection stops at 59%/79% like the Windows app
instead of several points above the selection.

CPU power limits are managed from the first install: 45 W Processor Base Power
and 55 W Maximum Turbo Power by default. Both can be set from 15 to 157 W;
values are written directly to the Intel RAPL package register, the turbo power
is kept at or above the base power, and the pair is re-applied after wake. The
driver declines the control when the firmware has locked the package limits, 
Intel (core-i3) 15W-55W, (core-i5,i7,i9) 45W-95W or 55W-157W.

F9 and F10 work while the top row is in printed-hotkey mode. A small login
helper follows the microphone key and mutes the default audio input to match
the indicator. F10 only controls the camera indicator: this firmware has no
ACPI camera-power device, so disabling the camera remains a separate action.

## Compatibility

- **ASUS Vivobook X1405ZA / A1405ZA** with the verified `ATKD`, `ALS0` and
  `EC0._Q0A`–`_QC1` DSDT methods.
- macOS Tahoe with the extended **AsusSMC**, **Lilu** and **VirtualSMC**. The
  pane targets macOS 13 or later.
- The verified DSDT already exposes the firmware interfaces; no extra SSDT is
  required for the pane or driver.
- Touchpad control needs a supported **VoodooI2C** touchpad driver. Keyboard
  backlight uses the native ASUS WMI device `0x00050021`.

## Build and install

Install Apple's Command Line Tools (full Xcode is not required), then run from
this directory:

```sh
bash build.sh
bash install.sh
```

`build.sh` produces `build/ASUS Control.prefPane` and only writes inside
`build/`. `install.sh` installs that pane for the current user and starts its
per-user login helpers immediately, so saved settings are applied at every login
without opening System Settings. Use `bash install.sh --system` to install in
`/Library/PreferencePanes` for all users; administrator rights are requested and
the helpers still belong to the user who runs the script. Run
`bash install.sh --help` for the options. You can also open the built pane
directly with `open "build/ASUS Control.prefPane"`.

Open **System Settings → ASUS Control**. When you save a setting that needs to
stay active, the pane sets up its login helper. You can close System Settings;
the helper continues handling fan policies, a 60% or 80% charge limit, CPU power
limits and the keyboard-light timeout.

Existing custom API 2 AsusSMC drivers remain compatible for fan, Fn, touchpad
and keyboard controls; the three-level charge limit requires driver feature
revision 6, the CPU power-limit controls require revision 7, and the calibrated
59%/79% charge stop requires revision 8.

Need the extended driver? Run:

```sh
bash build-driver.sh
```

The script clones the upstream commit pinned in `Driver/Upstream.json` into
`build/` (network access and Git, both included with the Command Line Tools),
applies `Driver/AsusSMC-device-settings.patch`, and writes
`build/AsusSMC.kext`. The patch targets the X1405ZA / A1405ZA wiring and keeps
the upstream `com.hieplpvip.AsusSMC` identifier. Replace the existing AsusSMC
bundle in your test EFI, keeping Lilu and VirtualSMC before it. No custom fan or
settings boot arguments are needed. Building the pane or the driver does not
install anything or change your EFI.

## Remove

Run the uninstaller, then quit System Settings if the pane is still visible.

```sh
bash uninstall.sh
```

It unloads and deletes both per-user LaunchAgents (the settings agent and the
media-key helper), stops any running helpers, removes the pane from
`/Library/PreferencePanes` or `~/Library/PreferencePanes`, and removes
`~/Library/Application Support/AsusControl`. Use `--keep-settings` to retain
`settings.json` (the agent state files are still deleted), `--dry-run` to
preview, or `--yes` to skip the confirmation prompt. `AsusSMC.kext` in EFI is
never modified.

## Versioning

[VERSION](VERSION) is the release version for the **pane, CLI and login helper**.
AsusSMC keeps its upstream version; [Driver/Upstream.json](Driver/Upstream.json)
pins the driver source and interface revision. The app and driver numbers do
not need to match.

[Developer guide](DEVELOPMENT.md) · [AsusSMC](https://github.com/hieplpvip/AsusSMC)

[License](LICENSE) · [Credits](CREDITS.md)
