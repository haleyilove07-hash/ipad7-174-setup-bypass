#!/usr/bin/env python3
"""Build the com.apple.purplebuddy.plist that marks Setup Assistant finished.

SpringBoard reads SetupDone / SetupFinishedAllSteps / SetupVersion once at
startup. Setup.app writes many more keys while it runs, so the safest way is
to merge the three keys into the plist already on the device instead of
replacing the file from scratch.

Usage:
  make_purplebuddy_plist.py --out new_purplebuddy.plist [--source current.plist]

--source is the binary plist pulled from the device with:
  ./ssh44.sh 'cat /var/mobile/Library/Preferences/com.apple.purplebuddy.plist' \
      > current.plist

Always writes a binary plist (the device's plutil cannot write to a separate
output file, so the plist is built here on the host).
"""
import argparse
import os
import plistlib
import sys

SETUP_KEYS = {
    "SetupDone": True,
    "SetupFinishedAllSteps": True,
    "SetupVersion": 11,
}


def main():
    ap = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    ap.add_argument("--out", required=True, help="output binary plist path")
    ap.add_argument("--source", help="existing com.apple.purplebuddy.plist to merge into")
    args = ap.parse_args()

    data = {}
    if args.source:
        if not os.path.exists(args.source):
            sys.exit("source plist not found: %s" % args.source)
        if os.path.getsize(args.source) == 0:
            sys.exit("source plist is empty: %s" % args.source)
        with open(args.source, "rb") as f:
            try:
                loaded = plistlib.load(f)
            except Exception as e:
                sys.exit("cannot parse source plist %s: %s" % (args.source, e))
        if not isinstance(loaded, dict):
            sys.exit("source plist is not a dictionary: %s" % args.source)
        data.update(loaded)
        print("merged source keys: %s" % ", ".join(sorted(loaded)))

    data.update(SETUP_KEYS)
    with open(args.out, "wb") as f:
        plistlib.dump(data, f, fmt=plistlib.FMT_BINARY, sort_keys=True)
    print("wrote %s (%d bytes)" % (args.out, os.path.getsize(args.out)))
    for k in sorted(SETUP_KEYS):
        print("  %s = %r" % (k, data[k]))
    return 0


if __name__ == "__main__":
    sys.exit(main())
