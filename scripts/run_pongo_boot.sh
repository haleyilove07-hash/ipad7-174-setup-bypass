#!/bin/bash
# Boot the tethered iPad 7 on 17.4 into the palera1n rootless environment.
#
# Stage 1: turdusra1n -X with the saved 17.4 iBoot + SEP does checkm8 and the
#          SEPROM exploit and leaves the device in PongoOS (05ac:4141).
# Stage 2: pongo_chain.py drives PongoOS: kpf_tethered.bin (17.4 patches),
#          palera1n KPF, palera1n flags, ramdisk, binpack overlay, kpf, bootux.
# Stage 3: waits up to 60 s for the device to re-enumerate as 05ac:12ab.
#
# Usage: ./run_pongo_boot.sh
# Env overrides:
#   TURDUS_DIR   dir with bin/turdusra1n_nocancel and bin/turdusra1n
#                (default ~/ios-tools/turdus/turdus_m3rula)
#   TURDUS_BIN   explicit turdusra1n binary (default $TURDUS_DIR/bin/turdusra1n_nocancel)
#   IMAGE4_DIR   dir with signed iBoot/SEP (default $TURDUS_DIR/image4)
#   ECID DEVICE BUILD  (ECID has no default; set ECID=<your-ecid>
#                       unless IBOOT/SIGNED_SEP/SEP_IM4P are given explicitly)
#   IBOOT SIGNED_SEP SEP_IM4P  explicit image4 paths
#   ARTIFACTS    dir with kpf_tethered.bin palera1n_kpf.bin palera1n_ramdisk.dmg
#                palera1n_binpack.dmg (default ../artifacts)
#   STABLE       pongo_chain.py --stable seconds (default 15)
#   FLAGS        palera1n_flags value (default 0x40200002)
#   BOOTARGS     boot args passed with xargs (default empty = no xargs)
#   XFB          1 to send xfb before bootux (default 0)
#   XL           turdusra1n log path (default /tmp/turdus_x_pongo.log)
set -u

HERE="$(cd "$(dirname "$0")" && pwd)"
ARTIFACTS="${ARTIFACTS:-$HERE/../artifacts}"
TURDUS_DIR="${TURDUS_DIR:-$HOME/ios-tools/turdus/turdus_m3rula}"
IMAGE4_DIR="${IMAGE4_DIR:-$TURDUS_DIR/image4}"
ECID="${ECID:-}"
DEVICE="${DEVICE:-iPad7,11}"
BUILD="${BUILD:-17.4}"
if [ -z "$ECID" ] && { [ -z "${IBOOT:-}" ] || [ -z "${SIGNED_SEP:-}" ] || [ -z "${SEP_IM4P:-}" ]; }; then
  echo "set ECID=<your-ecid> or pass IBOOT/SIGNED_SEP/SEP_IM4P explicitly" >&2
  exit 1
fi
IBOOT="${IBOOT:-$IMAGE4_DIR/$ECID-$DEVICE-$BUILD-iBoot.img4}"
SIGNED_SEP="${SIGNED_SEP:-$IMAGE4_DIR/$ECID-$DEVICE-signed-SEP.img4}"
SEP_IM4P="${SEP_IM4P:-$IMAGE4_DIR/$ECID-$DEVICE-$BUILD-SEP.im4p}"
TURDUS_BIN="${TURDUS_BIN:-$TURDUS_DIR/bin/turdusra1n_nocancel}"
[ -x "$TURDUS_BIN" ] || TURDUS_BIN="$TURDUS_DIR/bin/turdusra1n"
STABLE="${STABLE:-15}"
FLAGS="${FLAGS:-0x40200002}"
BOOTARGS="${BOOTARGS:-}"
XFB="${XFB:-0}"
XL="${XL:-/tmp/turdus_x_pongo.log}"

for f in "$TURDUS_BIN" "$IBOOT" "$SIGNED_SEP" "$SEP_IM4P" \
         "$ARTIFACTS/kpf_tethered.bin" "$ARTIFACTS/palera1n_kpf.bin" \
         "$ARTIFACTS/palera1n_ramdisk.dmg" "$ARTIFACTS/palera1n_binpack.dmg"; do
  [ -f "$f" ] || { echo "missing file: $f" >&2; exit 1; }
done

# --- Stage 1: SEP exploit + PongoOS upload, only if not already in PongoOS ---
if ! lsusb -d 05ac:4141 >/dev/null 2>&1; then
  if ! lsusb -d 05ac:1227 >/dev/null 2>&1; then
    echo "$(date +%H:%M:%S) waiting for DFU 05ac:1227 ..."
    until lsusb -d 05ac:1227 >/dev/null 2>&1; do sleep 1; done
  fi
  echo "$(date +%H:%M:%S) DFU: $(lsusb -d 05ac: | tr -s ' ' | cut -d' ' -f4-)"
  timeout -k 5 90 "$TURDUS_BIN" \
    -t "$IBOOT" \
    -i "$SIGNED_SEP" \
    -p "$SEP_IM4P" \
    -X </dev/null > "$XL" 2>&1
  echo "$(date +%H:%M:%S) turdus rc=$? ($(grep -ao 'Found pongo mode device\|Found recovery mode device\|ERROR_CODE[^ ]*' "$XL" | tr '\n' ' '))"
  for i in $(seq 1 30); do lsusb -d 05ac:4141 >/dev/null 2>&1 && break; sleep 1; done
fi
lsusb -d 05ac:4141 >/dev/null 2>&1 || { echo "$(date +%H:%M:%S) no pongo 05ac:4141; abort" >&2; exit 1; }

# --- Stage 2: PongoOS chain ---
CHAIN_ARGS=(
  --skip-sep-auto
  --kpf "$ARTIFACTS/kpf_tethered.bin" --kpf-cmd modload --patch-cmd kpf-tethered
  --kpf2 "$ARTIFACTS/palera1n_kpf.bin" --kpf2-cmd modload
  --flags-cmd palera1n_flags --flags "$FLAGS"
  --ramdisk "$ARTIFACTS/palera1n_ramdisk.dmg" --ramdisk-cmd ramdisk
  --overlay "$ARTIFACTS/palera1n_binpack.dmg" --overlay-cmd overlay
  --patch2-cmd kpf
  --bootargs "$BOOTARGS"
  --boot-cmd bootux
  --stable "$STABLE"
)
if [ "$XFB" != "1" ]; then
  CHAIN_ARGS+=(--no-xfb)
fi

python3 -u "$HERE/pongo_chain.py" "${CHAIN_ARGS[@]}"
echo "$(date +%H:%M:%S) pongo_chain rc=$?"

# --- Stage 3: wait for normal mode 05ac:12ab ---
prev=""
echo "$(date +%H:%M:%S) monitoring USB..."
for i in $(seq 1 60); do
  p=$(lsusb -d 05ac: 2>/dev/null | sed -E 's/.*ID 05ac:([0-9a-f]+).*/\1/' | tr '\n' ' ')
  if [ "$p" != "$prev" ]; then echo "$(date +%H:%M:%S) usb: ${p:-none}"; prev="$p"; fi
  case "$p" in *12ab*) echo "$(date +%H:%M:%S) NORMAL MODE 12ab"; break;; esac
  sleep 1
done
echo "$(date +%H:%M:%S) final usb: $(lsusb -d 05ac: 2>/dev/null | tr -s ' ' | cut -d' ' -f4- | tr '\n' ' ')"
