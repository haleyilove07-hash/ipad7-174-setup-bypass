#!/usr/bin/env python3
"""Extract the palera1n v2.4 rootless resources that pongo_chain.py uploads.

The palera1n binary embeds three Payloads used by the PongoOS chain:
  palera1n_kpf.bin       LZMA-alone stream, 127808 B, md5 8893770243c570d6f65e27002a4da5c5
  palera1n_ramdisk.dmg   LZMA-alone stream, 2097152 B, md5 d63188c38103a44dccfda8959aec3765
  palera1n_binpack.dmg   raw UDZO HFS disk image, 3331805 B, md5 a6e9da1d27d36a3a925cbe719028c7e2
  palera1n_Pongo.bin     raw blob, 248568 B, md5 e6b2ae0a1aeb251ee2305b185381016f (reference only)

Offsets below are tied to the palera1n v2.4 ELF (5042624 bytes):
  md5    52ad0edf369e8944a7485f624389406e
  sha256 ea531df933c0c8edab25ecb8f43faedd010177484482bb3744eaa4cf1cd48658
If your binary has a different hash, the script refuses to run instead of
slicing garbage.

Usage:
  ./extract_palera1n_artifacts.py path/to/palera1n output_dir
"""
import argparse
import hashlib
import lzma
import os
import sys

PALERA1N_MD5 = "52ad0edf369e8944a7485f624389406e"
PALERA1N_SIZE = 5042624

# (name, file_offset, compressed_or_raw_length, expected_md5, kind)
BLOBS = [
    ("palera1n_ramdisk.dmg", 0xC8720, 54688, "d63188c38103a44dccfda8959aec3765", "lzma"),
    ("palera1n_kpf.bin", 0xD5CE0, 30850, "8893770243c570d6f65e27002a4da5c5", "lzma"),
    ("palera1n_binpack.dmg", 0xDD580, 3331805, "a6e9da1d27d36a3a925cbe719028c7e2", "raw"),
    ("palera1n_Pongo.bin", 0x492178, 248568, "e6b2ae0a1aeb251ee2305b185381016f", "raw"),
]


def main():
    ap = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    ap.add_argument("binary", help="path to palera1n v2.4")
    ap.add_argument("output_dir", help="directory to write extracted resources into")
    args = ap.parse_args()

    with open(args.binary, "rb") as f:
        data = f.read()
    md5 = hashlib.md5(data).hexdigest()
    sha256 = hashlib.sha256(data).hexdigest()
    print("input: %s (%d bytes)" % (args.binary, len(data)))
    print("  md5    %s" % md5)
    print("  sha256 %s" % sha256)
    if len(data) != PALERA1N_SIZE or md5 != PALERA1N_MD5:
        sys.exit(
            "unsupported palera1n binary; offsets are for v2.4 "
            "(md5 %s, sha256 ea531df933c0c8edab25ecb8f43faedd010177484482bb3744eaa4cf1cd48658)" % PALERA1N_MD5)

    # sanity checks for the raw blobs
    koly = data.find(b"koly", 0xDD580, 0xDD580 + 3331805)
    if koly != 0xDD580 + 3331805 - 512:
        sys.exit("binpack koly trailer not where expected (0x%x); wrong binary layout" % koly)
    if data[0xC8720:0xC8720 + 5] != b"\x5d\x00\x00\x80\x00":
        sys.exit("ramdisk LZMA stream header not found at 0xc8720")
    if data[0xD5CE0:0xD5CE0 + 5] != b"\x5d\x00\x00\x80\x00":
        sys.exit("kpf LZMA stream header not found at 0xd5ce0")

    os.makedirs(args.output_dir, exist_ok=True)
    for name, off, length, want_md5, kind in BLOBS:
        chunk = data[off:off + length]
        if len(chunk) != length:
            sys.exit("%s: binary truncated (wanted %d bytes at 0x%x)" % (name, length, off))
        if kind == "lzma":
            dec = lzma.LZMADecompressor(format=lzma.FORMAT_ALONE)
            out = dec.decompress(chunk)
            if not dec.eof or dec.unused_data:
                sys.exit("%s: LZMA stream did not end cleanly (eof=%s unused=%d)" % (
                    name, dec.eof, len(dec.unused_data)))
        else:
            out = chunk
        got_md5 = hashlib.md5(out).hexdigest()
        if got_md5 != want_md5:
            sys.exit("%s: md5 %s != expected %s" % (name, got_md5, want_md5))
        path = os.path.join(args.output_dir, name)
        with open(path, "wb") as f:
            f.write(out)
        print("wrote %s (%d bytes, md5 %s)" % (path, len(out), got_md5))
    return 0


if __name__ == "__main__":
    sys.exit(main())
