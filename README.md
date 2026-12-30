# iPad 7 (iPad7,11) iPadOS 17.4 tethered Setup/Hello bypass on Ubuntu Linux

A detailed, verified guide to booting an iPad 7 (iPad7,11, j171ap, T8010) that
was tethered-downgraded to iPadOS 17.4 (21E219) into the palera1n v2.4 rootless
environment over USB, getting a root SSH shell on port 44, and skipping the
Setup/Hello screen by setting the Setup Assistant state keys and demoting the
AP security/production status in the MobileGestalt cache (GestaltHax).

Verified end to end on 2026-12-29 (Ubuntu 26.04.1 x86_64 host) on an owned
iPad 7 Wi-Fi 128 GB (device identifiers redacted below). After the procedure:

- `ideviceinfo -k ActivationState` prints `Activated`
- `com.apple.PurpleBuddy` has `SetupDone=true`, `SetupFinishedAllSteps=true`,
  `SetupVersion=11`
- `ps` shows `SpringBoard`, `lockdownd`, `mobileactivationd`,
  `MobileGestaltHelper` and no `Setup` or `budd`
- SpringBoard goes to the Lock/Home screen instead of Hello/Setup

> Warning: this is for your own device. It is a Setup Assistant bypass on a
> tethered boot, not an untethered jailbreak, not permanent activation, not
> iCloud/Activation Lock removal, and not an Apple ID bypass. It does not
> modify the serial number or ECID. Every boot still requires the host to send
> iBoot and SEP (that is the nature of the tethered 17.4 downgrade). The
> implementation depends on private/undocumented behavior and may change.

---

## Table of contents

1. [How the chain works](#1-how-the-chain-works)
2. [Requirements](#2-requirements)
3. [Ubuntu host preparation](#3-ubuntu-host-preparation)
4. [Repository layout](#4-repository-layout)
5. [Tools, firmware and artifact extraction](#5-tools-firmware-and-artifact-extraction)
6. [The image4 directory](#6-the-image4-directory)
7. [One-time tethered downgrade to 17.4 (skip if already done)](#7-one-time-tethered-downgrade-to-174-skip-if-already-done)
8. [Put the iPad into DFU](#8-put-the-ipad-into-dfu)
9. [Boot into the palera1n rootless environment](#9-boot-into-the-palera1n-rootless-environment)
10. [SSH into the device (USB port 44)](#10-ssh-into-the-device-usb-port-44)
11. [Apply the Setup/Hello bypass](#11-apply-the-setuphello-bypass)
12. [Verify the bypass](#12-verify-the-bypass)
13. [After a reboot (persistence and re-apply)](#13-after-a-reboot-persistence-and-re-apply)
14. [Revert the bypass](#14-revert-the-bypass)
15. [Troubleshooting](#15-troubleshooting)
16. [Device file reference](#16-device-file-reference)
17. [Full verified log of the working boot](#17-full-verified-log-of-the-working-boot)
18. [Credits and sources](#18-credits-and-sources)

---

## 1. How the chain works

```
iPad 7 in DFU (05ac:1227)
   |
   |  turdusra1n_nocancel -X -t iBoot.img4 -i signed-SEP.img4 -p SEP.im4p
   |  (checkm8 + SEPROM exploit with host-supplied 17.4 iBoot and SEP)
   v
PongoOS (05ac:4141)
   |
   |  pongo_chain.py (pyusb, direct PongoOS shell)
   |    fuse lock
   |    upload kpf_tethered.bin       -> modload, kpf-tethered   (17.4 tethered baseline)
   |    upload palera1n_kpf.bin       -> modload                (checkra1n-kpf2)
   |    palera1n_flags 0x40200002
   |    upload palera1n_ramdisk.dmg   -> ramdisk
   |    upload palera1n_binpack.dmg   -> overlay
   |    kpf                                                     (applies palera1n patchset + paleinfo)
   |    bootux
   v
Kernel + palera1n rootless ramdisk (05ac:12ab, ~36 s after bootux)
   |
   |  usbmuxd + inetcat 44 + ssh (root@palera1n, password alpine)
   v
Device root shell
   |
   |  1) com.apple.purplebuddy.plist: SetupDone=true,
   |     SetupFinishedAllSteps=true, SetupVersion=11 (+ managed prefs copy)
   |  2) gestaltpatcher: MobileGestalt cache offsets 0x8d8 / 0x8d0
   |     (EffectiveSecurityModeAp / EffectiveProductionStatusAp) 1 -> 0
   |  3) restart MobileGestaltHelper, mobileactivationd, lockdownd
   |     -> ideviceinfo -k ActivationState = Activated
   |  4) kill Setup/budd, restart SpringBoard
   v
SpringBoard runs to Lock/Home screen, Setup does not relaunch
```

Two non-obvious points:

1. **Why two KPF layers.** On this iPad 7 on 17.4, the tethered baseline that
   works is turdusra1n's own `kpf_tethered.bin` plus `bootux`. It reports
   `Detected Kernel version Darwin: 23.4.0 xnu: 10063.102.14.0.0~10 machine:
   8010` and applies the 17.4 patchset. Booting palera1n's checkra1n-kpf
   directly (without the 17.4 baseline) panicked the kernel and dropped the
   device back to recovery. The working recipe loads both patches in one
   PongoOS session: `kpf_tethered` first, then the palera1n KPF, flags,
   ramdisk and binpack overlay, then `kpf` and `bootux`.
2. **Why the Setup plist keys alone are not enough.** On an unactivated device
   SpringBoard sees that the device is not activated and relaunches Setup even
   when `SetupDone` and friends are true. Making `mobileactivationd` report
   `Activated` requires the MobileGestalt cache patch (GestaltHax), which
   demotes `EffectiveSecurityModeAp` and `EffectiveProductionStatusAp` to 0.
   With both changes in place, `lockdownd` reports `Activated` and SpringBoard
   stays out of Setup.

---

## 2. Requirements

### Hardware

- iPad 7 Wi-Fi (iPad7,11 / j171ap, T8010, CPID 0x8010). Device identifiers are
  redacted in this guide: wherever `<ECID>`, `<UDID>` or `<serial>` appears, use
  your own device's value.
- Ubuntu x86_64 host with a USB-A data cable connected directly (no hub). The
  reference host was Ubuntu 26.04.1 on a Lenovo IdeaPad 3.
- About 15 GB free disk for the IPSW and caches.

### Software and data you must already have

| Item | Notes |
| --- | --- |
| `iPad_10.2_17.4_21E219_Restore.ipsw` | iPad 7 Wi-Fi 17.4 (21E219) IPSW |
| Saved 17.4 SHSH2 blobs for this ECID | `<ECID>-iPad7,11-17.4-21E219.shsh2` (plus disk2 and cryptex files if your save produced them). 17.4 is not signed any more in general, so the downgrade requires saved blobs; the later boot steps require the signed iBoot/SEP produced from them |
| `turdus_m3rula` release | Provides `bin/turdusra1n`, `bin/turdus_merula`; homepage https://sep.lol |
| palera1n v2.4 binary | Rootless palera1n; its embedded KPF, ramdisk and binpack are extracted by script (no palera1n run is needed) |
| Legacy-iOS-Kit Linux binaries | Provides `inetcat` (and optionally `sshpass`, `ssh`, `ideviceinfo`); only needed at runtime for the SSH bridge |
| GestaltHax `gestaltpatcher` | arm64 binary from the `sen0rxol0/jbinit-gestalthax` repo (or built from `scripts/gestaltpatcher/patcher.m` on macOS) |

### Software packages (Ubuntu)

- `python3`, `pyusb` (`python3 -m pip install --user pyusb` or `python3-usb`)
- `python3` standard library for `plistlib` and `lzma`
- `libzstd1` (only for `extract_turdus_kpf.py`)
- `usbmuxd`, `libimobiledevice-utils` (`ideviceinfo`, `idevice_id`)
- `sshpass`, `openssh-client`
- `usbutils` (`lsusb`)

---

## 3. Ubuntu host preparation

Run these once on the Ubuntu host. `sudo` prompts for your own password; type
it yourself.

### 3.1 Install packages

```bash
sudo apt update
sudo apt install -y \
  python3 python3-pip usbutils usbmuxd libimobiledevice-utils \
  libusb-1.0-0 libzstd1 sshpass openssh-client xz-utils
python3 -m pip install --user pyusb
python3 -c "import usb.core, usb.util; print('pyusb ok')"
```

If pip refuses with `externally-managed-environment`, use either
`sudo apt install -y python3-usb` or
`python3 -m pip install --break-system-packages --user pyusb`.

### 3.2 USB permissions (udev)

All Apple USB devices (vendor `05ac`) should be world-readable/writable so the
pyusb driver and turdusra1n do not need root:

```bash
echo 'SUBSYSTEM=="usb", ATTR{idVendor}=="05ac", MODE:="0666", TAG+="uaccess"' \
  | sudo tee /etc/udev/rules.d/99-libirecovery.rules
sudo udevadm control --reload-rules
sudo udevadm trigger
```

The rule is what turns a fresh `/dev/bus/usb/BBB/DDD` node for PongoOS into
mode `0666` a moment after it appears. `pongo_chain.py` also waits for the node
to be writable before opening, so a short udev delay is handled.

### 3.3 Disable the Apple MFi fast-charge module

On many Ubuntu kernels `apple_mfi_fastcharge` claims the Apple USB interface
and breaks DFU/Pongo transfers:

```bash
echo 'blacklist apple_mfi_fastcharge' \
  | sudo tee /etc/modprobe.d/blacklist-apple-mfi-fastcharge.conf
sudo modprobe -r apple_mfi_fastcharge 2>/dev/null || true
lsmod | grep -i mfi || echo "apple_mfi_fastcharge not loaded"
```

### 3.4 usbmuxd

`usbmuxd` is only needed once the device is in normal mode (`05ac:12ab`); DFU
(`05ac:1227`) and PongoOS (`05ac:4141`) are handled directly over libusb and do
not use usbmuxd.

```bash
systemctl status usbmuxd --no-pager
sudo systemctl restart usbmuxd
```

Notes:

- The systemd unit usually starts `usbmuxd` automatically when the `12ab`
  device appears. If SSH or `ideviceinfo` fails with "no device" right after
  boot, restart usbmuxd: `sudo systemctl restart usbmuxd`.
- Do not run `pkill usbmuxd` unless you plan to restart it as root. A
  usbmuxd started as a normal user fails with "Could not open lockfile", so
  restart the systemd service instead.
- `idevice_id -l` prints nothing while the iPad is in DFU or PongoOS. That is
  expected.

---

## 4. Repository layout

```
ipad7-174-setup-bypass/
  README.md                              this guide
  scripts/
    extract_turdus_kpf.py                extract kpf_tethered.bin from turdusra1n (zstd)
    extract_palera1n_artifacts.py        extract palera1n KPF/ramdisk/binpack (LZMA/raw)
    pongo_chain.py                       direct pyusb PongoOS driver
    run_pongo_boot.sh                    one command: turdusra1n -X + pongo_chain + wait 12ab
    ssh44.sh                             ssh root@palera1n over inetcat 44
    make_purplebuddy_plist.py            host-side plist builder (merge 3 Setup keys)
    apply_setup_bypass.sh                host-side end-to-end bypass apply
    verify_bypass.sh                     host-side verification
    revert_bypass.sh                     host-side revert
    gestaltpatcher/
      patcher.m                          GestaltHax source (arm64, run on device)
```

Suggested workspace layout (`~/ipad7`):

```
~/ipad7/
  ipad7-174-setup-bypass/       this repo
  artifacts/                    extracted binaries (gitignored, generated)
  backups/                      device plists backed up by the scripts (gitignored)
  tools/
    turdus_m3rula/bin/turdusra1n
    turdus_m3rula/bin/turdusra1n_nocancel
    turdus_m3rula/bin/turdus_merula
    palera1n/palera1n
  image4/
    <ECID>-iPad7,11-17.4-iBoot.img4
    <ECID>-iPad7,11-signed-SEP.img4
    <ECID>-iPad7,11-17.4-SEP.im4p
```

Binaries, blobs, `image4/`, `artifacts/` and `backups/` are ignored by git and
must not be committed (blobs and signed images are device-bound; binaries are
third-party).

---

## 5. Tools, firmware and artifact extraction

### 5.1 Checksums of the exact files verified on 2026-12-29

| File | Size | MD5 | SHA256 |
| --- | ---: | --- | --- |
| `bin/turdusra1n` | 5565184 | `22c36264e4c18a8b15ad2869db66ee25` | `12957d423876d180e14df8703ddc33a5137e5cfcf3dd7405239c1665b4111d0f` |
| `bin/turdusra1n_nocancel` | 5565184 | `925742e3fb30b9ea3d2d946e15f21635` | `4d0a24e9c05077a3ec8bddb630018c1f5be217650391e2e2e67af8d9f16a4334` |
| `bin/turdus_merula` | 7352968 | `89787e61b77fba4475e496b49a8d2045` | `e6c6ca64a9dbb33e2a5806d631ad20d2a248cbc968589ef57111d35fcf1400ab` |
| `palera1n` (v2.4) | 5042624 | `52ad0edf369e8944a7485f624389406e` | `ea531df933c0c8edab25ecb8f43faedd010177484482bb3744eaa4cf1cd48658` |
| `gestaltpatcher` | 69408 | `16436b4493a0e63ac772940f7d558bbe` | `74e90c8a44891405b8dc0d63a10aae8499458323435a54bc1b131f1ce0d7bae0` |

### 5.2 Extracted artifacts and where they come from

| Artifact | Size | MD5 | Source |
| --- | ---: | --- | --- |
| `kpf_tethered.bin` | 92296 | `33650b67567a13b140957cc7b41f3c02` | zstd frame in `turdusra1n` at file offset `0x3fd500`, compressed size 23590 (size u32 at `0x403128`) |
| `palera1n_kpf.bin` | 127808 | `8893770243c570d6f65e27002a4da5c5` | LZMA-alone stream in `palera1n` at `0xd5ce0`, 30850 bytes |
| `palera1n_ramdisk.dmg` | 2097152 | `d63188c38103a44dccfda8959aec3765` | LZMA-alone stream in `palera1n` at `0xc8720`, 54688 bytes |
| `palera1n_binpack.dmg` | 3331805 | `a6e9da1d27d36a3a925cbe719028c7e2` | raw UDZO HFS disk image in `palera1n` at `0xdd580` (length u32 at `0xdd564`, koly trailer at `0x40aa5d`) |
| `palera1n_Pongo.bin` | 248568 | `e6b2ae0a1aeb251ee2305b185381016f` | raw blob in `palera1n` at `0x492178` (not needed for this boot) |
| `checkra1n_kpf.raw` | 92152 | `88c50dcfed149e7c40b910583960b2b5` | zstd frame in `turdusra1n` at `0x38e880` (reference) |
| `checkra1n_ramdisk.dmg` | 1048576 | `6fb57330de30d1a26301018894a95046` | zstd frame in `turdusra1n` at `0x392d40` (reference) |
| `Pongo.bin` | 238128 | `dbfd2618be9cc3064a1b951c9345a3b9` | zstd frame in `turdusra1n` at `0x39f920` (reference; turdusra1n's own Pongo) |
| `sep_racer.bin` | 1211568 | `7126bc0c1c8a45c4d57d303cfde25b0a` | zstd frame in `turdusra1n` at `0x3b7ca0` (reference) |

Why extraction instead of committing binaries: the payloads are embedded in
the tools you already downloaded, and scripts make the provenance verifiable
with hashes without redistributing third-party code.

### 5.3 Extract commands

```bash
cd ~/ipad7
mkdir -p artifacts
python3 ipad7-174-setup-bypass/scripts/extract_turdus_kpf.py \
  ~/ipad7/tools/turdus_m3rula/bin/turdusra1n ~/ipad7/artifacts
python3 ipad7-174-setup-bypass/scripts/extract_palera1n_artifacts.py \
  ~/ipad7/tools/palera1n/palera1n ~/ipad7/artifacts
```

Expected output (abridged):

```
input: .../turdusra1n (5565184 bytes, md5 22c36264e4c18a8b15ad2869db66ee25)
found 5 zstd frame(s):
  file offset 0x38e880  compressed 17582  decompressed 92152  md5 88c50dcfed149e7c40b910583960b2b5  head cffaedfe
  file offset 0x392d40  compressed 52175  decompressed 1048576  md5 6fb57330de30d1a26301018894a95046  head 00001000
  file offset 0x39f920  compressed 99191  decompressed 238128  md5 dbfd2618be9cc3064a1b951c9345a3b9  head 04000010
  file offset 0x3b7ca0  compressed 284760  decompressed 1211568  md5 7126bc0c1c8a45c4d57d303cfde25b0a  head cffaedfe
  file offset 0x3fd500  compressed 23590  decompressed 92296  md5 33650b67567a13b140957cc7b41f3c02  head cffaedfe
wrote .../artifacts/kpf_tethered.bin (92296 bytes, md5 33650b67567a13b140957cc7b41f3c02)
...
input: .../palera1n (5042624 bytes)
  md5    52ad0edf369e8944a7485f624389406e
  sha256 ea531df933c0c8edab25ecb8f43faedd010177484482bb3744eaa4cf1cd48658
wrote .../artifacts/palera1n_ramdisk.dmg (2097152 bytes, md5 d63188c38103a44dccfda8959aec3765)
wrote .../artifacts/palera1n_kpf.bin (127808 bytes, md5 8893770243c570d6f65e27002a4da5c5)
wrote .../artifacts/palera1n_binpack.dmg (3331805 bytes, md5 a6e9da1d27d36a3a925cbe719028c7e2)
wrote .../artifacts/palera1n_Pongo.bin (248568 bytes, md5 e6b2ae0a1aeb251ee2305b185381016f)
```

How the extractors work:

- `extract_turdus_kpf.py` scans the ELF for the zstd magic `28 b5 2f fd`,
  asks libzstd for each frame's compressed and content size, decompresses it,
  and selects the frame that contains the ASCII string `kpf3-tethered` (or
  matches the known MD5). The known frame table from the reverse engineering is
  listed above for cross-checking.
- `extract_palera1n_artifacts.py` verifies the palera1n binary hash, then
  slices and decompresses the fixed offsets: two LZMA-alone streams
  (`lzma.FORMAT_ALONE`, consumed exactly to EOF) and two raw blobs. It
  validates the binpack `koly` trailer position and every output MD5, and
  refuses to run against a different palera1n build.

### 5.4 `turdusra1n_nocancel`

`bin/turdusra1n_nocancel` is byte-identical to `bin/turdusra1n` 1.1.1 except
for 4 bytes at file offset `0x151ff`: the prologue of a routine at `0x15200`
(`push rbp; mov rbp, rsp`) is replaced by `xor eax, eax; ret` (`31 c0 c3 90`),
so the routine returns 0 immediately. The stock binary crashed with a
segmentation fault (rc 139) in its USB timeout/cancel path during the `-X` SEP
exploit on this host; with that routine short-circuited, `-X` completes with
rc 0 and prints `Found pongo mode device`.

`run_pongo_boot.sh` uses `bin/turdusra1n_nocancel` when present and falls back
to `bin/turdusra1n` otherwise. Always run turdusra1n with stdin from
`/dev/null` (`</dev/null`); the script does this for you.

### 5.5 GestaltHax `gestaltpatcher`

```bash
# from the GitHub tarball of sen0rxol0/jbinit-gestalthax
cd /tmp
curl -L -o jbinit-gestalthax.tar.gz \
  https://github.com/sen0rxol0/jbinit-gestalthax/archive/refs/heads/main.tar.gz
mkdir -p /tmp/gestalthax_src && tar -xzf jbinit-gestalthax.tar.gz -C /tmp/gestalthax_src
mkdir -p ~/ipad7/tools/gestalthax
cp /tmp/gestalthax_src/jbinit-gestalthax-main/gestaltpatcher ~/ipad7/tools/gestalthax/
md5sum ~/ipad7/tools/gestalthax/gestaltpatcher
# expected: 16436b4493a0e63ac772940f7d558bbe
```

`gestaltpatcher` is an arm64 Mach-O that must be copied to and executed on the
iPad (the script does that). Its source is `scripts/gestaltpatcher/patcher.m`
(upstream `hanakim3945/gestalt_hax`). It locates the two obfuscated keys
`vENa/R1xAXLobl8r3PBL6w` and `AQiIpW0UeYQKnhy2da7AXg` in
`/usr/lib/libMobileGestalt.dylib`, computes the cache offsets, and sets
`CacheData` bytes `0x8d8` (`EffectiveSecurityModeAp`) and `0x8d0`
(`EffectiveProductionStatusAp`) from `0x01` to `0x00`.

The patcher is not included in this repo as a binary. You can either grab the
prebuilt file from the repo (recommended, checksum above) or build it on a Mac
with Xcode:

```bash
xcrun clang -target arm64-apple-ios15.0 \
  -isysroot $(xcrun --sdk iphoneos --show-sdk-path) \
  -mios-version-min=15.0 -objc -framework Foundation \
  -o gestaltpatcher patcher.m
```

Pass the path to the scripts with `GESTALTPATCHER=/path/to/gestaltpatcher` or
copy it to `scripts/gestaltpatcher/gestaltpatcher` or
`~/ios-tools/setupbypass/gestaltpatcher`.

---

## 6. The image4 directory

`run_pongo_boot.sh` stage 1 needs three device-specific files:

```
$IMAGE4_DIR/<ECID>-iPad7,11-17.4-iBoot.img4    (570738 bytes)
$IMAGE4_DIR/<ECID>-iPad7,11-signed-SEP.img4    (1439729 bytes)
$IMAGE4_DIR/<ECID>-iPad7,11-17.4-SEP.im4p      (1357982 bytes)
```

They are written by `turdus_merula` during the restore/tethered-boot attempts:
the log lines are

```
SEP im4p saved to 'image4/<ECID>-iPad7,11-17.4-SEP.im4p'
SEP img4 saved to 'image4/<ECID>-iPad7,11-signed-SEP.img4'
iBoot img4 saved to 'image4/<ECID>-iPad7,11-17.4-iBoot.img4'
```

If you already have them in `turdus_m3rula/image4/`, point `IMAGE4_DIR` there
and keep them: they are the signed 17.4 iBoot and SEP personalized with this
device's ECID/nonces from the saved 17.4 blobs. If they are missing, run the
restore/boot step in section 7 once; it recreates them. Do not use image4
files from another device.

The files are used as follows by `turdusra1n -X`:

- `-t iBoot.img4`: signed iBoot used for the tethered boot
- `-i signed-SEP.img4`: signed SEP img4 for the SEPROM exploit
- `-p SEP.im4p`: SEP im4p payload for the SEPROM exploit

---

## 7. One-time tethered downgrade to 17.4 (skip if already done)

Skip this section if the iPad is already running the tethered 17.4 install
(device shows 17.4 / 21E219 and needs the host to boot every time). The working
downgrade on 2026-12-29 was:

### 7.1 Prerequisites

- 17.4 SHSH2 blobs saved for this ECID (they were in
  `~/ios-tools/Legacy-iOS-Kit/saved/shsh/`:
  `<ECID>-iPad7,11-17.4-21E219.shsh2`,
  `...-17.4-21E219-disk2-2026-12-29-0243.shsh2`,
  `...-17.4-21E219-cryptex-apticket.im4m`).
- IPSW at e.g. `~/Downloads/iPad_10.2_17.4_21E219_Restore.ipsw`.
- iPad in DFU (section 8).

### 7.2 Pwn DFU and restore

```bash
sudo systemctl stop usbmuxd 2>/dev/null || true
# (optional: run turdus_merula with default usbmuxd; usbmuxd is not needed for DFU)

cd ~/ipad7/tools/turdus_m3rula

# 1) checkm8 pwned DFU (05ac:1227 with PWND:[yolo] in the serial string)
timeout -k 5 150 ./bin/turdusra1n -D

# 2) tethered downgrade to 17.4 using the saved blobs
./bin/turdus_merula -o ~/Downloads/iPad_10.2_17.4_21E219_Restore.ipsw
```

Useful options from `./bin/turdus_merula -h`:

- `-o, --tethered`: restore to any official firmware without a matching TSS
  record; uses the latest signed SHSH as base (this is the flag used)
- `--load-shsh PATH`: load a custom SHSH file if your blobs are not picked up
  automatically
- `-i, --ecid ECID`, `-y, --no-input`, `-P, --plain-progress`
- `--override-kpf`, `--override-pongo`, `--override-ramdisk`,
  `--override-sep-racer`

Expected restore log markers (from the verified run):

```
idevicerestore_fork 1.0.0-git-a73b9de ...
Found device in DFU mode
ECID: <ECID>
Identified device as j171ap, iPad7,11
IPSW Product Version: 17.4
IPSW Product Build: 21E219 Major: 21
...
Loading overlay ramdisk...
Loaded embedded overlay ramdisk, length 1048632
Loading Pongo...
Loaded embedded Pongo, length 238128
Loading sep_racer...
Loaded embedded sep_racer module, length 1211568
Loading kpf...
Loaded embedded kpf module, length 92296
...
SEP im4p saved to 'image4/<ECID>-iPad7,11-17.4-SEP.im4p'
SEP img4 saved to 'image4/<ECID>-iPad7,11-signed-SEP.img4'
iBoot img4 saved to 'image4/<ECID>-iPad7,11-17.4-iBoot.img4'
...
iBoot img4 saved to 'image4/<ECID>-iPad7,11-17.4-iBoot.img4'
```

The restore erases all device data. Confirm `image4/` now contains the three
files listed in section 6 and keep them.

After the restore, the device crashes or reports a normal-mode error when it
tries to boot on its own; a tethered 17.4 install always needs host-supplied
iBoot and SEP. Put it back into DFU (section 8) and continue with section 9.

---

## 8. Put the iPad into DFU

On a Home-button iPad (iPad 7), from powered off or from any black screen:

1. Connect the USB cable to the Ubuntu host.
2. Hold Power + Home together for about 10 seconds until the screen goes black.
3. Release Power, keep holding Home for about 8 seconds.
4. Release Home.

Check from the host:

```bash
lsusb -d 05ac:
# expected: Bus 001 Device 0xx: ID 05ac:1227 Apple, Inc. Mobile Device (DFU Mode)
```

Notes:

- DFU cannot be re-entered over USB. If the device is in recovery mode
  (`05ac:1281`) or loops recovery/DFU, do the physical combo again.
- A stale DFU (device sitting at 05ac:1227 for a long time) can make checkm8
  fail with a sanity-check transfer error. Unplug/replug and repeat the combo
  for a fresh DFU.
- Keep other USB gadgets/volume monitors and old `iproxy`/`usbmuxd` instances
  out of the way. The udev rule from section 3.2 is required for PongoOS.
- `irecovery -q` (from Legacy-iOS-Kit `bin/linux/x86_64/irecovery`) shows
  `MODE: DFU`; a pwned device shows `PWND:[...]` in its serial string.

---

## 9. Boot into the palera1n rootless environment

The boot has two stages and one wait. You can run the whole thing with one
script; the individual commands are shown afterwards for troubleshooting.

### 9.1 One-command boot

```bash
cd ~/ipad7/ipad7-174-setup-bypass

ECID=<your-ecid> \
DEVICE=iPad7,11 \
BUILD=17.4 \
TURDUS_DIR=$HOME/ipad7/tools/turdus_m3rula \
IMAGE4_DIR=$HOME/ipad7/image4 \
ARTIFACTS=$HOME/ipad7/artifacts \
STABLE=15 \
./scripts/run_pongo_boot.sh
```

Expected output (timestamps vary; this is from the verified run):

```
18:01:41 DFU: 002: ID 05ac:1227 Apple, Inc. Mobile Device (DFU Mode)
18:01:58 turdus rc=0 (Found pongo mode device )
18:01:58 pongo_chain start
18:01:58 pongo bus=1 dev=9 mode=666
18:02:13 pongo stable for 15s (dev=9 mode=666)
18:02:13 opened pongo device
...
18:02:14 pongo_chain done
18:02:14 pongo_chain rc=0
18:02:14 monitoring USB...
18:02:50 usb: 12ab
18:02:50 NORMAL MODE 12ab
18:02:50 final usb: 010: ID 05ac:12ab Apple, Inc. iPad
```

The full PongoOS output between those lines is reproduced in section 17.

### 9.2 Stage 1: PongoOS via turdusra1n -X

What `run_pongo_boot.sh` runs when the device is in DFU and `05ac:4141` is not
already present:

```bash
timeout -k 5 90 ./bin/turdusra1n_nocancel \
  -t $IMAGE4_DIR/<ECID>-iPad7,11-17.4-iBoot.img4 \
  -i $IMAGE4_DIR/<ECID>-iPad7,11-signed-SEP.img4 \
  -p $IMAGE4_DIR/<ECID>-iPad7,11-17.4-SEP.im4p \
  -X </dev/null > /tmp/turdus_x_pongo.log 2>&1
```

`-X` means "run the SEPROM exploit only and exit before the kernel patch";
turdusra1n uploads its Pongo and `sep_racer`, sends the signed SEP and the SEP
im4p, performs the SEPROM exploit, and leaves the device in PongoOS at
`05ac:4141`.

Key log lines to expect in `/tmp/turdus_x_pongo.log`:

```
turdusra1n 1.1.1-db64bb80 (master)
Waiting for recovery or DFU mode device
Found DFU mode device
...
Applied FORCE_DFU patch
Checkmate?
Detected pwned DFU mode device
Sending boot image
boot image sent
Found download mode device
Sending pongo image
Found pongo mode device
Sent sep_racer (1211568 bytes)
Sent modload msg
Sent sepfw (1439729 bytes)
Sent sepfw msg
Sent sep (1357982 bytes)
Sent sep msg
Sent sep_flag msg
Sent pwn_seprom msg
```

If `turdusra1n` segfaults (`rc 139`) or the device drops off USB, the DFU entry
was stale or another process held the interface: replug, do a fresh physical
DFU, and retry. If the SEP exploit times out or errors, also retry from a fresh
DFU. When it succeeds the turdusra1n process exits rc 0 within about 15
seconds of the DFU start, and `lsusb -d 05ac:4141` shows PongoOS.

### 9.3 Stage 2: pongo_chain.py

`run_pongo_boot.sh` runs `pongo_chain.py` with exactly this argument list
(equivalent to the verified invocation):

```
--skip-sep-auto
--kpf $ARTIFACTS/kpf_tethered.bin --kpf-cmd modload --patch-cmd kpf-tethered
--kpf2 $ARTIFACTS/palera1n_kpf.bin --kpf2-cmd modload
--flags-cmd palera1n_flags --flags 0x40200002
--ramdisk $ARTIFACTS/palera1n_ramdisk.dmg --ramdisk-cmd ramdisk
--overlay $ARTIFACTS/palera1n_binpack.dmg --overlay-cmd overlay
--patch2-cmd kpf
--bootargs ""
--no-xfb
--boot-cmd bootux
--stable 15
```

What each step does on the device:

| PongoOS command | Meaning | Expected output |
| --- | --- | --- |
| flush | drain the shell prompt | `pongoOS>` |
| `fuse lock` | check lock state | `Fuses are already locked.` |
| upload `kpf_tethered.bin` + `modload` | load the 17.4 tethered KPF (kpf3) | `Loaded module kpf3-tethered-10.0,26.2` |
| `kpf-tethered` | apply the 17.4 tethered patchset (including AppleImage4 patch) | `Detected iBoot version: 10151.102.2`, `Detected Kernel version Darwin: 23.4.0 xnu: 10063.102.14.0.0~10 machine: 8010`, `KPF: Applied patchset in 95 ms` |
| upload `palera1n_kpf.bin` + `modload` | load palera1n's checkra1n-kpf2 | `Loaded module checkra1n-kpf2-12.0,16.4` |
| `palera1n_flags 0x40200002` | palera1n boot flags | `Setting palera1n_flags to 0x        40200002` |
| upload `palera1n_ramdisk.dmg` + `ramdisk` | install the palera1n rootless ramdisk | prompt |
| upload `palera1n_binpack.dmg` + `overlay` | install the binpack overlay | prompt |
| `kpf` | apply palera1n patchset, append paleinfo to ramdisk | many `KPF: Found ...` lines, `Allocated static region for overlay: 0x40783c000, sz: 0x32d6dd`, `KPF: root BSD Name unchanged`, `KPF: Found ramdisk, appending paleinfo`, `KPF: Applied patchset in 1040 ms` |
| `bootux` | boot XNU into the ramdisk environment | `USB error during 'bootux': [Errno 5] Input/Output Error` (expected; the device disconnects from PongoOS) |

Two details that matter:

- `--no-xfb` is intentional in this golden path (do not hand the framebuffer
  to XNU). `xfb` is only useful for reading verbose kernel/panic text on the
  screen.
- `--bootargs ""` means no `xargs` command is sent; PongoOS uses its default
  boot arguments. `debug=0x4 wdt=-1` is only for diagnosing panics: with those
  arguments a kernel panic halts the device with no USB at all instead of
  rebooting, and requires a physical power-off (see troubleshooting).
- `--stable 15` makes pongo_chain.py require the PongoOS USB node
  (`/dev/bus/usb/BBB/DDD`) to stay at the same bus/dev number and writable mode
  for 15 seconds before opening it. PongoOS re-enumerates by itself roughly
  17 s and 37 s after first appearing, so if you drive it by hand, wait 40 to
  45 seconds after `05ac:4141` appears (`STABLE=45` is a safe setting).

### 9.4 Stage 3: wait for normal mode

About 36 seconds after `bootux` the device re-enumerates as `05ac:12ab`
("iPad"). `run_pongo_boot.sh` polls `lsusb` for up to 60 seconds and stops
when it sees `12ab`. Check:

```bash
lsusb -d 05ac:
# expected: Bus 001 Device 010: ID 05ac:12ab Apple, Inc. iPad
```

Then make sure usbmuxd sees it:

```bash
systemctl status usbmuxd --no-pager
idevice_id -l
# expected: <UDID> (your UDID)
ideviceinfo -k ProductVersion -k BuildVersion 2>/dev/null | head
```

If `idevice_id -l` is empty, restart usbmuxd (`sudo systemctl restart
usbmuxd`) and try again.

---

## 10. SSH into the device (USB port 44)

The palera1n rootless ramdisk runs a dropbear SSH server on TCP port 44 of the
USB gadget. There is no IP network: `inetcat` (from libusbmuxd /
Legacy-iOS-Kit) bridges port 44 over the usbmuxd Unix socket.

`scripts/ssh44.sh` wraps the whole thing:

```bash
export LLK_BIN=$HOME/ios-tools/Legacy-iOS-Kit/bin/linux/x86_64
export SSH_TIMEOUT=25

# basic connectivity test (retry a few times right after boot; dropbear may
# still be starting)
until ./scripts/ssh44.sh 'echo ssh-ready' 2>/dev/null; do sleep 2; done
# expected: ssh-ready
```

Under the hood it runs:

```bash
timeout -k 3 25 \
  $LLK_BIN/sshpass -p alpine \
  $LLK_BIN/ssh \
    -o LogLevel=ERROR \
    -o StrictHostKeyChecking=no \
    -o UserKnownHostsFile=/dev/null \
    -o ProxyCommand="$LLK_BIN/inetcat 44" \
    -o ConnectTimeout=8 \
    -o NumberOfPasswordPrompts=1 \
    root@palera1n "$@"
```

- User: `root`, password: `alpine` (the palera1n rootless ramdisk default).
- `inetcat 44` must be reachable. If it is not in `$LLK_BIN`, install
  `libusbmuxd-tools` (`sudo apt install libusbmuxd-tools`), or set
  `INETCAT=/path/to/inetcat`.
- If `ssh44.sh` reports `Connection refused` or times out right after the
  device hit `12ab`, wait 5 to 15 seconds and retry; the ramdisk is still
  bringing up dropbear.
- If `inetcat` fails with "Could not connect to usbmuxd", usbmuxd is not
  running; restart it (section 3.4).
- Basic check:

```bash
./scripts/ssh44.sh 'uname -a; id; ls /var/mobile/Library/Preferences/com.apple.purplebuddy.plist'
```

---

## 11. Apply the Setup/Hello bypass

This section assumes the device is booted (section 9), usbmuxd is running, and
`ssh44.sh` works (section 10). Two independent changes are applied:

1. **Setup Assistant state keys** in `com.apple.purplebuddy` for user `mobile`:
   `SetupDone = true`, `SetupFinishedAllSteps = true`, `SetupVersion = 11`
   (integer). SpringBoard checks these once at startup. They are written both
   to the normal preferences and to the Managed Preferences copy, which takes
   precedence.
2. **GestaltHax MobileGestalt cache patch**: demotes `EffectiveSecurityModeAp`
   and `EffectiveProductionStatusAp` in the MobileGestalt cache `CacheData`
   from 1 to 0, so `mobileactivationd` reports the device as `Activated`.

Then the services are restarted and SpringBoard is relaunched.

### 11.1 Apply with the script (recommended)

```bash
cd ~/ipad7/ipad7-174-setup-bypass

GESTALTPATCHER=$HOME/ipad7/tools/gestalthax/gestaltpatcher \
BACKUP_DIR=$HOME/ipad7/backups \
./scripts/apply_setup_bypass.sh
```

What the script does, step by step:

1. Checks SSH and creates `/tmp/setupbypass` on the device.
2. Pulls the current `/var/mobile/Library/Preferences/com.apple.purplebuddy.plist`
   to `backups/purplebuddy_before_<timestamp>.plist` and merges the three keys
   on the host with `make_purplebuddy_plist.py` (binary plist, written to
   `backups/new_purplebuddy_<timestamp>.plist`). If the current plist cannot be
   read, it builds a minimal 3-key plist.
3. Pushes `new_purplebuddy.plist` and `gestaltpatcher` to `/tmp/setupbypass/`.
4. On the device (as root over SSH):
   - backs up the existing plist to `com.apple.purplebuddy.plist.bak_setupbypass`
     (once; only if the backup does not exist)
   - installs the merged plist to
     `/var/mobile/Library/Preferences/com.apple.purplebuddy.plist` and
     `/var/Managed Preferences/mobile/com.apple.purplebuddy.plist`
     (`chown mobile:mobile`, `chmod 600`)
   - copies the MobileGestalt cache to `/tmp/setupbypass/mg_before.plist`
     (if not already backed up), runs `/tmp/setupbypass/gestaltpatcher`, then
     fixes the file to `chown mobile:nobody`, `chmod 644` (the patcher rewrites
     the plist as XML and leaves it owned by root)
   - kills `cfprefsd`, `MobileGestaltHelper`, `mobileactivationd`, then after
     1 second kills `lockdownd` (launchd restarts them and they re-read the
     plists/cache)
5. Pulls `mg_before.plist` to `backups/mg_before_<timestamp>.plist` on the host
   so the original cache is not lost when the device's `/tmp` is cleared.
6. Waits up to 30 seconds for `ideviceinfo -k ActivationState` to print
   `Activated`. If it does not, the script stops without touching SpringBoard
   and exits non-zero.
7. Kills `Setup` and `budd`, restarts `SpringBoard`
   (`killall -9 SpringBoard`), waits 15 seconds, and runs
   `verify_bypass.sh`.

Expected tail of the script output:

```
== waiting for lockdownd to report Activated ==
ActivationState: Activated
== 6/6 kill Setup and restart SpringBoard ==
SpringBoard-restart-sent
waiting 15 s for SpringBoard ...
...
```

### 11.2 Apply manually (the exact commands)

If you prefer to do it command by command, or need to debug a step:

```bash
export LLK_BIN=$HOME/ios-tools/Legacy-iOS-Kit/bin/linux/x86_64
S=./scripts/ssh44.sh

# 1) staging dir + pull current purplebuddy plist
$S 'mkdir -p /tmp/setupbypass'
$S 'cat /var/mobile/Library/Preferences/com.apple.purplebuddy.plist' \
  > /tmp/purplebuddy_before.plist

# 2) build merged binary plist on host (device plutil cannot write to a file)
python3 ./scripts/make_purplebuddy_plist.py \
  --source /tmp/purplebuddy_before.plist \
  --out /tmp/new_purplebuddy.plist
# output: wrote /tmp/new_purplebuddy.plist (366 bytes)
#   SetupDone = True
#   SetupFinishedAllSteps = True
#   SetupVersion = 11

# 3) push new plist + gestaltpatcher
$S 'cat > /tmp/setupbypass/new_purplebuddy.plist' < /tmp/new_purplebuddy.plist
$S 'cat > /tmp/setupbypass/gestaltpatcher' < $GESTALTPATCHER

# 4) install plists (user prefs + managed prefs)
$S 'P=/var/mobile/Library/Preferences/com.apple.purplebuddy.plist; \
    M="/var/Managed Preferences/mobile/com.apple.purplebuddy.plist"; \
    [ -f "$P.bak_setupbypass" ] || cp -p "$P" "$P.bak_setupbypass"; \
    cat /tmp/setupbypass/new_purplebuddy.plist > "$P"; \
    chown mobile:mobile "$P"; chmod 600 "$P"; \
    mkdir -p "/var/Managed Preferences/mobile"; \
    cat /tmp/setupbypass/new_purplebuddy.plist > "$M"; \
    chown mobile:mobile "$M"; chmod 600 "$M"; \
    ls -ln "$P" "$M"'

# 5) patch MobileGestalt cache
$S 'MG=/var/containers/Shared/SystemGroup/systemgroup.com.apple.mobilegestaltcache/Library/Caches/com.apple.MobileGestalt.plist; \
    [ -f /tmp/setupbypass/mg_before.plist ] || cp -p "$MG" /tmp/setupbypass/mg_before.plist; \
    chmod 755 /tmp/setupbypass/gestaltpatcher; \
    /tmp/setupbypass/gestaltpatcher; \
    chown mobile:nobody "$MG"; chmod 644 "$MG"; \
    ls -ln "$MG"; wc -c "$MG"'
# expected after patch: 12915 bytes, owner mobile (501), group nobody, mode 644

# 6) save the cache backup on the host too
$S 'cat /tmp/setupbypass/mg_before.plist' > ~/ipad7/backups/mg_before.plist

# 7) restart the services that read the cache/plists
$S 'killall -9 cfprefsd; killall -9 MobileGestaltHelper mobileactivationd; \
    sleep 1; killall -9 lockdownd'
sleep 8
ideviceinfo -k ActivationState
# expected: Activated

# 8) only after Activated: kill Setup/budd and restart SpringBoard
$S 'killall -9 Setup; killall -9 budd; sleep 1; killall -9 SpringBoard'
```

Notes:

- Never run the device's own `plutil -p` or `plutil -o` for this: on this
  iOS build `plutil -p` is rejected and `plutil` cannot write a separate
  output file. Build the plist on the host with Python `plistlib`.
- `killall -9` prints an error if the process is not running (for example
  `budd` or `Setup` when SpringBoard is already past Setup); that is harmless.
- Direct plist edits leave `cfprefsd` holding cached values, hence the
  `killall -9 cfprefsd` and the service restarts. A full device reboot also
  clears the caches.
- The patcher's `NSLog` messages go to the device syslog, not to the SSH
  stdout, so a silent `gestaltpatcher` run with exit code 0 is normal. Check
  the result with `ls -ln`/`wc -c` on the cache and with
  `ideviceinfo -k ActivationState`.

---

## 12. Verify the bypass

```bash
cd ~/ipad7/ipad7-174-setup-bypass
./scripts/verify_bypass.sh
```

Expected results:

```
== host: ActivationState ==
  Activated
== host: com.apple.PurpleBuddy domain ==
  SetupDone: true
  SetupFinishedAllSteps: true
  SetupVersion: 11
  ...
== device: relevant processes ==
  ... SpringBoard
  ... lockdownd
  ... mobileactivationd
  ... MobileGestaltHelper
== device: bypass files ==
  -rw------- 1 501 501 ... /var/mobile/Library/Preferences/com.apple.purplebuddy.plist
  -rw------- 1 501 501 ... /var/Managed Preferences/mobile/com.apple.purplebuddy.plist
  -rw-r--r-- 1 501 4294967294 ... .../com.apple.MobileGestalt.plist
  12915 .../com.apple.MobileGestalt.plist
```

What matters:

- `ideviceinfo -k ActivationState` is `Activated` (before the patch it is
  `Unactivated`).
- `ps` has no `Setup` and no `budd`; `SpringBoard` is running.
- The MobileGestalt cache is 12915 bytes after the patch (the original binary
  plist is 8657 bytes; the patcher rewrites it as XML), owned by
  `mobile:nobody` (`501:4294967294` in `ls -n`), mode 644.
- The user prefs and Managed Preferences copies are 366 bytes, owned by
  `mobile:mobile`, mode 600.
- `ideviceinfo -q com.apple.PurpleBuddy` shows the three decision keys true.

Then look at the iPad screen: SpringBoard should show the Lock screen or Home
screen instead of Hello/Setup. (On this untethered-free setup the device is
still tethered: as long as it stays powered it remains booted; a reboot needs
the host boot from section 9 again.)

---

## 13. After a reboot (persistence and re-apply)

Both bypass changes are ordinary files on the Data volume:

- `/var/mobile/Library/Preferences/com.apple.purplebuddy.plist`
- `/var/Managed Preferences/mobile/com.apple.purplebuddy.plist`
- `/var/containers/Shared/SystemGroup/systemgroup.com.apple.mobilegestaltcache/Library/Caches/com.apple.MobileGestalt.plist`

So after a tethered reboot they normally survive. However, `gestaltd` /
`mobilegestaltd` may regenerate the MobileGestalt cache at boot, and the device
starts unactivated until the patched cache is loaded. The reboot procedure is:

1. Put the iPad into DFU (section 8).
2. Boot into the palera1n rootless environment (section 9). Wait for `12ab`,
   usbmuxd, and SSH port 44 (section 10).
3. Check the state:

```bash
cd ~/ipad7/ipad7-174-setup-bypass
ideviceinfo -k ActivationState
./scripts/ssh44.sh 'ls -ln /var/mobile/Library/Preferences/com.apple.purplebuddy.plist "/var/Managed Preferences/mobile/com.apple.purplebuddy.plist"'
```

4. If `ActivationState` is not `Activated`, or the cache was regenerated
   (size back to about 8657 or owner not `mobile:nobody`), re-run the apply:

```bash
GESTALTPATCHER=$HOME/ipad7/tools/gestalthax/gestaltpatcher \
BACKUP_DIR=$HOME/ipad7/backups \
./scripts/apply_setup_bypass.sh
```

The apply script is idempotent: it keeps the first `.bak_setupbypass`, merges
the keys into whatever plist is current, re-runs the patcher, fixes the cache
ownership, restarts the services, verifies `Activated`, and restarts
SpringBoard. Note that the device-side backup `/tmp/setupbypass/mg_before.plist`
is lost on reboot because `/tmp` is cleared; the host copies in `backups/` are
kept.

---

## 14. Revert the bypass

To return the device to the normal unactivated Setup flow while booted:

```bash
cd ~/ipad7/ipad7-174-setup-bypass

# use the host backup if the device /tmp was cleared by a reboot
MG_BACKUP=$HOME/ipad7/backups/mg_before.plist ./scripts/revert_bypass.sh
```

The script restores:

- `com.apple.purplebuddy.plist` from `.bak_setupbypass` (if present)
- deletes `/var/Managed Preferences/mobile/com.apple.purplebuddy.plist`
- the MobileGestalt cache from `/tmp/setupbypass/mg_before.plist` (pushed from
  `MG_BACKUP` if given), then `chown mobile:nobody`, `chmod 644`
- restarts `cfprefsd`, `MobileGestaltHelper`, `mobileactivationd`, `lockdownd`,
  `Setup`, `budd`, and `SpringBoard`

After the revert, `ideviceinfo -k ActivationState` returns to `Unactivated` and
Setup launches again on the next SpringBoard restart.

If you want to redo the bypass from scratch after a revert, run
`apply_setup_bypass.sh` again.

---

## 15. Troubleshooting

### 15.1 The iPad is not in DFU / `lsusb` shows something else

| `lsusb -d 05ac:` | State | Action |
| --- | --- | --- |
| `05ac:1227` | DFU | good, ready for section 9 |
| `05ac:1281` | Recovery mode | physical DFU combo (section 8); DFU cannot be entered over USB |
| `05ac:4141` | PongoOS | already uploaded; run only stage 2 (or just run `run_pongo_boot.sh`, it skips stage 1) |
| `05ac:12ab` | Normal boot / ramdisk | booted; go to section 10 |
| nothing | off, crashed, or halted | physical Power+Home force-off, then fresh DFU |

A boot-looping or crashed device can enumerate for less than a second per
cycle. Poll fast (`watch -n0.5 lsusb -d 05ac:`) or stabilise with a fresh
physical DFU.

### 15.2 turdusra1n fails or segfaults

- `rc 139` (segfault): use `bin/turdusra1n_nocancel` (section 5.4) and make
  sure stdin is `/dev/null`. Retry from a fresh DFU.
- `device busy or crashed` / sanity check transfer error: stale DFU. Unplug,
  replug, redo the physical combo.
- `This device is not supported` with a wrong CPID (for example 8030 instead
  of 8010): USB signal corruption; swap cable or port.
- The device drops off USB during the SEP exploit and never re-enumerates:
  physical Power+Home force-off, then fresh DFU. There is no USB-side reset
  for this state.
- Always check the log `/tmp/turdus_x_pongo.log` for the last line; the script
  prints the rc and greps for `Found pongo mode device` / `ERROR_CODE`.

### 15.3 PongoOS problems (`05ac:4141`)

- `pongo gone from usb` / bus-dev changes in the log: normal. PongoOS
  re-enumerates by itself about 17 s and 37 s after first appearing. Wait
  until the node is stable and writable; `--stable 15` in the golden path and
  `STABLE=45` for manual runs handle this.
- `claim_interface: Resource busy`: another program holds the interface
  (usually a leftover palera1n, turdusra1n, or an old pongo_chain). Kill stale
  processes, replug, fresh DFU. Do not run palera1n and pongo_chain at the
  same time.
- `set_configuration` / EACCES on `/dev/bus/usb/...`: the udev rule from 3.2 is
  missing, or udev has not applied it yet. Verify:

```bash
ls -l /dev/bus/usb/$(lsusb -d 05ac:4141 | sed -E 's/Bus ([0-9]+) Device ([0-9]+).*/\1\/\2/')
# expected mode crw-rw-rw- (666)
```

- `upload ... short bulk write` or USB errors mid-upload: cable/hub issue or a
  stale Pongo; replug, fresh DFU, retry.

### 15.4 The device panicked and dropped back to recovery

If you used `debug=0x4` or verbose boot during debugging, a kernel panic
halts with no USB at all (no recovery 1281 either). Only a physical Power+Home
force-off brings it back. For the working boot path keep `--bootargs ""` and
`--no-xfb` (do not send `xargs -v wdt=-1 debug=0x4`, do not send `xfb` unless
you specifically want on-screen verbose/panic text). The golden path in this
repo boots the same 17.4 kernel with the tethered KPF + palera1n KPF/ramdisk/
binpack without panicking.

### 15.5 `bootux` returns `[Errno 5] Input/Output Error`

Expected. The USB connection is torn down as XNU takes over. `pongo_chain.py`
treats this as success for `bootux` and reports `pongo_chain rc=0`; the device
re-enumerates as `05ac:12ab` about 36 seconds later.

### 15.6 `idevice_id -l` is empty / `ideviceinfo` cannot find the device

- The device is in DFU, PongoOS, or still booting: usbmuxd only sees
  `05ac:12ab`.
- usbmuxd was killed or is not running:

```bash
pgrep -a usbmuxd
systemctl status usbmuxd --no-pager
sudo systemctl restart usbmuxd
```

- A usbmuxd started manually as a normal user fails with "Could not open
  lockfile"; do not start it that way, use systemd or root.

### 15.7 `ssh44.sh` fails

- `inetcat not found`: set `LLK_BIN` to the Legacy-iOS-Kit `bin/linux/x86_64`
  directory or `INETCAT=/path/to/inetcat`, or `sudo apt install
  libusbmuxd-tools`.
- `sshpass` or `ssh` not found: `sudo apt install -y sshpass openssh-client`.
- Connection refused/timeout: the ramdisk is still starting dropbear, or
  usbmuxd is not running. Wait a few seconds and retry; check `idevice_id -l`.
- `Host key verification failed`: not an issue with the default options
  (`StrictHostKeyChecking=no`, `UserKnownHostsFile=/dev/null`).
- Commands that take longer than 25 seconds fail because `SSH_TIMEOUT`
  defaults to 25 (the `timeout` wrapper kills the command). Increase it:
  `SSH_TIMEOUT=60 ./scripts/ssh44.sh '...'`.

### 15.8 Setup still appears after the patch

Check in this order:

1. `ideviceinfo -k ActivationState`: must be `Activated`. If it is still
   `Unactivated`:
   - confirm the cache size is 12915 bytes and owner `mobile:nobody`, mode 644
   - confirm the patcher actually ran (`echo $?` was 0) and the cache backup
     is from this boot
   - restart the services again:
     `./scripts/ssh44.sh 'killall -9 MobileGestaltHelper mobileactivationd; sleep 1; killall -9 lockdownd'`
     and wait 5 to 10 seconds before checking
2. Only after `Activated`, check the purplebuddy plists exist with the three
   keys (use `ideviceinfo -q com.apple.PurpleBuddy` from the host; the device
   plutil is unreliable for this)
3. Then restart SpringBoard again:
   `./scripts/ssh44.sh 'killall -9 Setup; killall -9 budd; sleep 1; killall -9 SpringBoard'`

If Setup was on screen when the keys were written, it can switch panes or
relaunch once; the reliable sequence is: keys + cache patch -> Activated ->
kill Setup and SpringBoard -> SpringBoard starts and stays out of Setup.

### 15.9 Device-specific values

All device identifiers in this guide are redacted placeholders (`<ECID>`,
`<UDID>`, `<serial>`) for the reference iPad 7 (iPad7,11). For your own iPad 7
you must regenerate:

- the 17.4 SHSH2 blobs and the `image4/` signed iBoot/SEP for that ECID
- the `ECID` / `DEVICE` / `BUILD` / `IMAGE4_DIR` variables for
  `run_pongo_boot.sh`
- never reuse blobs or image4 files across devices

The scripts do not modify serial numbers, ECIDs, or device identity.

---

## 16. Device file reference

| Path on iPad | Purpose | Backup |
| --- | --- | --- |
| `/var/mobile/Library/Preferences/com.apple.purplebuddy.plist` | Setup Assistant state keys, user `mobile` | `.bak_setupbypass` next to it (first apply); host `backups/purplebuddy_before_*.plist` |
| `/var/Managed Preferences/mobile/com.apple.purplebuddy.plist` | managed prefs override (wins over the user plist) | deleted on revert |
| `/var/containers/Shared/SystemGroup/systemgroup.com.apple.mobilegestaltcache/Library/Caches/com.apple.MobileGestalt.plist` | MobileGestalt cache (`CacheData` patched at 0x8d0/0x8d8) | device `/tmp/setupbypass/mg_before.plist` (cleared on reboot); host `backups/mg_before_*.plist` |
| `/tmp/setupbypass/gestaltpatcher` | GestaltHax binary pushed by apply script | host repo/tools |
| `/tmp/setupbypass/new_purplebuddy.plist` | staged plist | host `backups/new_purplebuddy_*.plist` |

Reference sizes from the verified run: original binary MobileGestalt cache
8657 bytes; patched XML cache 12915 bytes; merged purplebuddy plist 366 bytes;
original user purplebuddy plist 388 bytes.

---

## 17. Full verified log of the working boot

These are the real logs from the successful boot on 2026-12-29.

### 17.1 `/tmp/turdus_x_pongo.log` (key lines)

```
turdusra1n 1.1.1-db64bb80 (master)
[18:01:41] Waiting for recovery or DFU mode device
[18:01:41] Found DFU mode device
[18:01:41] checkm8 reset stage
[18:01:41] checkm8 setup stage
[18:01:41] Entered initial checkm8 state after 1 steps
[18:01:41] Stalled input endpoint after 1 steps
[18:01:41] checkm8 trigger stage
[18:01:41] Applied ROM shellcode length patch
[18:01:41] Applied shellcode length patch
[18:01:41] Applied pf hook
[18:01:41] Applied pf flag: 0xd
[18:01:41] Applied FORCE_DFU patch
[18:01:41] Resolved branch destination
[18:01:42] Checkmate?
[18:01:42] Detected pwned DFU mode device
[18:01:42] Sending boot image
[18:01:44] boot image sent
[18:01:49] Found download mode device
[18:01:49] Sending pongo image
[18:01:51] Found pongo mode device
[18:01:51] Sent sep_racer (1211568 bytes)
[18:01:51] Sent modload msg
[18:01:51] Sent sepfw (1439729 bytes)
[18:01:51] Sent sepfw msg
[18:01:51] Sent sep (1357982 bytes)
[18:01:51] Sent sep msg
[18:01:51] Sent sep_flag msg
[18:01:51] Sent pwn_seprom msg
```

### 17.2 PongoOS chain log (from the run wrapper, abridged)

```
18:01:41 DFU: 002: ID 05ac:1227 Apple, Inc. Mobile Device (DFU Mode)
18:01:58 turdus rc=0 (Found pongo mode device )
18:01:58 pongo_chain start
18:01:58 pongo bus=1 dev=9 mode=666
18:02:13 pongo stable for 15s (dev=9 mode=666)
18:02:13 opened pongo device
18:02:13 >>> (flush output)
18:02:13 <<< done: (flush)
18:02:13 >>> fuse lock
Fuses are already locked.
pongoOS> 18:02:13 <<< done: fuse lock
18:02:13 skipping sep auto
18:02:13 upload .../kpf_tethered.bin (92296 bytes)
18:02:13   92296/92296
18:02:13 upload complete (92296 bytes)
18:02:13 >>> modload
[modload_macho:i] Attempting to load a module
[modload_macho:+] Loaded module kpf3-tethered-10.0,26.2
...
pongoOS> 18:02:13 <<< done: modload
18:02:13 >>> kpf-tethered
Detected iBoot version: 10151.102.2
Detected Kernel version Darwin: 23.4.0 xnu: 10063.102.14.0.0~10 machine: 8010
KPF: Found shellcode area
KPF: Found AppleImage4 patch
KPF: Applied patchset in 95 ms
pongoOS> 18:02:13 <<< done: kpf-tethered
18:02:13 upload .../palera1n_kpf.bin (127808 bytes)
18:02:13   127808/127808
18:02:13 upload complete (127808 bytes)
18:02:13 >>> modload
[modload_macho:i] Attempting to load a module
[modload_macho:+] Loaded module checkra1n-kpf2-12.0,16.4
...
pongoOS> 18:02:13 <<< done: modload
18:02:13 >>> palera1n_flags 0x40200002
Setting palera1n_flags to 0x        40200002
pongoOS> 18:02:13 <<< done: palera1n_flags 0x40200002
18:02:13 upload .../palera1n_ramdisk.dmg (2097152 bytes)
18:02:13 upload complete (2097152 bytes)
18:02:13 >>> ramdisk
pongoOS> 18:02:13 <<< done: ramdisk
18:02:13 upload .../palera1n_binpack.dmg (3331805 bytes)
18:02:13 upload complete (3331805 bytes)
18:02:13 >>> overlay
pongoOS> 18:02:13 <<< done: overlay
18:02:13 >>> kpf
Detected Kernel version Darwin: 23.4.0 xnu: 10063.102.14.0.0~10 machine: 8010
KPF: Found shellcode area
KPF: Found task_conversion_eval
...
KPF: Found mach_vm_allocate_kernel
KPF: Found copyout
KPF: Found mdevremoveall
...
Allocated static region for overlay: 0x40783c000, sz: 0x32d6dd
KPF: root BSD Name unchanged
KPF: Found ramdisk, appending paleinfo
KPF: Applied patchset in 1040 ms
pongoOS> 18:02:14 <<< done: kpf
18:02:14 sending bootux
18:02:14 >>> bootux
18:02:14 USB error during 'bootux': [Errno 5] Input/Output Error
18:02:14 <<< done: bootux
18:02:14 pongo_chain done
18:02:14 pongo_chain rc=0
18:02:14 monitoring USB...
18:02:50 usb: 12ab
18:02:50 NORMAL MODE 12ab
18:02:50 final usb: 010: ID 05ac:12ab Apple, Inc. iPad
```

The palera1n KPF `kpf` step prints a long list of `KPF: Found ...` lines
(shellcode area, task_conversion_eval, convert_port_to_map, dyld, shared
region root dir, NVRAM unlock, IOMemoryDescriptor, trustcache, developer mode,
launch constraints, KDI, VFS, APFS mount, AMFI execve hook, AMFI mac_syscall,
AMFI hashtype check, protobox, mach traps, tfp0, sbops, ret0 gadget,
zalloc_ro_mut, vm_fault_enter, vm_map_protect, vnode_getpath, mac_mount,
dounmount, vnode_getattr, vnop_rootvp_auth, load_init_program_at_path,
mac_execve, current_map_offset, vm_map_page_size, mach_vm_allocate_kernel,
copyout, mdevremoveall); all of them are expected.

---

## 18. Credits and sources

This guide documents a working combination of existing community tools and
research. All credit to the original authors:

- palera1n (rootless, v2.4): https://github.com/palera1n/palera1n and
  https://palera.in
- checkra1n / checkm8: https://checkra.in
- turdusra1n / turdus_merula (turdus_m3rula, sep.lol):
  https://sep.lol and https://github.com/turdus-m3rula/idevicerestore_fork/issues
- Legacy-iOS-Kit (inetcat, irecovery, tsschecker, img4tool):
  https://github.com/LukeZGD/Legacy-iOS-Kit
- gaster (reference during development): https://github.com/verygenericname/gaster
- GestaltHax originally by hanakim3945: https://github.com/hanakim3945/gestalt_hax
- jbinit-gestalthax packaging (prebuilt `gestaltpatcher`):
  https://github.com/sen0rxol0/jbinit-gestalthax
- palera1n KPF/artifact CDN:
  https://cdn.nickchan.lol/palera1n/artifacts/kpf/iOS15/Pongo.bin
- Apple Wiki SSH ramdisk background: https://theapplewiki.com/wiki/SSH_Ramdisk
- Setup Assistant state keys (`SetupDone`, `SetupFinishedAllSteps`,
  `SetupVersion` = `BYBuddyDoneKey`, `BYBuddyFinishedInitialRunKey`,
  `BYBuddyIOSVersionKey`): SetupAssistant.framework exports, as documented in
  community guest-setup-skip research

Background on why the two changes are both needed:

- `SetupDone` / `SetupFinishedAllSteps` / `SetupVersion=11` stop Setup from
  running after SpringBoard restarts, but only on an activated device;
  community notes state plainly: "The skip does not check activation. On an
  unactivated guest SpringBoard still needs activation."
- Demoting `EffectiveProductionStatusAp` and `EffectiveSecurityModeAp` in the
  MobileGestalt cache makes `mobileactivationd` treat the device as activated
  without contacting Apple, which is the "hacktivation" behavior GestaltHax
  was written for.

License: MIT for the scripts and documentation in this repository. The
third-party binaries and payloads remain under their own licenses and are not
redistributed here.
