#!/bin/bash
# Host-side verification of the Setup bypass on the live device.
#
# Checks:
#   - ideviceinfo -k ActivationState == Activated
#   - com.apple.PurpleBuddy domain: SetupDone=true SetupFinishedAllSteps=true SetupVersion=11
#   - device process list: SpringBoard running, Setup.app / budd not running
#   - bypass files exist with the right sizes/owners on the Data volume
#
# Env: SSH44, IDEVICEINFO (defaults next to this script / on PATH)
set -u

HERE="$(cd "$(dirname "$0")" && pwd)"
SSH44="${SSH44:-$HERE/ssh44.sh}"
IDEVICEINFO="${IDEVICEINFO:-ideviceinfo}"
MG=/var/containers/Shared/SystemGroup/systemgroup.com.apple.mobilegestaltcache/Library/Caches/com.apple.MobileGestalt.plist

echo "== host: ActivationState =="
"$IDEVICEINFO" -k ActivationState 2>&1 | sed 's/^/  /'

echo "== host: com.apple.PurpleBuddy domain =="
"$IDEVICEINFO" -q com.apple.PurpleBuddy 2>&1 \
  | grep -E 'SetupDone|SetupFinishedAllSteps|SetupVersion|SetupState' \
  | sed 's/^/  /' || true

echo "== device: relevant processes =="
bash "$SSH44" 'ps -A -o pid,comm 2>/dev/null | grep -Ei "Setup|budd|SpringBoard|mobileactivationd|lockdownd|MobileGestaltHelper"; true' \
  | sed 's/^/  /' || true

echo "== device: bypass files =="
bash "$SSH44" "ls -ln /var/mobile/Library/Preferences/com.apple.purplebuddy.plist '/var/Managed Preferences/mobile/com.apple.purplebuddy.plist' $MG 2>&1; wc -c $MG; true" \
  | sed 's/^/  /' || true

echo "== device: backup files =="
bash "$SSH44" 'ls -ln /var/mobile/Library/Preferences/com.apple.purplebuddy.plist.bak_setupbypass /tmp/setupbypass/mg_before.plist 2>&1; true' \
  | sed 's/^/  /' || true
