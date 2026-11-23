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
| **x86-64** | 42/42 oracle, **no encoder catalog** | P0 green but **unwired** (see below) | none | none | — | native spellings exist |
| **arm64** | 42/42, 102 catalog rows | boots `-M virt`, **MMU on**, PL011 — from asm | none | none | — | none |
| **arm32** | 42/42, 101 catalog rows | boots `-M virt`, prints `(r0,r1)` — from asm | none | none | — | none |
| **m68k** | 42/42, 103 catalog rows | boots `-M virt`, prints `(d0,d1)` — from asm | none | none | — | none |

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
| still RV-shaped | RvSetMEIE (9 virtio drivers enable external interrupts: a neutral IRQ name), GetMcause (only `bootstrap/seed/csr_decode.hc:317`, which RVExplore includes: it belongs with ArchExplore) |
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
1. **X1** Build the **x86 encoder catalog**. arm64/arm32/m68k each have ~100 rows checked
   byte-for-byte against the ISA's own assembler, and that gate found 3 real bugs on its first
   run; `ARMS="${ARMS:-arm64 arm32 m68k}"` shows x86 has none. Do this before trusting x86 bytes
   in a kernel.
2. **X2** P2 kernel: IDT (not a CSR trap frame), PIT/APIC timer, COM1 console — the console is
   reachable now that the nine accessors emit real `in`/`out` on x86-64 (§3bb).
3. **X3** Axis E is mostly **transcription** here: `GetRFlags/SetRFlags/InvlPg/CPUId` are native
   x86 operations, so x86's siblings are the original spellings.
4. **X4** Guest sibling set. x86's variable-length encoding makes the guest assembler the hardest
   of the five.
5. **X5** `x86-phase3-smoke`.

### 5.3 arm64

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
