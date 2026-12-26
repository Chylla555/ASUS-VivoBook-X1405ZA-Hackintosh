<div align="center">

# ASUS VivoBook X1405ZA Hackintosh
**X1405ZA / A1405ZA · Intel Core i3-1215U · Alder Lake**

Bring macOS to ASUS VivoBook

An OpenCore EFI and macOS compatibility project built for the ASUS VivoBook.

![macOS](https://img.shields.io/badge/macOS-Tahoe%2026-000000?logo=apple&logoColor=white)
![Architecture](https://img.shields.io/badge/architecture-x86__64-lightgrey)
![OpenCore](https://img.shields.io/badge/OpenCore-1.0.9-4B8BBE)
![SMBIOS](https://img.shields.io/badge/SMBIOS-MacBookPro16%2C2-555555)
![Status](https://img.shields.io/badge/status-working-success)

</div>

---

<div align="center">
  <img src="./Image/Laptop.png" width="88%" alt="ASUS VivoBook running macOS">
</div>

## Specifications

| Item | Configuration |
|:--|:--|
| Laptop | ASUS Vivobook X1405ZA / A1405ZA |
| Processor | Intel Core i3-1215U (12th Gen Alder Lake) |
| iGPU | Intel UHD Graphics (`8086:46B3`) |
| RAM | 16 GB LPDDR4 |
| Storage | NVMe INTEL SSDPEKNU512GZ 512GB |
| Display | N140JCA-ELK 1920×1200 |
| Wi-Fi / Bluetooth | Intel Wi-Fi 6 AX201 |
| Audio Codec | Realtek ALC256 (`alcid=15`) |
| Input | ELAN I2C Touchpad (`ASUE1304` `04F3:3201`) & PS/2 Keyboard (`ATK3001`) & Fingerprint (`ELAN7001`) |
| Bootloader | OpenCore 1.0.9 |
| SMBIOS | MacBookPro16,2 |

### Working

| Component | Status | Details |
|:--|:--:|:--|
| Graphics QE/CI & Metal 2 Acceleration | ✅ | [WhateverXe 0.9.0](https://github.com/Chylla555/ASUS-VivoBook-X1405ZA-Hackintosh/blob/main/Source/WhateverXe-0.9.0-Patch.zip) + [WhateverXe-Graphics 0.4.6](https://github.com/b00t0x/WhateverXe-Graphics/releases/download/v0.4.6/WhateverXe-Graphics-0.4.6.pkg)) |
| Brightness Control | ✅ | Improve for smoother screen brightness control via the F4 and F5 keys, as well as the brightness slider. |
| Sleep / Wake | ✅ | Test with 12-hour Sleep/Wake and open/close display panel |
| CPU Power Management | ✅ | Hybrid topology support |
| CPU Power & Fan Speed | ✅ | AsusSMC + ASUS Control |
| Internal Speakers & 3.5 mm Jack | ✅ |Realtek ALC256, AppleALC + SimpleHDA `alcid=15` |
| Internal Mic | ✅ | F9 for silent function (mute) with LED indicator |
| Wi-Fi, Bluetooth & AirDrop | ✅ | ForbiddenItlwm + IntelBluetoothFirmware |
| HDMI Output | ✅ | Working Test & Auto-reconnect after Sleep/Wake |
| I2C Touchpad (Multi-Gesture) | ✅ | [VoodooI2C 2.9.1](https://github.com/Chylla555/ASUS-VivoBook-X1405ZA-Hackintosh/blob/main/Source/VoodooI2C.zip), APIC `0x28 < 0x2F` & GPIO `0x142`, Sleep/Wake |
| Battery Indicator & Charge Limit | ✅ | F12, 60% / 80% / 100% via AsusSMC + ASUS Control |
| Keyboard Backlight & Fn Keys | ✅ | Fn+Esc (lock), F1–F12 via AsusSMC + ASUS Control |
| Camera | ✅ | UVC WebCam |
| USB Ports | ✅ | Intel USB Maphed |
| Fingerprint Sensor | ✅ | FPRT `ELAN7001` sensor `eFSA80SC` [NativeTouchID](https://github.com/Chylla555/NativeTouchID) SPI0 |

## BIOS Settings

| Name | Action |
|:--|:--|
| Secure Boot Control | Disabled |
| Enable VMD controller | Disabled |

## OPENCORE

| macOS | EFI |
|:--|:--|
| Tahoe 26 | [EFI-Tahoe.zip](https://github.com/Chylla555/ASUS-VivoBook-X1405ZA-Hackintosh/releases/download/3.0/EFI-Tahoe.zip) |

## Pre-Install

[Pre-Install.zip](https://github.com/Chylla555/ASUS-VivoBook-X1405ZA-Hackintosh/releases/download/3.0/Pre-Install.zip) extract EFI, then place it on the Flash Drive in the EFI Volume & add on the Flash Drive [AutoPkg-Assets.pkg](https://github.com/b00t0x/WhateverXe-Graphics/releases/download/v0.4.6/AutoPkg-Assets.pkg) like Install macOS Tahoe/Library/Packages/AutoPkg-Assets.pkg [Complete guide](https://github.com/b00t0x/WhateverXe-Graphics#automatic-installation-before-setup-assistant)

## Documentation

| Guide | Description | Link |
|:--|:--|:--|
| ASUS Control | Fan profile, battery charge limit, CPU power limits, touchpad, Fn keys, keyboard backlight | [Open guide ↗](https://github.com/Chylla555/ASUS-VivoBook-X1405ZA-Hackintosh/blob/main/Source/AsusControl/README.md) |
| BIOS IFR | Firmware versions `X1405ZAAS.305`–`X1405ZAAS.316` and CFG-unlock steps (Optional) | [Open guide ↗](https://github.com/Chylla555/ASUS-VivoBook-X1405ZA-Hackintosh/blob/main/Source/BIOS%20IFR/README.md) |
| SMBIOS | For both Hackintosh and official Apple-supported setups, please obtain macOS installation resources through legitimate channels | [Open guide ↗](https://github.com/corpnewt/gensmbios) |

<div align="center">

**MADE FOR ASUS VIVOBOOK · POWERED BY OPENCORE**

</div>

[Credits](CREDITS.md)
