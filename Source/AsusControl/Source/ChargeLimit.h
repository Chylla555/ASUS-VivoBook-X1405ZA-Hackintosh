// Copyright (c) 2026 samuelnotfound. MIT License.
#pragma once
#include <stdbool.h>
#include <stdint.h>

// A calibrated charge request carries both the logical selection (60/80/100)
// and the EC threshold measured for this pack in one device command. Commands
// 1..14 keep their legacy meaning; bit 31 marks the calibrated form so older
// drivers reject it and older clients stay byte-for-byte compatible.
static inline uint32_t AsusChargeLimitDeviceCommand(uint32_t limit, uint32_t firmware) {
    return 0x80000000u | ((limit & 0xffu) << 8) | (firmware & 0xffu);
}

// Accepts only the explicit 60/80/100 selections with a threshold that cannot
// exceed the selection. A 100% selection may carry 100 only.
static inline bool AsusChargeLimitDecodeDeviceCommand(uint32_t command, uint32_t *limit, uint32_t *firmware) {
    if (!(command & 0x80000000u) || (command & 0x7fff0000u)) return false;
    const uint32_t logical = (command >> 8) & 0xffu;
    const uint32_t threshold = command & 0xffu;
    if ((logical != 60 && logical != 80 && logical != 100) ||
        threshold < 1 || threshold > logical) return false;
    if (limit) *limit = logical;
    if (firmware) *firmware = threshold;
    return true;
}
