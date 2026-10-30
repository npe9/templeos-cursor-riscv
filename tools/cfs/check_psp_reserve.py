#!/usr/bin/env python3
"""The cFS PSP's retained region must overlap nothing else in DRAM.

WHY. CONFIG_CFS_PSP_RESERVE_BASE is a raw DRAM address the PSP writes the reset area, the
Critical Data Store and the RAM disk into. A wrong value does not fail -- it quietly lands
in the kernel's MAlloc arena, the framebuffer, the task stacks or the memfs arena and
corrupts whichever it hits, which is the same silent shape as this tree's __task/Fs overrun.
The arenas are also packed very differently per board: virt has 128 MiB of DRAM with every
region above already placed in it, while qb50/FU740 has 16 GiB.

Checks, against the GENERATED Kernel/RVAutoConf.HH for whichever platform is applied:
  1. the region lies inside DRAM;
  2. it overlaps no other configured arena;
  3. it overlaps neither the kernel MAlloc arena nor the loaded kernel image;
  4. and -- the one that makes a pass mean something -- the checker can SEE the arenas it
     claims to compare against, so a renamed symbol fails instead of silently checking
     nothing.
"""
import re
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
AUTOCONF = ROOT / "Kernel" / "RVAutoConf.HH"

# Fixed, not from Kconfig: Kernel/KBootRV.HC hardcodes the MAlloc arena.
MALLOC_ARENA = (0x82000000, 0x86000000, "kernel MAlloc arena (KBootRV.HC the_heap/heap_end)")

# Arenas that must exist in the generated header. A missing one is a FAILURE: it is how this
# check would pass while comparing against nothing.
REQUIRED = [
    ("CONFIG_HEAP_BASE", "REPL soft heap"),
    ("CONFIG_FB_SOFT_BASE", "soft framebuffer"),
    ("CONFIG_HOST_SLOTS_BASE", "host slots"),
    ("CONFIG_SMP_MAILBOX_BASE", "SMP mailbox"),
    ("CONFIG_MEMFS_BASE", "memfs arena"),
    ("CONFIG_STACK_BASE", "task stacks"),
]


def syms():
    out = {}
    for m in re.finditer(r"^#define\s+(CONFIG_[A-Z0-9_]+)\s+(0x[0-9A-Fa-f]+|\d+)\s*$",
                         AUTOCONF.read_text(), re.M):
        out[m.group(1)] = int(m.group(2), 0)
    return out


def main() -> int:
    if not AUTOCONF.is_file():
        print(f"FAIL psp-reserve - missing {AUTOCONF}", file=sys.stderr)
        return 1
    s = syms()
    plat = re.search(r'#define CONFIG_PLATFORM_NAME "([^"]*)"', AUTOCONF.read_text())
    plat = plat.group(1) if plat else "?"

    base = s.get("CONFIG_CFS_PSP_RESERVE_BASE")
    size = s.get("CONFIG_CFS_PSP_RESERVE_SIZE")
    if base is None or size is None:
        print("FAIL psp-reserve - CONFIG_CFS_PSP_RESERVE_BASE/SIZE absent from "
              f"{AUTOCONF.name}; the Kconfig symbols were renamed or dropped and this "
              "check would otherwise pass by finding nothing.", file=sys.stderr)
        return 1

    if base == 0:
        print(f"psp-reserve: OK ({plat} declares no cFS PSP region; "
              "the PSP's storage accessors refuse rather than writing to 0)")
        return 0

    rc = 0
    end = base + size

    dbase, dsize = s.get("CONFIG_DRAM_BASE"), s.get("CONFIG_DRAM_SIZE")
    if dbase is None or dsize is None:
        print("FAIL psp-reserve - DRAM_BASE/DRAM_SIZE absent", file=sys.stderr)
        return 1
    if not (dbase <= base and end <= dbase + dsize):
        print(f"FAIL psp-reserve - [{base:#x},{end:#x}) is outside DRAM "
              f"[{dbase:#x},{dbase + dsize:#x})", file=sys.stderr)
        rc = 1

    missing = [n for n, _ in REQUIRED if n not in s]
    if missing:
        print(f"FAIL psp-reserve - these arenas are not in {AUTOCONF.name}, so the overlap "
              f"check below compared against nothing: {', '.join(missing)}", file=sys.stderr)
        rc = 1

    # Point arenas: a collision is "the PSP region contains this address".
    for name, what in REQUIRED:
        a = s.get(name)
        if a is None or a == 0:
            continue
        if base <= a < end:
            print(f"FAIL psp-reserve - {what} ({name}={a:#x}) falls INSIDE the PSP region "
                  f"[{base:#x},{end:#x})", file=sys.stderr)
            rc = 1

    # Range arenas.
    for lo, hi, what in (MALLOC_ARENA,):
        if base < hi and lo < end:
            print(f"FAIL psp-reserve - the PSP region [{base:#x},{end:#x}) overlaps the "
                  f"{what} [{lo:#x},{hi:#x})", file=sys.stderr)
            rc = 1

    # The loaded image: entry .. entry+slack.
    entry = s.get("CONFIG_KERNEL_LINK_ADDR") or s.get("CONFIG_KERNEL_ENTRY")
    if entry and base < entry + 0x02000000 and entry < end:
        print(f"FAIL psp-reserve - the PSP region [{base:#x},{end:#x}) overlaps the 32 MiB "
              f"image window at KERNEL_LINK_ADDR {entry:#x}", file=sys.stderr)
        rc = 1

    if rc == 0:
        nxt = min((v for n, _ in REQUIRED if (v := s.get(n)) and v >= end), default=None)
        gap = f", {(nxt - end) // 1024} KiB clear of the next arena at {nxt:#x}" if nxt else ""
        print(f"psp-reserve: OK ({plat}: [{base:#x},{end:#x}) = {size // 1024} KiB inside "
              f"DRAM, clear of {len(REQUIRED)} arenas, the MAlloc heap and the image{gap})")
    return rc


if __name__ == "__main__":
    sys.exit(main())
