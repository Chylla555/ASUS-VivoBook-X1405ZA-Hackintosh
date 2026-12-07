#!/usr/bin/env python3
"""
Create the override plist for one of the two displays.

dae   internal N140JCA-ELK panel, 1920x1200, 300x190 mm
4194  external HDMI TV, vendor 0x4194, product 0

Two questions, one file. Nothing else.

    ./Make.py                      ask Internal or External, then build
    ./Make.py --vendor dae         build the internal panel directly
    ./Make.py --vendor 4194        build the external HDMI display directly
    ./Make.py --install            build, then copy to /Library (needs sudo)
"""

import argparse
import os
import plistlib
import shutil
import struct
import subprocess
import sys

HERE = os.path.dirname(os.path.abspath(__file__))

VENDOR_ID = 3502
PRODUCT_ID = 5185
NAME = "N140JCA-ELK"
NATIVE_W, NATIVE_H = 1920, 1200
PPMM_X = NATIVE_W / 300.0          # 6.4
OUT = os.path.join(HERE, "DisplayVendorID-dae", "DisplayProductID-1441")
LIVE = ("/Library/Displays/Contents/Resources/Overrides/"
        "DisplayVendorID-dae/DisplayProductID-1441")

HDMI_VENDOR_ID = 0x4194            # 16788
HDMI_PRODUCT_ID = 0
HDMI_NAME = "POLYTRON TV"
HDMI_PPMM = 10.39
HDMI_OUT = os.path.join(HERE, "DisplayVendorID-4194", "DisplayProductID-0")
HDMI_LIVE = ("/Library/Displays/Contents/Resources/Overrides/"
             "DisplayVendorID-4194/DisplayProductID-0")

HIDPI = 0x00200000
SOLID = 0x00a00000


def render(w, h):
    """9 bytes: full-size render, no scaling."""
    return struct.pack(">IIB", w, h, 0)


def scaled(w, h):
    """12 bytes: standard scaled mode."""
    return struct.pack(">III", w, h, 1)


def render8(w, h):
    """8 bytes: full-size render without the trailing flags byte (4194)."""
    return struct.pack(">II", w, h)


def hidpi(w, h, mode=HIDPI, flags=1):
    """16 bytes: HiDPI, renders at 2x (w, h). flags 9 is used by the originals."""
    return struct.pack(">IIII", w, h, flags, mode)


LADDER = [(960, 600), (960, 540), (896, 560), (864, 540), (840, 525),
          (800, 500), (768, 480), (720, 450), (672, 420), (640, 400),
          (600, 375), (576, 360), (512, 320), (480, 300)]

STANDARD = [(1920, 1200), (1920, 1080), (1680, 1050), (1600, 1000),
            (1440, 900), (1280, 800), (1152, 720), (1024, 640), (960, 600),
            (960, 540), (800, 500), (1280, 720), (1024, 768), (800, 600),
            (640, 480)]


def set_native():
    """Every render fits the panel. Largest HiDPI renders exactly at native."""
    entries = [render(NATIVE_W, NATIVE_H)]
    entries += [scaled(w, h) for w, h in STANDARD
                if w <= NATIVE_W and h <= NATIVE_H]
    entries += [hidpi(w * 2, h * 2) for w, h in LADDER
                if w * 2 <= NATIVE_W and h * 2 <= NATIVE_H]
    return entries


def set_overshoot():
    entries = [
        render(3360, 2100), render(2880, 1800),
        hidpi(2560, 1600), hidpi(1920, 1200),
        scaled(1920, 1200), scaled(1680, 1050), scaled(1600, 1000),
        scaled(1440, 900), scaled(1366, 768), scaled(1280, 800),
        scaled(1280, 720), scaled(1152, 720), scaled(1024, 768),
        scaled(960, 600), scaled(960, 540), scaled(800, 600),
        scaled(800, 500), scaled(640, 480),
        hidpi(3360, 2100, SOLID), hidpi(3072, 1920, SOLID),
        hidpi(2880, 1800, SOLID), hidpi(2560, 1600, SOLID),
        hidpi(2304, 1440, SOLID), hidpi(2048, 1280, SOLID),
        hidpi(1920, 1200, SOLID), hidpi(1920, 1080, SOLID),
        hidpi(1600, 1000, SOLID), hidpi(1280, 800, SOLID),
    ]
    return entries


SETS = [
    ("native", set_native, "1920x1200 panel"),
    ("overshoot", set_overshoot, "renders above native panel size"),
]

PPMMS = [
    ("real", 6.4, "Native panel density; HiDPI disabled"),
    ("gate-off", 7.6, "Maximum density with HiDPI disabled"),
    ("gate-on", 7.7, "Minimum density with HiDPI enabled"),
    ("standard", 10.07, "Common HiDPI density"),
]

# --------------------------------------------------------------- HDMI 4194 --
# The EDID patch and dspc values already used by DisplayVendorID-4194.
HDMI_EDID_PATCH = [{
    "offset": 90,
    "data": bytes.fromhex(
        "00000010000000000000000000000000"
        "00000000001000000000000000000000"
        "00000000"),
}]
HDMI_DSPC = [
    bytes.fromhex("d5910050c08038700820980859d71000001a"),
    bytes.fromhex("e7910050c080c2710820980859d71000001a"),
    bytes.fromhex("dc910050c08024720820980859d71000001a"),
    bytes.fromhex("e4910050c08027720820980859d71000001a"),
]


def hdmi_tv(native_w, native_h):
    """A TV panel with a full ladder: scaled modes plus HiDPI/solid variants."""
    entries = [render8(native_w, native_h)]
    standard = [(1920, 1200), (1920, 1080), (1680, 1050), (1600, 1000),
                (1600, 900), (1440, 900), (1366, 768), (1280, 800),
                (1280, 720), (1152, 720), (1152, 648), (1024, 768),
                (1024, 640), (960, 600), (960, 540), (800, 600),
                (800, 500), (640, 480), (640, 400), (512, 320)]
    entries += [scaled(w, h) for w, h in standard
                if w <= native_w and h <= native_h]
    ladder = [(1920, 1080), (1600, 900), (1440, 810), (1280, 720),
              (1152, 648), (1024, 576), (960, 540), (800, 450),
              (640, 360), (512, 288)]
    entries += [hidpi(w * 2, h * 2) for w, h in ladder
                if w * 2 <= native_w and h * 2 <= native_h]
    if (native_w, native_h) not in [(w * 2, h * 2) for w, h in ladder]:
        entries.append(hidpi(native_w, native_h))
    solid = [(2560, 1600), (2560, 1440), (2304, 1440), (2048, 1280),
             (1920, 1200), (1920, 1080), (1600, 1000), (1280, 800),
             (1280, 720), (1024, 768)]
    entries += [hidpi(w, h, SOLID, 9) for w, h in solid
                if w <= native_w and h <= native_h]
    return entries


def hdmi_tv1080():
    return hdmi_tv(1920, 1080)


def hdmi_tv2k():
    return hdmi_tv(2560, 1440)


def hdmi_tv4k():
    return hdmi_tv(3840, 2160)


HDMI_SETS = [
    ("tv1080", hdmi_tv1080, "1920x1080 panel"),
    ("tv2k", hdmi_tv2k, "2560x1440 panel"),
    ("tv4k", hdmi_tv4k, "3840x2160 panel"),
]

HDMI_PPMMS = [
    ("keep", HDMI_PPMM, "Current measured value"),
    ("standard", 10.07, "Common HiDPI density"),
    ("dense", 12.0, "Smaller UI; HiDPI enabled more often"),
    ("loose", 8.0, "Larger UI; HiDPI disabled sooner"),
]

DISPLAYS = [
    ("internal", "dae", "built-in panel"),
    ("external", "4194", "HDMI"),
]


def fmt_num(value):
    """6.4 -> 6.4, 10.0699301 -> 10.07, 7.0 -> 7"""
    text = "%.2f" % value
    return text.rstrip("0").rstrip(".")


def ask(title, items):
    print("\n%s" % title)
    for index, (name, value, note) in enumerate(items, 1):
        if isinstance(value, (int, float)):
            shown = "%-10s" % fmt_num(value)
        else:
            shown = ""
        print("  %d. %-10s %s %s" % (index, name, shown, note))
    while True:
        try:
            choice = int(input("number: ").strip())
        except (ValueError, EOFError):
            print("  enter one of the numbers")
            continue
        if 1 <= choice <= len(items):
            return items[choice - 1]
        print("  enter one of the numbers")


def build(ppmm, entries):
    plist = {
        "DisplayVendorID": VENDOR_ID,
        "DisplayProductID": PRODUCT_ID,
        "DisplayProductName": NAME,
        "DisplayBacklight": 500,
        "DisplayLeakage": 0.333,
        "DisplayLowestLevel": 1,
        "DisplayLowestMeasured": 0.4323,
        "DisplayDarkReflection": 1.1,
        "DisplayBrightReflection": 505,
        "IOGFlags": 4,
        "target-default-ppmm": ppmm,
        "scale-resolutions": entries,
    }
    return plist


def build_hdmi(ppmm, entries):
    return {
        "DisplayVendorID": HDMI_VENDOR_ID,
        "DisplayProductID": HDMI_PRODUCT_ID,
        "DisplayProductName": HDMI_NAME,
        "DisplayLeakage": 0.419,
        "DisplayLowestLevel": 2,
        "DisplayLowestMeasured": 0.4323,
        "DisplayBacklight": 500,
        "DisplayDarkReflection": 1.1,
        "DisplayBrightReflection": 505,
        "edid-patches": HDMI_EDID_PATCH,
        "dspc": HDMI_DSPC,
        "IOGFlags": 4,
        "target-default-ppmm": ppmm,
        "display-rotation-policy": b"\x00\x00\x00\x00\x00\x00\x00\x01",
        "display-refresh-rate-policy": b"\x00\x00\x00\x00\x00\x00\x00\x01",
        "scale-resolutions": entries,
    }


def install_file(out, live):
    if os.geteuid() != 0:
        print("installation needs sudo:\n  sudo ./Make.py --install")
        return 1
    os.makedirs(os.path.dirname(live), exist_ok=True)
    shutil.copyfile(out, live)
    subprocess.run(["chmod", "644", live], check=False)
    subprocess.run(["chown", "root:wheel", live], check=False)
    print("installed %s" % live)
    print("Restart to apply.")
    return 0


def report(out, name, vendor, product, ppmm, entries):
    biggest = max(struct.unpack(">II", e[:8]) for e in entries)
    hidpi_count = sum(1 for e in entries if len(e) == 16)
    print("\nwritten  %s" % os.path.relpath(out, HERE))
    print("name     %s" % name)
    print("vendor   0x%04x (%d)" % (vendor, vendor))
    print("product  0x%04x (%d)" % (product, product))
    print("ppmm     %s" % fmt_num(ppmm))
    print("entries  %d  (%d HiDPI)" % (len(entries), hidpi_count))
    print("largest  %dx%d" % biggest)


def run_dae(args, ap):
    names = [s[0] for s in SETS]
    if args.set and args.set not in names:
        ap.error("--set for dae must be one of: %s" % ", ".join(names))
    chosen_set = next(s for s in SETS if s[0] == args.set) if args.set \
        else ask("resolutions", SETS)
    ppmm = args.ppmm if args.ppmm is not None else ask("ppmm", PPMMS)[1]

    entries = chosen_set[1]()
    plist = build(ppmm, entries)
    out = args.out or OUT
    with open(out, "wb") as fh:
        plistlib.dump(plist, fh, sort_keys=False)

    report(out, NAME, VENDOR_ID, PRODUCT_ID, ppmm, entries)
    if biggest_overshoot(entries):
        print("note     some modes exceed the native panel size")
    return install_file(out, LIVE) if args.install else 0


def run_hdmi(args, ap):
    names = [s[0] for s in HDMI_SETS]
    if args.set and args.set not in names:
        ap.error("--set for 4194 must be one of: %s" % ", ".join(names))
    chosen_set = next(s for s in HDMI_SETS if s[0] == args.set) if args.set \
        else ask("resolutions", HDMI_SETS)
    ppmm = args.ppmm if args.ppmm is not None else ask("ppmm", HDMI_PPMMS)[1]

    entries = chosen_set[1]()
    plist = build_hdmi(ppmm, entries)
    out = args.out or HDMI_OUT
    with open(out, "wb") as fh:
        plistlib.dump(plist, fh, sort_keys=False)

    report(out, HDMI_NAME, HDMI_VENDOR_ID, HDMI_PRODUCT_ID, ppmm, entries)
    if args.install:
        return install_file(out, HDMI_LIVE)
    print("\nnext:  sudo ./Install.sh --library   (or --system)")
    return 0


def biggest_overshoot(entries):
    biggest = max(struct.unpack(">II", e[:8]) for e in entries)
    return biggest[0] > NATIVE_W or biggest[1] > NATIVE_H


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--install", action="store_true")
    ap.add_argument("--vendor", choices=["dae", "4194"],
                    help="dae = internal panel, 4194 = external HDMI")
    ap.add_argument("--set")
    ap.add_argument("--ppmm", type=float)
    ap.add_argument("--out")
    args = ap.parse_args()

    vendor = args.vendor
    if vendor is None:
        vendor = ask("display", DISPLAYS)[1]

    if vendor == "4194":
        return run_hdmi(args, ap)
    return run_dae(args, ap)


if __name__ == "__main__":
    sys.exit(main())
