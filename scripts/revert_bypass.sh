#!/bin/bash
# Host-side: revert the Setup/Hello bypass on the live device.
#
# Restores:
#   - /var/mobile/Library/Preferences/com.apple.purplebuddy.plist from
#     .bak_setupbypass (created on first apply), removes the Managed
#     Preferences copy
#   - the MobileGestalt cache from /tmp/setupbypass/mg_before.plist on the
#     device, or from a host backup passed with MG_BACKUP=...
#   - restarts cfprefsd, MobileGestaltHelper, mobileactivationd, lockdownd
#     and SpringBoard
#
# Because /tmp is cleared on reboot, keep the host backup that
# apply_setup_bypass.sh writes to backups/mg_before_<timestamp>.plist and
# pass it as MG_BACKUP when reverting after a reboot.
#
# Env: SSH44, MG_BACKUP
set -u

HERE="$(cd "$(dirname "$0")" && pwd)"
SSH44="${SSH44:-$HERE/ssh44.sh}"
MG_BACKUP="${MG_BACKUP:-}"

run_ssh() { bash "$SSH44" "$@"; }

run_ssh 'mkdir -p /tmp/setupbypass && echo stage-ok'

if [ -n "$MG_BACKUP" ]; then
  if [ ! -f "$MG_BACKUP" ]; then
    echo "MG_BACKUP not found: $MG_BACKUP" >&2
    exit 1
  fi
  run_ssh 'cat > /tmp/setupbypass/mg_before.plist' < "$MG_BACKUP"
  echo "pushed $MG_BACKUP to device /tmp/setupbypass/mg_before.plist"
fi

run_ssh 'sh -s' <<'REMOTE'
STAGE=/tmp/setupbypass
P=/var/mobile/Library/Preferences/com.apple.purplebuddy.plist
M="/var/Managed Preferences/mobile/com.apple.purplebuddy.plist"
MG=/var/containers/Shared/SystemGroup/systemgroup.com.apple.mobilegestaltcache/Library/Caches/com.apple.MobileGestalt.plist

if [ -f "$P.bak_setupbypass" ]; then
  cat "$P.bak_setupbypass" > "$P"
  chown mobile:mobile "$P"
  chmod 600 "$P"
  echo "restored $P from $P.bak_setupbypass"
else
  echo "WARN: $P.bak_setupbypass not found; leaving $P as is"
fi

if [ -f "$M" ]; then
  rm -f "$M"
  echo "removed $M"
fi

if [ -f "$STAGE/mg_before.plist" ]; then
  cat "$STAGE/mg_before.plist" > "$MG"
  chown mobile:nobody "$MG"
  chmod 644 "$MG"
  echo "restored $MG from $STAGE/mg_before.plist"
else
  echo "WARN: no MobileGestalt backup on device at $STAGE/mg_before.plist"
  echo "      pass MG_BACKUP=/path/to/backups/mg_before_<timestamp>.plist and re-run"
fi

killall -9 cfprefsd 2>/dev/null || true
killall -9 MobileGestaltHelper mobileactivationd 2>/dev/null || true
sleep 1
killall -9 lockdownd 2>/dev/null || true
sleep 2
killall -9 Setup 2>/dev/null || true
killall -9 budd 2>/dev/null || true
sleep 1
killall -9 SpringBoard 2>/dev/null || true
echo "revert complete; device should return to the unactivated Setup flow"
REMOTE
