# BIOS IFR

## ⚠️ Attention

Proceed at your own risk, as it may damage your laptop.

## ASUS Firmware Version

X1405ZAAS.305 - X1405ZAAS.316

## Opencore

| EFI/OC/config.plist | Action |
|:--|:--|
| Kernel -> Quirks -> AppleCpuPmCfgLock | False |
| Kernel -> Quirks -> AppleXcpmCfgLock | False |
| Misc -> Tools -> ControlMsrE2.efi | Enabled |
| Misc -> Tools -> modGRUBShell.efi | Enabled |

## Turning off CFG-Lock manually on Shell

`setup_var_cv CpuSetup 0x43 0x01 0x00`

## Complete guide

[OpenCore Post-Install](https://dortania.github.io/OpenCore-Post-Install/misc/msr-lock.html#turning-off-cfg-lock-manually)
