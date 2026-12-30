#!/bin/bash
# SSH wrapper for the palera1n rootless boot over USB (port 44 via inetcat).
#
# The palera1n rootless ramdisk runs dropbear on TCP port 44 of the USB
# gadget, so there is no IP network involved. inetcat (libusbmuxd) bridges
# that port over the usbmuxd Unix socket; ssh connects through it.
#
# Usage:
#   ./ssh44.sh 'command on device'
#   ./ssh44.sh 'cat > /remote/file' < ./local-file
#   SSH_TIMEOUT=60 ./ssh44.sh 'long running command'
#
# Env overrides:
#   LLK_BIN      dir containing inetcat (default ~/ios-tools/Legacy-iOS-Kit/bin/linux/x86_64)
#   INETCAT      full path to inetcat (fallback: inetcat on PATH)
#   SSHPASS_BIN  full path to sshpass (fallback: sshpass on PATH)
#   SSH_BIN      full path to ssh (default: ssh on PATH)
#   SSH_TIMEOUT  seconds before the command is killed (default 25)
#   SSH_PORT     remote port (default 44)
set -u

LLK_BIN="${LLK_BIN:-$HOME/ios-tools/Legacy-iOS-Kit/bin/linux/x86_64}"
INETCAT="${INETCAT:-$LLK_BIN/inetcat}"
if [ ! -x "$INETCAT" ]; then
  INETCAT="$(command -v inetcat 2>/dev/null || true)"
fi
[ -n "$INETCAT" ] || { echo "inetcat not found (set LLK_BIN or INETCAT)" >&2; exit 127; }

SSHPASS_BIN="${SSHPASS_BIN:-$LLK_BIN/sshpass}"
if [ ! -x "$SSHPASS_BIN" ]; then
  SSHPASS_BIN="$(command -v sshpass 2>/dev/null || true)"
fi
[ -n "$SSHPASS_BIN" ] || { echo "sshpass not found (sudo apt install sshpass)" >&2; exit 127; }

SSH_BIN="${SSH_BIN:-$(command -v ssh 2>/dev/null || true)}"
[ -n "$SSH_BIN" ] || { echo "ssh not found (sudo apt install openssh-client)" >&2; exit 127; }

SSH_PORT="${SSH_PORT:-44}"

exec timeout -k 3 "${SSH_TIMEOUT:-25}" \
  "$SSHPASS_BIN" -p alpine \
  "$SSH_BIN" \
  -o LogLevel=ERROR \
  -o StrictHostKeyChecking=no \
  -o UserKnownHostsFile=/dev/null \
  -o ProxyCommand="$INETCAT $SSH_PORT" \
  -o ConnectTimeout=8 \
  -o NumberOfPasswordPrompts=1 \
  root@palera1n "$@"
