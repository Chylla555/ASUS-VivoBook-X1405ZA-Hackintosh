# Extras

## DisplayOverrides

`Make.py` Is used to create files such as DisplayProductID-1441, which contain screen resolution/HiDPI and ppmm.
`Install.sh` Install Display Overrides into the APFS system volume.
`Uninstall.sh` Remove Display Overrides from the APFS system volume.
`PruneSnapshots.sh` Delete old com.apple.bless. APFS snapshots.

## Sleep

`10-pmset-s3.sh` Keep system sleep, remove the hibernate/standby paths we have no reason to trust. `sudo zsh sleep/10-pmset-s3.sh`
`10-pmset-safe.sh` No system sleep at all: lid close and idle only turn the display off. `sudo zsh sleep/10-pmset-safe.sh`
`90-pmset-revert.sh` Restores the macOS laptop defaults that were in place before 10-pmset-safe.sh (sleep on, hibernatemode 3, standby). `sudo zsh /sleep/90-pmset-revert.sh`

## Collecting logs
`Voodoo.command` collecting logs from VoodooI2C.kext
`WhateverXe.command` collecting logs from WhateverXe.kext
