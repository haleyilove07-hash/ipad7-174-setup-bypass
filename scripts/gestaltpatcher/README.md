# gestaltpatcher (GestaltHax) source

`patcher.m` is the original GestaltHax patcher source from
https://github.com/hanakim3945/gestalt_hax as packaged in the
`sen0rxol0/jbinit-gestalthax` repository
(https://github.com/sen0rxol0/jbinit-gestalthax). It is included here for
reference with its original header comment intact.

It is an arm64 iOS program that:

1. Locates the obfuscated strings `vENa/R1xAXLobl8r3PBL6w` and
   `AQiIpW0UeYQKnhy2da7AXg` in `/usr/lib/libMobileGestalt.dylib` to compute the
   CacheData offsets (`0x8d0` and `0x8d8`).
2. Reads the MobileGestalt cache plist
   `/var/containers/Shared/SystemGroup/systemgroup.com.apple.mobilegestaltcache/Library/Caches/com.apple.MobileGestalt.plist`,
   clears the two CacheData bytes (`EffectiveProductionStatusAp`,
   `EffectiveSecurityModeAp`) from `0x01` to `0x00`, and writes the plist back
   as XML.
3. Leaves the rewritten cache owned by `root:nobody`; the apply script fixes it
   to `mobile:nobody` mode 644.

## Prebuilt binary

The apply script does not build the patcher on the Linux host. Use the
prebuilt `gestaltpatcher` from the `sen0rxol0/jbinit-gestalthax` repository
(named `gestaltpatcher` in that repo root):

- size: 69408 bytes
- md5: `16436b4493a0e63ac772940f7d558bbe`
- sha256: `74e90c8a44891405b8dc0d63a10aae8499458323435a54bc1b131f1ce0d7bae0`

Place it at `scripts/gestaltpatcher/gestaltpatcher`,
`~/ios-tools/setupbypass/gestaltpatcher`, or pass
`GESTALTPATCHER=/path/to/gestaltpatcher` to `apply_setup_bypass.sh`.

The binary is intentionally not committed to this repository (see
`.gitignore` and the README credit section).

## Build from source (macOS with Xcode only)

```bash
xcrun clang -target arm64-apple-ios15.0 \
  -isysroot $(xcrun --sdk iphoneos --show-sdk-path) \
  -mios-version-min=15.0 -objc -framework Foundation \
  -o gestaltpatcher patcher.m
```
