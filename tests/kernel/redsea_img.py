#!/usr/bin/env python3
"""The host's half of tests/kernel/files_body.hc.

  redsea_img.py seed FILE          write the seeded image (tools/mk_redsea_seed_img.py)
  redsea_img.py blank FILE         write an all-zero image
  redsea_img.py check-seed FILE    judge a seeded image after the guest ran
  redsea_img.py check-blank FILE   judge a blank one, which the guest formatted
  redsea_img.py check-aot FILE     the same for tests/m68k/kernel/kernel_aot.hc's compiled modules
  redsea_img.py check-bin FILE     judge a blank one on which tests/m68k/kernel/kernel_bin.hc wrote
                                   Mod.BIN: every byte of it, built here from the format

The check is its own reader of the on-disk format (little-endian by definition). It requires the
exact tree, every file's contents and date, "." and ".." of every directory, and an allocation
bitmap that marks exactly the clusters in use (plus what the seed image marked and never used).
"""
import os
import struct
import subprocess
import sys
import tempfile

SECTS, BLK, DATE = 16384, 512, 0x0102030405060708
SEED = {"Top.BIN": (700, 1), "Sub/Gone.BIN": (900, 6), "Sub/Deep/Big.BIN": (70000, 2)}
WRITTEN = {"Top.BIN": (1500, 5), "New.BIN": (5000, 3)}
WRITTEN.update({f"Made/F{i:02}.BIN": (100 + i * 60, 10 + i) for i in range(20)})


def body(size: int, seed: int) -> bytes:
    return bytes((seed * 31 + i * 7 + (i >> 8) * 3) & 0xFF for i in range(size))


def make_seed(path: str) -> None:
    tool = os.path.join(os.path.dirname(os.path.abspath(__file__)), "../../tools/mk_redsea_seed_img.py")
    with tempfile.TemporaryDirectory() as d:
        args = []
        for k, (guest, what) in enumerate(SEED.items()):
            f = os.path.join(d, str(k))
            with open(f, "wb") as h:
                h.write(body(*what))
            args.append(f"{guest}={f}")
        subprocess.run([sys.executable, "-I", tool, path, *args, "--sects", str(SECTS)], check=True,
                       stdout=subprocess.DEVNULL)


class Bad(Exception):
    pass


def need(ok: bool, why: str) -> None:
    if not ok:
        raise Bad(why)


def read(img: bytes, root_moved: bool = False):
    """-> (files {path: (bytes, date)}, dirs, clusters in use, clusters marked). root_moved: the root
    outgrew its sector; RedSeaDirNew then moves it and rewrites only its own entry, not its '..'"""
    need(len(img) == SECTS * BLK, f"image is {len(img)} bytes")
    need(img[3] == 0x88 and img[510:512] == b"\x55\xaa", "boot block signatures")
    _, sects, root, bm, _ = struct.unpack_from("<5q", img, 8)
    need(sects == SECTS and bm == (SECTS + 4095) // 4096, f"boot block: {sects} sectors, {bm} bitmap")
    need(bm < root < SECTS, f"boot block: root cluster {root}")
    files, dirs, used = {}, set(), {bm}

    def take(clus: int, size: int, what: str) -> bytes:
        n = (size + BLK - 1) // BLK
        need(clus >= bm and clus + n <= SECTS, f"{what}: clusters {clus}+{n}")
        span = set(range(clus, clus + n))
        need(not span & used, f"{what}: shares a cluster")
        used.update(span)
        return img[clus * BLK : clus * BLK + size]

    def walk(path: str, clus: int, size: int, parent: int) -> None:
        need(size > 0 and size % BLK == 0, f"{path or '/'}: directory size {size}")
        data = take(clus, size, path or "/")
        dirs.add(path)
        for k in range(0, size, 64):
            attr, raw, c, sz, date = struct.unpack_from("<H38s3q", data, k)
            name = raw.split(b"\0")[0].decode("ascii", "replace")
            if not name and k > 64:
                return
            if k == 0:
                need(attr & 0x10 and c == clus and sz == size, f"{path or '/'}: its own entry says {c}, {sz}")
            elif k == 64:
                stale = root_moved and not path
                need(name == ".." and attr & 0x10 and (stale or c == parent), f"{path or '/'}: '..' is {name!r} -> {c}")
            elif not attr & 0x100:
                need(attr & 0x800, f"{path}/{name}: attr {attr:#x}")
                sub = f"{path}/{name}" if path else name
                need(sub not in files and sub not in dirs, f"{sub}: twice")
                if attr & 0x10:
                    walk(sub, c, sz, clus)
                else:
                    files[sub] = (take(c, sz, sub), date)
        raise Bad(f"{path or '/'}: no end of directory")

    walk("", root, struct.unpack_from("<q", img, root * BLK + 48)[0], root)
    marked = {bm + i for i in range(bm * 4096) if img[BLK + (i >> 3)] >> (i & 7) & 1}
    return files, dirs, used, marked


def check(path: str, seeded: bool) -> None:
    with open(path, "rb") as f:
        img = f.read()
    want, dirs, spare = dict(WRITTEN), {"", "Made"}, set()
    if seeded:
        with tempfile.TemporaryDirectory() as d:
            p = os.path.join(d, "seed")
            make_seed(p)
            with open(p, "rb") as f:
                clean = f.read()
        need(img != clean, "the guest wrote nothing")
        files, _, used, marked = read(clean)
        need({k: v[0] for k, v in files.items()} == {k: body(*v) for k, v in SEED.items()}, "seed image")
        spare = marked - used
        want["Sub/Deep/Big.BIN"] = SEED["Sub/Deep/Big.BIN"]
        dirs |= {"Sub", "Sub/Deep"}
    else:
        need(any(img), "the guest wrote nothing")
    files, got_dirs, used, marked = read(img)
    need(got_dirs == dirs, f"directories {sorted(got_dirs)}")
    need(set(files) == set(want), f"files differ: {sorted(set(files) ^ set(want))}")
    for name, what in want.items():
        data, date = files[name]
        need(data == body(*what), f"{name}: contents")
        need(name not in WRITTEN or date == DATE, f"{name}: date {date:#x}")
    need(used <= marked, f"in use but free in the bitmap: {sorted(used - marked)[:8]}")
    need(marked - used == spare - used, f"marked but not in use: {sorted(marked - used - spare)[:8]}")


def mod_bin() -> bytes:
    """kernel_bin.hc's module: header and patch table little-endian, code and data the 68040's."""

    def rec(kind: int, word: int, name: bytes = b"", rest: bytes = b"") -> bytes:
        return struct.pack("<BI", kind, word) + name + b"\0" + rest

    hello = bytes.fromhex("207c00000000 4e90 d2ba0016 4e75 0000")  # movea.l #BinHost,a0; jsr (a0); add.l 0x20(pc),d1; rts
    main = bytes.fromhex("207c00000000 4e90 4e75").ljust(16, b"\0")  # movea.l #BinMain,a0; jsr (a0); rts
    code = hello + main + struct.pack(">II3Q", 0x102, 0, 0, 0x20, 8)
    table = (
        rec(20, 1, rest=struct.pack("<I", 0x30))  # IET_ABS_ADDR
        + rec(23, 1, rest=struct.pack("<qI", 0x12345, 0x38))  # IET_DATA_HEAP
        + rec(16, 0, b"BinHello")  # IET_REL32_EXPORT
        + rec(17, 0x89ABCDEF, b"BinConst")  # IET_IMM32_EXPORT
        + rec(9, 0x02, b"BinHost") + rec(9, 0x24)  # IET_IMM_U32, two places
        + rec(9, 0x12, b"BinMain")
        + rec(11, 0x28, b"BinVal")  # IET_IMM_I64
        + rec(25, 0x10)  # IET_MAIN
        + b"\0"
    )
    size = (32 + len(code) + len(table) + 15) & ~15
    head = struct.pack("<HBB4s3q", 0x1EEB, 4, 0, b"TOSB", 0x7FFFFFFFFFFFFFFF, 32 + len(code), size)
    return (head + code + table).ljust(size, b"\0")


def check_bin(path: str) -> None:
    with open(path, "rb") as f:
        files, dirs, used, marked = read(f.read())
    need(dirs == {""} and set(files) == {"Mod.BIN"}, f"tree: {sorted(dirs)} {sorted(files)}")
    need(used == marked, f"bitmap: {sorted(used ^ marked)[:8]}")
    got, want = files["Mod.BIN"][0], mod_bin()
    need(len(got) == len(want), f"Mod.BIN: {len(got)} bytes, want {len(want)}")
    bad = [i for i in range(len(want)) if got[i] != want[i]]
    need(not bad, f"Mod.BIN: {len(bad)} bytes differ, first at {bad[0] if bad else 0}")


AOT_FWD_EXPORTS = "FwdFact FwdHost FwdLater FwdPad FwdPoke FwdPtr FwdStr FwdSwitch FwdTop fwd_main fwd_pad fwd_s".split()
AOT_FWD_IMPORTS = ["AotHost", "aot_host_g"]
AOT_RT_EXPORTS = "RtAddEqu RtDiv RtDivEqu RtF RtFMod RtMod RtNest RtOwn RtOwnThrow RtPow RtRet RtThrow RtTop RtTry RtTsc RtUDiv RtUMod".split()
# Counted from Rt.PRJ's source, one per use: a division or modulo one M68BsDivMod; an I64 made F64 one
# I2F and the reverse one F2I (an F64 % has one of each); a try's entry two bs_try_top, its leaving one
# (and one more for a `return` inside it), a ThrowPrim two.
AOT_RT_IMPORTS = {"M68BsDivMod": 6, "M68BsI2F": 8, "M68BsF2I": 5, "Pow": 1, "bs_m68k_tsc": 1, "bs_try_top": 21}
AOT_RT_IMPORTS |= {"AotTop": 2, "Fs": 3, "throw": 2}

AOT_TASK_EXPORTS = "TkArg TkBytes TkCpu TkDeep TkF64 TkHalf TkIf TkInh TkNum TkSelf TkSet TkSeth TkSig TkSub".split()
# One import per TkFs or TkGs in a body of Task.PRJ; TkF64 makes two I64s F64 and one F64 an I64.
AOT_TASK_IMPORTS = {"bs_fs_slot": 16, "bs_gs_slot": 3, "M68BsI2F": 2, "M68BsF2I": 1}

AOT_POST_EXPORTS = "PsBit PsCopy PsGlob PsHalf PsLen2 PsWide ps_b ps_bg ps_h ps_w ps_ws".split()
# PsLen (IC_STRLEN) is a call to the image's StrLen: one import per PsLen in Post.PRJ.
AOT_POST_IMPORTS = {"StrLen": 2}

AOT_QUE_EXPORTS = "QuBits QuBs QuFr QuGq QuInt QuRing QuSqr QuUp QuWalk qu_a qu_b qu_c qu_h".split()
# Each intern in Que.PRJ that is a call to the image's own function is one import of it by name;
# QuSqr's F64 sum returned as an I64 is the one M68BsF2I.
AOT_QUE_IMPORTS = {"QueInit": 1, "QueIns": 2, "QueInsRev": 1, "QueRem": 1, "ToUpper": 1, "Sqr": 1,
                   "Sqrt": 1, "Abs": 1, "M68BsF2I": 1, "AbsI64": 1, "SqrI64": 2, "MaxI64": 1,
                   "MinI64": 1, "ModU64": 1, "SwapI64": 1, "Bsf": 3, "Bsr": 3, "GetRBP": 2, "GetRSP": 1}

AOT_ASM_EXPORTS = "AsmAd AsmAft AsmFwd AsmIn AsmPtr AsmSum asm_pad".split()
# Asm.PRJ's two blocks as m68k-elf-as encodes them.
AOT_ASM_CODE = {
    "AsmAd": "202f000c 222f0010 242f0004 262f0008 d283 d182 4e75",
    "AsmSum": "7000 7200 740a d282 5382 66fa 4e75",
}


def aot_table(name: str, b: bytes) -> tuple:
    """A BIN that Cmp wrote: its patch records as sorted (kind, name), {name: offset}, code size,
    {import: uses}. A record with no name is one more use of the import before it."""
    jmp, _, pad, sig, org, table, size = struct.unpack_from("<HBB4s3q", b)
    need((jmp, pad, sig, org) == (0x1EEB, 0, b"TOSB", 0x7FFFFFFFFFFFFFFF), f"{name}: header {b[:16].hex()}")
    need(size == len(b) and 32 < table < size, f"{name}: size {size} of {len(b)}, table at {table}")
    out, words, uses, at = [], {}, {}, table
    while b[at]:
        kind, word = struct.unpack_from("<BI", b, at)
        end = b.index(b"\0", at + 5)
        out.append((kind, b[at + 5 : end].decode()))
        words[out[-1][1]] = word
        at = end + 1
        if kind == 20:  # IET_ABS_ADDR: word is a count of offsets
            at += 4 * word
        else:
            need(word < table - 32, f"{name}: record {out[-1]} at {word:#x}, outside the module")
        if kind == 9:  # IET_IMM_U32: Load fills the field, so the file must hold nothing there
            of = out[-1][1] or of
            uses[of] = uses.get(of, 0) + 1
            need(b[32 + word : 36 + word] == bytes(4), f"{name}: {of}'s field at {word:#x} is not empty")
    need(not any(b[at:]), f"{name}: bytes after the patch table")
    return sorted(out), words, table - 32, uses


def check_aot(path: str) -> None:
    """What tests/m68k/kernel/kernel_aot.hc compiled with Cmp on the guest."""
    with open(path, "rb") as f:
        files, _, used, marked = read(f.read(), root_moved=True)
    need(used == marked, f"bitmap: {sorted(used ^ marked)[:8]}")
    bins = {n for n in files if n.endswith(".BIN")}
    need(bins == {"Two.BIN", "Two2.BIN", "Fwd.BIN", "Rt.BIN", "Asm.BIN", "Task.BIN", "Post.BIN", "Que.BIN"}, f"BINs: {sorted(bins)}")
    need(files["Two.BIN"][0] == files["Two2.BIN"][0], "the same source compiled twice gave two modules")
    exports = [(16, "TwoMul"), (16, "TwoSum"), (16, "two_g")]
    got, _, _, _ = aot_table("Two.BIN", files["Two.BIN"][0])
    need(got == sorted(exports), f"Two.BIN: records {got}")
    got, at, size, _ = aot_table("Fwd.BIN", files["Fwd.BIN"][0])
    want = [(16, n) for n in AOT_FWD_EXPORTS] + [(9, n) for n in AOT_FWD_IMPORTS] + [(25, "")]
    want += [(9, ""), (20, "")]  # aot_host_g's second use; fwd_s's pointer to its string
    need(got == sorted(want), f"Fwd.BIN: records {got}")
    need(at["FwdPad"] < 0x10000 - 64 and size > 0x10000 + 64, f"Fwd.BIN: FwdPad at {at['FwdPad']:#x} of {size:#x}")
    got, _, _, uses = aot_table("Rt.BIN", files["Rt.BIN"][0])
    need([n for k, n in got if k == 16] == AOT_RT_EXPORTS, f"Rt.BIN: records {got}")
    bad = {n: uses.get(n, 0) for n in uses.keys() | AOT_RT_IMPORTS if uses.get(n, 0) != AOT_RT_IMPORTS.get(n, 0)}
    need(not bad, f"Rt.BIN: imports used {sorted(bad.items())}")
    need({k for k, _ in got} == {9, 16}, f"Rt.BIN: records {got}")
    got, _, _, uses = aot_table("Task.BIN", files["Task.BIN"][0])
    need([n for k, n in got if k == 16] == AOT_TASK_EXPORTS, f"Task.BIN: records {got}")
    need(uses == AOT_TASK_IMPORTS, f"Task.BIN: imports used {sorted(uses.items())}")
    got, _, _, uses = aot_table("Post.BIN", files["Post.BIN"][0])
    need([n for k, n in got if k == 16] == AOT_POST_EXPORTS, f"Post.BIN: records {got}")
    need(uses == AOT_POST_IMPORTS, f"Post.BIN: imports used {sorted(uses.items())}")
    got, _, _, uses = aot_table("Que.BIN", files["Que.BIN"][0])
    need([n for k, n in got if k == 16] == AOT_QUE_EXPORTS, f"Que.BIN: records {got}")
    need(uses == AOT_QUE_IMPORTS, f"Que.BIN: imports used {sorted(uses.items())}")
    asm = files["Asm.BIN"][0]
    got, at, _, _ = aot_table("Asm.BIN", asm)
    need(got == [(16, n) for n in AOT_ASM_EXPORTS], f"Asm.BIN: records {got}")
    for n, code in AOT_ASM_CODE.items():
        want = bytes.fromhex(code)
        have = asm[32 + at[n] : 32 + at[n] + len(want)]
        need(have == want and at[n] % 8 == 0, f"Asm.BIN: {n} at {at[n]:#x} is {have.hex()}")


def main() -> int:
    mode, path = sys.argv[1:]
    try:
        if mode == "seed":
            make_seed(path)
        elif mode == "blank":
            with open(path, "wb") as f:
                f.write(bytes(SECTS * BLK))
        elif mode in ("check-seed", "check-blank"):
            check(path, mode == "check-seed")
        elif mode == "check-bin":
            check_bin(path)
        elif mode == "check-aot":
            check_aot(path)
        else:
            raise Bad(f"unknown mode {mode}")
    except (Bad, struct.error) as e:
        print(e)
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main())
