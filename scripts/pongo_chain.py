#!/usr/bin/env python3
"""Drive the PongoOS USB shell directly via pyusb, mirroring palera1n pongo_helper.

Waits for a stable, writable 05ac:4141 device node before opening so the
node permissions have settled (avoids the 0755/0644 race on re-enumeration:
PongoOS re-enumerates by itself ~17 s and ~37 s after first appearing).

Sequence:
  flush, fuse lock, [sep auto], upload kpf + kpf-cmd, [patch-cmd],
  [upload kpf2 + kpf2-cmd], [flags-cmd FLAGS], [upload ramdisk + ramdisk-cmd],
  [upload overlay + overlay-cmd], [patch2-cmd], [xargs BOOTARGS], [xfb], boot-cmd

Verified working invocation (iPad 7, 17.4 tethered, see README):
  pongo_chain.py --skip-sep-auto \
    --kpf artifacts/kpf_tethered.bin --kpf-cmd modload --patch-cmd kpf-tethered \
    --kpf2 artifacts/palera1n_kpf.bin --kpf2-cmd modload \
    --flags-cmd palera1n_flags --flags 0x40200002 \
    --ramdisk artifacts/palera1n_ramdisk.dmg --ramdisk-cmd ramdisk \
    --overlay artifacts/palera1n_binpack.dmg --overlay-cmd overlay \
    --patch2-cmd kpf --bootargs "" --no-xfb --boot-cmd bootux --stable 15

Normal use is through run_pongo_boot.sh, which builds exactly that command.
"""
import argparse
import glob
import os
import stat
import struct
import sys
import time

import usb.core
import usb.util

VID = 0x05AC
PID = 0x4141
CHUNK = 0x100000

ART = os.environ.get(
    "PONGO_ART_DIR",
    os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "artifacts"),
)


def log(msg, fh=None):
    line = "%s %s" % (time.strftime("%H:%M:%S"), msg)
    print(line, flush=True)
    if fh is not None:
        fh.write(line + "\n")
        fh.flush()


def find_pongo_sysfs():
    for d in sorted(glob.glob("/sys/bus/usb/devices/*")):
        try:
            if open(d + "/idVendor").read().strip().lower() != "05ac":
                continue
            if open(d + "/idProduct").read().strip().lower() != "4141":
                continue
            bus = int(open(d + "/busnum").read().strip())
            dev = int(open(d + "/devnum").read().strip())
            return bus, dev
        except OSError:
            continue
    return None


def wait_stable(stable_s, fh):
    prev = None
    run = 0
    while True:
        info = find_pongo_sysfs()
        if info is None:
            if prev is not None:
                log("pongo gone from usb", fh)
            prev = None
            run = 0
            time.sleep(0.5)
            continue
        bus, dev = info
        node = "/dev/bus/usb/%03d/%03d" % (bus, dev)
        try:
            mode = stat.S_IMODE(os.lstat(node).st_mode)
        except OSError:
            mode = 0
        cur = (bus, dev, mode)
        if cur == prev:
            run += 1
        else:
            log("pongo bus=%d dev=%d mode=%o" % (bus, dev, mode), fh)
            prev = cur
            run = 0
        if run >= stable_s * 2 and (mode & 0o200) and os.access(node, os.W_OK):
            log("pongo stable for %ds (dev=%d mode=%o)" % (stable_s, dev, mode), fh)
            return
        time.sleep(0.5)


def open_device(fh):
    for _ in range(10):
        dev = usb.core.find(idVendor=VID, idProduct=PID)
        if dev is None:
            time.sleep(0.5)
            continue
        try:
            dev.set_configuration()
        except usb.core.USBError as e:
            log("set_configuration: %s" % e, fh)
        try:
            usb.util.claim_interface(dev, 0)
            return dev
        except usb.core.USBError as e:
            log("claim_interface: %s" % e, fh)
            time.sleep(1)
    raise RuntimeError("could not open PongoOS device")


def fetch_output(dev, fh):
    dev.ctrl_transfer(0x21, 4, 1, 0, None, timeout=1000)
    t0 = time.time()
    while True:
        r = dev.ctrl_transfer(0xA1, 2, 0, 0, 1, timeout=2000)
        in_progress = r[0] if len(r) else 1
        d = dev.ctrl_transfer(0xA1, 1, 0, 0, 0x1000, timeout=2000)
        if d:
            txt = bytes(d).decode("utf-8", "replace")
            sys.stdout.write(txt)
            sys.stdout.flush()
            if fh is not None:
                fh.write(txt)
                fh.flush()
        if in_progress == 0:
            break
        if time.time() - t0 > 120:
            log("(fetch_output timeout)", fh)
            break


def cmd(dev, fh, s, allow_error=False):
    log(">>> %s" % (s if s is not None else "(flush output)"), fh)
    try:
        dev.ctrl_transfer(0x21, 4, 1, 0, None, timeout=1000)
        if s is not None:
            data = (s + "\n").encode()
            dev.ctrl_transfer(0x21, 3, 0, 0, data, timeout=3000)
        fetch_output(dev, fh)
    except usb.core.USBError as e:
        log("USB error during '%s': %s" % (s, e), fh)
        if not allow_error:
            raise
    log("<<< done: %s" % (s if s is not None else "(flush)"), fh)


def upload(dev, fh, path):
    with open(path, "rb") as f:
        data = f.read()
    log("upload %s (%d bytes)" % (path, len(data)), fh)
    dev.ctrl_transfer(0x21, 1, 0, 0, struct.pack("<I", len(data)), timeout=3000)
    done = 0
    while done < len(data):
        chunk = data[done:done + CHUNK]
        n = dev.write(0x02, chunk, timeout=5000)
        if n != len(chunk):
            raise RuntimeError("short bulk write %d/%d" % (n, len(chunk)))
        done += n
        if done % (8 * CHUNK) < CHUNK:
            log("  %d/%d" % (done, len(data)), fh)
    log("upload complete (%d bytes)" % done, fh)


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--skip-sep-auto", action="store_true")
    ap.add_argument("--no-xfb", action="store_true",
                    help="do not hand framebuffer to XNU (hides -v/panic text)")
    ap.add_argument("--bootargs", default="-v wdt=-1 debug=0x4",
                    help="empty string skips xargs")
    ap.add_argument("--flags", default="0x40200002")
    ap.add_argument("--flags-cmd", default="palera1n_flags",
                    help="empty string skips the flags command")
    ap.add_argument("--stable", type=int, default=15)
    ap.add_argument("--kpf", default=os.path.join(ART, "kpf_tethered.bin"))
    ap.add_argument("--kpf-cmd", default="modload")
    ap.add_argument("--patch-cmd", default="",
                    help="command run right after kpf load (e.g. kpf-tethered)")
    ap.add_argument("--patch2-cmd", default="",
                    help="command run after ramdisk/overlay, before xargs (e.g. kpf)")
    ap.add_argument("--kpf2", default="",
                    help="optional second module (e.g. palera1n KPF after kpf_tethered)")
    ap.add_argument("--kpf2-cmd", default="modload")
    ap.add_argument("--ramdisk", default=os.path.join(ART, "palera1n_ramdisk.dmg"))
    ap.add_argument("--ramdisk-cmd", default="ramdisk")
    ap.add_argument("--no-ramdisk", action="store_true")
    ap.add_argument("--overlay", default=os.path.join(ART, "palera1n_binpack.dmg"))
    ap.add_argument("--overlay-cmd", default="overlay")
    ap.add_argument("--no-overlay", action="store_true")
    ap.add_argument("--boot-cmd", default="bootx")
    ap.add_argument("--log", default="/tmp/pongo_chain.log")
    a = ap.parse_args()

    fh = open(a.log, "w")
    log("pongo_chain start", fh)
    wait_stable(a.stable, fh)
    dev = open_device(fh)
    log("opened pongo device", fh)

    cmd(dev, fh, None)
    cmd(dev, fh, "fuse lock")
    if not a.skip_sep_auto:
        cmd(dev, fh, "sep auto")
    else:
        log("skipping sep auto", fh)
    if a.kpf:
        upload(dev, fh, a.kpf)
        cmd(dev, fh, a.kpf_cmd)
    if a.patch_cmd:
        cmd(dev, fh, a.patch_cmd)
    if a.kpf2:
        upload(dev, fh, a.kpf2)
        cmd(dev, fh, a.kpf2_cmd)
    if a.flags_cmd and a.flags:
        cmd(dev, fh, a.flags_cmd + " " + a.flags)
    if a.ramdisk and not a.no_ramdisk:
        upload(dev, fh, a.ramdisk)
        cmd(dev, fh, a.ramdisk_cmd)
    if a.overlay and not a.no_overlay:
        upload(dev, fh, a.overlay)
        cmd(dev, fh, a.overlay_cmd)
    if a.patch2_cmd:
        cmd(dev, fh, a.patch2_cmd)
    if a.bootargs:
        cmd(dev, fh, "xargs " + a.bootargs)
    if not a.no_xfb:
        cmd(dev, fh, "xfb")
    log("sending " + a.boot_cmd, fh)
    try:
        cmd(dev, fh, a.boot_cmd, allow_error=True)
    except usb.core.USBError as e:
        log("%s USB error (expected on jump): %s" % (a.boot_cmd, e), fh)
    log("pongo_chain done", fh)
    return 0


if __name__ == "__main__":
    sys.exit(main())
