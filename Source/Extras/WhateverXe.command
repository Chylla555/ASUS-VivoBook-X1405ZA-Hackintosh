#!/bin/bash

sudo dmesg | grep -Ei IGFB > ~/Desktop/IGFB.txt

sudo dmesg | grep -Ei IGPU > ~/Desktop/IGPU.txt

sudo dmesg | grep -Ei igfx > ~/Desktop/WhateverXe.txt

ioreg -l -w0 -n Root -r -c IORegistryEntry -d 1 > ~/Desktop/IOReg_Root.txt

ioreg -l -w0 -n IGPU -r -c IOPCIDevice > ~/Desktop/IOReg_IGPU.txt

ioreg -l -w0 -n PNLF -r -c IOACPIPlatformDevice > ~/Desktop/IOReg_PNLF.txt
