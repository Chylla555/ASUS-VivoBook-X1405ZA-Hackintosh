# ASUS Control

ASUS laptop controls, right in **macOS System Settings**.

Choose a cooling profile, check fan speed, switch function-key behavior and
manage your battery charging, touchpad and keyboard backlight from one native
preference pane.

![ASUS Control](Assets/ASUS-Control.png)

## Features

| Control | What it does |
| --- | --- |
| **Performance · Standard · Whisper** | Choose how firmware balances cooling and fan noise. |
| **Full Speed** | Override the selected profile on AC power with more than 40% battery. |
| **Live fan speed** | View the current RPM. |
| **Battery charge limit** | Limit charging to 60%, 80% or 100% to help preserve battery health. |
| **CPU power limits** | Set the sustained (PL1) and peak (PL2) package watt limits and read the package temperature. |
| **Touchpad** | Enable or disable it, with a shortcut reminder to turn it back on. |
| **Function keys** | Choose printed hotkeys or F1–F12 as the primary action. |
| **Mic mute key** | F9 mutes or unmutes the default audio input and drives the microphone LED. |
| **Camera key** | F10 drives the camera indicator LED; this firmware has no camera power control. |
| **Keyboard backlight** | Turn the light off after inactivity and restore it when you return. |

Performance requires **AC power and more than 40% battery**. It returns to
Standard after a restart, unplugging, or a drop below 40%. Select Performance
again when needed. Firmware regulates fan speed within each profile.

The charge limit is applied through the firmware's ASUS WMI/EC interface. The
firmware acknowledges the request but does not report the active limit; the
saved selection is reapplied after login when a limit below 100% is selected.

CPU power limits are written directly to the Intel RAPL package register. They
stay opt-in, are clamped to 5–55 W with the peak at or above the sustained
value, and are re-applied after wake. The driver declines the control when the
firmware has locked the package limits.

F9 and F10 work while the top row is in printed-hotkey mode. A small login
helper follows the microphone key and mutes the default audio input to match
the indicator. F10 only controls the camera indicator: this firmware has no
ACPI camera-power device, so disabling the camera remains a separate action.

## Compatibility

- **ASUS Vivobook X1405ZA / A1405ZA** with the verified `ATKD`, `ALS0` and
  `EC0._Q0A`–`_QC1` DSDT methods.
- macOS Tahoe with the extended **AsusSMC**, **Lilu** and **VirtualSMC**.
- The verified DSDT already exposes the firmware interfaces; no extra SSDT is
  required for the pane or driver.
- Touchpad control needs a supported **VoodooI2C** touchpad driver. Keyboard
  backlight uses the native ASUS WMI device `0x00050021`.

## Build and install

Install Apple's Command Line Tools, then run from this directory:

```sh
bash build.sh
bash install.sh
```

`install.sh` installs the pane for the current user and starts the per-user
login helpers immediately, so their saved settings are applied at every login
without opening System Settings. Use `bash install.sh --system` to install in
`/Library/PreferencePanes` for all users; the helpers are configured for the
user who runs the script. You can also open the pane directly with
`open "build/ASUS Control.prefPane"`.

Open **System Settings → ASUS Control**. When you save a setting that needs to
stay active, the pane sets up its login helper. You can close System Settings;
the helper continues handling fan policies, a 60% or 80% charge limit, CPU power
limits and the keyboard-light timeout.

Existing custom API 2 AsusSMC drivers remain compatible for fan, Fn, touchpad
and keyboard controls; the three-level charge limit requires driver feature
revision 6, and the CPU power-limit controls require revision 7.

Need the extended driver? Run `bash build-driver.sh`; the output is
`build/AsusSMC.kext`. The patch targets the X1405ZA / A1405ZA wiring and keeps
the upstream `com.hieplpvip.AsusSMC` identifier. Replace the existing AsusSMC
bundle in your test EFI, keeping Lilu and VirtualSMC before it. No custom fan or
settings boot arguments are needed. Building the pane does not change your EFI.

## Remove

Run the uninstaller, then quit System Settings if the pane is still visible.

```sh
bash uninstall.sh
```

It unloads the login agent, deletes its LaunchAgent job and the pane from
`/Library/PreferencePanes` or `~/Library/PreferencePanes`, and removes
`~/Library/Application Support/AsusControl`. Use `--keep-settings` to retain
`settings.json`, or `--dry-run` to preview. `AsusSMC.kext` in EFI is never
modified.


## Versioning

[VERSION](VERSION) is the release version for the **pane, CLI and login helper**.
AsusSMC keeps its upstream version; [Driver/Upstream.json](Driver/Upstream.json)
pins the driver source and interface revision. The app and driver numbers do
not need to match.

[Developer guide](DEVELOPMENT.md) · [AsusSMC](https://github.com/hieplpvip/AsusSMC)

## Credits 

[samuelnotfound](https://github.com/samuelnotfound/Asus-X1605VA-Hackintosh-Tahoe/tree/main/Projects/ASUS/AsusControl)

[License](LICENSE)
