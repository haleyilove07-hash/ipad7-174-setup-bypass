#!/bin/bash
# Host-side: apply the Setup/Hello bypass to the live palera1n rootless boot.
#
# What it does over the port-44 SSH session:
#   1. merge SetupDone / SetupFinishedAllSteps / SetupVersion=11 into the
#      device's existing com.apple.purplebuddy.plist (user prefs and the
#      managed prefs copy that takes precedence)
#   2. run gestaltpatcher (GestaltHax) on the MobileGestalt cache, which
#      demotes EffectiveSecurityModeAp and EffectiveProductionStatusAp so
#      mobileactivationd reports the device as Activated
#   3. fix the cache file owner/mode (the patcher saves it as root:nobody)
#   4. restart cfprefsd, MobileGestaltHelper, mobileactivationd, lockdownd
#   5. wait for `ideviceinfo -k ActivationState` to print Activated
#   6. kill Setup / budd and restart SpringBoard
#
# Prerequisites: the iPad is already booted into the palera1n environment,
# usbmuxd is running, and scripts/ssh44.sh works.
#
# Env overrides:
#   SSH44          path to ssh44.sh (default: next to this script)
#   BACKUP_DIR     where before/after files are saved (default ../backups)
#   GESTALTPATCHER path to the arm64 gestaltpatcher binary
#                  (default: scripts/gestaltpatcher/gestaltpatcher, then
#                   ~/ios-tools/setupbypass/gestaltpatcher)
#   IDEVICEINFO    ideviceinfo binary (default: ideviceinfo on PATH)
set -euo pipefail

HERE="$(cd "$(dirname "$0")" && pwd)"
SSH44="${SSH44:-$HERE/ssh44.sh}"
BACKUP_DIR="${BACKUP_DIR:-$HERE/../backups}"
IDEVICEINFO="${IDEVICEINFO:-ideviceinfo}"
STAMP="$(date +%Y%m%d-%H%M%S)"

GESTALTPATCHER="${GESTALTPATCHER:-}"
if [ -z "$GESTALTPATCHER" ]; then
  for cand in "$HERE/gestaltpatcher/gestaltpatcher" "$HOME/ios-tools/setupbypass/gestaltpatcher"; do
    if [ -f "$cand" ]; then GESTALTPATCHER="$cand"; break; fi
  done
fi
if [ -z "$GESTALTPATCHER" ] || [ ! -f "$GESTALTPATCHER" ]; then
  echo "gestaltpatcher not found; set GESTALTPATCHER=/path/to/gestaltpatcher (see README section 5)" >&2
  exit 1
fi

run_ssh() { bash "$SSH44" "$@"; }

mkdir -p "$BACKUP_DIR"
echo "== 1/6 check SSH + staging dir =="
run_ssh 'mkdir -p /tmp/setupbypass && uname -a && echo stage-ok'

echo "== 2/6 build purplebuddy plist on host =="
SRC="$BACKUP_DIR/purplebuddy_before_$STAMP.plist"
if run_ssh 'cat "/var/mobile/Library/Preferences/com.apple.purplebuddy.plist" 2>/dev/null' > "$SRC" && [ -s "$SRC" ]; then
  echo "pulled current plist -> $SRC"
  python3 "$HERE/make_purplebuddy_plist.py" --source "$SRC" --out "$BACKUP_DIR/new_purplebuddy_$STAMP.plist"
else
  rm -f "$SRC"
  echo "current plist unreadable; building minimal 3-key plist"
  python3 "$HERE/make_purplebuddy_plist.py" --out "$BACKUP_DIR/new_purplebuddy_$STAMP.plist"
fi

echo "== 3/6 push files to device =="
run_ssh 'cat > /tmp/setupbypass/new_purplebuddy.plist' < "$BACKUP_DIR/new_purplebuddy_$STAMP.plist"
run_ssh 'cat > /tmp/setupbypass/gestaltpatcher' < "$GESTALTPATCHER"
echo "pushed new_purplebuddy.plist and gestaltpatcher to /tmp/setupbypass/"

echo "== 4/6 install keys + patch MobileGestalt cache + restart services =="
run_ssh 'sh -s' <<'REMOTE'
set -e
STAGE=/tmp/setupbypass
P=/var/mobile/Library/Preferences/com.apple.purplebuddy.plist
M="/var/Managed Preferences/mobile/com.apple.purplebuddy.plist"
MG=/var/containers/Shared/SystemGroup/systemgroup.com.apple.mobilegestaltcache/Library/Caches/com.apple.MobileGestalt.plist

# Setup Assistant state keys: user prefs and the managed prefs copy (managed wins).
if [ -f "$P" ] && [ ! -f "$P.bak_setupbypass" ]; then
  cp -p "$P" "$P.bak_setupbypass"
fi
cat "$STAGE/new_purplebuddy.plist" > "$P"
chown mobile:mobile "$P"
chmod 600 "$P"
mkdir -p "/var/Managed Preferences/mobile"
cat "$STAGE/new_purplebuddy.plist" > "$M"
chown mobile:mobile "$M"
chmod 600 "$M"

# GestaltHax: demote EffectiveSecurityModeAp (0x8d8) and EffectiveProductionStatusAp
# (0x8d0) from 0x01 to 0x00 in the MobileGestalt cache CacheData.
if [ -f "$MG" ] && [ ! -f "$STAGE/mg_before.plist" ]; then
  cp -p "$MG" "$STAGE/mg_before.plist"
fi
chmod 755 "$STAGE/gestaltpatcher"
"$STAGE/gestaltpatcher"
# The patcher rewrites the plist as XML and leaves it root:nobody; restore owner/mode.
chown mobile:nobody "$MG"
chmod 644 "$MG"

killall -9 cfprefsd 2>/dev/null || true
killall -9 MobileGestaltHelper mobileactivationd 2>/dev/null || true
sleep 1
killall -9 lockdownd 2>/dev/null || true
sleep 2
echo "device: keys installed, cache patched, services restarted"
REMOTE

echo "== 5/6 save MobileGestalt original backup to host =="
if run_ssh 'cat /tmp/setupbypass/mg_before.plist' > "$BACKUP_DIR/mg_before_$STAMP.plist" && [ -s "$BACKUP_DIR/mg_before_$STAMP.plist" ]; then
  echo "saved $BACKUP_DIR/mg_before_$STAMP.plist"
else
  rm -f "$BACKUP_DIR/mg_before_$STAMP.plist"
  echo "WARN: could not pull mg_before.plist backup (device backup should still be at /tmp/setupbypass/mg_before.plist)"
fi

echo "== waiting for lockdownd to report Activated =="
act=""
for i in $(seq 1 30); do
  act="$("$IDEVICEINFO" -k ActivationState 2>/dev/null | tr -d '\r' || true)"
  [ "$act" = "Activated" ] && break
  sleep 1
done
echo "ActivationState: ${act:-<empty>}"
if [ "$act" != "Activated" ]; then
  echo "ERROR: device did not report Activated; not touching SpringBoard." >&2
  echo "Check usbmuxd/SSH and re-run, or verify the gestaltpatcher output (README troubleshooting)." >&2
  exit 1
fi

echo "== 6/6 kill Setup and restart SpringBoard =="
run_ssh 'killall -9 Setup 2>/dev/null; killall -9 budd 2>/dev/null; sleep 1; killall -9 SpringBoard 2>/dev/null; echo SpringBoard-restart-sent' || true
echo "waiting 15 s for SpringBoard ..."
sleep 15
bash "$HERE/verify_bypass.sh"
