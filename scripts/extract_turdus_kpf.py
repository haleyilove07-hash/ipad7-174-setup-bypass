#!/usr/bin/env python3
"""Extract kpf_tethered.bin (and other zstd-embedded payloads) from turdusra1n.

turdusra1n stores its PongoOS modules as raw zstd frames inside .rodata.
All frames are independent and carry a content size, so scanning the ELF for
the zstd magic (28 b5 2f fd), asking libzstd for each frame's compressed size
and decompressing it recovers every embedded module.

Verified against turdusra1n 1.1.1 (5565184 bytes):
  md5 22c36264e4c18a8b15ad2869db66ee25  bin/turdusra1n
  md5 925742e3fb30b9ea3d2d946e15f21635  bin/turdusra1n_nocancel (same build)

Usage:
  ./extract_turdus_kpf.py path/to/turdusra1n output_dir

Writes:
  kpf_tethered.bin        92296 B  md5 33650b67567a13b140957cc7b41f3c02  (required)
  checkra1n_kpf.raw       92152 B  md5 88c50dcfed149e7c40b910583960b2b5  (reference)
  checkra1n_ramdisk.dmg 1048576 B  md5 6fb57330de30d1a26301018894a95046  (reference)
  Pongo.bin              238128 B  md5 dbfd2618be9cc3064a1b951c9345a3b9  (reference)
  sep_racer.bin         1211568 B  md5 7126bc0c1c8a45c4d57d303cfde25b0a  (reference)
"""
import argparse
import ctypes
import ctypes.util
import hashlib
import os
import sys

ZSTD_MAGIC = b"\x28\xb5\x2f\xfd"
KPF_MD5 = "33650b67567a13b140957cc7b41f3c02"
KPF_MARKER = b"kpf3-tethered"

KNOWN_OUTPUTS = [
    ("checkra1n_kpf.raw", 92152),
    ("checkra1n_ramdisk.dmg", 1048576),
    ("Pongo.bin", 238128),
    ("sep_racer.bin", 1211568),
    ("kpf_tethered.bin", 92296),
]


def load_zstd():
    name = ctypes.util.find_library("zstd")
    if not name:
        sys.exit("libzstd not found; install it with: sudo apt install libzstd1")
    lib = ctypes.CDLL(name)
    lib.ZSTD_findFrameCompressedSize.restype = ctypes.c_size_t
    lib.ZSTD_findFrameCompressedSize.argtypes = [ctypes.c_void_p, ctypes.c_size_t]
    lib.ZSTD_getFrameContentSize.restype = ctypes.c_ulonglong
    lib.ZSTD_getFrameContentSize.argtypes = [ctypes.c_void_p, ctypes.c_size_t]
    lib.ZSTD_decompress.restype = ctypes.c_size_t
    lib.ZSTD_decompress.argtypes = [
        ctypes.c_void_p, ctypes.c_size_t, ctypes.c_void_p, ctypes.c_size_t,
    ]
    lib.ZSTD_isError.restype = ctypes.c_uint
    lib.ZSTD_isError.argtypes = [ctypes.c_size_t]
    return lib


def decompress_frame(lib, data, offset):
    remaining = len(data) - offset
    src = ctypes.create_string_buffer(data[offset:], remaining)
    fsize = lib.ZSTD_findFrameCompressedSize(src, remaining)
    if lib.ZSTD_isError(fsize):
        return None
    csize = lib.ZSTD_getFrameContentSize(src, remaining)
    if csize >= (1 << 63) or csize == 0:
        return None
    dst = ctypes.create_string_buffer(csize)
    got = lib.ZSTD_decompress(dst, csize, src, fsize)
    if lib.ZSTD_isError(got) or got != csize:
        return None
    return int(fsize), dst.raw


def scan_frames(data):
    lib = load_zstd()
    frames = []
    pos = 0
    while True:
        pos = data.find(ZSTD_MAGIC, pos)
        if pos < 0:
            break
        res = decompress_frame(lib, data, pos)
        if res is not None:
            csize, out = res
            frames.append((pos, csize, out))
        pos += 1
    return frames


def main():
    ap = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    ap.add_argument("binary", help="path to turdusra1n (or turdusra1n_nocancel)")
    ap.add_argument("output_dir", help="directory to write extracted payloads into")
    args = ap.parse_args()

    with open(args.binary, "rb") as f:
        data = f.read()
    print("input: %s (%d bytes, md5 %s)" % (
        args.binary, len(data), hashlib.md5(data).hexdigest()))

    frames = scan_frames(data)
    if not frames:
        sys.exit("no zstd frames found in %s" % args.binary)

    print("found %d zstd frame(s):" % len(frames))
    for off, csize, out in frames:
        print("  file offset 0x%x  compressed %d  decompressed %d  md5 %s  head %s" % (
            off, csize, len(out), hashlib.md5(out).hexdigest(), out[:4].hex()))

    kpf = None
    for off, csize, out in frames:
        if KPF_MARKER in out or hashlib.md5(out).hexdigest() == KPF_MD5:
            kpf = (off, out)
            break
    if kpf is None:
        sys.exit("no frame contained %r or matched md5 %s; wrong turdusra1n build?" % (
            KPF_MARKER, KPF_MD5))

    os.makedirs(args.output_dir, exist_ok=True)
    by_size = {}
    for off, csize, out in frames:
        by_size.setdefault(len(out), []).append(out)

    kpf_path = os.path.join(args.output_dir, "kpf_tethered.bin")
    with open(kpf_path, "wb") as f:
        f.write(kpf[1])
    print("wrote %s (%d bytes, md5 %s)" % (
        kpf_path, len(kpf[1]), hashlib.md5(kpf[1]).hexdigest()))

    for name, size in KNOWN_OUTPUTS:
        if name == "kpf_tethered.bin":
            continue
        outs = by_size.get(size)
        if not outs:
            continue
        path = os.path.join(args.output_dir, name)
        with open(path, "wb") as f:
            f.write(outs[0])
        print("wrote %s (%d bytes, md5 %s)" % (
            path, size, hashlib.md5(outs[0]).hexdigest()))
    return 0


if __name__ == "__main__":
    sys.exit(main())
