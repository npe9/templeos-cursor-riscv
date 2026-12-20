#!/usr/bin/env python3
"""The host's half of tests/m68k/kernel/kernel_disk.hc.

  disk_img.py make FILE      write the image: SECTORS sectors of pat()
  disk_img.py check FILE     exit 0 if the guest wrote exactly sector WR, complemented
Anything else is printed and exits 1.
"""
import sys

SECTORS, WR = 3001, 515


def pat(s: int) -> bytes:
    return bytes((s * 167 + (i & 1) * (s >> 8) * 59 + i * 13 + (i >> 8) * 5) & 0xFF for i in range(512))


def main() -> int:
    mode, path = sys.argv[1:]
    img = [pat(s) for s in range(SECTORS)]
    if len(set(img)) != SECTORS:
        print("two sectors have the same pattern")
        return 1
    if mode == "make":
        with open(path, "wb") as f:
            f.write(b"".join(img))
        return 0
    if mode != "check":
        print(f"unknown mode {mode}")
        return 1
    clean = img[WR]
    img[WR] = bytes(b ^ 0xFF for b in clean)
    with open(path, "rb") as f:
        got = f.read()
    if len(got) != SECTORS * 512:
        print(f"image is {len(got)} bytes, not {SECTORS * 512}")
        return 1
    bad = [s for s in range(SECTORS) if got[s * 512 : s * 512 + 512] != img[s]]
    if bad == [WR] and got[WR * 512 : WR * 512 + 512] == clean:
        print(f"sector {WR} was never written")
        return 1
    if bad:
        print(f"{len(bad)} wrong sector(s), first {bad[:8]}")
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main())
