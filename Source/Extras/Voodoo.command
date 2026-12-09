#!/bin/bash

echo "========== VOODOO =========="
sudo dmesg | grep -Ei Voodoo | tee ~/Desktop/Voodoo.txt

echo ""
echo "========== IOREG DUMP =========="

{
    echo "========== I2C0 - IOPCIDevice =========="
    ioreg -l -w 0 -n I2C0 -r -c IOPCIDevice

    echo ""
    echo "========== I2C1 - IOPCIDevice =========="
    ioreg -l -w 0 -n I2C1 -r -c IOPCIDevice

    echo ""
    echo "========== ETPD - IOACPIPlatformDevice =========="
    ioreg -l -w 0 -n ETPD -r -c IOACPIPlatformDevice

} | tee ~/Desktop/IOReg.txt