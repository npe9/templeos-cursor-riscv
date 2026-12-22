#!/usr/bin/env python3
"""m68k_link_bin.py BIN OUT [--entry NAME] [--break NAME]...: link a TOSB BIN into a blob for the
m68k exec harness (tests/m68k/harness, which jsr's to the blob at USER_BLOB = 0x80000).

The BIN is a module the GUEST compiler wrote (org INVALID: relocatable). This does on the host
what Kernel/KLoad.HC would do at Load, at one fixed address, so a fresh QEMU runs the guest's
bytes with no HolyC loader in between:

  blob +0   jmp (ENTRY).l     -- the entry, an export of the module (default KernelEntry)
  blob +6   illegal           -- STOP: every import the module does not export points here
  blob +16  the module body   -- BIN[32:patch_table]; module_base = USER_BLOB + 16

Patch records (Kernel/KLoad.HC LoadOneImport / LoadPass1):
  REL32_EXPORT / REL64_EXPORT  name = module_base + rip;  IMM32/IMM64_EXPORT name = rip
  IMM_U32 name rip             the 32-bit field at rip = name's address, big-endian (the m68k's own
                               order, which Load's native store gives); a nameless record after one
                               is another site of the same name
  ABS_ADDR rips                the 64-bit cell at each rip += module_base, big-endian
Any other record (MAIN, heaps, other import widths) is refused: this linker does not do it.

An import the module exports itself resolves to that export (Load sees the exports first).
--break NAME binds NAME to STOP even when exported: the red control.
"""
import argparse, struct, sys

USER_BLOB = 0x00080000
STUB = 16
HDR = 32
IET = {0: "END", 9: "IMM_U32", 16: "REL32_EXPORT", 17: "IMM32_EXPORT", 18: "REL64_EXPORT",
       19: "IMM64_EXPORT", 20: "ABS_ADDR"}


def records(b):
    org, pto, fsz = struct.unpack_from("<qqq", b, 8)
    if b[4:8] != b"TOSB":
        sys.exit("m68k_link_bin: no TOSB signature")
    if fsz != len(b):
        sys.exit("m68k_link_bin: file_size %d but the file has %d bytes" % (fsz, len(b)))
    out, p = [], pto
    while True:
        et = b[p]; p += 1
        if et == 0:
            break
        if et not in IET:
            sys.exit("m68k_link_bin: record type %d at 0x%x is not handled" % (et, p - 1))
        if et == 20:
            cnt = struct.unpack_from("<I", b, p)[0]; p += 4
            p = b.index(b"\0", p) + 1
            rips = struct.unpack_from("<%dI" % cnt, b, p); p += 4 * cnt
            out.append((et, None, list(rips)))
            continue
        rip = struct.unpack_from("<I", b, p)[0]; p += 4
        nul = b.index(b"\0", p); name = b[p:nul].decode("latin-1"); p = nul + 1
        out.append((et, name, rip))
    return org, pto, out


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("bin"); ap.add_argument("out")
    ap.add_argument("--entry", default="KernelEntry")
    ap.add_argument("--break", dest="brk", action="append", default=[])
    a = ap.parse_args()
    b = open(a.bin, "rb").read()
    org, pto, recs = records(b)
    body = bytearray(b[HDR:pto])
    base = USER_BLOB + STUB
    stop = USER_BLOB + 6

    exports = {}
    for et, name, rip in recs:
        if et in (16, 18):
            exports[name] = base + rip
        elif et in (17, 19):
            exports[name] = rip

    if a.entry not in exports:
        sys.exit("m68k_link_bin: the module exports no %s" % a.entry)
    for n in a.brk:
        if n not in exports:
            sys.exit("m68k_link_bin: --break %s: the module does not export it" % n)

    def put32(off, v):
        if not 0 <= off <= len(body) - 4:
            sys.exit("m68k_link_bin: patch at 0x%x is outside the body" % off)
        struct.pack_into(">I", body, off, v & 0xFFFFFFFF)

    self_n, stopped, sites, absn, cur = set(), set(), 0, 0, None
    for et, name, rip in recs:
        if et == 9:
            if name:
                cur = name
            if cur is None:
                sys.exit("m68k_link_bin: a nameless import before any named one")
            if cur in exports and cur not in a.brk:
                put32(rip, exports[cur]); self_n.add(cur)
            else:
                put32(rip, stop); stopped.add(cur)
            sites += 1
        elif et == 20:
            for r in rip:
                if not 0 <= r <= len(body) - 8:
                    sys.exit("m68k_link_bin: ABS_ADDR at 0x%x is outside the body" % r)
                v = struct.unpack_from(">Q", body, r)[0] + base
                struct.pack_into(">Q", body, r, v); absn += 1
    stub = struct.pack(">HI", 0x4EF9, exports[a.entry]) + struct.pack(">H", 0x4AFC)
    stub += b"\x4A\xFC" * ((STUB - len(stub)) // 2)
    open(a.out, "wb").write(stub + bytes(body))
    print("m68k_link_bin: %s at 0x%x, %d exports, %d import sites: %d names from the module, "
          "%d to STOP, %d ABS_ADDR" % (a.entry, exports[a.entry], len(exports), sites,
                                       len(self_n), len(stopped), absn))
    print("STOP: " + " ".join(sorted(stopped)))


main()
