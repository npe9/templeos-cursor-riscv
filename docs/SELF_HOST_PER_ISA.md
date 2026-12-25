# A self-hosted REPL on every ISA — the explicit plan

`docs/MULTIARCH.md` §4 defines the per-ISA phases (P0–P4) and says, in its own gate 5, that it
"is the plan, not a license to open megadiffs". This file is the *explicit* version: what is
done, measured by which gate, what each remaining step is, in what order, and what it costs.
Phase names mean exactly what §4 says.

**The target is already defined.** `docs/SELF_HOST.md`'s Definition of Done has two rows that
matter per ISA:

* **Guest / product images** — zero C source and zero C objects in REPL, bootloader, Kernel plat
  and the phase3 boot path. HolyC (+ `asm{}`) only.
* **Remote rebuild** — *on target*, guest `Compiler_RV` + `ExePutS`/`Cmp` + RedSea/`Load` rebuild
  Kernel / Compiler / Adam BINs **without invoking Mac `holyc-riscv`**.

Cross-compiling an image from the Mac is P1, not self-hosting. The Mac host compiler **stays** —
it is the legitimate bootstrap AOT.

---

## 0. Self-hosting is five axes, and the IC ladder measured one

`tests/repl_arch_gap_baseline.tsv` says every non-RISC-V arm is **1 IC** short. That number is
worth exactly what its own gate says: `run_repl_arch_gap.sh` lists three things it cannot see,
the third being "boot entry, linker script, UART and timer drivers, the trap frame, and — for
SELF-hosting rather than cross-compiling — the guest compiler, whose assembler is RISC-V only.
**A zero in this table is P1 complete, not a REPL.**"

| | Axis | Finished when | Measured by |
|---|---|---|---|
| **A** | **Host codegen** emits the ISA | the last RISC-V `asm{}` block is gone; no refusals on a real image's IC stream | `cross-exec-oracle` (floor 42/arm), `encoder-catalog`, `repl-arch-gap` |
| **B** | **Boot + console** | HolyC code itself puts a marker on that machine's console | per-ISA P0 smoke |
| **C** | **Kernel** | trap frame, timer, UART driver, `MEM_*` map, linker script | per-ISA P2 smoke |
| **D1** | **Guest compiles for its own machine** | the in-image compiler emits that ISA for the REPL loop | per-ISA P3 smoke |
| **D2** | **Guest rebuilds the system** (the DoD row) | guest rebuilds Kernel / Compiler / Adam BINs on target | phase3-class smoke |
| **E** | **Per-ISA kernel primitives** | CSR/atomic/TLB/cycle-counter equivalents exist | `kernel-plat-matrix`, board smokes |

---

## 1. Where each arm actually stands

| Arm | A codegen | B boot/console | C kernel | D1 guest emit | D2 guest rebuild | E primitives |
|-----|-----------|----------------|----------|---------------|------------------|--------------|
| **rv64** | 40 asm blocks left (see §2) | done | done | **done** (`repl-cmp`, A3 flip) | **NOT done** — see below | done |
| **rv32** | 42/42 oracle | P0 hello (`rv32-uart-smoke`) | none | would share `Asm_RV.HC` | — | would share most |
| **x86-64** | 42/42 oracle, **no encoder catalog** | P0 green but **unwired** (see below) | K1-K4 (`x86-kernel-smoke`) | **done**: K5 prompt (BackStk), K6 63/66 (3 KNOWN) | — | native spellings exist |
| **arm64** | 42/42, 102 catalog rows | boots `-M virt`, **MMU on**, PL011 — from asm | K1-K4 (`arm64-kernel-smoke`) | **done**: K5 prompt (BackStk), K6 63/66 (3 KNOWN) | — | none |
| **arm32** | 42/42, 101 catalog rows | boots `-M virt`, prints `(r0,r1)` — from asm | none | none | — | none |
| **m68k** | 42/42, 103 catalog rows | boots `-M virt`, prints `(d0,d1)` — from asm | K1-K4 (`m68k-kernel-smoke`) | **done**: K5 prompt (BackStk), K6 63/66 (3 KNOWN) | — | none |

**Axis B is further along than "exec harness" suggests.** `tests/<arm>/harness/exec_*.S` are not
C harnesses: each boots on `qemu-system-<arch> -M virt`, calls the HolyC blob as `I64 (*)(void)`
and prints the ORACLE line over the machine's own UART in assembly. `exec_arm64.S` already
**turns the MMU on with Normal memory before the blob runs** — not optional, because with the MMU
off AArch64 treats all memory as Device-nGnRnE and a packed HolyC class faults on an unaligned
access (§3q). So arm64's hardest P0 prerequisite is *already solved and in the tree*. What axis B
still lacks on these three is **HolyC driving the UART itself** (§4's P0 wording) rather than the
harness printing a return value for it, plus a linker script for a real image rather than a blob.

**x86's P0 is green, but no CI run would notice if it went red.** Run by hand on 2026-11-15 it
passes (`serial carried: HOLYC-X86-64-P0-OK`), but `x86-p0-smoke` is listed in
`tests/scripts/unwired_gates_baseline.txt` as DEBT: no aggregate target invokes it, so it only
asserts something when someone types its name. Its payload is also **21 bytes** from our encoder,
so it proves the multiboot → long-mode → COM1 chain and very little codegen. `rv32-uart-smoke`,
by contrast, is wired into `qemu-integration` and was green on the same day.

**rv32 has no kernel, and the board list hides it.** `templeos-riscv/configs/` has two defconfigs
for cores that are physically rv32 — `opentitan_defconfig`, `sifive_e_defconfig` — but both are
compiled and run as **rv64**: `run_kernel_sifive_e_full_smoke.sh` boots `qemu-system-riscv64`, and
`sifive_e_defconfig` says it outright, "RV32 HolyC emit: later (after RV64 drivers)". The plat
matrix being green for those boards is not evidence about rv32.

**rv64's D2 is not done, and that is the honest reading of the DoD.** The A3 flip criteria are
met for the honesty path (`repl-holyc-smoke`, `repl-cmp-smoke`, phase3 G9), so the guest compiles
and runs HolyC on target. But phase3's own header says its `Kernel.BIN` is "host-packed
KernelProbe/Entry + heap+FileWrite InitLite (**not full Kernel_RV**)" — the guest has never
compiled the whole kernel. Three known holes in the guest back end confirm it is not ready to:
it has **no `IC_PORT_*` constant** (MULTIARCH §3ba/§3bb), its RISC-V lowering **drops `lock`
silently**, and its `IC_IN_*` cases emit only a `PrintWarn`. **Every arm inherits D2, so fixing
it on rv64 is shared work, not rv64 polish.**

---

## 2. Axis A's real finish line

`IC_RAW_RV` was **598** at A0 (**596** once S0.2 moved `LXchgI64`, **523** once it moved the four `LB*`, **521** with `SysHlt`, **517** with `GetRFlags`/`SetRFlags`, **515** with `InvlPg`, **479** once StrA_RV's six `PUT_*` shims and `RVFwCfgSw` became HolyC, **232** once `Exp`/`Ln` did), and that is an occurrence count in one image's IC stream — *not* a source
word count, and **not attributed per file** by any gate today. In `Kernel/` alone the source side
was **30 RISC-V `asm{}` blocks across 9 files** before the ASP (now 11 in `Kernel/Arch/riscv/` plus 15 that `asm-placement-check` lists outside it, after a205d062 converted seven and 73927466 Exp/Ln) (40 at A0; S0.2 removed `LXchgI64`, the four `LB*`, `SysHlt`, the flags pair, `InvlPg` and `GetTSC`'s CLINT-less `#else`):

| File | Blocks |
|------|-------:|
| `Kernel/Arch/riscv/ArchUtils.HC` | 13 |
| `Kernel/StrA_RV.HC` | 6 |
| `Kernel/Drv/RVPlicAplic.HC`, `Kernel/Drv/RVSmp.HC` | 3 each |
| `RVFwCfgYes.HC`, `VirtioPci.HC`, `KCmpStubsRV.HC`, `RVClkUi.HC`, `RVWinSerial.HC` | 1 each |

**Outside `Kernel/` there are two more populations**, classified by mnemonic rather than by
filename:

* **~29 RISC-V blocks in `bootstrap/`** — `boot_runtime.hc` (12), `seed/math.hc` (5),
  `seed/trap.hc` (3), `bootloader/boot.hc` (2), and one each in `seed/start.hc`, `seed/hwdbg.hc`,
  `seed/debug.hc`, `seed/csr.hc`, `hc_repl/jit.hc`, `hc_repl/start.hc`. That is the bootloader,
  seed and hc_repl boot path, which the DoD's first row names as a product image. **The REPL image's
  `IC_RAW_RV` does not count them, and every arm still has to port them.**
* **x86 originals in `Compiler/` and `Adam/`** — `Compiler/Templates.HC`, `CMisc.HC`,
  `Adam/Gr/GrAsm.HC`, `GrTextBase.HC` and the `Adam/Opt/Boot/Boot*.HC` family are upstream
  TempleOS x86 assembly. They are not `IC_RAW_RV`, and for the x86-64 port they may be
  *reusable* rather than work to do.

`Arch/riscv/ArchUtils.HC`'s 13 remaining labels are: `Call GetRSP GetRBP
Sqrt Sqr Abs Floor Trunc Round CPUId Exp Ln _GET_MCAUSE`.
They fall into three groups, and only one is a conversion:

1. **3 per-ISA blocks** (`LXchgI64`, `LBts/LBtr/LBtc/LBEqu`, `SysHlt`, `GetRFlags/SetRFlags`, `InvlPg` and `GetTSC`, ten more, are done in S0.2; `CPUId`,
   `_GET_MCAUSE`, `Call`) — no portable HolyC exists; they need S0.
2. **`GetRSP`/`GetRBP`** — reading the stack and frame pointer is per-ISA in the same way.
3. **8 F64 blocks** (`Sqrt Sqr Abs Floor Trunc Round Exp Ln`) — only `Sqr` is a clean pure
   conversion and `Trunc` is plausible; the other six cannot move without **adopting a different
   answer than the assembly gives**, which is a user decision, not an increment.

**DECISION 2026-11-19 (the user): no new IC for any of these.** "we shouldn't make ics for
these things, it's fine to have functions and isa specific implementations." So `Sqrt`, `Floor`,
`Trunc`, `Round`, `Abs`, `GetRSP`/`GetRBP`, `Call` and `CPUId` stay ordinary functions with one
body per ISA in `Kernel/Arch/<isa>/`; the "per-backend intrinsic" bucket is dropped. Two
consequences:

* **The metric changed.** asm words inside `Kernel/Arch/<isa>/` are that ISA's own bodies, and
  another arm's image includes its own `Kernel/Arch/<isa>/` instead, so they are not gap.
  `repl-arch-gap` now caps `gap:IC_RAW_RV` = the words **outside** `Kernel/Arch/` (179 at the
  decision: `RVWinSerial.HC` 155, `KCmpStubsRV.HC` 9, `RVSmp.HC` 7, `VirtioPci.HC` 4, three files
  with 1-2), with a control that relabels one ASP block as neutral and must fail. The ASP's 53
  words are reported, not capped as gap. Converting working riscv asm to move a number is no
  longer progress.
* **A non-RISC-V arm needs a way to write its bodies.** The host assembles only RISC-V, and
  `GetRSP`/`GetRBP`/`Call`/`CPUId` cannot be HolyC. Until an arm has a body, its name stays
  UNDEFINED so the import trailer shows it; a stub returning 0 would be a skip.

**Measured 2026-11-19, with an empty `Kernel/Arch/<isa>/ArchUtils.HC` per arm:** x86-64, arm64 and
arm32 all stop at the first neutral `IC_RAW_RV` word, so the 179 neutral words block every arm
BEFORE any ASP body is missed: the gap has to fall first. m68k stops even earlier, on its own:
`IC_ENTER` refuses "a parameter's DECLARED width and the width the body reads it at disagree"
somewhere in the image (not yet localised). The callee contract each arm emits today, read off
`--target <arm>` disassembly of a two-argument function and its caller, which is what a hand-written
body must honour:

| Arm | Args at entry | Result | F64 | Who pops |
|-----|---------------|--------|-----|----------|
| x86-64 | rdi, rsi | rax | bits in rdi / rax | caller (args are registers) |
| arm64 | x0, x1 | x0 | bits in x0 | caller |
| arm32 | stack, first-pushed highest; [sp] = last arg, (lo, hi) | r0:r1 | (lo, hi) pair | caller (`add sp` after `bl`) |
| m68k | stack above the return address, (hi, lo) big-endian | d0:d1 (hi:lo) | (hi, lo) pair | caller |
| rv32 | I64 argument *i* = (a*i* low, s*i+1* high); measured 2026-11-23 | a0:a1 (lo:hi) | (lo, hi) pair | caller |

First move under the new metric: the 45 `RVWinCsrr*` CSR readers and `RVWinSerialFaultAsm` (92
words) go verbatim from `Kernel/RVWinSerial.HC` to `Kernel/Arch/riscv/ArchCsr.HC`, included as
`Arch/Target/ArchCsr`. The REPL image is BYTE-IDENTICAL before and after; gap 179 -> 87.

**The gap reached 0 on 2026-11-19.** Each step had its own battery:

| Step | Gap | What moved |
|------|----:|------------|
| ArchCsr | 179 -> 87 | the RVWinSerial CSR readers |
| ArchRegs | 87 -> 28 | the debugger's register snapshot and restore |
| ArchSmp, ArchIrq, mcycle | 28 -> 15 | hart id, AMO add, MSIE/MEIE, mcycle |
| fence.i, CsrNum | 15 -> 13 | moved to ArchUtils / ArchCsr |
| ArchCmp | 13 -> 4 | the guest compiler's `_RV_HC_CALL` veneer and `_RV_RET42` |
| `RVWinSerialBt` | 4 -> 0 | its inline ra/s0 capture became `GetRBP()` and `&RVWinSerialBt` |

Every move except the last was verbatim and byte-identical, or changed only an import slot. The
last one is a behaviour change: frame #0 of the live `bt` is now the function's entry address
instead of a PC 0x78 bytes in.

All 228 raw-rv words in the REPL image are now in `Kernel/Arch/riscv/`. This does NOT mean
another arm builds.

**Measured right after (f4c6e38d names the refused function).** I compiled the REPL image with
`--target` x86-64, arm64, arm32 and m68k, with the six `Arch/Target` files empty for each arm.

1. The first errors on all four arms were RV-ONLY features with no prototype outside the ASP:
   `RVWinRegsSnapOnly`, `RVBpFence` and the `MEM_REGS_SNAP` define. These are not contract names,
   so their callers (RVDisasm, RVWinSerial) must be kept out of other arms' images; another arm
   should not get a body under an RV name.
2. With those declared, the first refusal on every arm is in the BACKEND, not the ASP. m68k first
   refused an unused narrow parameter (`MPInt(U8 num, ...)`), which 97275f00 fixes. After that,
   all four refuse `GrLine3` (Adam/Gr/GrPrimatives.HC:770): more than 8 parameters, which no
   non-rv64 arm lowers yet.

So the order is: stack arguments 9 and up on four backends, then the split of RV-only callers,
then per-arm bodies for the contract names (GetRSP first).

**Measured after the stack-argument work (2026-11-20).** I took the same probe again (six
`Arch/Target` files empty per arm, plus the three RV-only declarations above), after each fix:

| Arm | Image | Unresolved imports | What it took past `GrLine3` |
|-----|-------|-------------------:|------------------------------|
| rv64 | compiles | 31 | (reference) |
| rv32 | compiles, 9.9 MB | 31, the same names | nothing new. Its ASP is rv64's `Kernel/Arch/riscv/`, whose asm{} is written for rv64, so "compiles" does not mean correct |
| x86-64 | compiles, 3.5 MB | 94 | 8d64e569: >8 arguments (X86FpOff past the return address and SysV's 7th and 8th) |
| arm64 | compiles, 5.7 MB | 94, the same | b548b02c: >8 arguments (packed at the frontend's 8-byte stride); 24979ba7: `adr` reached only 1 MiB, now a fixed four-word PC-relative form |
| arm32 | compiles, 8.9 MB | 94, the same | a2597bf5: arguments 9 and up read in place; 62dd203b: the halfword/signed-byte forms reach only 255 (ICToRISCV had a U16 at fp-448) |
| m68k | **refused at data** | -- | a2597bf5 as arm32; 5345e5da: IC_ENTER carried the LAST definition's parameter types (the image defines `ICAdd` twice) |

The 94 are three groups: contract bodies (Abs, CPUId, Call, Floor, GetRAX, GetRBP, GetRSP, Round,
Sqr, Sqrt, Trunc, SaveExceptRegs, TaskEndNow, Yield, GetMcause); RV-only callers (RVWinCsrr*,
RVTrap*, RVJiffies*, RVUartIrq*, RVBpFence, CsrNum, ...); and the seven names unresolved on rv64
too (DocDataFmt, DocDataScan, DocFormBwd/Fwd, DocInsDoc, FarCall32, PopUpPickLst).

**m68k compiles every function** (the M12 check runs after the final code pass, and with it
bypassed in a probe the image is rc=0), and stops at M12: 60 globals with a non-zero initialiser,
which a big-endian target cannot byte-swap without each field's width. 43 of them are scalars or
arrays of one intrinsic width (18 U32 arrays, 16 I64 scalars, ...), 7 record a class: six instances
(`intermediate_code_table`, the two `CBGR48` palettes, `music`, `internal_types_table`, `cnts`)
that need per-field widths, and `the_heap`, which is 8 bytes and so a pointer, an I64 swap. 10 record no class. Some of those are U8 tables such as `num_lock_map`, which
need no swap at all and are refused only because the check counts bytes, not elements.

Two of these limits were invisible to every case until the image hit them, because every case
was a few KiB with a small frame. `x_far_data.hc` (a global past 1 MiB) and `x_big_frame.hc`
(narrow locals between 255 and 2048 bytes from fp) now hold them. The frontend fuses a
frame-slot access only within rv64's own ±2048 and leaves farther ones as address-and-store,
which is why that window and not "any big frame" is the one that matters.

So the next order is: the split of RV-only callers (it shrinks the 94 on three arms at once), then
contract bodies per arm (GetRSP first). M12 sits beside that for m68k, the scalar/array part
first.

**The RV-only caller split, measured (895bb314, 9d5f6fe4).** Fifteen functions called the 49
RISC-V primitives, not whole files. The four tools' RISC-V halves moved verbatim into
`Kernel/Arch/riscv/` as ArchDbg, ArchExplore, ArchBp and ArchClk, included in place, and the rv64
image is byte-identical apart from import slots. The names neutral files call are now a written
contract: `Kernel/Arch/ArchDbg.HH`, `ArchExplore.HH`, `ArchBp.HH`, `ArchClk.HH` and `ArchCsr.HH`,
21 externs that every arm's image includes. On x86-64, **with every Arch/Target file empty** (no
probe externs and no defines any more), the image compiles with **65** unresolved imports, down
from 94, and none of them is a RISC-V primitive:

| Group | Names |
|-------|-------|
| tool contract (per-arm bodies, or absent) | Csr Mcause Mstatus Pg PgAt Plic Pmp Pt PtDemo PtWalk Uptime, RVWinMcauseName RVWinSerialRegs RVWinSerialCsrs Reg RVWinSerialFault, RVBp RVBpClr RVBpSymPrint RVBpRestoreAll, RVClkMeasureCoreHz, CsrNum |
| language contract | Abs CPUId Call Floor GetRBP GetRSP Round Sqr Sqrt Trunc |
| still RV-shaped | RvSetMEIE (9 virtio drivers enable external interrupts: a neutral IRQ name), GetMcause (only `Kernel/RVCsrDecode.HC:317`, which RVExplore includes: it belongs with ArchExplore) |
| as on rv64 | the 31 rv64 leaves too (trap, timer, UART IRQ, task switch, the Doc* and FarCall32 names) |

The RV prefixes on contract names are the names as moved. Renaming them is a separate step.

**The first per-arm bodies: `GetRSP` and `GetRBP` on every arm (2026-11-23).** A non-RISC-V
arm writes its bodies as **raw bytes**, because the host assembles only RISC-V:

    asm {
    GetRBP::
        BYTES;
        DU8  0x48, 0x89, 0xE8;   // mov rax,rbp
        DU8  0xC3;               // ret
    }

* **The compiler.** `BYTES;` after a block's label marks it (host/parser.c,
  `TryRawBytesBlock`), so no existing block changes meaning. Kernel/SerialDev/Keyboard.HC's
  `Name:: DU8` tables do not have the marker. The form is labelled-only, literal bytes only, and
  the size must be a multiple of the target's new `insn_align` (1 x86-64, 2 m68k, 4 otherwise).
  A malformed block is an **error**, never a fall-through to the RISC-V assembler. The bytes
  become `IC_RAW_BYTES`, which the **neutral** emit loop copies on every target. No backend has
  a case for it.
* **The files.** `Kernel/Arch/<isa>/ArchStack.HC` on all five ISA directories, included by
  Kernel_RV.PRJ as `Arch/Target/ArchStack`. riscv's is ArchUtils' two blocks moved verbatim.
  These are the first tracked files in `Kernel/Arch/x86_64`, `arm64`, `arm32` and `m68k`. The
  other nine names there stay absent, so a probe image still needs empty stand-ins for them.
* **Contract.** GetRSP is the caller's sp at the call: x86-64 is `lea rax,[rsp+8]` and m68k
  adds 4, to step past the pushed return address. GetRBP is the caller's frame pointer. The
  32-bit pair arms set the high half to 0.
* **Gates.**
  * `make raw-bytes-check` (run by cross-exec-oracle) assembles every DU8 line's comment with
    that ISA's GNU `as` and requires equal bytes. It is red on a missing comment, a relocation,
    zero lines checked, or a `BYTES;` block outside `Kernel/Arch/<isa>/`. Its self-test flips
    one byte.
  * `tests/x86/exec/x_getrsp.hc` runs each arm's own body. Its rows are relations between two
    frames, so a constant cannot pass: 0x3F on all five arms, floors 53 -> 54.
  * backend-controls has five `rawbytes-*` controls, one wrong body per arm plus a reversed
    neutral copy, and each goes red. Its snapshot is now keyed by path, because four of those
    files share a basename.
* **What the case cannot see**, and raw-bytes-check pins instead: a GetRSP one slot off that
  is still below every local.
* **Measured.** The probe image's unresolved imports went **65 -> 63** on x86-64, arm64 and
  arm32. GetRSP and GetRBP left all three lists.
* **CORRECTION (2026-11-23, after 779817de).** That commit said "the pair arms zero the high
  half", and it was false for rv32. rv32 then shared rv64's directory, and rv64's `mv a0,sp; ret`
  left a1, the high half of rv32's a0:a1 result, unset. x_getrsp.hc passed only because a1
  happened to hold 0. It held 0 because rv32's caller materialises a store address with
  `li a1,0` before the call, so even a read placed after a call returning -1 could not see it.
  The case now reads straight after such a call (`SpAfterOnes`). It catches that body on rv32,
  and an omitted zeroing on arm32 and m68k (measured, now `*-high-half-unset` controls).

**rv32 gets its own ASP directory, `Kernel/Arch/riscv32/` (2026-11-23).** rv32's `arch_dir` is
now `riscv32`. Its `ArchStack` and `ArchCall` are its own RISC-V bodies: the pair result, and
`sw` for ra. rv64's Call trapped there with mcause 2 at `Call+8`, on `sd ra,8(sp)`. The other ten
files are one-line `#include "../riscv/<File>"` forwards, so rv32 still compiles rv64's bodies
for them. Its REPL image keeps the same 31 imports as rv64, and its GetRSP/GetRBP/Call
disassemble to the words written. Rewriting the raw-word path to narrow `sd`/`ld` was rejected.
That would fix `sd ra` but silently half-write a data store such as CPUId's `sd t0,N(a1)`,
turning a trap into a wrong value. **rv32's remaining debt:** 59 rv64-only words (`sd` 39, `ld` 21,
one `amoadd.d`, less rv64's own Call) in the files it forwards: ArchRegs 52, ArchUtils 4,
ArchCmp 2, ArchSmp 1.

**`Call` on every arm (2026-11-23).** `Kernel/Arch/<isa>/ArchCall.HC`. riscv's is ArchUtils'
block moved verbatim, and the four others are raw bytes. Each body takes the pointer where that
arm's contract puts it (rdi, x0, arm32 `[sp]`, m68k the low word at `8(sp)`). Each leaves the
callee's I64 result as that arm's result and returns 0 for NULL without calling.
* **Cache sync per arm:** arm64 `dsb ish; ic iallu; dsb ish; isb`, arm32 ICIALLU + `dsb; isb`,
  and nothing on x86 (coherent fetch) or m68k.
* **OPEN on arm64 and arm32:** the data side is not cleaned to the point of unification, since
  `dc cvau` needs a length Call does not have. On m68k a 68020+ I-cache is not flushed. QEMU
  models no caches, so no gate here can show either.
* **Gate:** `tests/x86/exec/x_callptr.hc` (0x7F on all five arms). It checks wide and negative
  results, that the callee ran exactly once, that NULL calls nothing, and a nested Call from a
  callee with a frame.
* **Controls:** one wrong body per arm, rv32's included. Floors 54 -> 55.
* The case calls with KernelB.HH's own prototype in scope (`_extern _CALL I64 Call(U8 *)`),
  as the image does, so the argument arrives where the kernel's calls put it.
* **Measured:** the image's imports went **63 -> 62** on x86-64, arm64 and arm32.

**`make arch-imports-check` holds that number now** (tests/scripts/check_arch_imports.py).
* It compiles the REPL image for rv32, x86-64, arm64 and arm32 and pins each import list name by
  name in `tests/arch_imports/<arm>.txt`. A new name is red, and so is a name that left without
  its line being deleted. m68k joins after M12.
* The missing ASP files are empty files in a **temporary overlay root**, so nothing is written
  into the worktree. `Kernel/` there is real directories of per-file symlinks, because a relative
  `../Arch/Target/` include through a symlinked directory resolves into the real tree.
* Pinned 2026-11-23: rv32 31, x86-64 62, arm64 62, arm32 62.

**`Sqrt`, `Sqr`, `Abs` on every arm (2026-11-23).** `Kernel/Arch/<isa>/ArchF64.HC`. riscv's
three blocks are moved verbatim from ArchUtils.
* **Bodies.** rv32 has its own: no `fmv.d.x` there, and the F64 pair goes through the stack with
  fld/fsd, as its backend's own F64 code does. The four others are raw bytes on each arm's
  hardware FP: SSE, arm64 FP, VFP and the 68040 FPU. Every arm's backend already computes F64 in
  hardware, and each harness enables it.
* **m68k precision.** m68k rounds once, to double, because the harness sets FPCR to double
  precision (be_m68k.c `K_FPCR_RN`). Extended precision followed by a second rounding could
  differ in the last bit. Nothing in this case would see a harness that left FPCR at extended.
* **The contract** is IEEE: correctly rounded sqrt and multiply, and a bitwise Abs.
  * A NaN result's PAYLOAD is not part of it. RISC-V returns the canonical 0x7FF8.., x86 the
    negative "indefinite" 0xFFF8.., so only NaN-ness is checked there.
  * Abs is bitwise on every arm, so its NaN keeps the payload exactly.
* **Gate.** `tests/x86/exec/x_f64contract.hc` returns 0xFFF on all six targets. Every expected
  value is a bit pattern computed outside the tree, and every input is built from bits, because
  a decimal literal can lex one ULP off (limit #35). So the arms cannot pass by agreeing on a
  wrong value. Controls: one wrong body per arm. Floors 55 -> 56.
* **Floor, Trunc and Round stay in riscv/ArchUtils.** Their answer is RISC-V's saturating
  `fcvt`: `Floor(1e30)` is 2^63, NaN is 2^63-1, and -0 comes back +0. x86's `cvttsd2si` answers
  differently, so another arm either reproduces those artifacts or rv64 adopts the true answer.
  That is the decision this plan reserves.

**What the raw-byte gates cannot see:** a branch whose ENCODING is right but whose TARGET is
wrong (`cbz x0, .+32` instead of `.+36` assembles fine and still returns 0 on the NULL path).
raw-bytes-check proves the bytes match the line, not that the line is the right one. Only the
exec rows judge the target.
* **A gate assumption this broke.** `repl-arch-gap`'s self-check surveyed every oracle case
  with `--target rv64` and required each IC to have a `case` in all four backends. That rests
  on "every arm runs the same IC stream", which a case including `Arch/Target/` violates by
  design (rv64 sees `IC_RAW_RV`, the others `IC_RAW_BYTES`). It now surveys each case with each
  arm's own `--target`, and treats `IC_RAW_BYTES` as neutral. Shown red with an injected miss
  and with a missing arm.

**Step A0, before anything claims `IC_RAW_RV` can reach 0:** make the gate attribute the 598 by
file and label, so the remaining work is visible per file instead of as one number.
**DONE 2026-11-17.** `HOLYC_RAW_ATTRIB=1` makes the compiler name the owner of every word it
emits: the exported `Name::` label, or for an inline block the function it sits in. `make
repl-arch-gap` now caps each `raw:<file>:<label>` row the same way it caps `occ:IC_RAW_RV`. The
rows must **sum to the survey's count**, and the gate feeds itself a copy with one block removed
to prove it notices. The REPL image's 598 words at A0, by file (this table is a snapshot, and the gate's baseline is the
current one):

| File | Words | Labels |
|------|------:|-------:|
| `Kernel/Arch/riscv/ArchUtils.HC` | 383 | 22 |
| `Kernel/RVWinSerial.HC` | 155 | 49 |
| `Kernel/StrA_RV.HC` | 34 | 6 |
| `Kernel/KCmpStubsRV.HC` | 9 | 2 |
| `Kernel/Drv/RVSmp.HC` | 7 | 3 |
| `Kernel/Drv/VirtioPci.HC` | 4 | 1 |
| `RVFwCfgYes.HC`, `RVClkUi.HC` | 2 each | 1 each |
| `RVDisasm.HC`, `RVExplore.HC` | 1 each | 1 each |

Measured, the work behind the number is lopsided. **`Exp` (135) and `Ln` (112) are 247 of the 598
words**, 41%, and they are the F64 blocks that need a decision about the answer, not a
conversion. Next come `RVWinSerial.HC`'s register snapshot/restore pair (42 + 17), then the four
`LB*` bit atomics (73 together). The file table above differs from the source-side table: that
one counts blocks in the tree, this one counts words in one image, and `RVPlicAplic.HC`'s blocks
are not in it.

---

## 3. S0 — per-ISA source selection: the mechanism already exists

The chokepoint for axes C, D and E is selecting one source file over another per target. **This
is not new infrastructure.** `templeos-riscv/scripts/kconfig.py` already generates one-line
selector headers from a defconfig:

```
// Kernel/Drv/RVUartSelected.HH — Generated by templeos-riscv/scripts/kconfig.py — do not edit.
#include "RVUart16550.HC"
```

Five instances exist today — `RVUartSelected`, `RVTimerSelected`, `RVFbSelected`,
`RVSifiveSelected`, `RVSifiveGemSelected` — plus `Kernel/RVAutoConf.HH`. Neutral code includes
the selector; the generator picks the body. Note it does **not** use `#if`, which is just as well:
`#if <expr>` is a no-op in this host compiler (only a literal `0` is false), so a Kconfig-via-`#if`
design would silently include everything.

So the **selection half** of S0 is cheap: extend an existing, working, five-instance pattern
from per-BOARD to per-ARCH.

**The expensive half is having a body to select — and today there isn't one.** A sibling for
`GetTSC`, the `L*` atomics or `InvlPg` cannot be written as `asm{}` on any arm but RISC-V,
because the host's `asm{}` assembler is RISC-V-only. Measured on 2026-11-16 with the kernel's
own `GetTSC` shape:

| block | `--target rv64` | `--target x86-64` / `arm64` |
|-------|-----------------|------------------------------|
| `rdtime a0; ret` | assembles | **refused**: `no lowering yet for -- IC_RAW_RV (0xbc)` |
| `RDTSC; SHL RDX,32; OR RAX,RDX; RET` | **dropped**, exit 0 | **dropped**, exit 0 |

`rdtsc`, `RDTSC`, `mrs` and `MRS` appear nowhere in `host/`. The second row is the dangerous
one: an x86-mnemonic block is classified as an "x86 construct" and **dropped with only a note,
`that code is NOT in the image`, and exit code 0**. An x86 sibling written the obvious way would
compile green and be absent. (The same happened to an RISC-V block using `rdcycle`, a mnemonic
this assembler does not know: one unknown mnemonic drops the whole block.)

So each sibling body needs one of two things, and choosing is per primitive:

* **an `_intern IC_*` lowered in every backend** — the route the port accessors took
  (MULTIARCH §3ay–§3bb), proven on all five arms, with a paired fixture per primitive; or
* **a per-ISA host `asm{}` assembler** — plan item 9, recorded as *on request only*. The host
  already has an encoder per backend (306 catalog rows for three of them), so this is wiring an
  existing encoder to the `asm{}` parser, not writing one; but it is still the larger change.

0. **S0.0** Make a dropped `asm{}` block **fail the build** when the image needs its label, and
   make an unknown mnemonic an error instead of an "x86 construct". Without this, every later
   step can pass by silently shipping nothing.
   **DONE 2026-11-16, in two halves that differ in kind.** A block naming a RISC-V register is
   now a compile **error** that names the mnemonic it stopped at, or the label that did not
   resolve. A sweep of all 1,769 sources found two real RISC-V blocks the host had been dropping
   silently. `RegSnapAddrFix` (dead code) was deleted. `seed/start.hc` now uses `lifp t0, MEM_FIXED`. "The image needs its label" could **not** be a compiler
   error: four called names (`FarCall32 SaveExceptRegs TaskEndNow Yield`) are bound to dropped x86
   labels and filled by the C runtime on purpose, and the compiler cannot know what a loader
   provides. So that half is a ratchet, `make dropped-labels-check`, fed by a new
   `dropped-label import:` line the compiler prints. Details and the hole that remains
   (register-free blocks): docs/ASM_PORTABILITY.md, S0.0.
1. **S0.1 (rewritten 2026-11-17): the selector is the target the compiler already has, never a
   Kconfig header.** The earlier text said to add `choice ARCH` and have `kconfig.py` emit
   `*ArchSelected.HH`. Two measurements rule that out:
   * `cross-exec-oracle` picks the arm with `--target` alone (`tests/scripts/run_exec_oracle.sh`)
     and never runs `kconfig.py`. It compiles one tree for five arms, and a tracked generated
     header can name only one of them.
   * The per-BOARD selectors already pay for being generated **and** tracked.
     `kernel-plat-matrix` rewrites them in place for each machine and restores virt at the end,
     so they are single-occupancy, and a concurrent build has raced them once already.
   `docs/MULTIARCH.md` §10 had reached the same conclusion (a `choice ARCH` stub is "superseded";
   `ARCH_RISCV32`/`ARCH_RISCV64` already exist and follow the `-march` choice). So:
   * **A primitive that is one instruction or one short sequence becomes an `_intern IC_*`
     lowered by every backend, rv64 included.** The IC is the selection, there is no sibling
     file, and the port accessors are the worked example. This covers the `L*` atomics,
     `InvlPg`, `SysHlt`, the flags pair, `GetRSP`/`GetRBP` and `CPUId`.
   * **Whole-file selection** (UART, trap, boot: axes C/D/E) will key on the `holyc_target`
     the compiler holds, e.g. a per-target include directory, so `arch-neutral-check` stays
     green. It must not be `#if`, which is a no-op in this compiler.
     **BUILT 2026-11-18, as the ASP (architecture support package).** `holyc_target` has an
     `arch_dir` field ("riscv" for rv64, "riscv32" for rv32 since 2026-11-23; x86_64, arm64, arm32, m68k), and host/lexer.c
     resolves `Arch/Target/` in an include path to `Kernel/Arch/<arch_dir>/`. KUtilsRV.HC and
     KMathA_RV.HC moved there as `Kernel/Arch/riscv/ArchUtils.HC` and `ArchMath.HC` by `git mv`.
     Four kernel blobs (e_kernel_fabs, e_native_tsc, kernel_timer_demo, kernel_virtio_9p_probe)
     are byte-identical before and after. A probe tree with an `Arch/riscv/` and an `Arch/x86_64/`
     body shows the selection: breaking only the x86_64 file fails `--target x86-64` and leaves
     rv64 green, and arm64, with no directory, fails on the include. `asm-placement-check`
     ratchets the rest: a Kernel `asm{}` block lives under `Kernel/Arch/<isa>/` or on
     `tests/asm_placement_allow.tsv` (42 blocks in 28 files, the x86 upstream corpus included).
     Controls: a new block in RVDoc.HC, a cap above the count, and a deleted row each fail it.
     **Open:** the guest compiler's include path does not resolve `Arch/Target/`. Phase3 loads a
     host-built Kernel.BIN and guest-compiles only the `MakeAdam_RV_Lite` units, so no gate has
     the guest compile `Kernel_RV.PRJ` (`Adam/MakeAdam_RV.PRJ` includes it); a guest build of it
     would fail on the include. That must be closed before self-hosting compiles the kernel.
     **Closed (2026-11-19):** `Compiler/Lex.HC` rewrites `Arch/Target/` to `Arch/<CMP_ARCH_DIR>/`
     where it joins the include path, as host/lexer.c does. `CMP_ARCH_DIR` is defined in the
     backend's header (`Compiler/RISCVRegs.HH`, "riscv"), so Lex.HC names no ISA. A compiler
     without one refuses the include, and a rewritten include that finds no file is a LexExcept
     instead of the silent empty source every other missing include still gets. Phase3 gates it
     by value: a guest-compiled `A:/Runtime/ArchInc.PRJ` includes `"Arch/Target/ArchProbe"`
     (relative, as Kernel_RV.PRJ writes it), which is staged only under `A:/Runtime/Arch/riscv/`, and calling it must return 0x5A17. Control: with the match
     disabled, the guest finds no file, compiles an empty source and the line is absent (rc=2).
     The refusal is gated at the REPL instead (kernel-repl-exepubs-smoke, under
     repl-holyc-smoke): `#include "/Arch/Target/NoSuch"` must print
     `no file A:/Arch/riscv/NoSuch.HC.Z`, and the next line must still answer `ans=23`. Control:
     with the LexExcept removed, that needle is missing (rc=2).
     **Found doing it, OPEN:** any compile error in phase3's loaded guest Compiler.BIN ends in
     KTRAP instead of reaching `RVPhase3CmpWrite`'s `catch`; a plain syntax error does it too.
     The REPL's guest compiler reports the same errors and continues. Whether the difference is
     the boot phase ("Still in boot phase", no Adam server) or the Loaded module's throw has not
     been separated.
     Layers, per the plan this follows: **compiler** (only ops generated code must inline),
     **ASP** (`Kernel/Arch/<isa>/`, by `--target`), **BSP** (the Kconfig-selected `Kernel/Drv/`
     drivers, by board; GetTSC is the first function moved there).
     **Deferred: renaming the port's `RV*` files.** No arm needs it yet: a file's name does not
     stop another ISA compiling it, and 117 Kernel files carry `RV`, four of whose stripped names
     (`Job`, `KMain`, `StrA`, `Kernel.PRJ`) collide with upstream x86 files still beside them. The
     neutral subset was not surveyed file by file; it is revisited when an arm needs it. What is
     ISA-specific, whatever the name,
     is the assembly, and the ratchet names it: 22 RISC-V blocks in ten port files remain outside
     `Kernel/Arch/` (StrA_RV's PUT_HEX_*, RVWinSerial's CSR reads, RVSmp/RVPlicAplic/RVFwCfgYes/
     VirtioPci driver CSR and AMO ops, RVClkUi, RVDisasm, RVExplore, KCmpStubsRV). They are
     triaged, not moved wholesale: a block HolyC can say is CONVERTED (that lowers `IC_RAW_RV`; a
     move does not), a CSR op moves to the ASP, and `_RV_HC_CALL` waits for the `Call` item.
     **Converted (2026-11-18):** StrA_RV's six `PUT_*` and RVFwCfgYes's `RVFwCfgSw` (a `U32 *`
     store, one `sw`; kernel-fwcfg-smoke fails with the store made a no-op). 42 -> 35 blocks
     outside `Kernel/Arch/`, `IC_RAW_RV` 515 -> 479. `e_kernel_puthex` is the witness: it calls
     each helper through an `_extern` alias into a capture sink and returns 7 only on the exact
     text; the old asm crashes it and a 3-digit `PUT_HEX_U16` returns 1.
     **Converted (2026-11-19):** `Exp` and `Ln`, the two largest blocks in `Arch/riscv/ArchUtils.HC`
     (135 + 112 words), are portable HolyC in `KUtilsPortable.HC`: the same rt_exp/rt_ln algorithm
     in the same operation order. An A/B probe against the asm agreed bit for bit on 9,601 inputs
     (Exp on a grid over [-790, 790] and 4,000 random points, Ln on 4,000 random points plus 0,
     negative, 1e-300 and 1e300). Both controls made the probe fail: a one-ulp `ln2` in Ln,
     and a perturbed `k` in Exp. `IC_RAW_RV` 479 -> 232. blob-imports-check now lists both;
     with the body renamed it fails.
     Driver blocks cannot go into `ArchUtils`, because `kernel_plat_demo` compiles drivers without
     it; they need their own `Arch/Target/` include.
     **Found while triaging (2026-11-18), OPEN: an asm `call` cannot return cleanly.** It lowers
     to IC_CALL, whose tail pushes the result (`addi sp,sp,-8; sd a0,0(sp)`) onto a stack the raw
     block does not model. StrA_RV's six `PUT_*` shims saved `ra` at `8(sp)` before the call and
     reloaded it from there after, so each printed its digits and then returned to 0 with sp off
     by 8 (measured on virt through `_extern` aliases). Nothing in the tree called them, so no
     gate saw it. They are HolyC now; the lowering itself is unchanged, and it is the reason
     `Demo/Asm/*` stays untranslated. The fix is an asm-only `call` that emits a bare `jal`.
   * Kconfig's role is only to choose which `--target` a board build passes.
2. **S0.2 (rewritten): the first pair is NOT `GetTSC`.** Its rv64 body is board-dependent
   (`#ifdef CONFIG_HAS_CLINT`: an MMIO `mtime` read, because `rdtime` traps on SiFive cores),
   so an intrinsic would have to carry a board choice, and the `#ifdef` would read RISC-V board
   config on an x86 build. Start with a pure-ISA primitive whose value an oracle row can check:
   `LXchgI64` (one `amoswap.d`), then the `LB*` bit atomics, which `Kernel/KernelB.HH` already
   tags `_intern IC_LBTS/IC_LBTR/IC_LBTC` exactly as upstream TempleOS does.

   **Status (2026-11-17): `LXchgI64` is DONE**, in three commits so each could be checked alone.
   Plumbing (b23fc8d0) added `IC_XCHG_I64` with nothing lowered. Lowering (58ae53ce) gave it a
   form on all six targets: rv64 `amoswap.d.aqrl`; x86-64 `xchg` (implicitly locked); arm64
   `ldaxr`/`stlxr` (cortex-a57 is ARMv8.0 and has no LSE `swp`); arm32 `ldrexd`/`strexd`
   between `dmb`s; m68k `cas2.l` over the two longs. The move replaced the `asm{}` body with a
   HolyC wrapper in `Kernel/KUtilsPortable.HC`, taking `occ:IC_RAW_RV` from 598 to 596.
   Three things about it are not obvious:
   * **The ordering is stronger than before.** The assembly was a bare `amoswap.d`. The
     intrinsic is `.aqrl` so that it matches x86's locked `xchg` rather than the weakest arm.
   * **rv32 is atomic on ONE hart only.** It has no 64-bit AMO, and the rv32 lifter silently
     narrows any `.d` AMO to `.w`, which would swap half the word. The rv32 form masks `MIE`
     around a `lw`/`lw` `sw`/`sw` pair. That is an ISA limit, and an SMP rv32 board would need
     a lock instead.
   * **No value row can tell an atomic swap from a load and a store**, so
     `make xchg-atomic-check` (run inside `cross-exec-oracle`) disassembles every arm and
     requires the atomic form at all 7 call sites in `tests/x86/exec/x_xchg.hc`. Its control
     rewrites the declaration as plain HolyC and must count 0. `blob-imports-check` now lists
     `LXchgI64`, because `bootstrap/holy_rt.h` also defines it: if the HolyC body ever dropped
     out of the image, the C runtime would answer and every value case would still pass.
   * **The guest compiler has not compiled any of this yet.** `Compiler/` has no `IC_XCHG_I64`
     and no `IC_PORT_*`, and `kernel-phase3-smoke` does not witness this change, because its
     Kernel.BIN is host-packed, not a guest build of `Kernel_RV.PRJ`
     (`tests/scripts/run_kernel_phase3_smoke.sh:7`). When the guest compiles the kernel itself,
     it will need these ICs, which is part of axes D1/D2 (guest emit and rebuild).
   **Status (2026-11-17): the four `LB*` are DONE too**, as a lowering commit (bd9c6003) and a
   move. `IC_LOCK_BTS/BTR/BTC` are opted in under the names `LBtsPrim/LBtrPrim/LBtcPrim`, so
   `KernelB.HH`'s upstream `_intern IC_LBTS` tags stay ordinary calls, which
   `port-intrinsic-check` asserts. `LBEqu` is HolyC choosing between two of them on `val`, which
   is one atomic operation either way, as the assembly was. `occ:IC_RAW_RV` 596 -> 523 (the four
   `raw:` rows, 73 words). Forms: rv64/rv32 `lr.w.aqrl`/`sc.w.rl` on the aligned word (so **rv32
   is genuinely atomic here**, unlike its `LXchgI64`); x86-64 `lock bts/btr/btc` on the aligned
   dword; arm64 `ldaxrb`/`stlxrb`; arm32 `ldrexb`/`strexb` between `dmb`s; m68k `cas.b`. The
   three non-x86, non-RISC-V arms work on bytes, so no endianness question arises. As with the
   swap, the assembly's plain `lr.w`/`sc.w` became acquire-release. Values are pinned in
   `e_native_lbit.hc` (0x3FFF, the asm's answer before the move and the HolyC's after) and
   `x_lbit.hc` (0x1FFF on all six arms), and the atomic form at 22/22 call sites by the `lbit`
   suite of `xchg-atomic-check`. `blob-imports-check` lists all four; deleting the `LBEqu`
   wrapper turns it red. The guest-compiler caveat above applies unchanged.
   **`SysHlt` is `HLT;`** (IC_HLT already existed on every arm), 523 -> 521. No value row can run
   a halt, and `x_sysops.hc` had none, so a dead `HLT` or one swapped for `INT` passed every
   gate, with x86's bytes pinned by nothing. `tests/x86/form/hlt.hc` is compiled and never run,
   and the new `hlt` suite of `xchg-atomic-check` counts one `wfi`/`hlt`/`stop` per `HLT;` on
   all six arms, with a `PAUSE;` control that must count 0. The one-halt answer is kept (stock
   loops; the asm and HolySysHlt did not), and so is m68k's `stop #0x2000` divergence, which
   enables interrupts (M68Stop).
   **`GetRFlags`/`SetRFlags` are HolyC over `IC_GET_FLAGS`/`IC_SET_FLAGS`**, 521 -> 517. The word
   is the one PUSHFD/POPFD park (mstatus, RFLAGS, DAIF, CPSR, SR), so its VALUE is per-arm by
   design. No oracle row prints it, and none needs a differs row: `x_rflags.hc` compares
   snapshots taken on the same code path. Its rows check that Get is stable, that it sees
   CLI/STI, that Set overrides, and that Set is not a constant (0x7F on all six arms). Its
   x86 controls gave 0x67 for a no-op Set and 0x1B for a constant Get. `e_native_rflags.hc`
   pinned 0xFF against the assembly first, adding the rv64-only row that CLI/STI differ in
   exactly mstatus.MIE. **arm32 writes `cpsr_fc`, not POPFD's `cpsr_c`**: with `cpsr_c`, NZCV
   from the code between a Set and a Get showed through (measured: 0x67).
   **`IC_INVLPG` is lowered on all six arms** (InvlPg's body, through the opt-in `InvlPgPrim`).
   Each arm uses its all-ASID form, so an unaligned address's low bits are never read as an ASID:
   rv `sfence.vma` (rs2 = zero), x86 `invlpg (%rax)`, arm64 `ubfx #12,#44` + `dsb ishst` + `tlbi vaae1is` +
   `dsb ish` + `isb`, arm32 the same barriers around TLBIMVAAIS (`c8,c3,3`), and m68k `pflush (a1)` (68040) run twice, under DFC 5 and then DFC 1, with DFC put back. A 68040
   `pflush` matches only the function code in DFC, and QEMU ignores DFC, so that is argued from the
   manual, not measured.
   No harness maps a page whose translation could change under the flush, so `x_invlpg.hc`'s
   rows (0x1F) can only see that it executes at the harness's privilege, consumes its one operand,
   and leaves memory alone. They pass with the flush deleted. The witness is the new `invlpg`
   suite of `xchg-atomic-check`. It counts the whole sequence once per call site, so the harness's
   own startup flush cannot satisfy it. The plain-body control counts 0, and deleting arm64's
   `ubfx` or x86's `invlpg` turns that arm red. KernelB.HH tags InvlPg itself `_intern IC_INVLPG`,
   an IC now in the table, so only the opt-in list keeps it an ordinary call. `port-intrinsic`
   holds that as its fourth control.
   **`InvlPg` is HolyC over it**, 517 -> 515. There is no pin case: InvlPg is U0, and the only value
   the assembly produced was the address its `ret` left in a0, which no caller can read.
   **CORRECTION (2026-11-18): in the kernel that body never ran the flush.** Kernel_RV.PRJ
   includes Compiler/CompilerA.HH, whose `#define IC_INVLPG 0x65` (the upstream opcode number)
   expanded the `_intern` symbol to a number before the parser could bind it, so `InvlPgPrim`
   was compiled as an ordinary call to a function nothing defines: an import slot, in every
   kernel image. The `invlpg` suite stayed green because its probe does not include that header.
   `portability-seam-check` reported `InvlPgPrim` in the win image, which is how it was found.
   The parser now reads the `_intern` name from the source before expansion; `InvlPg` compiles
   to `sfence.vma`. `blob-imports-check` now lists all 13 kernel `*Prim` names, and with the fix
   reverted it fails on `InvlPgPrim`. `IC_INVLPG` was the only intrinsic name CompilerA.HH defines.
   **`IC_GET_TSC` is lowered on all six arms** (GetTSC's body, through `GetTSCPrim`). The arms read:
   * rv64: `rdtime`, the assembly's own word. It traps on SiFive U cores, which is why the
     kernel's GetTSC is the board timer driver's read (see below), on every board. On RISC-V the
     intrinsic is reached only through `GetTSCPrim` in tests.
   * rv32: the lifter now turns any read of cycle/time/instret into a pair into
     `timeh`/`time`/`timeh` + `bne` retry. A zeroed high half would wrap in about 7 minutes at
     10 MHz and freeze every `GetTSC > stamp + delta` caller.
   * x86: `rdtsc` with edx:eax joined.
   * arm64: `mrs cntvct_el0`.
   * arm32: `mrrc` CNTVCT, lo r4 and hi r5.
   * **m68k: a software counter**, a 64-bit word at `stmt_lock_addr + 8` read, incremented and
     stored. The 68040 has no counter in the ISA. This is monotonic and advances per read, but it
     is NOT time; a board timer is the open item.

   The unit and origin are per-board everywhere, so `x_tsc.hc`'s rows (0x1F) are relational:
   non-decreasing, advances by bounded retry, nearby delta below 2^32, a value live across the
   read, and three reads ordered. A constant-return control gives 0x1D. A dropped or swapped high
   half passes them all until the low half wraps, so the `tsc` form suite counts each arm's whole
   read: the x86 join, the rv32 retry, both arm32 registers, and m68k's load/add/addx/store.
   Disabling the rv32 retry or x86's `shl` turns those arms red. `e_native_tsc_clint.hc` (0x1F)
   runs the same rows through the kernel's GetTSC. That is the CLINT path, not the asm, which is
   why GetTSC never had an `IC_RAW_RV` row: the default image does not contain the asm.
   **`GetTSC` is a BSP function now**, the first one: `Kernel/Drv/RVTimer.HC` defines it as the
   Kconfig-selected timer driver's `RVClintMtime` (CLINT mtime, the Ibex hi/lo/hi pair, the Xps
   Timer0). The kernel no longer tests `CONFIG_HAS_CLINT` for it or reads a CSR, so no RISC-V
   kernel board reaches `IC_GET_TSC`; the IC stays as the primitive for arms whose counter is in
   the ISA, held by `x_tsc.hc`. (An intermediate commit moved the `#ifdef` block into
   KUtilsPortable and claimed `kernel-plat-matrix` compiled its `#else`. It did not: the matrix
   builds `kernel_plat_demo.hc`, which never included KUtils.) The demo now calls GetTSC on every
   matrix board, outside its CLINT `#ifdef`, and requires it to advance and stay ordered
   (`tsc_ok`). blob-imports lists GetTSC because holy_rt.h has a HolyGetTSC to stand in for it.
   That check went red on amd_microblaze_v at once, and the cause was NOT GetTSC: the Xps timer
   and interrupt-controller drivers did their MMIO through `InU32`/`OutU32`, which the plat demo
   (no KUtils) left as unresolved imports for the C runtime's stubs: reads 0, writes nothing.
   Timer0 had never run in the matrix, and its `clint_ok` line passed on a constant. Both drivers
   now use `*(U32 *)` MMIO like the CLINT and Ibex ones, and `build_kernel_plat.sh` refuses an
   image whose HOFYIMP1 trailer still lists a port-I/O name (a control restoring the old driver
   fails the build; one making GetTSC return a constant fails virt on `tsc_fail`).
   **Open:** the Xps Timer0 is 32 bits, so amd_microblaze_v's GetTSC wraps every ~43 s at 100 MHz;
   opentitan's matrix image is an RV32 asm harness, so the Ibex read is not run by any gate.
   **Open, guest compiler (D1/D2):** `Compiler/OptPass_RV.HC` lowers upstream's `IC_RDTSC`
   (KernelB.HH's tag on GetTSC) to `csrr a0,cycle` (0xC00), not `time`. So a GetTSC the guest
   compiler intrinsifies reads a different counter from the kernel's GetTSC. No gate covers that
   lowering.
3. **S0.3** Migrate the remaining 3 per-ISA blocks plus `GetRSP`/`GetRBP`, arm by arm, each with its own gate.
4. **S0.4** Only then can axis A reach 0 — and only after A0 and the F64 decision.

**Gate for S0:** an `arch-sibling-check` — every sibling set has one member per supported ARCH,
no neutral file names a sibling directly, and unselected members are absent from the blob (the
`MUST_BE_IN_BLOB` technique **with** the vacuity control from §3bb, since "not an import" is also
true of a name nothing references).

**Known hazard:** these selector headers are *generated **and** tracked* — the class that has
already bitten this port three times (hand edits vanish; the committed copy drifts stale).
`Kernel/RVCmpRtPatch.HH` was stale in HEAD for five commits for exactly that reason (fixed in
dc6d5b20). Any new
generated selector needs a check that the committed copy matches what the generator emits.

---

## 4. P-1 — fix interactive input on rv64 before porting it four times

**DONE 2026-11-16. It was not input.** The six smokes (`bootloader-smoke`, `gdb-uart-smoke`,
`trap-frame-smoke`, `term-probe-pty`, `repl-uart-echo-pty`, `repl-uart-xon-pty`) all boot
`build/hc_repl.elf` as built by `make -C bootstrap/hc_repl all`, the image compiled from
`bootstrap/seed/*.hc`. Every failing log already showed the typed line echoed (`> 1+1;`), so the
input arrived. What hung was evaluating it. The plan's reading ("localises the fault to input
delivery") was wrong, and so was the reasoning behind it: the passing `repl-holyc-smoke` boots a
*different* image (`repl-cmp.elf`), and that image answers typed input fine.

gdb on the hang: `pc=0`, `mtvec=0`, and on the way there a **store access fault at address
0x58** inside `TrapInit`, before `TrapInit` reached the line that installs `mtvec`, so the fault
handler was address 0 and the core looped there forever. The cause is 290c20a4 (the ULX3S
commit), which replaced literal host-slot addresses with `MEM_*` names and dropped the
parentheses that turned the sum into one value:

    #define TRAP_NAME_BUF_SLOT MEM_HOST_SLOTS+0x58
    *(I64 *)TRAP_NAME_BUF_SLOT = TRAP_NAME_FIXED;   // = *(I64 *)MEM_HOST_SLOTS + 0x58 = ...

That is "load slot 0 and add 0x58". Slot 0 holds 0, so the store went to 0x58. The same
substitution appears **60 times in 11 seed files**: 10 `#define`s and 50 inline
`*(T *)MEM_HOST_SLOTS + 0x..` reads, among them the UART RX ring pointers that `term.hc`,
`uart.hc`, `zmodem.hc` and `trap.hc` drain, and `Reset()`'s re-entry store. All are now
`*(T *)(MEM_X + off)`, which is what the same commit had written correctly elsewhere
(`*(I64 *)(MEM_HOST_SLOTS + 0x140)`). After the fix, all six smokes pass.

**Why it compiled:** the *host* compiler accepted an assignment to a value. `a + 1 = 5`,
`7 = a`, `a++ = 3` and `(a+1)++` all compiled with rc=0 and stored to an address equal to the
value. The guest compiler never did: typed at `repl-cmp.elf`, `a+1=5;` answers TempleOS's own
"Invalid lval at" (`Compiler/PrsExp.HC`). The host now rejects it too, for `=`, all ten compound
operators and both forms of `++`/`--`; `tests/compiler/negative/n_assign_to_*.hc` pin it.

Turning it on exposed a second silent host miscompile of the same kind. A postfix cast to a
sub-word type used as a store target (`b[4](U32) = v`, and likewise `op=`, `++`, `--`) appended
a mask after the load, so the assignment stored `v` at the *loaded value*. The guest compiler
gets this right too. The mask is now cut off whenever the expression is used as an lvalue, and
kept on reads, so no read's bytes move. There are six sites in `Kernel/` (`KMain.HC` SysGrInit's
border chars, `DskCDDVD.HC` ISOInit, `FileSysFAT.HC` FAT32DirFill). Across every compiling source
in the tree only those three functions change size (-96/-104/-112 bytes, the removed masks).
`tests/exec/cases/e_postfix_cast_store_narrow.hc` (0xFFFF) holds it, and it crashes on the old
compiler. `e_postfix_cast_store.hc` could never have seen this, because it casts only to `(I64)`,
which has no mask. The only intended uses of value-assignment were four `(mod + OFF)(CTask **) = Fs;`
lines in `Kernel/RVPhase3.HC`, now `*(mod + OFF)(CTask **) = Fs;`. Under one compiler the whole
3 MB phase3 image is byte-identical either way.

**What still holds from the original framing:** a gate that types a command and asserts the
answer was the right ask. Those six smokes are that gate (with `baremetal-smoke`, which booted
the same seed image and went green with them). They were red from 290c20a4 (2026-10-28) to
2026-11-16 because the cluster was read as one known bug rather than measured. Lesson recorded in memory: an echo
in the log is evidence the input path works.

(The other three reds are separate: `kernel-demo-blot-smoke` and `kernel-gr-scenes-smoke` are
moved framebuffer hashes that predate the X2a group — do not re-pin without bisecting the commit
that moved them and looking at the PNG; `kernel-psalmody-smoke` is 10 compile errors in
`tos/Apps/Psalmody`, a port gap.)

---

## 5. Per-ISA order

Each arm assumes S0, A0 and P-1 are done. D2 (guest rebuilds the system) is shared work fixed on
rv64 first.

### 5.1 rv32 — nearest, because axis D is an edit not a sibling

1. **R1** Compile the **kernel** for rv32 at all: take an rv32 defconfig, switch it to
   `--target rv32`, and find what breaks.
2. **R2** `I64` on a 32-bit machine, kernel-wide. The host backend has an rv32 virtual-word
   expander; the kernel's HolyC has never been compiled where `sizeof(I64) != sizeof(U8 *)`.
   Expect `MEM_*` maps, `CTask` offsets and every pointer-cast structure to surface. **This, not
   codegen, is the content of rv32 axis C** — and `rv32-uart-smoke` passing says nothing about it.
3. **R3** Boot that kernel to a prompt on `qemu-system-riscv32`. Gate: a typed command answered.
4. **R4** Teach `Asm_RV.HC` the rv32 subset (XLEN, no `*W` forms) — an **edit**, not a sibling set.
5. **R5** `rv32-phase3-smoke` mirroring `kernel-phase3-smoke`.

### 5.2 x86-64 — the first genuinely different ISA

0. **X0** Wire `x86-p0-smoke` into an aggregate target and take it off the DEBT baseline. Until
   then x86's only boot gate asserts nothing in CI.
1. **X1** (**DONE 2026-11-24**, 119 rows; see section 9.4) Build the **x86 encoder catalog**. arm64/arm32/m68k each have ~100 rows checked
   byte-for-byte against the ISA's own assembler, and that gate found 3 real bugs on its first
   run; `ARMS="${ARMS:-arm64 arm32 m68k}"` shows x86 has none. Do this before trusting x86 bytes
   in a kernel.
2. **X2** P2 kernel: IDT (not a CSR trap frame), PIT/APIC timer, COM1 console — the console is
   reachable now that the nine accessors emit real `in`/`out` on x86-64 (§3bb).
3. **X3** Axis E is mostly **transcription** here: `GetRFlags/SetRFlags/InvlPg/CPUId` are native
   x86 operations, so x86's siblings are the original spellings.
4. **X4** Guest sibling set. x86's variable-length encoding makes the guest assembler the hardest
   of the five. **The upstream x86 back end is not a free X4 (measured 2026-11-25).**
   `Compiler/BackA/B/C.HC`, `BackFA/FB.HC` and `OptPass789A.HC` are TempleOS's own x86-64 back
   end, but they pass arguments on the stack and the callee pops (`RET1`, `0xC2` at
   `OptPass789A.HC:413`). The host x86-64 back end passes them in SysV registers (rdi, rsi, ...)
   and the caller pops (`be_x86.c` `IC_ENTER`). Code the guest emits must call host-compiled
   kernel functions, so reusing upstream needs a convention change on one side. Read upstream
   as a reference, the same as for `Asm.HC`.
5. **X5** `x86-phase3-smoke`.

### 5.3 arm64

**The per-arm ladder to a self-hosted REPL (user decision 2026-11-25: straight to self-hosted,
no tethered HolyC REPL first).** arm64 goes first. The other arms follow the same rungs, and
each rung lands with a wired gate.

* **K1. The image compiles for the arm.** Measured 2026-11-25: `kernel_repl_exepubs_demo.hc`
  with `--target arm64`, `x86-64`, `arm32` or `m68k` stops at the same 25 errors. Nine are
  missing `Arch/Target/` files (`ArchUtils ArchCmp ArchSmp ArchCsr ArchDbg ArchExplore ArchClk
  ArchBp ArchAsmCtx`), and the rest look like knock-on errors from them. That image is the
  RISC-V *board* kernel (`Kernel_RV.PRJ`: KStartRV, the SiFive, PLIC and virtio-mmio drivers,
  RVWinSerial, the debugger and explorer UIs). So K1 is a **per-arm kernel PRJ**: the neutral
  core (StrA, Mem, hashes, StrPrint, KTask, KExcept, ...) plus that arm's own boot, console
  and `Kernel/Arch/<isa>/`. It is not the RISC-V image with its holes filled.
  Gate: rc=0, plus the import trailer's undefined names kept as a ratchet (the arm's
  worklist). An undefined name is never stubbed to 0.
* **K2. It boots.** The harness boot (`exec_arm64.S`: MMU on, Normal memory) runs the image's
  HolyC entry, and HolyC prints a banner on the board's UART (PL011 on `-M virt`) through its
  own driver. This is A1.
* **K3. The kernel works.** The heap, `Print`, hash tables and `throw`/`catch` run on the arm.
  A trap vector turns a fault into a printed cause. This is A2. Gate: a scripted HolyC
  self-check inside the image, plus a negative control.
* **K4. The guest front end runs there.** The neutral compiler (Lex, Prs, OptPass012-6) parses
  a line and prints its IC count. This needs no back end.
* **K5. The guest back end emits the arm, and the prompt answers.** This is
  `BackLib/BackF/BackA/B/C/OptPass_<isa>.HC`, shaped like the RV set (about 4,800 lines on rv64,
  without its assembler). It must follow the host back end's callee contract (the table in §2)
  exactly, because emitted code calls host-compiled kernel functions. Gate: `1+2` at the prompt
  on QEMU answers 3. A define-then-call session passes, and so does a fault that returns to
  the prompt.
* **K6. Parity.** The guest emits for the exec-oracle corpus, and the results agree with the
  host `--target <arm>`. After that come T4 (the guest assembler) and D2.

The old A1-A4 below map onto these as A1 = K2, A2 = K3, and A3 = K5 plus T4.

**K6 status (2026-12-02): measured, gated, 29/60 on every stack arm.** `make k6-parity`
(`tests/scripts/run_k6_parity.sh`, run by `cross-exec-oracle` after the oracle) boots each arm's
prompt image fresh per case, sends the case as one BLOCK (STX..ETX, acked every 16 bytes,
`Compiler/StkRepl.HC`), types `Print("K6 %X\n",main);`, and compares with the host
`--target <arm>` answer the oracle just wrote to `build/execoracle/.answer.<arm>`. Driver:
`tools/k6_parity.py`. Floor `tests/k6_parity_floor.tsv`; reasons for an expected difference in
`tests/k6_parity_differs.tsv` (a listed case that agrees fails as STALE). Control: x86's XOR
lowered as OR turns x_compound and x_float red and drops the arm below its floor.
Two rewrites of the source, reported per case: `#include "/Kernel/..."` is inlined (no file
system at the prompt), and a bare prototype `T F(a);` becomes `extern` (the guest, like stock
TempleOS, parses it as a definition with an EMPTY body; calls bind to that body).
Fixed on the way: `ExePutS` stopped at the first statement that emits no code, so everything
after an `extern` in one ExePutS was dropped silently (Compiler/CMain.HC); the prompt now plants
the host's intrinsic names (`IC_PORT_IN_U8`... as the guest's own codes) and NULL/TRUE/FALSE/
ON/OFF (Compiler/StkPubs.HC); m68k copies a narrow parameter to its slot's HEAD in the prologue,
as the host does, instead of redirecting accesses to the tail, which `&param` could not follow
(x_params_addr, x_redef_params read 0), in the varargs prologue too (`Vn(U8 a,...)` answered 2,
not 902; now a prompt line).
2026-12-07: the guest front end takes C prefix casts `(T)x` (PrsPrefixCast: a relabel as
`(x)(T)`, plus the host's sub-word narrowing; prompt line Kp), and BackStk lowers the port ICs
(IN_*/OUT_*: `in`/`out` on x86-64, read 0 / write dropped on arm64 and m68k, as the host; the
value goes to the return register for CALL_END, since these interns have no result operand).
BackStk also lowers a surviving IC_HOLYC_TYPECAST as a move, as stock OptPass789A does; it was
lowered as nothing, so `(x)(T)` and every prefix cast left the result slot unwritten (Kp read
1000). 32/61 per arm (x_f64contract, x_portio).
2026-12-07, later: BackStk lowers the atomic exchange (`IC_XCHG_I64`, planted as the guest's own
`IC_LXCHG_I64`, not `IC_SWAP_I64`: xchg on x86-64, ldaxr/stlxr on arm64, cas2.l on m68k) and the
locked bit ops LBTS/LBTR/LBTC (lock bt* on the aligned dword, ldaxrb/stlxrb, cas.b), the host
back ends' forms. Branches and JMPs now follow label forwarding (`OptLabelFwd`), as stock's back
end does: OptPass012 forwards a label that is followed by a JMP, and without the chain
`if (a) { if (b) return x; } else y;` fell into the else (x_lbit answered 1E46 on x86-64 and
arm64). 34/61 on x86-64 and arm64 (x_xchg, x_lbit), 33 on m68k (x_xchg; x_lbit stops in the front
end: `g_f + 1` is not taken as a pointer by the M12b width rule). The gate now fails on a FAULT.
Then the system ops the KUtilsPortable bodies need: IC_GET_RFLAGS/SET_RFLAGS (RFLAGS via
pushfq/popfq, DAIF, SR), IC_INVLPG (invlpg; the host's ubfx + tlbi vaae1is + dsb/isb; pflush under
DFC 5 then 1), and the host's `HLT;` statement as a new guest IC (IC_LHLT: hlt, wfi, stop #$2000),
planted at the prompt as `HltPrim()` behind a prompt-only `#define HLT`. ToI64/ToF64 are declared
at the prompt, and BackStk now returns their value in the return register: like every res_cnt-0
intern they have no result operand, so a call read whatever the register held (ToI64(-87.3)
answered 0x41B57B0 and KUtilsPortable's Exp(-60.0) a NaN; x_explog's 200 values were checked one
by one against a Python replica that reproduces the host hash). m68k's narrow-parameter prologue
read the declared class's raw_type, which a typed union (`U16i union U16`) carries only on its
fwd_class, so every such U16/U32 parameter read 0 (x_subelem); now through OptClassFwd.
45/61 on x86-64 and arm64, 44 on m68k (the ten KUtilsPortable cases and x_invlpg).
What stops the other 13 to 14, the same on all three arms:
* FRONT END, host dialect the guest lacks: a call through a pointer variable `fp(a)` (3), a local redeclared
  in a sibling block (x_pair_wide), STI/CLI statements (x_rflags), kernel classes absent at the
  prompt (`CTask`, x_try), harness-only `_extern _CALL` / `__imp_` (x_callptr, x_import_call).
* BACK END, named refusals: RDTSC and CALL_INDIRECT2 of a
  varargs call with more fixed arguments than registers (m68k: ENTER body > IC_BODY_SIZE; m68k
  also refuses a bit string's address that is an array plus an int, M12b: x_lbit).
* KNOWN (differs.tsv, each row stating the guest's exact answer): the host narrows a return
  value to its declared type and the guest does not -- the rv64 guest neither, so it is not
  BackStk's (x_narrow); a host AOT layout assertion (x_far_data); the guest LEXER reads
  `4611686018427387904.0` as 0xC3A999999999999A (x_f64_conv).

Then 48/61 on all three arms (2026-12-07). A call through a fun ptr declared with an EMPTY list,
`I64 (*fp)(); ... fp(5)`, took zero arguments in the guest front end and failed "Missing ')'";
the host ignores a fun ptr's list, so the guest now pushes whatever arguments such a call gives
(x_fnptr, x_call_args8, x_call_args12). `$$` (IC_RIP) is a PC-relative lea of the IC's own
address. m68k's ENTER copied each argument with two unrolled moves, 8 bytes each, so a
12-argument function outgrew IC_BODY_SIZE; past 4 arguments it is now a dbra loop, in the
varargs entry too (x_call_args12, x_varargs12). Left: `?:` (x_arrowparen), sibling-block
locals, STI/CLI, CTask, the harness-only cases, RDTSC, and on x86-64/arm64 a varargs call with
more than 4 fixed arguments (more than the argument registers hold); m68k's x_lbit (M12b).

Then 51/61 on all three arms (2026-12-08). CLI/STI lowered as planted interns (x_rflags);
sibling `{ }` blocks may reuse a local's name (x_pair_wide); IC_RDTSC lowered as GetTSC's body:
x86-64 rdtsc with edx:eax joined, arm64 `mrs cntvct_el0`, m68k a 64-bit word in the compiler
image that advances by one per read, as the host's (x_tsc). The kernel smoke's back-end refusal
probe moved to IC_BSF (`_intern 126`).

Then 53/62 on x86-64 and arm64, 52/62 on m68k (2026-12-08). A varargs call or definition whose
wire arguments (the fixed ones, argc, argv) outnumber the registers no longer refuses: the rest
go on the stack as the host passes any call, argument 6 (x86-64) or 8 (arm64) at the call's sp,
and the caller pops them. x86-64 pushes those words below the slots and the varargs entry reads
argc/argv as memory operands off the entry rsp; arm64 stores them at [sp+8j] as its wide
non-varargs call does and its entry loads them from x17. Both had to fit IC_BODY_SIZE: disp8
forms on x86-64; stp pairs, base-offset ldr and a copy loop past three values on arm64
(x_varargs12). The new x_varargs_wide holds the boundary x_varargs12 skips, argc and argv
straddling the last argument register (F = 4, 5, 6, 8), on all three arms. Only guest-to-guest
calls are exercised; the layout is the host's by construction, not by a mixed call.

Then 54/62 on x86-64 and arm64, 53/62 on m68k (2026-12-08). The guest lexer (Compiler/Lex.HC,
shared with the rv64 guest) multiplied the mantissa by 10 for every fraction digit, so the
`.0` of `4611686018427387904.0` wrapped I64 and the literal read 0xC3A999999999999A. A fraction
digit that no longer fits is now dropped (it is below F64's precision at that size), and the
literal is 2^62 as on the host: x_f64_conv agrees and leaves differs.tsv.

Then 58/64 on x86-64 and arm64, 57/64 on m68k (2026-12-08). PUSHFD/POPFD (IC_LPUSHFD/IC_LPOPFD,
planted as PushFdPrim/PopFdPrim) park the interrupt-status word in one machine-stack slot and
restore it; PAUSE (IC_LPAUSE) is pause / yield / nop. x_sysops agrees on all three arms after
one fixture fix: m68k's X flag is set only by arithmetic, so the guest's parked SR differed at
the fourth snapshot (0x2704 vs entry 0x2714) for a reason CLI never touches. The fixture now
ends each pass with an add of the same operands, so X is equal before every Snap().

Then 62/64 on every arm (2026-12-09): x_try agrees, and only the two KNOWN rows differ. The
prompt takes the HOST's try/catch semantics (a catch always ends the exception; stock TempleOS
re-throws unless the catch sets `Fs->catch_except`), as it took the host's `lock` and `_extern`.
When `ThrowPrim` is planted, PrsTryBlk emits three new guest ICs instead of SysTry/SysUntry:
IC_LTRY_ENTER pushes a four-slot handler record (prev, fp, a pad, the catch address from an
IC_GET_LABEL) below the statement-level sp and points `bs_try_top` at it; IC_LTRY_LEAVE pops it
(also once per enclosing try at a `return`); IC_LTHROW points sp at the innermost record and
POPS it, which leaves sp exactly at the try's own sp, restores fp and jumps to the catch, which is
inline code of the frame. No field is read by offset, so the slot size (arm64 16) and byte order
never enter. Each arm adds three primitives: BSAGetSp, BSASetSp, BSASetFp. The prompt plants its
own `CTask` (except_ch first), task block and `Fs` -- never the image's Fs, which the compiler
reads after the line, while x_try repoints Fs at a local -- and `throw()`, which stores the code
into the task block and through Fs, then unwinds; with no handler in the line it calls the
image's own throw (`Except:` at the prompt, which continues). The prompt clears `bs_try_top`
before each line. Control: an IC_LTHROW that does not pop the record FAULTs x_try (it re-enters
a stale handler).

Then 63/66 on every arm (2026-12-16), and the three that are not AGREE are all KNOWN. The new
x_dead_code's bit 2 assigns one class value to another (`g_b = g_a;`). The guest front end
refuses that with "Invalid lval", and so does stock TempleOS: V4.11 PrsExp.HC rejects an
assignment whose lvalue class has no `ptr_stars_cnt` and is not an internal type. The host
accepts it as a struct copy, and that hand-linked IC is what the case covers on the host. The
guest keeps stock's rule. A differs.tsv row's answer may now be `FRONTEND:<text>`, which waives
a compile error containing exactly that text and nothing else; if the case ever agrees, the row
is STALE.

**arm64 status (2026-11-25): K1, K2, K3 and K4 done.**
* `Kernel/KernelCore.PRJ` is the neutral core, moved verbatim out of `Kernel_RV.PRJ` (its lines
  17-167). The rv64 REPL image is byte-identical across the move.
* `Kernel/Kernel_arm64.PRJ` is the board header `Drv/Arm64VirtConf.HH`, the core,
  `Drv/Pl011.HC`, `Drv/Arm64GenTimer.HC` (GetTSC over CNTVCT_EL0) and KBootRV.
* The arm64 core imports the same 31 names as the rv64 core, all from parts neither includes
  yet. `Kernel/Arch/arm64/ArchUtils.HC` gave Floor, Trunc, Round and CPUId arm64 bodies, which
  needed `fcvtms`, `fcvtas` and `mrs` on the ID registers and `cntfrq_el0` in the T2 assembler.
  On NaN, arm64's Floor/Trunc/Round give +0.0 where RISC-V gives 2^63-1.
* `make arm64-kernel-smoke` (in `cross-exec-oracle`) boots it on `-M virt -m 512M`. HolyC's
  own console prints the banner, and timer, heap, StrPrint and hash checks pass. A control that
  moves the PL011 data register goes red for the missing banner alone.

**What K3 has to replace: the rv64 REPL is not C-free either.** `repl-cmp` links the C harness
`tests/exec/harness/oracle_out.c` (over `bootstrap/holy_rt.h`), and that harness fills **31
names** the HolyC image leaves undefined (measured 2026-11-25 from its import trailer):
* trap init and trap recovery (`RVTrapInit`, `RVTrapRecover*`);
* jiffies, preemption, `RVTaskSwitch`, `Yield` and `RVYieldInit`;
* buffered UART input (`RVUartIrqInit`, `RVUartGetBuffered`);
* the crash monitor, `SaveExceptRegs` and `TaskEndNow`.

A self-hosted arm64 REPL needs those as HolyC plus `ISA arm64;` bodies, not an arm64 C runtime.

**K3 on arm64 (2026-11-25).** The image now carries them itself:
* `Kernel/Arch/arm64/ArchTrap.HC`: the EL1 vector, built at run time in a 2 KiB-aligned buffer
  (each slot a copy of one position-independent template, its state found through
  `TPIDR_EL1`), `RVTrapInit`, and setjmp-style `RVTrapRecoverArm` plus `Disarm`/`Cause`/`Epc`/
  `Tval`/`Ra` (ESR/ELR/FAR/lr). An unrecovered exception prints `KTRAP vec= esr= elr= far= lr=`.
* `Kernel/Arch/arm64/ArchTask.HC`: `RVTaskSwitch` (KBootRV's RVSpawn/RVYield) and `RVCtxSw`
  (the kernel Yield over `CTask.rsp`, in `RVKFixSpawnFrame`'s frame shape, 112 bytes for sp
  alignment).
* `Kernel/KRtPort.HC`, ISA-neutral: the jiffy clock over GetTSC, the kernel `Yield` over
  `Fs->next_task`, `TaskEndNow`, `SaveExceptRegs`, polled `RVUartGetBuffered`, and loud
  bodies for the x86/RISC-V-only names (FarCall32, RVSifiveGemRd, RVVirtioPciIsrReg).
* Compiler fix: an `_extern _LABEL Name` read before `_LABEL` is defined used to stay an
  import even when the image defined `_LABEL` later, so a per-ISA `_YIELD` was compiled and
  never called. `BindForwardAliases` (host/parser.c) binds it; the rv64 images are
  byte-identical. Disabling it turns K3 red with `elr=0`.
* `make arm64-kernel-smoke` runs `tests/arm64/kernel_k3.hc`: brk and a translation fault
  recover with the right EC and FAR, jiffies tick, RVSpawn/RVYield interleave `ABMabm`, a
  Spawn'd CTask runs twice under the kernel Yield, and throw/catch lands. Its control leaves
  the first fault unarmed and must go red with `KTRAP vec=4` from the image's own vector.
  The smoke also pins the K3 image's 20 imports (`tests/arm64/kernel_k3_imports.txt`), because a boot
  proves only the names it calls. The list may only shrink.

**Still open after K3, honestly:** UART input is polled and no interrupt controller (GIC) is
driven, so Ctrl-C cannot stop an evaluation that never polls, and there is no timer
preemption (`RVPreemptReal`). The boot stub is the exec harness's GNU assembly (MMU, FPU,
a 16 KiB stack), the role rv64's `crt0.S` plays. The guest compiler will need a larger stack
than 16 KiB, which K4 has to provide. `GetRAX` is still an import (KDbg only).
`ArmSyncCode` (dc cvau / ic iallu over the built vector) is **unverified**: QEMU's TCG does not
model caches, so the vector would run with no flush at all. The 64-byte line size is an
assumption, because `CTR_EL0` is not read. This is board-only, and K5's JIT output needs the same flush.

**K4 on arm64 (2026-11-25).** The guest compiler's front end runs on AArch64.
* `Compiler/CompilerFront.PRJ` is the front end (Templates through OptPass6), moved verbatim out
  of `Compiler_RV_Body.PRJ`, which now includes it and adds the RV back end. The neutral half of
  `Kernel/KCmpStubsRV.HC` (HashAddAfter, CallExt*, LastFun, MHeapCtrl, the Doc/Ed stand-ins) moved
  to `Kernel/KCmpStubs.HC`, which `Kernel_arm64.PRJ` also includes. The rv64 REPL blob is
  byte-identical across both moves. The K3 import pin shrank from 20 to 17.
* `ArmCallOnStack(top, fn, arg)` (ArchTask.HC) runs a function on a stack the kernel allocates.
* `tests/arm64/kernel_k4.hc` runs CInit, parses `1+2*3<<2;` and runs OptPass012-6 in COCCompile's
  order on a pattern-filled 1 MiB stack. The passes leave `MOV(imm 25)`, HolyC's answer (`<<`
  binds tightest; C says 28). The walk is `k4_front.hc`, shared with an rv64 twin
  (`kernel_k4_rv64.hc`), and the arm64 lines must equal the twin's, recorded in `kernel_k4_ic.txt`
  by `run_kernel_smoke.sh --record-k4`. The control skips the passes and goes red.
* Measured honestly: this line used **2,128 bytes** of stack, so the 16 KiB boot stack was not
  yet the limit. The 1 MiB stack and its untouched-guard check are there for K5, whose back end
  and nested compiles are deeper.

**Still open after K4:** the front end still carries `CExts_RV.HC`, `Asm_RV.HC` (AsmInit loads an
assembler table) and `RISCVRegs.HH`, which sizes OptPass3's register file. Those are RISC-V, and
K5 has to give arm64 its own (`<isa>Regs.HH`, an arm64 assembler table or none). The test also
repeats COCCompile's pass order in `k4_front.hc` instead of calling a shared front-half function.
The golden comparison would NOT catch drift, because the twin uses the same copy. A change to that
order in `PrsLib.HC` must be mirrored by hand until K5 factors the front half out.
K4 has proved ONE literal-only line. These have not yet run on arm64: identifier and type lookup
(`sizeof(I64)*3;` likely needs the `hash_table->next = cmp.asm_hash` chaining that
`kernel_exepubs_demo.hc` does), F64 literal lexing (`1.5*2;`), the compile-error path (`1+;`
must land in the catch, not KTRAP), and function bodies, which may reach `COCCompile` from inside
the parser. Each is one more `K4Front` line with its rv64 twin. The K4 image's 16 imports are pinned
in `tests/arm64/kernel_k4_imports.txt`; that list is K5's worklist (OptPass789A, Doc*, Virtio9p*).

**x86-64 status (2026-11-25): K1 and K2 done**, the second arm, taken through the rungs before
arm64's K5 to test that the core really is neutral. It needed NO change to `KernelCore.PRJ`,
KBootRV or any neutral file.
* `Kernel/Kernel_x86_64.PRJ` is `Drv/X86PcConf.HH` (QEMU `-M q35`, hand-written like the arm64
  header), the core, `Drv/Uart16550Pio.HC` (COM1 over `PortInU8`/`PortOutU8`, the raw `in`/`out`
  intrinsics) and `Drv/X86Tsc.HC`, then KBootRV.
* THE TIMER HAS NO STATED FREQUENCY. The TSC has no frequency register, so `CONFIG_TIMEBASE_FREQ`
  names a variable, `x86_tsc_freq`, which `X86TscCalibrate` measures against PIT channel 2 (a 10
  ms one-shot read through port 0x61) at boot. On QEMU TCG it measures about 1.0 GHz.
* `Kernel/Arch/x86_64/ArchUtils.HC` gives Floor, Trunc, Round and CPUId x86-64 bodies, which needed
  `cpuid` in the encoder. Floor/Trunc/Round use cvttsd2si plus an exact correction (no SSE4.1). Out
  of the I64 range, and for NaN, they give -2^63 (the "integer indefinite"), where RISC-V saturates
  and AArch64 gives 2^63 and +0.0. The x86-64 REPL image's import pin dropped 66 -> 62.
* K2's checks are now ISA-NEUTRAL, in `tests/kernel/k2_body.hc`, over three per-arm hooks in each
  `kernel_up.hc` (`KUp`, `KTimerCheck`, `KCpuCheck`). Both arms run the same body. It now also asks
  Floor/Trunc/Round in-range answers (a broken x86 Floor goes red) and CPUId's identity.
* `tests/scripts/run_kernel_smoke.sh --arch arm64|x86-64` (was `run_arm64_kernel_smoke.sh`) is
  `make arm64-kernel-smoke` / `make x86-kernel-smoke`, both in `cross-exec-oracle`. x86's control
  moves THR to the scratch register and goes red for the banner alone; its K2 image's 25 imports
  are pinned in `tests/x86/kernel/kernel_k2_imports.txt` (K3's worklist; 17 since K3).

**x86-64 K3 done (2026-11-25).** The runtime is the image's own. `Kernel_x86_64.PRJ` now adds
`Arch/x86_64/ArchTask.HC`, `Arch/x86_64/ArchTrap.HC`, and `KRtPort.HC` and `KCmpStubs.HC`
unchanged, as arm64 does. The K3 image's 17 imports EQUAL arm64's K3 list name for name
(`tests/x86/kernel/kernel_k3_imports.txt`), so the runtime both arms add really is the neutral one.
* THE TEST IS NEUTRAL TOO. `tests/kernel/k3_body.hc` is arm64's K3 test with what only one ISA knows
  behind hooks (`K3_ARCH`, `K3_UNMAPPED`, `KTrapVecCheck`, `KBreak`, `KBreakOk(cause, epc)`,
  `KFaultOk(cause, tval)`, `KTrapTaken`, `KTrapArmed`). x86's breakpoint-class trap is `ud2`
  (#UD, vector 6). Its translation fault is a read of 0x4000000000, which is PDPT entry 256 and not
  present: #PF with CR2 = that address. `KBreakOk` requires the recovered pc to be the trapping
  instruction itself, on both arms.
* NO SYSTEM REGISTER FOR THE STATE. asm{} cannot name a global, and x86 has no TPIDR. So the state's
  address is an immediate: each of the 32 vector stubs is a copy of `X86VecSlot` built at run time
  with it in a `movabs rax`, and `RVTrapInit` patches the same immediate into
  `RVTrapRecoverArm`'s first instruction. It checks the opcodes around both patches first.
  Error-code vectors (8, 10-14, 17, 21, 29, 30) skip the stub's leading `push 0`, so every frame
  has one shape.
* RECOVERY NEVER IRETS. The interrupted context is abandoned, as with longjmp, so the entry restores
  rsp, rbp and rbx/r12-r15 and jumps to the saved return address with rax = 1. No `iretq` is
  needed. K3 runs with IF = 0 throughout: the harness masks both PICs.
* THE x86 BACK END KEEPS NOTHING IN rbx OR r12-r15. Its registers are rax (accumulator), r10/r11
  (scratch), rcx/rdx/rsi/rdi/r8/r9 (arguments) and rbp (frame); its eval stack is the machine stack.
  The switches save the SysV callee-saved six anyway, for the ABI and for asm bodies. RVCtxSw's
  frame is RVKFixSpawnFrame's 13 words, so a spawned task enters through `ret` with
  rsp % 16 = 8.
* Encoder: `push imm8`, `lidt`/`sidt [base+disp]`, `mov r64, crN` and back, and `mov r32, sreg`,
  each GNU-as-checked.
* LIMIT #32 BIT FIRST. `U8 *slots, *idt;` in the state class mis-types `idt` as pointing at
  8-byte units, so `idt + i * 16` stepped 128 bytes. Only gate 0 landed where the CPU looks, and
  every other vector raised #GP(IDT) and then #DF. A HolyC probe reading the gates through the
  same mis-typed pointer printed them "correct". `qemu -d int` named it: `v=0d e=0032`, i.e. IDT
  entry 6 invalid. Declare one pointer per line. arm64's `U8 *vec_mem, *vec_base;` had the same
  shape, harmless there because `vec_base` is only ever copied; it is split too.
* THE TSC CALIBRATION WAS FLAKY, in both directions. A PIT one-shot measured LONG when the vCPU was
  descheduled (often 1.3x-5x; a median of five still read 2.18 GHz). It measured SHORT, once 16x,
  because t0 was read after the high-byte write had already started QEMU's count. `X86TscOneShot`
  now raises the gate first and reads t0 BEFORE that write, so every error is an over-count, and
  `X86TscCalibrate` takes the MINIMUM of four 50 ms one-shots. Over 200 one-shots under host load
  none was short. KTimerCheck bounds each rate to 50 MHz-20 GHz (two equally wrong runs would
  still agree) and asks two calibrations to agree to 25%, not 2%: on a loaded host all eight 10 ms
  samples of one calibration once over-counted by 12%.
* Mutations, each red: KFaultOk expecting CR2 + 8; RVCtxSw without its rbp restore.

**x86-64 K4 done (2026-11-26).** The guest front end runs on x86-64. The K4 test is now
ISA-NEUTRAL like K3: `tests/kernel/k4_body.hc` (and the walk, moved to `tests/kernel/k4_front.hc`)
over two hooks per arm, `K4_ARCH` and `KCallOnStack`. On x86 that hook is `X86CallOnStack` in
`Kernel/Arch/x86_64/ArchTask.HC` (8 instructions; the old rsp is kept on the new stack). It
passed on the first boot:

* Its `parsed:` / `passes:` lines equal the rv64 golden `tests/arm64/kernel_k4_ic.txt`, so the
  front end gives one answer on three ISAs. The front end used 2,112 bytes of stack (arm64: 2,128).
* Its imports are the same 16 names as arm64's K4 (`tests/x86/kernel/kernel_k4_imports.txt`):
  the K5 worklist is one list for both arms.
* NEW CHECK on every arm: the compiler must have run ON the big stack (at least 1 KiB of the
  pattern overwritten). Before this, a `KCallOnStack` that never moved the stack pointer passed
  everything. Mutation: `X86CallOnStack` without `mov rsp, rdi` went red for that bit alone
  (`fails=80`, "stack: 0 of 1048576 bytes used").

**Next:** K5 for arm64 and x86-64 together. The split of `RISCVRegs.HH` / `Asm_RV` out of the
front end is designed against both arms, since both now drag the same names.

**K5 design, measured 2026-11-26.** The probe is `tests/scripts/run_kernel_smoke.sh --arch x86-64
--run <unit>` (boots one unit, prints its log, asserts nothing) over a unit that defines its own
`OptPass789A`: the real `ExePutS` -> `LexStmt2Bin` -> `COCCompile` runs and hands the probe the
final ICs, and the probe emits a bare `ret`. With `REGG_LOCAL_VARS` and `REGG_LOCAL_NON_PTR_VARS`
set to 0 over KernelA's own register numbers (no `RISCVRegs.HH`):

* The compile-error path works on x86: `Undefined identifier` is printed, caught, and the next
  line compiles.
* NOTHING resolves until the task's hash table is chained to `cmp.asm_hash` after CInit
  (`adam_task->hash_table->next = cmp.asm_hash`, as `kernel_exepubs_demo.hc` does). After that,
  types and the line's own functions resolve, but kernel functions (`Print`, `StrLen`) and AOT
  globals still do not: on rv64 they reach the guest through `RVExePubs.HC` (planted `HTT_FUN`
  entries). That is K5's first worklist item.
* With no register variables, the operands are only: `DISP` off r5 (the frame), `IMM`, `STK` (the
  eval stack) and `REG` r0, r8, r9 (temporaries; r0 is the result). The lowering is load, load,
  op, store.
* The guest front end's convention is UPSTREAM's, not the host's. Parameters are at
  `[rbp+16+8i]`, calls push the arguments (`MOV res=STK`, the first pushed last), `CALL`, then
  `ADD_RSP` (the caller pops). Varargs are INLINE: `G(1,2,3)` pushes 3, 2, argc=2, 1, and the
  callee reads `argv[0]` as `[rbp+32]`. The host passes arguments in registers (rdi..r9 /
  x0..x7) and argv as a POINTER (both measured from `--target` disassembly: the callee spills
  the registers into its frame; a varargs caller builds the array in its own frame and passes
  fixed args, argc, then the array's address).
* So each arm's back end translates at two ICs and nowhere else. `IC_ENTER`: rebuild the
  upstream layout from the registers (x86: pop the return address, push r9..rdi, push it back,
  then the frame; stack arguments past the sixth are already in place above it). `IC_CALL*`:
  load the argument registers from the pushed slots and step the stack pointer past them for
  the call only, so the front end's `ADD_RSP` count stays right. For a varargs callee, pass the
  inline array's address. A guest varargs function called with a pointer argv copies the array
  in its prologue (`BSAEnterVa`: the block above the return address is then fixed args, argc,
  argv[0..argc-1], so its size is known only at run time; the entry sp is kept in the frame's
  free word beside the saved r9 register, and `BSALeaveVa` restores it rather than resizing
  from argc, which the body may assign). Limits: 4 fixed parameters on x86-64, 6 on arm64.
* The arm64 eval-stack slot is 16 bytes (`sub sp, sp, #16; str`), x86's is 8 (`push`). That is a
  per-arm primitive.

**K5 core done on x86-64 AND arm64 (2026-11-26).** The guest compiler emits each arm's machine
code and runs it. `Compiler/BackStk.HC` is a NEUTRAL `OptPass789A` (about 60 lowered ICs) over
per-arm primitives in `Compiler/BackStk_x86_64.HC` and `Compiler/BackStk_arm64.HC` (about 30 each:
load/store an operand by width, the ALU, compare-and-set, branch, call, enter/leave).
`Compiler/StkRegs.HH` turns register variables off and holds the shared constants. rv64 keeps
its own back end, the independent twin. The gate is `tests/kernel/k5_body.hc` over the arms'
hooks, in `make arm64-kernel-smoke` / `x86-kernel-smoke`:

* 16 lines go through the real `ExePutS` -> `COCCompile` -> `OptPass789A` -> `Call`. Each answer
  must equal a HOST-compiled twin of the same source in the same image (the `h*` functions).
  They cover frame locals, for/while loops, an 8-argument call, nested calls, a temporary
  saved across a call (CALL_START's mask), pointers and a local array (LEA), U8/U16 narrowing,
  U64 division/shift/compare, signed `>>` and `%`, ++/-- pre and post, `&&`/`||`/`!`, a default
  argument, a varargs call into the kernel's `Print` ("K5 says 42" must appear), and `1+;`,
  whose compile error must land back in the loop. All 16 agree on both arms.
* The control (`BS_CTRL_TRAP_FILL`) overwrites every emitted buffer with the arm's trap
  instruction and goes red with exactly the K3 KTRAP line (x86 `vec=6`, arm64 `vec=4`), so the
  answers come from executing the emitted bytes.
* The K5 import list is K4's minus `OptPass789A`: 15 names, the same on both arms
  (`kernel_k5_imports.txt`).
* Every arm64 word form was checked against GNU `aarch64-elf-as` when written (51 forms; the
  in-tree arm64 assembler has no register-offset or writeback load/store forms).
* Mutations, each red: x86 SUB encoded as ADD (two lines, after a plain-subtraction line was
  added because the first run caught it only through post-increment); arm64 ASR encoded as LSR.
* Found on the way: arm64 statement code has no ENTER, so `blr` destroyed the x30 its final
  `ret` needs and `F;` spun forever. BSACall keeps x30 across the call (rv64's ICCall does the
  same for ra). x86 has no such hazard, because `call` pushes the return address.

**K5 is not finished.** The definition above asks for the PROMPT: a UART line loop calling
`ExePutS`, and a fault in a line that returns to the prompt. Neither is done. Lowered ICs refuse
loudly by name otherwise. (Since lowered: the prompt, globals, `switch`, F64 and calls through
a pointer or to an extern not yet defined; see below.) `IC_CALL_IMPORT`/`IC_CALL_EXTERN` are
AOT-only: m68k lowers them, arm64 and x86-64 refuse an AOT compile up front.
Still refused: `IC_HEAP_GLBL`, `IC_RIP` (`$$`), and `asm{}`. Chained comparisons (`1<x<5`,
`IC_PUSH_CMP`) are lowered since 2026-12-02 as upstream does them: the first compare pushes its
right operand above its result, the next pops it (the prompt smoke holds integer, 3-long, F64,
mixed and an integer chain in a branch on all three arms). An F64 chain in a BRANCH condition
was not refused, as this said, but silently wrong: `if (1.0<f<5.0)` was always false, and a
link that jumped leaked a stack slot. Compiler/OptLib.HC now keeps an F64 chain in value form
there (OptCmpChainF64; [limit #40](HOLYC_STRUCT_LIMITS.md); the host and the rv64 guest are fixed too). The x87 intrinsics are not ICs on
these arms (2026-12-02): `Sqrt`/`Sqr`/`Abs`/`Floor`/`Ceil`/`Round`/`Trunc`/`Exp`/`Ln`/`Log2`/
`Log10`/`Pow10`/`Sin`/`Cos`/`Tan`/`ATan`/`Pow` are planted kernel FUNCTIONS (Compiler/StkPubs.HC;
the ISA's bodies in Kernel/Arch/<isa>/ArchF64.HC and ArchUtils.HC, the rest portable HolyC), and
`a`b` lowers to a call to the kernel's `Pow` (BackStk.HC `BSPower`), as the host compiler does.
Held by three prompt lines: `a`2`=9, `Sqrt(2.0)*1e6`, `Sin(0.5)*1e6+Pow(2.0,10.0)`.

**Calls through a pointer, and to an extern (2026-11-26).** `BSACall` takes where the target
comes from: the target itself (`IC_CALL`), a pointer at that address (`IC_CALL_INDIRECT2`, an
extern's `exe_addr`, read at the call so a later definition is what runs), or the stack slot
after the arguments (`IC_CALL_INDIRECT`: PrsFunCall leaves the pointer in logical r0 with
`IC_SET_RAX` and pushes it with `IC_PUSH_REGS` before the arguments). x86-64 loads the target
into r10 and arm64 into x16 before anything moves the stack. A function-pointer type with
arguments is `Ff_RET1`, so the pop is `ADD_RSP1 n*8` and then `ADD_RSP 8`. This back end's
caller pops either way, and both shapes are accepted. Held by five k5 lines (40 in all): a
guest function through a local pointer, nested in its own argument; a host function with 8
arguments through a pointer; an extern called before its definition; a global pointer. Found
on the way: **no guest call through a function pointer had ever compiled, on any arm.** The
host compiler stepped `PrsFunJoin(..)+n` by 8 instead of `sizeof(CHashFun)`, so the guest
compiler's function-pointer types were 8 bytes off and PrsFunCall faulted
([limit #39](HOLYC_STRUCT_LIMITS.md), fixed in host/parser.c). Two front-end behaviours kept
as they are: a local function pointer takes no initialiser (upstream's PrsVarLst re-parses it
as an expression; declare, then assign), and the rest of a line after a file-scope `extern`
is dropped (measured on rv64's repl-cmp too; not traced to its cause).

**F64 on both arms (2026-11-26).** An F64 is its bit pattern in A/B, as on the host; each
operation moves it into the arm's FP registers (xmm0-2, d0-2) for one instruction and back.
`BSAFOp` (+ - * / and `%` as `a-ToF64(ToI64(a/b))*b`), `BSAFCmpSet` (IEEE: only `!=` is true
on a NaN) and `BSACvt` are the new primitives. Dispatch is upstream's: an arithmetic IC is
F64 unless OptPass6 set `ICF_USE_INT`, a compare when `ICF_USE_F64` is set. The
`ICF_ARG*/RES_TO_F64/_INT` conversions are applied in BSLoadArg/BSStoreRes, and an IC whose
lowering applied fewer conversions than it carries is refused. Held by nine k5 lines (35 in
all) and a mutation (x86 `<` as `<=`: exactly the compare line went red). Found on the way:
* **Front end:** `if (a<b)` became `BR_GREATER_EQU` past the body, which is wrong for a NaN.
  OptLib.HC OptBrZero now leaves an F64 relational compare unfused (this reaches rv64's
  guest compiler too).
* **Upstream's own inconsistency:** `!x` of an F64 is F64-classed and the folder makes it
  1.0, but ICNot leaves an integer 1. BackStk emits 1.0.
* **Three host defects**, all oracle-blind because every arm agrees: F64 `++`/`--` step the
  bits (HOLYC_STRUCT_LIMITS #37), `%=` (#36), and `int += F64` adds the bits (#38). The guest
  does upstream's arithmetic, so the twins use spellings the host gets right.

**Kernel functions planted from prototype text (2026-11-26).** `Compiler/StkPubs.HC` (neutral)
makes 21 kernel functions callable from guest lines: Print, PutChars, the Str* family, StrPrint,
CatPrint, MStrPrint, Str2I64, MAlloc/CAlloc/Free/MSize, MemCpy/MemSet/MemCmp and ToUpper. Each
`BSPub(proto, &Fn)` runs `extern <proto>;` through `ExePutS`, so the guest FRONT END builds the
member list, defaults and varargs members itself. It then wires the address and clears
`Cf_EXTERN`, and a call lowers to `IC_CALL`. This replaces K5's hand-built `CMemberLst`s.

The gate is on the prototype, because a prototype is only text:
* The host compiler does not check an `extern` against its definition. A later one silently
  REPLACES the signature, measured with a 2-argument extern of a 1-argument function.
* So the host writes one line per function the image DEFINES (`HOLYC_PROTOS=<file>`: return
  type, argument count, varargs, per-argument width with pointers as I64, defaults).
* The guest prints the same line from the `CHashFun` it built, and the smoke requires every
  guest line to be one of the host's, with as many lines as were planted.
* A function the image only imports has no host line.
* Mutation: `StrNCmp` declared with 2 arguments went red, naming both lines.
* BSPub also refuses a plant whose member count disagrees with the prototype's own text. This
  is what caught `=NULL`: the guest table has no kernel macros, so the prototype failed to parse
  and left the extern with NO members while `ExePutS` answered 0.

Six lines were added, 22 in all. They call:
* a host function with 8 arguments;
* a narrow signed return (`I8`);
* a host function that calls a GUEST function through a pointer, so guest functions take the
  host's registers;
* `Str2I64`'s defaults from the prototype;
* MAlloc/StrCpy/StrLen/Free inside a guest function;
* an unplanted kernel function, which must be a compile error, not a trap.

**The prompt: K5's definition met on x86-64 AND arm64 (2026-11-26).** `make x86-repl` /
`make arm64-repl` (and, since K5 on m68k, `make m68k-repl`) boot a HolyC prompt on the terminal (Ctrl-A x quits QEMU).
`tests/<arm>/kernel_repl.hc` is the guest compiler plus `Compiler/StkPubs.HC` behind
`Compiler/StkRepl.HC`, a neutral UART line loop. It reads a line with echo and backspace, runs
`ExePutS`, and prints `ans=N`, or a bare newline for a U0 line, as rv64's serial prompt does.
The fault recovery point (`RVTrapRecoverArm`) is armed around exactly that line's compile and
run.

That point restores only ra, sp and fp. So the loop keeps its state in GLOBALS: a register the
faulting line clobbered is still clobbered when the second return lands.

The gate is in each arm's kernel smoke (`repl_verdict`). Ten lines are TYPED into the UART
through a FIFO once the banner is up. It requires:
* the answer sequence `3 144 10 5 0 49 0 19254`, including a function defined on one line and
  called on later ones;
* `hi 42` from a guest-compiled `Print`;
* both compile errors (`1+;`, an unplanted `Nope(1);`) reported, with the prompt continuing;
* EXACTLY one fault recovered: a guest function reading 0x4000000000. That is a page fault
  (cause E) on x86 and ESR 0x96000005 on arm64, and the next line answers 49.

Mutation: removing the recovery arm went red ("the image trapped"). The prompt image's import
list is pinned like the others (`kernel_repl_imports.txt`, the same 15 as K5).

Not done at this rung:
* The refused IC list above (since then: globals, `switch`, F64 and pointer/extern calls are
  lowered, then varargs definitions and more than 8 arguments on arm64 (K5 line 40: ten
  arguments guest to guest, guest to host, and host to guest through a pointer; then the x87
  intrinsics, as planted functions, and `a`b` as a call to `Pow`, 2026-12-02); still refused:
  `IC_HEAP_GLBL`, `IC_RIP` (`IC_PUSH_CMP` lowered 2026-12-02). The prompt smoke's refused line is now `$$`,
  `IC_RIP`).
* The front end's error print shows a few junk bytes before `ERROR:` and a "Still in boot
  phase" note. The same text appears in K5's log; it is not from the prompt.
* There is no ^C: the UART is polled with no RX interrupt.

1. **A1** P0 in §4's sense: HolyC itself drives PL011, in a linked image rather than a blob. The
   boot and MMU work is **already in `exec_arm64.S`** — carry it into a boot path, don't redo it.
2. **A2** P2 kernel: EL1 vector table, generic timer, PL011 driver.
3. **A3** Guest sibling set. Fixed-width encoding makes this the easiest guest assembler after
   RISC-V — but register 31 is `XZR`, so the register form cannot name SP, a bug the host backend
   already hit.
4. **A4** `arm64-phase3-smoke`.

### 5.4 arm32

Same shape, two cost multipliers: no 64-bit integer→FP conversion in the ISA (soft helpers, as
the host already does), and Thumb/ARM mode to freeze in P0.

### 5.5 m68k — last, and the honest reason

1. **M1** P0 from HolyC.
2. **M2** **PC-displacement reach**: `lea` and branches are ±32 KB, already crossed in this port
   **by blob size** — and it is the *sizing* pass with sentinel labels that governs, not any real
   distance. A guest assembler emitting a kernel-sized image hits this immediately and must plan
   far-form fixups from the start.
3. **M3** No unsigned integer→FP convert; the guest needs the host's soft path.
4. **M4** Big-endian: every byte-order assumption not caught by the oracle's identical-byte rows
   surfaces here first.

**m68k status (2026-12-01): K1-K5 and the prompt done** (user decision 2026-11-30: m68k's ladder goes ahead
of the remaining x86-64/arm64 K5 items).
* `Kernel/Kernel_m68k.PRJ` = `Drv/M68kVirtConf.HH` (QEMU `-M virt -cpu m68040 -m 512M`, RAM at 0,
  the image at 0x80000) + the neutral core + `Drv/GoldfishTty.HC` (the console; 32-bit accesses
  only, input by READ_BUFFER DMA of one byte) + `Drv/GoldfishRtc.HC` (GetTSC = the RTC's
  nanoseconds, so CONFIG_TIMEBASE_FREQ is 1 GHz; TIME_LOW is read first, it latches TIME_HIGH)
  + KBootRV. No neutral file changed.
* `Kernel/Arch/m68k/ArchUtils.HC`: Floor/Trunc/Round truncate in the FP unit (`fintrz`) and
  correct with `fs<cc>` + `extb.l` (an integer register holds 32 bits here). CPUId names the
  model by the CACR bits that stick when all ones are written: `0x80008000` on a 68040 (DE, IE).
  That needed `movec` for CACR and VBR in the T2 assembler (catalog rows held by m68k-elf-as).
  The m68k caller pushes argument 0 FIRST, so the LAST argument is nearest the return address.
* **M4 (big-endian) was the first wall**: the AOT emitter refused every initialised global.
  Initialised data is now written in target order (docs/MULTIARCH.md M12, `x_glblinit.hc`).
* `make m68k-kernel-smoke` (in `cross-exec-oracle`; `run_kernel_smoke.sh --arch m68k`)
  boots K2: banner from HolyC's own TTY driver, RTC date check (ns since the epoch between 2020
  and 2100), CPUId = 68040, `K2: fails=0`, ORACLE 4b32; a control with PUT_CHAR moved goes red
  for the banner alone. It booted on the first run.
* K3: `Kernel/Arch/m68k/ArchTrap.HC` builds a 256-entry table in the heap and points VBR at it;
  every vector enters one handler, which reads the vector from the frame's format/offset word.
  The state's address is entry 0 of the table itself (the reset SSP, read only at reset from
  address 0), so no code is patched. Recovery abandons the frame (no rte). Cause = the
  format/offset word (illegal = 0x0010, access fault = 0x7008), Tval = a format 7 frame's FA.
  The harness has no MMU, so K3's fault is a read of unassigned memory (0x60000000): QEMU raises
  an access fault. `ArchTask.HC`: RVTaskSwitch jumps to [0] with the saved sp; RVCtxSw's frame is
  the 100 bytes below the pushed return address, which is word 12's low half. KRtPort and
  KCmpStubs are in the PRJ. K3 needed one compiler fix: **M12b**, the bit-string family on a
  big-endian target (docs/MULTIARCH.md), without which Spawn never queued a task. The control
  (first fault unarmed) halts with `KTRAP vec=4` from the image's table; the K2 and K3 images'
  17 imports are pinned.
* K4: the guest front end runs on the 68040. `M68kCallOnStack` (ArchTask.HC, 12 instructions:
  the old sp and arg's 8-byte slot are pushed on the new stack, the caller pops) puts the compiler
  on its 1 MiB stack; it used 2,232 bytes (arm64 2,128, x86-64 2,112). The `parsed:` / `passes:`
  lines equal the rv64 golden, and the image's imports are the same 16 names as the other two
  arms' K4 (`tests/m68k/kernel/kernel_k4_imports.txt`). It needed one compiler fix: **M12c**
  (docs/MULTIARCH.md), integer-union sub-elements on a big-endian target; without it the guest
  lexer's `i.u16[0]` read the high half and `<<` was never a token. Mutations: the mirror off
  goes red with "Missing expression"; `M68kCallOnStack` without `movea.l a0,sp` goes red as a
  TRAP (arguments are on the stack here, so the old-sp reload reads garbage), not as the
  stack-used bit that the register-argument arms show.
* **K5 and the prompt (2026-12-01).** `Compiler/BackStk_m68k.HC` lowers the neutral back end's
  primitives to 68040 code: A = d0:d1, B = d2:d3, the logical r0/r8 in d4:d5/d6:d7, r9 in a3:a4,
  RBP = a6, all (hi, lo). 64-bit multiply is three `mulu.l`; divide and modulo, I64->F64 and
  F64->I64 are asm helpers in the image (`M68BsDivMod`, `M68BsI2F`, `M68BsF2I`: no 64-bit
  divide and no unsigned convert exist, M3). Calls use the host's convention (arguments on the
  stack, arg 0 deepest, the caller pops; a varargs callee gets argc and an argv pointer), so
  guest code calls host-compiled kernel functions and back. `Compiler/AsmStk_m68k.HC` is the
  host's `M68AsmStmt` ported form for form. The K5 image's 41 answers equal x86-64's line for
  line; all 120 enc rows of tests/isa/m68k.tsv assemble on the arm to GNU as's bytes; the 27
  planted prototypes match; the control goes red for `KTRAP vec=4`; the prompt answers as on the
  other arms (its unmapped read is 0x60000000 here, `REPL_UNMAPPED`); the K5 and prompt images
  import the same 15 names as x86-64's. Mutation: `addx.l` -> `add.l` in the 64-bit add turns
  6 of the 41 lines red.
  It needed four fixes, none in the back end:
  1. **Arity is ABI on m68k.** The callee finds its arguments from the END of the block, so a
     prototype with one parameter more than the definition shifts every argument. `extern Bool
     PrsStmt(..., lb_continue)` (CExts.HC) had a fifth the definition lacks, and every ExePutS
     answered 0; StrMatch/StrIMatch and a stub `ArcEntryGet` were the same class. The host now
     refuses a prototype and definition in one unit that disagree on the count, on every
     target (`HOLYC_STRICT_PROTOS=0` warns instead, for bisecting). The RISC-V images had six
     such pairs. `U`, `Dr`, `Dbg` and `G` now take the upstream parameters from KernelC.HH /
     CompilerB.HH (ignored). The board's PWM `Blink(ch,times)` is now `LedBlink`, since upstream
     `Bool Blink(F64 Hz)` is a different function. The RV back end's 11-parameter `ICAdd`
     emitter is now `ICAddOp`: it replaced the parser's `ICAdd(cc,...)` for every file compiled
     after BackA_RV.
  2. **M12d** (docs/MULTIARCH.md): a named member of a scalar-typed class (`U16 class CICType
     { U8 raw_type, mode; }`) is mirrored on a big-endian target. Without it `type.raw_type` read
     the MODE, every narrow local was accessed as 8 bytes, and the U8 at fp-1 overwrote the
     saved a6 (`KTRAP vec=3`).
  3. `PrsVarInit` copied a global's initial value with `MemCpy(dst,&r,size)`, the first bytes of
     the I64, which are the HIGH ones here. Now a store at the variable's width.
  4. The guest assembler (above).
  Done since: the guest-side M12b/M12c/M12d rules (7758ad29); `BSACodeDone` and `Call` issue
  `cpusha bc` (M68kSyncCode, d06bbcf4). That one is checked by its bytes only, since QEMU models no cache.
* Done since: the x87 intrinsics, as planted functions (above); the T4 native stepper session
  (section 9, T4); K6 measured and gated (above, 29/60).
* **The disk driver (2026-12-20).** `Kernel/BlkDev/DskVirtioMmio2.HC`: VirtioBlkRead/Write/Capacity
  over virtio-mmio **version 2**, polled. The board's 128 slots (0xff010000, 0x200 apart, the
  first `-device` in the LAST one) have `force-legacy = false`, so the RISC-V driver's legacy queue
  registers do not exist there, and a version 2 device is little-endian whatever the CPU is.
  Every register, ring and header field goes through `LEGet*/LEPut*` (below).
  The smoke's `disk` check reads all 3001 sectors of an image the host wrote, gets an I/O error
  one past the end, writes one sector, and the HOST finds exactly that one changed. Its control
  leaves the sector number in the CPU's order: the device refuses sector 1 and the image is untouched.
  Not done: interrupts, and cache maintenance around requests (QEMU models no cache).
* **Byte order is not the OS's business (2026-12-20, user decision: the Plan 9 rule).** An external
  integer has the byte order its format defines, and is assembled from and taken apart into bytes:
  `Kernel/ByteOrder.HC`. No `#ifdef CONFIG_BIG_ENDIAN` and no swap in kernel code; that macro is only
  for the compiler's language rules (M12b-d).
  RedSea converts at its boundary (`RedSeaDirBlksRead/Write`, `RedSeaBootRead/Write`), so one disk
  image serves every arm. Its allocation bitmap is indexed through a `U8 *`: through the `U32 *`
  that `cur_fat_blk` is declared as, M12b mirrors the bit within the word.
  `tests/kernel/files_body.hc` (seeded and blank disk: files, deletion, a directory that outgrows
  its block) runs on m68k and rv64, and `tests/kernel/redsea_img.py` judges the image on the host.
  Not converted, all still native reads: FAT32, ISO9660 and the MBR partition table (reached only
  from the ATA/CD drivers), and `DirTreeSerialize`.
* **.BIN modules (2026-12-20).** The CBinFile header and the patch table are file format, so
  little-endian: `Kernel/KLoad.HC` reads them and `Compiler/CMain.HC` (`CmpBinHdr`, `CmpStore*`)
  writes them by the byte. A patch INTO the module's code or data is the target's, a native store.
  The smoke's `bin` check packs a module on m68k, writes it to the disk, Loads it, checks every
  patched cell and calls it; `redsea_img.py check-bin` compares the file with one built on the host
  from the format. That module is packed by hand, for the record kinds `Cmp` does not write. `%c` printed nothing on m68k until the same day (`StrPrintChars`).
* **Names for a Cmp (2026-12-20).** A Cmp looks names up in `cmp.asm_hash`, never in the prompt's
  table, so `BSPubsInit` (StkPubs.HC, all three stack arms) now plants the host's intrinsic names and
  statement words (`CLI`, `PUSHFD`, `INT`...) there too (`BSCmpNames`), and what a `#exe{}` body needs
  in the prompt's (`BSExeNames`: Option, StreamPrint, StreamDir, Cd, `__DIR__`, `OPTf_*`). K5 checks
  the first, two typed prompt lines the second. A whole-kernel Cmp on m68k lists 30 source errors
  instead of 149.
* **AOT in BackStk (m68k, 2026-12-20).** `Cmp` on the m68k guest writes a .BIN that `Load` runs. An arm
  opts in with `BS_AOT` in its BackStk_<isa>.HC; arm64 and x86-64 have not, and refuse by name. The
  front end gives module addresses as module offsets: they become PC-relative (`lea (bd.l,pc)`) and
  need no patch record. A call to a function with no body yet is patched by `AOTGlblsResolve` through
  the arm's `BSACallPatch`; an import is a `movea.l #imm32` that Load fills. Division, F64
  conversion, `GetTSC`, a`b and `try` need a helper or a cell of the image: a module imports it BY
  NAME (`BSRtAddr`, `BSRtFix`; the arm lists its own in `BSARtNames`), and `BSPubsInit` gives the
  names to the image that Loads. `try`/`catch` has the prompt's semantics, not stock's (`ThrowPrim` is
  planted for Cmp too), on the prompt's chain of handlers; a module imports `throw` and `Fs`
  (the smoke's does), or throws over `ThrowPrim` itself (the smoke has one of those too). Two chains exist (read from the code, not tested): a throw by a HOST-compiled function goes to the host's
  innermost handler, over any guest `try` in between, and leaves `bs_try_top` on a dead record (the
  prompt clears it before each line; nothing does for a module). A top-level `asm { Name:: ISA m68k; }`
  block goes into the module as a function of it (`StkAsmPlace`, Compiler/AsmText.HC): exported, callable
  before its block through an `extern` prototype, with no patch record of its own. A TempleOS x86 block is
  dropped with a warning, as the host and rv64 do (`PrsAsmBlkDrop`). Refused by name in a module: a block for
  another ISA, one inside a function, and globals on the data heap. The smoke's `aot` check compiles, Loads
  and calls five modules and has six asm blocks refused; `redsea_img.py check-aot` judges the files. Compiler and loader are
  one image there, so only the host can see a compiling image's address left in a module. Not done: `Load` does not
  synchronise the 68040's caches (QEMU models none), so this is unproved on a real board.
* **Fs and Gs (x86-64, arm64, m68k, 2026-12-20).** `IC_FS`, `IC_GS` and the folded `Fs->member` forms
  `IC_MOV_FS`, `IC_MOV_GS` read the image's globals `Fs` and `Gs` when they run (`BSTaskReg`,
  BackStk.HC); a member is loaded at its own width. A module imports the slot as `bs_fs_slot` or
  `bs_gs_slot`, not `Fs`: that name is the prompt's own global. Two typed prompt lines check all three
  arms; Task.PRJ in the `aot` check runs a module while the image points Fs and Gs elsewhere. Open:
  `&Fs` in guest source is still the COMPILING image's address (PrsExp.HC), in a module too, and a
  kernel the guest built has no Fs slot of its own.
* **StrLen and post-steps (x86-64, arm64, m68k, 2026-12-20).** `IC_STRLEN` is a call to the image's
  `StrLen` (Kernel/KUtilsPortable.HC), as `a`b` is to `Pow`; a module imports it by that name.
  `IC_DEREF_PP/MM` (`*p++`) and `IC_ASSIGN_PP/MM` (`*p++=v`) read and write the pointer variable as an
  I64, by value (a folded local or global) or through its address, and load or store at the
  pointee's width (`BSDerefIncDec`, `BSAssignIncDec`). Typed prompt lines Pp and Pq on all three
  arms; Post.PRJ in the `aot` check.
* **Bit strings in a branch (x86-64, arm64, m68k, 2026-12-20).** `if (Bt(f,n))` is one IC (OptLib
  fuses `IC_BT` into `IC_BR_BT`/`IC_BR_NOT_BT`). BackStk lowered only OptPass3's form, `x & 1<<n` by
  value, and refused the rest: a field whose address is computed (64 kernel uses), and a global
  with a variable index (4), which OptPass4 had folded into a memory operand. A global with an
  immediate index was folded too, and was tested as a VALUE: `Bt(&g,8)` on an I64 tested value bit
  48 on m68k (the front end's M12b mirror) and answered FALSE, silently. The locked ops were refused
  for the same fold on a global (`LBtr(&sys_semas[..],..)`, 33 kernel uses). Now OptPass4 does not
  fold a bit string's field on the stack arms (`CMP_STK_ASM`), so BY_VAL means OptPass3's form
  alone, and `BSBrBitStr` tests bit `n&7` of the byte at `f+(n>>3)`. Probes:
  docs/handoff/d2-probe/m68k-2026-12-20/bitops/.
* **The rest of the bit family (x86-64, arm64, m68k, 2026-12-21).** `IC_BT` by value is
  `BSBrBitStr`'s test masked to 0/1. `IC_BTS`/`BTR`/`BTC` and the fused branches
  `IC_BR_[NOT_]BTS`/`BTR`/`BTC` use the LOCKED op (`BSALockBit`), whose old bit is exactly 0 or 1: a
  locked op is a right unlocked one, and `if (LBtr(..))`, which OptLib fuses into `BR_NOT_BTR` with
  `ICF_LOCK`, keeps its lock. `if (!Bts(..))` is `BR_BTS` (the branch skips the body), not
  `BR_NOT_BTS`. A first test line set only the bit under test, and a mutation that dropped the
  0/1 mask still passed; and complementing a clear bit equals setting it, so a `BR_BTC` that SET
  passed too. Prompt line Bo works on an I16 with a neighbouring bit set and complements a set bit.
* **Interns that are the image's own functions (x86-64, arm64, m68k, 2026-12-21).** `IC_TOUPPER`,
  `IC_QUE_INIT`/`INS`/`INS_REV`/`REM` and `IC_SQR`/`SQRT`/`ABS` are calls to the image's bodies
  (KUtilsPortable.HC; Kernel/Arch/<isa>/ArchF64.HC), as `IC_STRLEN` is (`BSRtIntern`); StkPubs
  plants the four queue names, and a module imports each by name. An intern's `arg1` is its LAST
  parameter, so `QueIns(entry,pred)` pushes `pred` first. `IC_SQR..IC_ATAN` are PrsFunCall's
  "template" range: no `CALL_START`/`CALL_END`, so their value is their res alone. The integer
  group the same way (2026-12-21): `IC_ABS_I64`, `IC_SQR_I64` and `IC_SQR_U64` (both `SqrI64`: the low
  64 bits of i*i agree), `IC_MAX_I64`, `IC_MIN_I64`, `IC_MOD_U64`, `IC_SWAP_I64`; `MaxU64`, `MinU64` and
  `SignI64` have no body in the image yet. `IC_BSF`/`IC_BSR` call `Bsf`/`Bsr` the same way, and the
  smoke's refusal probe moved from Bsf to `IC_CARRY` (a stack machine has no carry flag). `IC_GET_RBP`/`IC_GET_RSP`
  call the image's `GetRBP`/`GetRSP` (Kernel/Arch/<isa>/ArchStack.HC, functions by the decision above);
  `IC_SET_RBP` is the arm's `BSASetFp`; `IC_BR_MM_ZERO`/`NOT_ZERO` (`if (--x)`) decrement at the target's
  width and branch on the new value. Prompt line Mm; QuFr in Que.PRJ. Found on the way, OPEN: this front
  end reads `--*q` as `*--q` (PrsExp.HC PE_DEREFERENCE); `--q[0]` is right. Prompt lines Qu and Iq;
  Que.PRJ in the `aot` check. Open: a whole-kernel Cmp compiles these same bodies, so its BIN
  imports names it also defines; not yet looked at how Load resolves that.

**Why last:** the only big-endian arm, and the only one whose branch reach is crossed by ordinary
image size. Its value is as a portability sanity check — which is why it is in the oracle — more
than as a machine anyone will run a REPL on.

---

## 6. Costs, measured

| Step | Size | Basis |
|------|------|-------|
| S0 selection | small | extends 5 existing `*Selected.HH` instances |
| S0 bodies | one intrinsic per primitive per backend, **or** plan item 9 | the port-I/O route is the worked example: 6 ICs, 5 backends, 2 commits |
| S0.3 | 15 siblings/arm | the blocks are 1–20 words each |
| A0 (attribution) | small | a gate change |
| P-1 | DONE: one macro substitution, six smokes | measured with gdb, not inferred from the symptom |
| Axis B per arm | a shim plus a HolyC UART driver | `boot_x86_64.S` is 126 lines plus a 21-byte payload; `exec_arm64.S` already does MMU setup |
| Axis C per arm | kernel-sized | rv64 is the only template |
| **Axis D per arm** | **~7,900 lines** | the `Compiler/*RV*` codegen set, below |
| Axis D on rv32 | an edit | shares `Asm_RV.HC` |

Axis D measured, not estimated — `Compiler/*RV*` totals **9,840** lines across 14 files:
`Asm_RV.HC` 2,666 · `OptPass_RV.HC` 1,668 · `RVExePubs.HC` 1,533 · `BackA_RV.HC` 1,162 ·
`BackLib_RV.HC` 602 · `BackC_RV.HC` 544 · `BackF_RV.HC` 453 · `BackB_RV.HC` 410 ·
`RVAsmRepl.HC` 371 · `Test_RV.HC` 250 · PRJs 109 · `RVDbgCore.HC` 44 · `CExts_RV.HC` 28.
The per-ISA codegen portion is ~7,900 (excluding `RVExePubs.HC`, which is plant/wiring, the test
file and the PRJs). An earlier note in this port put it at "~4,500"; that was low.

---

## 7. How this plan could be wrong

* **The ~7,900 is the RISC-V precedent, not a law.** A second back end may share the IC walk, the
  label pass and the fixup table — or share less, on x86.
* **Axis A's "1 IC" is a lower bound by its own gate.** A refusal inside a handled IC counts as
  handled, and the demand side is one image's IC stream. Expect new refusals the first time a real
  kernel image is compiled for an arm, not at the oracle.
* **No arm but rv64 has ever run a HolyC kernel.** Every axis-C estimate is extrapolated from one
  data point.
* **P-1 might not be one cause.** It was one cause: all six went green on one seed fix
  (2026-11-16). The risk was real, though. The diagnosis written here was wrong.
* **The `bootstrap/` count is by mnemonic grep**, not by an assembler: about 29 RISC-V blocks,
  and a block could be misclassified. Nothing in CI tracks that population at all.

---

## 8. Verifying code on the host: fuzzing, a reference interpreter, and proofs

Written 2026-11-23, at the user's request: "we should have a way of verifying code on the host."
Two earlier plans exist. [VERIFICATION_PLAN.md](VERIFICATION_PLAN.md) (2026-09-19) covers
properties, fuzzing and WP proofs; [VERIFICATION.md](VERIFICATION.md) covers Frama-C and Dafny
slices. **Neither was built.** The tree has no sanitizer build, no fuzz harness and no SMT
query; `make verify-p0` (one encoder helper) is the only machine-checked artifact. Both plans
also predate the multi-arch work, so they are RISC-V only. This section replaces their
**order** for this plan. Their content still stands.

### 8.1 Why now: what the current gates cannot see

Everything that checks this compiler today **runs a backend under QEMU and compares it with
rv64**. That has three structural blind spots, and each one has already cost a real bug:

1. **A shared-frontend defect agrees with itself.** Every arm, rv64 included, gets the same
   wrong IC, and the oracle reports a pass. Limit #33 (`d=(c+=5)`) and #35 (a decimal literal
   one ULP high) got through exactly this way. Only a reference **independent of our frontend**
   can see this class.
2. **The optimizer is checked only through its output.** No gate compares a unit's meaning
   before and after `IcOptimize`. That is also why audit item 1, the O(n x elisions) boolean
   elision costing 93% of an image compile, cannot be fixed with confidence. The only proof
   available today is "the bytes did not change", and a correct faster rewrite may well change
   them.
3. **Case counts are QEMU-bound.** Each case boots an emulator, so 56 cases is the scale.
   Generated tests want thousands per change.

### 8.2 What is available on this host (measured 2026-11-23)

The host is **arm64 macOS**, the same ISA as one of our arms.

| Tool | Status |
|------|--------|
| ASan/UBSan (Apple clang) | **works** |
| z3 4.15.3 | **installed** (CLI, SMT-LIB2; no Python module) |
| CBMC 6.11 | **installed** |
| Dafny 4.11 | **installed** |
| libFuzzer | **not linkable yet**: Apple clang ships no `libclang_rt.fuzzer_osx.a`; Homebrew LLVM's fails against Apple libc++ (`std::__1::__hash_memory` undefined). Fix: link Homebrew's own libc++ |
| afl++, Frama-C | absent |
| Spike | **installed** (on PATH) |
| Sail RISC-V model (`sail_riscv_sim`) | **absent**. G5 needs it built from source |

### 8.3 The ladder

Each rung has a gate, a deliberately broken input it must turn red on, and a stated blind spot.
These are the same rules every other gate in this plan follows.

**V0 — sanitizer build of the compiler (an afternoon).**
* `make host-sanitize` builds `holyc-riscv` with `-fsanitize=address,undefined`. It then
  compiles everything the suite already compiles: the 56 exec cases on all six targets, the
  REPL image, the fmt goldens and the kernel-plat units.
* Gate: zero sanitizer reports.
* It also checks **determinism**: two compiles give identical bytes. A defect of exactly that
  kind, an unzeroed emit buffer, was found by hand on 2026-11-16.
* Control: a seeded out-of-bounds read in a test-only path must be reported.
* Blind to: wrong code that is memory-safe.

**V1 — fuzz the host compiler (a day).**
* The properties: no crash, no hang, no sanitizer report, an error rather than an assert, and
  identical bytes across two runs.
* A **time budget** per input turns quadratic passes into findings. Audit item 1 is exactly
  that class.
* The corpus is the 1,957 tracked `.HC`/`.hc`/`.HH` files.
* Harness: libFuzzer once it links (8.2). Until then, a seeded, reproducible mutation driver
  over the V0 binary, run in process batches. That is slower, but it needs nothing installed.
* Every finding is minimised and added to a fixed corpus that runs in CI.
* Blind to: semantics, since it never runs the output.

**V2 — an IC reference interpreter, "arm zero" (two to three days). The central piece.**
* A small C interpreter in `host/` that executes a compiled unit's IC list directly: the same
  eval-stack, frame and global model the backends implement, but with no machine code. It runs
  natively and in-process, under V0's sanitizers. It gives three things:
  1. **Translation validation of the optimizer.** Interpret each unit before and after
     `IcOptimize`, and per tier-2 pass, and compare. This is the proof the audit-item-1
     rewrite needs, and it names the pass that changed a meaning.
  2. **A backend-free referee.** Each exec-oracle case runs in milliseconds, so a disagreement
     between rv64 and the interpreter is a backend bug, not a reference bug. Today rv64 is both
     the reference and a subject.
  3. **The engine for V3's thousands of programs**, without QEMU.
* Scope: integer, pointer, F64 (host doubles, so IEEE like every arm), calls, frames, globals
  and try/throw. `IC_RAW_RV`/`IC_RAW_BYTES` and port I/O are out of scope: such a case is
  marked uninterpretable, never treated as a pass.
* Gate: every exec case gives the interpreter the same `ORACLE` value as rv64.
* Control: a deliberately wrong interpreter lowering, one per IC group, must turn red.
* Blind to: frontend bugs, because the interpreter reads the same ICs. V3 covers those.

**V3 — generated programs against an independent reference (three days).**
* A seeded generator writes random **well-defined** HolyC, with a C twin computed by the host's
  `cc -fwrapv`.
* Everything HolyC and C disagree on is generated **out**, not modelled: every expression fully
  parenthesised (`<<` binds tighter in HolyC), shift counts masked, division guarded, no
  compound assignment as a whole RHS (limit #33), and literals built from bit patterns
  (limit #35).
* The C side is independent of our frontend, so this is the only rung that catches 8.1's first
  blind spot.
* Each program runs:
  * on the V2 interpreter, every time;
  * on all six arms under QEMU at a small count;
  * natively on arm64 (V4) at a large count.
* A disagreement prints its seed, is minimised, and lands in `tests/x86/exec/` as an ordinary
  case.
* Gate: 200 seeds per PR, 10k nightly.
* Control: inject limit #33's shape and watch it go red.
* Blind to: whatever the generator does not produce. Its feature table is the stated coverage.

**V4 — native host execution of the arm64 backend (a day; [HOSTED_JIT.md](HOSTED_JIT.md) H0).**
* The host is arm64, so an arm64 blob runs in-process: `mmap(MAP_JIT)`,
  `pthread_jit_write_protect_np`, `sys_icache_invalidate`, and a call through a small adapter.
* This takes QEMU out of V3's large counts. It also exercises a real platform's W^X and cache
  rules, which no emulator here enforces. Those are the same rules the arm64 `Call` body's OPEN
  note is about.
* Gate: every exec case, natively, equals rv64.
* Blind to: the bare-metal environment (MMU off, EL1), which stays QEMU's job.

**V5 — proofs, only where "all inputs" is cheap to state (a day each).**
* **Optimizer folds in z3.** For each `IcFoldBinop` operator and each tier-2 rewrite, a
  64-bit bit-vector query that before equals after for all inputs. The queries are generated
  from the C table, so they are not a second, hand-copied truth.
* **The per-arm stack-argument maps in CBMC.** `X86FpOff`, `A32FpOff`, `KFpOff` and arm64's
  packing (8d64e569..a2597bf5): for every parameter count n <= 24, the slots are distinct,
  inside the caller's argument block, correctly aligned, and in the frontend's order. Four bugs
  in that arithmetic were found this month, one case at a time.
* **The rv32 lifter in z3** (VERIFICATION_PLAN 3.1): each lifted sequence equals its rv64 word
  over all register values.
* **Raw-byte bodies.** GNU `as` already pins the encoding. Beyond that, a z3 model of each tiny
  body against its contract is possible but low value. Bodies of 2-11 instructions are better
  served by V2/V3 rows; this is skipped unless a body grows.
* Each proof has a **seeded-wrong twin** that must fail: a proof that cannot fail proves nothing.
* Dafny stays where VERIFICATION.md put it (memfs journal, trap snap). Those are guest-algorithm
  models, not compiler work.

### 8.4 Order, and why

**V0 -> V2 -> V3 -> V1 -> V4 -> V5.**
* V0 makes every later rung run under sanitizers.
* V2 is next because it unblocks the optimizer fix (audit item 1, an order-of-magnitude
  faster image build) and gives the oracle a backend-free referee.
* V3 needs V2 to be cheap, and is the only rung that sees frontend bugs.
* V1 can run beside them on V0's binary.
* V4 is the scale multiplier.
* V5 is last, because a counterexample from V2/V3 is how a wrong model gets debugged.

### 8.5 CI shape

* **Per PR:** V0 over the exec cases, V1 for 60 s from a fixed seed plus its regression corpus,
  V2 over all exec cases, V3 at 200 seeds, and the V5 proofs (seconds each).
* **Nightly:** V1 for an hour, and V3 at 10k seeds, natively via V4.
* Every generator prints its seed, and every finding becomes a fixed case. A flaky property is
  a bug in the property, fixed or deleted, never retried (VERIFICATION_PLAN 5).

### 8.6 On the guest: formal checking of booted kernels

Added 2026-11-23, at the user's request: "formal should take place on the guest side as well."
§8.3 verifies the compiler on the host. A booted kernel is a different subject: HolyC that ran,
on a board or under QEMU, with real heap, task, page-table and driver state. The guest has no
z3, no CBMC and no sanitizers, so the design has one rule:

> **Specs are written once. The guest checks them cheaply, or gathers the evidence; the host
> does the expensive reasoning; and where the guest must trust a result without the host, it
> checks a certificate rather than re-running a solver.**

So the trusted code on the guest stays small, and every guest-side check has a host-side twin
that is independent of it. A kernel checking itself with its own code is the weakest evidence.

**Measured prerequisites (2026-11-23).**
* **`#if` on a macro is always true.** `#define CFG_X FALSE` (or `0`) then `#if CFG_X` compiles
  the body; only a literal `#if 0` / `#if FALSE` is removed. `#ifdef` works. So every guest
  verification switch is presence-based (`#ifdef CFG_VERIFY`, set from Kconfig), never
  `#if CFG == TRUE`.
  * **Where it reaches the kernel (checked, 2026-11-23):** `_CFG_HEAP_DBG FALSE`
    (KernelA.HH:2785) is used only inside MAllocFree.HC's x86 `asm{}` block, which the RISC-V
    build drops. So today it has no measured effect on the RV kernel. Any `#if <macro>` that
    G0 adds WOULD have one. Fixing the preprocessor is its own step, with a codegen-bytediff
    run and an image `cmp`, before G0.
* **Contract shape.** An open compiler limit: a macro parameter subscripted inside an `if`
  fails. A test of `Requires(a[i] > 0, id)` compiles (rc=0), but nothing has run it yet. Until
  an exec row proves it, contracts are FUNCTIONS whose bodies are `#ifdef CFG_VERIFY`, and the
  macro form is an optimisation to adopt later.
* **A guest compile error KTRAPs past the catch** (open). Until it is fixed, no guest-side check
  can feed the guest compiler a program it must REJECT.
* **Only RISC-V kernels boot today**: the plat matrix (17 machines in its MACHINES list) and
  the Unmatched over JTAG. The
  checks below are HolyC and arch-neutral. Each arm joins as its image boots (m68k after M12).

**G0 — executable contracts in the kernel (runtime verification).**
* `Requires(cond, id)`, `Ensures(cond, id)` and `Invariant(fn, id)` are HolyC functions (see
  "Contract shape" above). They are empty without `CFG_VERIFY`, and with it a check that
  freezes into the
  debugger with the contract id. `Bt`, `Regs` and `md` then work on the violation as on any
  trap (DEBUGGER.md).
* **First targets**, the structures every other check depends on:
  * the heap: blocks tile the arena, sizes match the headers, and the free list is acyclic and
    in range;
  * `CQue` rings: `next->last == self`, so `QueIns`/`QueRem` keep the ring;
  * the task ring and `Fs` (the `__task` reserve overrun is a known class);
  * hash tables: every entry reachable from its bucket, no cycles.
* **Gate:** every board in the plat matrix, plus the REPL and phase3 smokes, run with
  `CFG_VERIFY` and stay green.
* **Control:** a seeded corruption, one per structure (a heap header off by 8, a broken back
  link), must freeze with the right id on QEMU AND on the Unmatched.
* **Blind to:** anything the contract does not state, and to a bug that also corrupts the
  checker. That second gap is why G1 exists.

**G1 — snapshot checking: the guest's state, checked by an independent host checker.**
* At a quiescent point (a trap freeze, a breakpoint, or an explicit `VerifySnap;`), the kernel
  exports the raw bytes of the structures G0 names, with a small self-describing header (base,
  size, class layout id). The export goes through the transports that already exist: 9P / file
  export, the UART dump, and, on a silent board, **JTAG/DMI memory reads**. Those need no kernel
  cooperation at all, which is what makes them independent.
* The host side parses that memory using the class layouts the host compiler computed for that
  image, and checks the **same invariants as G0**, written as one spec rendered twice: HolyC
  for G0, Python or Dafny for G1.
* **Prerequisite:** the host compiler emits a per-image layout file (class offsets, sizes,
  global addresses). Today it emits only the `.map` of symbols.
* It adds checks the kernel cannot afford to run on itself:
  * memory protection, **once the kernel uses any**. Checked 2026-11-23: no kernel source
    writes `satp` or a `pmp*` CSR; only the explorer and disassembler READ them. The kernel
    runs in M-mode without paging, so this item is empty until that changes. It is the first
    check to add when it does;
  * the trap vector and the ASP bodies, whose bytes must equal the image file's (a kernel that
    overwrote its own code shows here);
  * the CDIR/RedSea structures on the boot disk.
* **Gate:** a snapshot per smoke, on QEMU and on the Unmatched, checked green.
* **Control:** the G0 corruptions, plus one G0 does not check (a writable text page), must fail
  here.
* **Agreement check:** G0 and G1 must agree on every snapshot. If one says broken and the other
  does not, one of the two renderings of the spec is wrong.

**G2 — trace refinement: the running kernel against a formal model.**
* With `CFG_VERIFY_TRACE`, the kernel appends fixed-size events to a RAM ring: lock acquire and
  release (with hart), task switch, IRQ enter and leave, MAlloc/Free, preempt enable and
  disable. The ring is exported as in G1.
* A formal model of the scheduler, locks and allocator has two uses:
  * it is **model-checked on its own** over bounded harts and tasks (Dafny, or CBMC on a C
    rendering): mutual exclusion, no lost wake-up, no switch inside a critical section,
    alloc/free pairing;
  * each recorded trace is checked to be a **behaviour of the model**.
* That is the link between a proof about a model and the kernel that actually booted. SMP
  (`RVSmp`, the LB* atomics, rv32's one-hart-only atomicity) is where it pays most, because
  those bugs depend on timing and a one-off smoke rarely sees them.
* **Gate:** the SMP, preempt and sleep smokes with tracing on, every trace accepted.
* **Control:** a lock that skips its AMO (the `lock` that the guest RV backend once dropped
  silently) must produce a trace the model rejects.

**G3 — translation validation of the guest compiler, on the guest's own output.**
* The guest compiler (phase3's `Compiler.BIN`, the REPL's JIT) compiles code the host never
  sees, so its output needs its own referee.
* **Guest/host parity:** for the corpus phase3 already compiles, export the guest's IC stream
  and output bytes per function.
* **The two IC sets are NOT one encoding** (measured 2026-11-23). The host defines 146 codes
  and the guest 186. 86 names are shared, and **13 of those have different values** (the
  `*_EQU` group, `IC_INVLPG`, `IC_NOBOUND_SWITCH`, ...). 60 codes are host-only. So G3 needs a
  generated name-keyed translation table, plus interpreter support for guest-only codes,
  before V2 can run guest ICs. A guest code that is untranslated is reported as
  uninterpretable, never treated as a pass.
* **On-device differential:** `CFG_VERIFY_JIT` makes the REPL compile each new function twice,
  optimised and not, and run both on a few generated argument vectors before installing it.
  It is cheap, needs no host, and is aimed at the JIT path.
* **Blocked** for negative programs by the compile-error KTRAP (above).

**G4 — certificates checked on the guest (stretch; only if the guest must not trust the host).**
* The host proves obligations (V5, plus G2's model) and emits a **checkable certificate**. For
  bit-vector queries that means bit-blasting to CNF and having a SAT solver emit a DRAT proof;
  z3 does not emit DRAT for bit-vector queries itself.
* A **small HolyC checker on the guest** verifies them. It is a few hundred lines, against a
  solver of a million.
* The guest also re-decodes its own ASP bodies with its own disassembler (RVDisasm, and a
  per-ISA decoder as each arm boots) and checks them against the contract table, so the booted
  image vouches for its bytes without the host.
* Worth it only once the guest compiles or loads code that never passed through the host. The
  REPL already does, so this is the end state, not the start.

**G5 — the ISA itself: the board against a formal ISA model.**
* QEMU is not the hardware: six classes of bug on the Unmatched were board-only
  (unmatched-jtag-bringup).
* For RISC-V, run the plat payload and the per-ISA contract cases (`x_getrsp`, `x_callptr`,
  `x_f64contract`) under the **Sail RISC-V model** (the formal spec) as well as QEMU and the
  board, and require all three to agree.
* For the other arms: ARM's ASL-derived models where a runnable one exists. None exists for
  m68k, so there it stays QEMU plus hardware, and the doc says so rather than counting it.

**Order: G0 -> G1 -> G2 -> G3 -> G5 -> G4**, after the two prerequisites (fix `#if`, which
changes the kernel; fix the compile-error KTRAP).
* G0 and G1 together turn "the smoke printed OK" into "the state was well-formed". G1 is the one
  that reaches a silent board.
* G2 is the only way timing bugs meet a proof.
* G3 waits for V2, the interpreter it reuses.
* G5 and G4 are the expensive end.

The same rules as everywhere in this plan apply: each step has a gate, a seeded failure that
must turn it red, and a written blind spot.

---

## 9. Assembler, instruction docs and the asm REPL on every port

Written 2026-11-23, at the user's request: "make a plan to get that running on each platform".

### 9.1 What exists, and why it is RISC-V-only (measured 2026-11-23)

| Piece | Where | Size | RISC-V coupling |
|---|---|---|---|
| Host `asm{}` assembler | `host/parser.c` `TryAssembleRiscV` | part of parser.c | the whole thing |
| Guest assembler | `Compiler/Asm_RV.HC` | 2,666 lines | the whole thing (rv64imafdc + RVC + labels) |
| Instruction docs (`?`, Tab) | `Kernel/RVExplore.HC` | 586 lines | **the data**; the format is neutral (7-field doc records, 5-field examples) |
| Asm stepper | `Compiler/RVAsmRepl.HC` | 371 lines | register context, prologue/epilogue, `ASM_CTX` addresses |
| Stepper UI (history, panes) | `Kernel/RVAsmReplUi.HC` | 716 lines | the register-name list, the "carried" register set, pane width |
| Per-backend encoders | `host/backend/<isa>/`, `--encoder-catalog` | ~100 rows each on arm64/arm32/m68k | already per ISA; **x86 has none** (X1) |

**The stepper is the JIT.** `AsmStep("addi a0,a0,1")` writes the text
`asm { <load context> <your line> <store context> }`, hands it to `ExePutS`, and the guest
compiler assembles and runs it. So a native asm REPL on a port needs that port's **guest
compiler** (axis D1) **with an `asm{}` assembler for its ISA**. On the plan's order that is the
far end of each port, X4/A3. Waiting for it would leave four ports with no asm tooling for a
long time. §9.3 therefore adds a **tethered** stepper that needs only axis B plus a trap.

### 9.2 Principle: one instruction table per ISA, checked by GNU `as`, rendered four times

Each ISA gets **one** table (`tests/isa/<isa>.tsv`, generated into C and HolyC). Each row holds:
mnemonic, operand template, encoding, the GNU `as` spelling, an example, and the doc fields
RVExplore already has (summary, semantics, note). The table is rendered four times:

1. the **host assembler's** pattern table (`asm{}` in the host compiler);
2. the **guest assembler's** table (a generated `Asm_<isa>_Tab.HC`);
3. the **docs** catalog behind `?` and Tab (today's RVExplore format);
4. the **encoder-catalog** rows checked byte-for-byte against GNU `as`.

**Why one table.** Today RISC-V has three encoders that agree only because tests say so
(two-rv-assemblers). For four more ISAs that would mean twelve more. With one table, GNU `as`
checks every rendering at once, and a doc can never describe an instruction the assembler does
not take (check 4 of `asm-catalog-check`, generalised). RISC-V migrates onto the same table last
(T6), behind `codegen-bytediff`. Its tables work today, so they are not rewritten first.

### 9.3 The rungs (same for every port)

**T0 — split the neutral half out (shared, once, ~2 days).** **First cut DONE 2026-11-24:**
* `Kernel/RVAsmCtx.HH` (neutral: the context-array addresses, plus the contract) and
  `Kernel/Arch/<isa>/ArchAsmCtx.HC`, which provides `AsmCtxReg`/`AsmCtxFReg`/`AsmCtxSpReg`, the
  names, `AsmCtxIo` and `AsmRegWords`.
* The neutral stepper loops use only those functions (no "32 FP registers", no "sp is x2").
* The UI's hand-kept mirror of the carried set is gone; it asks `AsmCtxReg`.
* rv32 forwards to rv64's body (debt, named in its file).
* arch-imports pins the seven contract names on x86-64/arm64/arm32 (59 -> 66), which is the
  stepper's measured per-ISA gap.
* **Still RISC-V in the UI:** its branch evaluation and operand parsing. They move behind the
  same file before T4. (This said "before T3"; T3 landed without them, because its presenter
  is a host tool that does not use the HolyC UI at all -- see T3.)

* Move the ISA-specific parts behind a per-ISA ASP file, `Kernel/Arch/<isa>/ArchAsmCtx.HC`:
  * the register names and the carried set;
  * the context layout (offsets, which registers the wrapper must never load);
  * the wrapper text, i.e. the prologue and epilogue;
  * the pane width.
* What stays neutral: the history, line editor, panes, diff printer, completion, the `?` lookup,
  and the doc-record parser.
* Gate: rv64's `asm-repl-smoke` and `asm-repl-ui-smoke` stay byte-identical in transcript, and
  `arch-neutral-check` passes on the neutral files.
* Control: break riscv's `ArchAsmCtx` register list, and the UI smoke goes red.

**T1 — the ISA table + docs catalog (per port, ~1 day each; needs only the host).** **DONE for
arm64, arm32, m68k and (after X1) x86-64, 2026-11-24** (`make isa-table-check`, also run before cross-exec-oracle):
* `tests/isa/<isa>.tsv` holds `doc` rows (one per mnemonic, with `also` spellings) and `enc`
  rows (bytes plus GNU `as` text): arm64 77/127, arm32 66/122, m68k 57/116, x86-64 55/146 after T2.
* Every enc row is byte-identical to GNU `as`. Every `--encoder-catalog` row is in the table
  verbatim. Every mnemonic used is documented, and every doc is assembled by some row.
* `tools/isa_render.py` renders `Kernel/Arch/<isa>/ArchAsmDoc.HC` in RVExplore's record format.
  The rendering is tracked, and the gate fails if it is stale. It compiles for its own target and
  passes `asm-catalog-check`.
* Controls (`--self-test`): a flipped bit, a deleted doc row, a deleted catalog row, a `|` in a
  summary, and a stale render each go red.
* **m68k holds the forms people type, not only the ones the back end emits (2026-12-22):** 90/294
  rows. One effective-address encoder (host `M68AsmEaForms`, guest `M68AsEaForms`) covers move,
  add/sub, the logic and compare families, multiply/divide, shifts, bit operations, movem, link,
  dbcc and more in every size and addressing mode, indexed, absolute and PC-relative included.
  `make m68k-ea-check` generates 40,479 combinations and holds the host to GNU's bytes (9,435
  accepted, the rest refused); `make m68k-ea-guest` holds the guest assembler, on the 68040, to
  the host's answer for each. It follows GNU's substitutions (`add #1..8` is addq, `cmp #n` is
  cmpi, `move.l #n,Dn` is moveq when it fits). It is stricter in the seven ways the check lists
  by name; the one people meet is that a mnemonic must name its size, where GNU assumes `.w`.
* **Not yet:** nothing DISPLAYS these docs on a non-RISC-V port, because no kernel there runs a
  REPL; T3 is the first consumer. The prose (summary, semantics) is written from the manuals and
  no tool checks it. The table is concrete instances, not encoding templates: T2 decides the
  template shape, and it is not designed ahead of it.

* Write `tests/isa/<isa>.tsv`, seeded from the existing encoder-catalog rows (~100 each) and grown
  to the forms the port's kernel bodies and REPL users need. Every row is checked by GNU `as`
  (the `raw-bytes-check` machinery generalised).
* Gate: every row assembles to its listed bytes; zero unchecked rows; the docs rendering passes
  `asm-catalog-check`.
* Control: one flipped encoding bit goes red.

**T2 — host `asm{}` assembler for the port (per port, ~2-3 days).**
**DONE for arm64, arm32, m68k and x86-64, 2026-11-24** (cross-exec-oracle 57/57 on all five arms; raw-bytes-check, isa-table-check, encoder-check green):
* `asm { Name:: ISA <target>; ... }` opts a block in, like `BYTES;`. The body is raw text in the
  target's GNU `as` syntax. `host/asm_text.c` (neutral) handles lines, `//`, `;`, block-local
  labels, `.`/`label + N` targets and relaxation; each backend's `asm_stmt` hook encodes one
  statement ONLY through its `--encoder-catalog` helpers, so the assembler has no byte that
  encoder-check has not compared with GNU `as`. rv64/rv32 have no hook and refuse the marker.
* Where GNU `as` chooses among valid encodings, the host chooses the same: x86 imm8 before the
  rax short form before imm32, rel8 before rel32, and `{disp32}` forces rel32. `x86_enc.c` is
  not used: it gives different valid bytes from GNU on 45 of 99 single-instruction rows. m68k
  branches must name a size (`.s`/`.w`/`.l`); an arm32 push/pop of one register is refused.
* All 24 `Kernel/Arch/{arm64,arm32,m68k,x86_64}` bodies are converted and byte-identical to
  their `BYTES;` versions. A compiler built at HEAD and the new one give identical output for
  all 792 exec-case compiles on five targets, so the helper refactors moved no byte.
* `raw-bytes-check` now assembles each ISA block twice (host and GNU `as`, labels and all) and
  compiles six refusal rows that must FAIL the compile (unknown mnemonic, missing label, wrong
  target, unsized m68k branch, bad operand, rv64) plus one that must pass.
  `isa-table-check` gained leg 5: `holyc-riscv --asm <isa>` gives GNU's bytes for every one of
  the 511 enc rows, so the host assembler covers the whole table.
* Controls: one flipped host byte goes red in both checks; a refusal row replaced by valid
  text goes red; the backend-controls rawbytes mutations are now edits of the mnemonic text.
* **Not yet:** the `DU8`/`DU32` data forms inside an ISA block, and the `BYTES;` machinery
  itself (no block uses it now; it stays for a form no host encoder has).

* The host compiler assembles `asm{}` blocks for `--target <isa>` from the T1 table: labels,
  branches (with m68k's reach, §5.5 M2), and `DU8`/`DU32` data.
* The `BYTES;` bodies in `Kernel/Arch/<isa>/` are rewritten as mnemonics. `raw-bytes-check`
  becomes a check that the two spellings produce the same bytes, then retires.
* An unknown mnemonic is an **error** on non-RISC-V targets, never a silent drop (the dropped-block
  class, asm-block-silent-drop).
* Gate: the cross-exec oracle stays at floor, and each converted body is byte-identical to its
  `BYTES;` version.
* Control: an encoding bug in the table goes red in both T1 and the oracle.

**T3 — tethered asm REPL (per port, ~2 days; needs axis B plus one trap or return path).**
**First cut DONE for arm64, arm32, m68k and x86-64, 2026-11-25** (`make asm-repl-tether-smoke`,
also run by cross-exec-oracle):
* `tests/tether/tether_<isa>.S` is linked as the BLOB of that arm's exec harness, so it reuses
  the harness's boot (arm64/arm32 MMU on, x86 long mode with the PICs masked, m68k supervisor)
  and installs its own fault vector. The protocol is text over the UART (QEMU's stdio mux
  interprets raw bytes): `E<hex>` in, `S <slot>...` out, `F <cause> <pc - CODE>` before it on a
  fault. The stub prints NUMBERS, so m68k's byte order never reaches the host.
* A line runs with the whole context in the real registers: every GPR, the line's own sp, and
  the flags (nzcv, APSR NZCVQ, ccr, rflags). A `b`/`jmp` back is appended, so it runs as it would
  in a function body. The code buffer is cleaned/invalidated first on arm64, arm32 and m68k:
  unobservable in QEMU, needed on a board (T5).
* The register list is the stub's REGS line and nowhere else; the host names slots from it.
* `tools/asm_tether.py <isa>` is the REPL: it assembles each line with `holyc-riscv --asm <isa>`
  (T2), sends it, and prints the registers it changed. `--script` checks a session.
* Gate: `tests/tether/<isa>.script` loads an immediate, adds, stores and loads through scratch
  memory, branches over one instruction, sets flags, moves sp, faults, and takes one more step
  after the fault. Then a SWEEP writes a distinct value into every carried GPR, one step each,
  so every slot's load/store offset and REGS position is exercised. Each step asserts the EXACT
  set of changed registers and their values, so `none` asserts something. A host timeout is
  HANG, distinct from FAULT. A swapped pair of context slots was checked by hand on all four
  arms, and each went red naming the pair: arm64 `stp x21, x22` reversed, x86-64 rdx/rbp store
  offsets exchanged, and on arm32 and m68k (whose `stm`/`movem` fix the order) the two saved
  words exchanged in memory after the store. These are hand checks, not gate rows. The sweep
  does not cover sp or the flags slot; the earlier steps that move sp and set flags exercise
  those.
* Control: the stub rebuilt with `-DCONTROL_SKIP_STORE` drops one register on store (x1, r1, d1,
  rcx, each one the script changes). The gate requires it red AND naming that register, so a
  control that went red for another reason (a build error, a hang) fails the gate.
* **Not the plan's UI, yet.** The plan says the host renders the panes with "the same neutral
  UI code built for the host". No host build of that HolyC UI exists, so this cut's presenter is
  `tools/asm_tether.py` (a register diff per line). T0's leftover RISC-V branch evaluation and
  operand parsing in the UI are untouched: T3 does not use them.
* **Not yet:** FP registers (arm32's F64 pane needs `vldr`/`vmov`; no arm carries FP state), a
  fault's own register state (the stub reports the context from BEFORE the line), memory
  inspection beyond what a load shows, and boards (T5). x86 `mov r64, imm` is not a T2 form yet:
  the script uses `movabs`.

* A small HolyC or harness-asm **stepper stub** runs on the port. It reads
  `<context><code bytes>` over the UART, loads the context, runs the bytes, stores the context,
  and writes it back. The host side assembles each line with the T2 encoder, keeps the history,
  and renders the panes with the **same neutral UI code** built for the host.
* This is the first asm REPL on x86-64, arm64, arm32 and m68k, and it is available long before
  their guest compilers.
* It is also a second opinion on T2: the same line run tethered and natively (T4) must leave the
  same registers.
* Gate: `asm-repl-tether-smoke-<isa>`. A scripted session (load an immediate, add, store/load
  through memory, branch over one instruction, one deliberate fault) gives the expected
  register diffs.
* Control: the stub skips one register on store, and the smoke goes red.

**T4 — native asm REPL (per port; needs D1, the guest compiler for that ISA).**
* Port the guest assembler from the generated T1 table (`Asm_<isa>_Tab.HC` plus a per-ISA
  operand parser, which is the only hand-written part). Then the T0 stepper runs unchanged
  through `ExePutS`.
* Gate: the same scripted session as T3 gives the **same transcript** natively.
* Gate: a guest/host assembly parity row; for every T1 row, guest bytes equal host bytes (the
  G3 shape from §8.6).
* **Guest assembler DONE on x86-64 and arm64 (2026-11-30)**, m68k 2026-12-01; the native stepper
  session is DONE too (below).
  Not from a generated table: `Compiler/AsmText.HC` ports host/asm_text.c (lines, `;`, `//`,
  block labels, `.`-relative targets, relaxation passes) and `Compiler/AsmStk_<isa>.HC` ports the
  host's `asm_stmt` form for form, so both compilers read one text. The language is T2's: a
  top-level `asm { Name:: ISA <arm>; ... }` defines `Name` (taking over an `extern` prototype, so
  the body reads its arguments where host-compiled code does). Everything else is refused by
  name: an unlabelled block, a block in a function, another ISA's block, an unknown form. Before
  this, the stk arms parsed every asm{} as RISC-V and RAN it (a fault on arm64).
  Parity gate: the K5 image renders every enc row (`arch_asm_enc_raw` in ArchAsmDoc.HC), the
  guest assembles each ON the arm, and run_kernel_smoke.sh requires `equal=<all rows>
  refused=0 differ=0` (159/159 arm64, 160/160 x86-64). Controls: one flipped word (arm64 `ret`)
  and one flipped SIB byte (x86) went red, 1 and 5 rows. Prompt: a loop, a forward branch and an
  extern's arguments run by value (`Ga` = 318), three wrong blocks refused.
* **`AsmRepl;` for people on x86-64, arm64 and m68k (2026-12-22).** `Compiler/StkAsmRepl.HC`:
  `AsmRepl;` at the prompt switches the prompt LOOP (StkRepl.HC) to `asm> ` lines -- a mode, not a
  nested loop, so each line runs at the top level with its own recovery point. A line prints the
  registers it changed BY NAME (flags decoded by the arm's `AsmStkFlagsStr`), a refused line
  the guest assembler's own one-line reason (assembled alone first, so the compiler's report
  about the wrapper never prints), a fault its cause (`AsmStkCauseName`). Commands: `r`,
  `d [ADDR [N]]`, `list`, `doc MN`, `p [FAMILY]`, `reset`, `q`. The engine is the stepper above, run QUIETLY
  (`asm_stk_quiet`), so the T3/T4 protocol is unchanged. Gate: the kernel smoke's repl session
  (`AsmRepl:` checks); control: suppressing the changed-register print went red on x86-64.
* **AsmRepl's full screen on x86-64, arm64 and m68k (2026-12-22).** `Compiler/StkAsmReplUi.HC`:
  registers and a window of memory stay at the top, what the last instruction changed is red, and
  the `asm> ` prompt scrolls below them with history, cursor keys and Tab over the arm's
  mnemonics (`Kernel/RVLineEd.HC`, the rv64 REPL's editor). `AsmRepl;` asks the
  terminal its size: an answer means full screen, silence means the plain mode above, with no
  escape code after the probe. `AsmRepl(0);` is always plain, `AsmRepl(1);` always full.
  `d ADDR` points the memory pane, and `d REG` follows that register; `r` redraws; a resize is
  followed. The panes are cells, not DolDoc documents (these images have no DolDoc), and only cells
  that differ are sent: a step costs about 130 bytes.
  * Shared with rv64: `Kernel/RVVtWire.HC` (the writer, cursor, colour, size probe), split out of
    `Kernel/RVDocVT.HC`. `Kernel/Drv/UartBack.HC` gives the three polled consoles
    `RVUartSoftUnget`, so what was typed ahead of the probe is not lost.
  * Gate: `tests/scripts/check_stk_asm_ui.py`, a small VT100 on a pty, run by the kernel smoke
    (25x80, 50x160, 25x102, a silent terminal, one too small; controls: one without a scroll region,
    one without an erase to end of line).
  * **A sidebar on a wide terminal (2026-12-25)**, as on rv64: where the panes on the right leave the text
    at least 50 columns (from 97 columns on m68k, 98 on arm64, 102 on x86-64, given the rows), the prompt has
    every row. A terminal cannot pin a column, so output scrolls the sidebar away and it is erased and
    sent again at each prompt. At 50x160 with a full screen that is 2.1 KB a line on m68k, 2.4 KB on x86-64
    and 3.1 KB on arm64 (0.19, 0.21 and 0.27 s at 115200 baud, computed from the bytes, not timed on a wire),
    against about 30 bytes with the panes above. The painter jumps the cursor once a row and sends short gaps
    as spaces; with a cursor address for every word it was twice that. The gate holds the bytes per arm
    (`repaint`). Repainting only what scrolled would not help: on a full screen every line scrolls. Printed text is kept out of it by a StdOut hook (`AsmConPutS`) that breaks lines between
    words, typed text by the line editor. A narrower or lower terminal has the panes above.
  * A call changes a dozen registers, so on the full screen the changed ones share lines, and what
    `n` ran is still on screen above them.
* **Every line `p` and `doc` show is safe to type as printed (2026-12-23).** They were the table's enc
  rows, chosen for their encodings: of 477 on the three arms, 51 faulted and 16 hung or killed the
  guest (`stop`, `hlt`, `wfi`, `eret`; on m68k also `rts`, `jsr (%a0)`, `bsr.w . - 8`, `unlk %a6`), and many
  wrote through a zero register into low memory. Now an enc row is shown only if `unsafe()` in
  `tools/isa_render.py` has nothing against it, and other spellings have `try` rows in
  `tests/isa/<isa>.tsv`: a line that sets up what it uses (several instructions and labels may share a
  line), marked `fault` if a FAULT is the lesson, or `-` and the reason not to type it. A spelling
  with neither fails the render.
  Gates: `isa-table-check` (GNU `as` and the host agree on every try row), and in the kernel smoke
  `tests/scripts/check_stk_asm_examples.py`, which works through `p` on the arm and types every line in
  one boot without `reset`; its control types `wheels off` and then the halt instruction.
* **`u` (disassemble), `t` (trace) and `n` (step over) at `asm> ` on x86-64, arm64 and m68k (2026-12-25).**
  `Compiler/StkAsmDis.HC`; the arm's half is `ArchAsmDis.HC` (the decoder) and `ArchAsmTrace.HC` (the
  step) in `Kernel/Arch/<isa>/`. `u Foo`, `u a0`, `u 801234 20`, then `u` goes on. `t Foo 5` calls Foo(5) and
  stops before its first instruction; each `t` runs one, prints the registers it changed and shows the
  next, to `returned V`. Tab completes a function's name after either.
  * The text is the assembler's syntax, with a branch or a PC-relative operand as the address it
    reaches and the function there by name. What a decoder does not know is `.byte`.
  * The step is the CPU's own (m68k T1, x86-64 TF, arm64 MDSCR_EL1.SS), on the code where it lies, so
    branches, calls and PC-relative operands are exact and nothing depends on the decoder. rv64's `t`
    runs the disassembled TEXT and decides branches itself.
  * Arguments beyond the function's own are left off, with a line saying so; after `wheels off` they
    are passed as typed. However a trace ends, sp goes back to where it was.
  * Limits: only the condition codes of the status register are carried between steps; an arm64
    exclusive pair never succeeds when stepped; `wfi` steps as a no-op.
  * `n` is `t` over calls: one instruction, and if it was a call, all of the call at full speed. What the
    step did says whether it was one (the return address it left), so no decoder is asked and no
    breakpoint is written: the call is made to return to the tail of a stepped line's wrapper. The
    callee runs under the timer. If it faults or never ends, the message says where, the registers are
    those before the call and the trace is still at it, so `t` goes in. Under 2 KB of stack `n` does not
    run a call whole (`wheels off`: it does).
  * Not caught in `n`: a callee whose recursion outgrows the stepper's 8 KB stack, as with a typed
    call. A throw past the call ends as a FAULT.
    A callee that takes over a second, one waiting for a key say, counts as never ending; `wheels off` waits.
  * Gate: `tests/scripts/check_stk_asm_dis.py` in the kernel smoke. GNU as assembles each text and
    objdump must read it as it reads the bytes: every enc row, kernel functions with every shape of
    instruction in the image, and code compiled at the prompt. A trace must return what a call does.
* **Training wheels: a line that never ends raises an exception and comes back to `asm> `
  (2026-12-23).** Each line runs under a one-shot timer, `DogOn(ms)`/`DogOff` in `Kernel/Drv/*Dog.HC`:
  the Goldfish RTC alarm at level 6 (m68k), the virtual timer through the GICv2 (arm64), HPET timer 0
  as an NMI (x86-64, where `hlt` runs with IF = 0). After a second its interrupt goes through the
  arm's trap entry and is recovered as a fault is. That covers `stop`, `hlt`, `wfi` and a loop. `eret`
  finds an unmapped address in `elr_el1` unless the learner put one there. On m68k `stop` with a mask
  of 6 or 7 runs in user mode (a privilege violation), and RAM below 64 KiB is filled with `illegal`,
  so a bare `rts` or a jump through a zero register faults. A fault puts back the stepper's stack as
  well as the registers, because the CPU pushes its frame there.
  * `wheels off` takes all but the fault recovery away, for whoever wants to break the machine;
    `wheels on` is the default.
  * Not caught: a line that masks interrupts and then loops (m68k, arm64), a jump into real code, a
    store over the kernel, sp pointed at no memory.
  * Gate: the `KILLERS` lines of `check_stk_asm_examples.py`, each typed twice.
* **`p`: practise a family of instructions, on x86-64, arm64 and m68k (2026-12-22).** `p` lists the
  classes of the arm's catalog, `p shift` shows the first instruction of one and `p` the next: its
  spellings, operands, effect and up to four examples to type. One step is one doc ROW, so
  `add.l add.b add.w` is a single page (m68k `alu` is 23 steps, not 58), and a page fits below the
  panes on a 25-line screen, which `doc MN` does not. Tab completes a family after `p `.
  Gate: `practise()` in `tests/scripts/check_stk_asm_ui.py`, with every expectation read from
  `ArchAsmDoc.HC`.
* **The line editor at the HolyC prompt on x86-64, arm64 and m68k (2026-12-22).** Both prompts of
  `Compiler/StkRepl.HC` read their lines with `Kernel/RVLineEd.HC`: Up/Down recall (16 lines, one
  history for both prompts), Left/Right/Home/End, Ctrl-U, Ctrl-C, and Tab. At `> ` Tab completes
  from the symbol table (`Kernel/RVComplete.HC`), a function defined a line earlier included; at
  `asm> ` it completes mnemonics.
  * It sends escape codes only in answer to an editing key, so a pipe (the smokes, `make k6-parity`)
    sees plain text and nothing is probed at boot. The first editing key of a line asks the
    terminal's width, and a longer line then scrolls sideways; a terminal that does not answer is
    asked once. A typed line takes ASCII only; a source block (STX ... ETX) carries any byte.
  * Fixed in the shared editor, so on rv64 too: Tab inside a line deleted what was right of the
    cursor; a name after `=`, `+` or `;` was not completed; an arrow key typed while the size probe
    waited was lost; Up after Ctrl-C started from the abandoned place in the history.
  * Gate: `check_stk_asm_ui.py --holyc` and `--holyc-silent` in the kernel smoke; control: `--lie`.
* **Native stepper session DONE on x86-64, arm64 and m68k (2026-12-02).** The T3 session,
  `tests/tether/<arm>.script` unchanged in its steps, runs ON the arm through the guest assembler
  and gives the same changed-register sets: 40 steps on arm64, 25 on x86-64, 24 on m68k, the
  deliberate fault included. Not the T0 stepper "unchanged": that one wraps an UNLABELLED
  `asm{}` around fixed RISC-V context addresses, which the stack arms refuse by design. Instead:
  * `Compiler/StkAsmStep.HC` (neutral) speaks the tether's protocol at the HolyC prompt:
    `AsmStkBoot(control)` prints `TETHER`/`REGS`/`S`, and `AsmStkStep("line")` prints `S` (or `F`
    then `S`). Each step ExePutS's `asm { _AsmStk<n>:: ISA <arm>; ... }` (a new name per step,
    so a refused line can never rerun the last one), takes `&_AsmStk<n>`, and calls it with the
    recovery point armed.
  * `Kernel/Arch/<isa>/ArchAsmStk.HC` holds the register list (the stub's REGS line), the slot
    layout and the wrapper text. The wrapper is `jump P; <line>; store; unpark; ret; P: park;
    load; jump back`, so the line sits at a fixed offset from the entry and a fault reports its
    offset in the line, as the stub does. The caller's callee-saved registers are parked on the
    caller's stack; after a fault (recovery restores sp/fp/ra, and on x86 also rbx/r12-r15 as of
    the arm) `AsmStkUnpark` reloads them (and the caller's rflags on x86). It must run FIRST:
    after recovery the parked block is dead stack below the stepper's sp, and any call writes
    there. Until 2026-12-02 `RVTrapRecoverDisarm` ran first and its frame overwrote the parked
    r12/r13 on x86-64 and x20/x21/x23 on arm64, so every fault in a line handed its caller
    zeros (and a fault line typed alone at the x86 prompt reset the machine). The T4 session
    could not see it: the code after a step keeps nothing in those registers (a bare `ret` in
    m68k's unpark passed all 24 steps, a maximal clobber too). **The keep check** in
    `run_kernel_smoke.sh` sees it: an asm probe at the prompt loads sentinels into the arm's
    callee-saved registers and calls a HolyC function that steps a good line, then one that
    steps a faulting line; every register the good step hands back, the faulting step must too
    (x86-64 all 5, arm64 all 10, m68k only a3..a5: HolyC on m68k uses d2..d7 and a2 as scratch
    without saving them, so a non-faulting call already loses those). Its control,
    `AsmStkBoot(2)`, zeroes the parked block after the unpark and unparks again from it; it must go red
    naming a register; the old Disarm-first order goes red on x86-64 and arm64.
  * A refused line prints `A refused` and leaves the context as it was; the keep session's
    REFUSE row checks that the `S` after it equals the one before, and that the next line
    runs its own text (a state change a rerun of the previous line could not make).
  * Two forms were missing for the wrapper, and each went through the section 4 steps
    (host, guest, tsv row, catalog): arm64 `mrs/msr nzcv` (tpidr_el1, the stub's scratch, holds
    the kernel's trap state), and m68k `move.w %ccr,<ea>` / `move.w <ea>,%ccr`. On m68k every
    MOVE of a register to memory sets the flags, so the flags must reach memory first:
    `move.w %ccr,-(%sp)`.
* **AsmList / AsmDoc at the stack arms' prompt (2026-12-10).** `Compiler/StkAsmDoc.HC`
  (neutral) reads the arm's rendered catalog (`Kernel/Arch/<isa>/ArchAsmDoc.HC`,
  `arch_asm_doc_raw`/`arch_asm_ex_raw`, included through `Arch/Target/`) and prints the
  RISC-V `AsmDoc`'s man-page shape in plain text (NAME, SYNOPSIS with class and immediate range,
  DESCRIPTION, EXAMPLES from the table's try and enc rows, or NO EXAMPLE and why). `AsmList;` prints one line per spelling and a
  count. Case-insensitive. The kernel smoke's repl session checks the count against the
  rendered table's record count, the first record's page (typed in upper case) and the refusal
  of an unknown mnemonic. Planted after `AsmStkPubs`, outside `BS_PUBS_KERNEL`.
  * Gate: `run_kernel_smoke.sh` runs `tools/asm_tether.py <arm> --native <prompt image> --script`
    on each arm (the T3 checker, unchanged apart from its transport). Control:
    `AsmStkBoot(1)` drops x1/rcx/d1 on store, and the smoke requires red NAMING that register.
  * **One substitution, stated:** the T3 scripts pinned the stub's absolute stack (`sp=409ffff0`,
    `rsp=9ffff0`). Natively the stack is a kernel global (the stub's 0x40900000-0x40a00000 is
    inside the arm64 kernel image), so those rows now read `sp=@sp-10`: 0x10 below sp at boot,
    for the stub and the stepper alike. The offset is still exact. The native stack is
    256-aligned so x86's PF row holds.
  * Not yet: a fault's own register state (both report the context from BEFORE the line, as T3),
    FP registers, and arm32 (no guest compiler). The panes are `Compiler/StkAsmReplUi.HC`, above.

**T5 — on boards, not just QEMU.**
* Each port's T3/T4 smoke runs on every board in its matrix, under the no-skips rule.
* For RISC-V that is the plat matrix plus the Unmatched over JTAG, which already runs the REPL.
* The other ports join their board matrices as their kernels boot there (axis C). Until then,
  their PLATFORM.md rows say WIP with this plan as the fix plan.

**T6 — RISC-V onto the shared table (last, behind codegen-bytediff).**
* Generate RISC-V's host and guest tables and RVExplore's docs from `tests/isa/riscv.tsv`.
* Proof: identical host output (codegen-bytediff, 990 outputs), identical guest-assembled
  bytes for the asm-stress corpus, and an identical `?`/Tab transcript.

### 9.4 Per port, in order

| Port | T1 docs | T2 host asm | T3 tethered | T4 native | Notes |
|---|---|---|---|---|---|
| **rv64** | done (RVExplore) | done | not needed | **done**, in qemu-integration | T0 splits it; T6 migrates it |
| **rv32** | share riscv.tsv, mark rv64-only rows (`*W`, `ld`/`sd`) | done (shared) | skip, T4 is near | **blocked on R1-R3**: needs R4 (`Asm_RV.HC` rv32 subset) and an rv32 `ArchAsmCtx` (4-byte context slots), AND an rv32 kernel at a prompt. Corrected 2026-11-24: what boots on rv32 today is `rv32-uart-smoke`, a P0 UART hello, not a kernel. This row said "boots today, the cheapest win" | reuses `ASM_CTX` scheme at XLEN 32 |
| **arm64** | **done** (77 doc, 127 enc) | **done** (`ISA arm64;`); register 31 is XZR/SP by context (arm64-register-form-cannot-name-sp) | **first cut done**: the stub is `exec_arm64.S`'s blob, MMU on | **done**: guest assembler (every enc row, on the arm, in K5) and the T3 session natively (`AsmStkStep`) | the best non-RISC-V target to do first |
| **arm32** | **done** (66 doc, 122 enc) | **done**, ARM mode only; Thumb is out of scope, and an error | **first cut done** (integer + APSR); F64 pane still needs `vldr`/`vmov` | after its guest set | condition codes become a pane field |
| **x86-64** | **done** after X1 (58 doc, 169 enc) | **done**, GNU's encoding choices; `x86_enc.c` NOT used (differs from GNU on 45/99 rows) | **first cut done**; the context includes RFLAGS | **done**: guest assembler (every enc row, on the arm, in K5) and the T3 session natively (`AsmStkStep`) | the stock TempleOS `Asm.HC`/`UAsm.HC` (x86) are a **reference to read**, not code to reuse blindly |
| **m68k** | **done** (57 doc, 116 enc) | **done**; every branch names its size (M2) | **first cut done**; the stub prints numbers, so byte order never crosses | **done**: guest assembler (every enc row, on the arm, in K5) and the T3 session natively (`AsmStkStep`) | the sanity-check arm; T1-T3 matter more than T4 |

**Overall order:**
1. T0. **Done** (first cut).
2. T1 for arm64, arm32 and m68k (cheap, host-only, and it makes the docs exist). **Done.**
3. rv32 T4, once R1-R3 put an rv32 kernel at a prompt. It was step 2, on the wrong belief that rv32
   boots a kernel today.
4. X1 then x86 T1. **X1 done 2026-11-24:** `X86Catalog` in `host/backend/x86/be_x86.c`, 119 rows
   byte-identical to `x86_64-elf-as` in `make encoder-check`, which now covers every byte-writing
   helper on x86 as on the other three arms. Two controls go red: a wrong byte in Popfq, and
   Hlt's row deleted. **x86 T1 done the same day:** `tests/isa/x86-64.tsv` (54 doc, 119 enc rows),
   rendered to `Kernel/Arch/x86_64/ArchAsmDoc.HC`. Intel syntax; a row may carry a GNU `as`
   pseudo-prefix (`{disp32}`) to force the long form the backend emits.
5. T2 on all four (the Kernel/Arch bodies stop being hand-typed bytes). **Done 2026-11-24.**
6. T3 on all four (an asm REPL on every port). **First cut done 2026-11-25.**
7. T4 per port as each guest compiler lands.
8. T5 continuously.
9. T6 last.

### 9.5 How this plan could be wrong

* **The tethered stub may not be cheap on a port without a trap path yet.** In T3, a fault in
  stepped code needs a vector that returns to the stub. On ports where axis C has no trap frame,
  the fault row becomes "reset and report". That is honest, but weaker.
* **One table may not fit x86.** Prefixes, ModRM and operand-size forms may not reduce to rows,
  and the table could turn into a program. If so, x86's T1 table drives only the docs and the
  catalog, and the encoder stays `x86_enc.c`, checked through the catalog.
* **rv32 T4 assumes R4 is an edit.** If `Asm_RV.HC` encodes XLEN assumptions in its operand
  checks, it is a sibling, and the estimate doubles.
