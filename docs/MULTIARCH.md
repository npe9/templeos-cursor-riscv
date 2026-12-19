# Multi-architecture port plan

**Status (2026-11-08).** **RV64 / LP64** is the product baseline and the CI
default. **RV32** has a working P0/P1 by way of `host/rv32_lift.c` (a word
rewriter, retired at M9) — `make rv32-uart-smoke` is green. The shared backend
interface is **partly landed**: M0, M1, M3, M4a, M4b, M4c parts 1–4 and
M4c-core's vtable boundary (§3h, 2026-11-09) are
committed and RV64 is byte-identical throughout (`make codegen-bytediff`).
**x86-64 is authorized and started** (2026-11-08 — see the status block in §3);
everything else is **planning only**: no `ARCH_ARM*`, no non-RISC-V *kernel*,
and no multi-arch CI jobs exist. §3 is milestone-ordered — treat a milestone as
started only when its success criterion is in CI or an explicit smoke target.

This is the living plan for ports **beyond** the RISC-V board matrix in
[PLATFORM.md](../templeos-riscv/PLATFORM.md). RV32 has its own detailed plan —
[RV32.md](../templeos-riscv/RV32.md) — and remains the **first** non-RV64 ISA.

| Related | Role |
|---------|------|
| [../templeos-riscv/PLATFORM.md](../templeos-riscv/PLATFORM.md) | RV boards + CI emulator targets (product language) |
| [../templeos-riscv/RV32.md](../templeos-riscv/RV32.md) | RV32 / ILP32 deep plan (first port after RV64) |
| [../templeos-riscv/KCONFIG.md](../templeos-riscv/KCONFIG.md) | Kconfig tutorial (today: RV machines) |
| [ARCHITECTURE.md](ARCHITECTURE.md) | Host / REPL / Kernel / Cmp map |
| [LAYOUT.md](LAYOUT.md) | `host/` · `bootstrap/` · `tos/` · TempleOS trees |
| [README.md](README.md) | Doc index |
| **§3a below** | **The axis rule** — how an ISA is priced and admitted; read before proposing a new target |
| [RISCV_PORT_PLAN.md](RISCV_PORT_PLAN.md) | Historical RV64 / self-host notes |

**Product story:** TempleOS / HolyC on **boards** via Kconfig + HolyC drivers
(`Kernel/Drv/`). Emulator `-M` names are CI harness profiles — not the OS
definition. Prefer `MEM_*` / `CONFIG_*` / board language in Help and Man.

**CI honesty:** Port targets are **not** equal CI. Default `make ci` /
`qemu-integration` stay **RV64 virt** (and existing RV board smokes). Other
ISAs get optional / `continue-on-error` jobs only after their P0 UART hello is
green locally. Exhaustive QEMU machine inventories are **tentative** — never
a promise of smoke coverage.

**As-of snapshot (refresh when the RV64 baseline moves):** host compiler is
`holyc-riscv` under `host/`; interactive REPL is `bootstrap/` + `seed/`; guest
path is `Compiler/Compiler_RV.PRJ` + `make kernel-phase3-smoke`; platform
drivers are HolyC under `Kernel/Drv/`; CI default board profile is **virt** via
`make kernel-plat-smoke`. Formatter: `make fmt` / `fmt-check` / `fmt-test`.

---

## 1. Goals / non-goals

### Goals (ordered)

Bring up HolyC AOT + a thin Kernel slice on a **small set** of well-supported
emulator maps (and later real boards), reusing shared ARCH / codegen / driver
patterns — not a Linux-style “every `-M` in CI” matrix.

### Non-goals (near term)

- Equal CI smoke for every QEMU machine on every ISA.
- Full TempleOS / Adam / DolDoc / graphics parity on non-RV64.
- Binary compatibility across ISAs (or across XLEN within RISC-V).
- Growing `bootstrap/hc_repl/jit.hc` for new arches (same freeze as RV64). Note
  [HOSTED_JIT.md](HOSTED_JIT.md) does not overturn this: it is a second HOST for the existing
  JIT (Linux/macOS userspace, to exercise their ABIs and APIs), not a per-ISA fork of `jit.hc`
  and not a second guest runtime.
- Inventing a second C libc-shaped **guest runtime** per ISA (see §2).
- Dual-maintaining a second copy of `host/parser.c` / `host/compiler.c`.
- Renaming the host binary away from `holyc-riscv` as a port blocker (naming
  debt — see §8; default target remains RV64).
- Reimplementing TempleOS **x86** as a peer *product* track (see §8). This is
  **not** the same as emitting x86: x86-64 and x86-32 are admitted **codegen
  targets** (§3, M7/M11). The product stays RV-shaped; the compiler learns to
  emit x86 bytes.
- An ISA that introduces an **axis** the backend interface does not model yet,
  before that axis has its own shared milestone (§3a). This replaces the older
  blanket "other ISAs are non-goals": the rule is now about what an ISA *costs*,
  not which names happen to be listed.

---

## 2. HolyC-only runtime / C-hook kill list

**Mandate (every ISA):** keep eliminating old C hooks. There should be **no
runtime other than the HolyC that is being built by the compiler** (guest
`Compiler_RV` / `ExePutS` / `Cmp` — or that ISA’s guest Cmp). Do **not** grow
`bootstrap/hc_repl/jit.hc`. Host slots, `RuntimeRegister`, and C UART-drain
funptrs are **transitional bootstrap only** — not a product runtime to port.

ISA ports must **not** invent a new C runtime. Destination is HolyC Cmp +
HolyC drivers under `Kernel/Drv/` (and arch siblings). ARM/PPC/… follow the
same rule as RV64.

### Goal

Callable OS APIs = HolyC seeds / guest Cmp output. **Zero** `RuntimeRegister`
into `HTT_FUN` for TempleOS APIs. Interactive compile on the guest =
`ExePutS` / guest `Cmp`, not a host-registered C funptr table.

### What remains C (honest — bootstrap only)

`bootstrap/worry_dream_repl.c` — which held readline, IRQ drain into a shared RX ring,
the host compile slot, fmt / editor repair hatches, and the `0x87001xxx` publish
pointers — is **deleted** (`080f729`). Its HolyC replacements live in `bootstrap/seed/`
and `bootstrap/hc_repl/`.

What is still C is **bootstrap, not destination**: the host `holyc-riscv` AOT compiler
under `host/`, the fmt/editor/sym bridges it backs (see
[REGRESSION.md](../tests/REGRESSION.md)), and `templeos-riscv/`'s loader glue.

Do **not** treat any of these as APIs to reimplement in C on a new arch.

### C REPL audit (concrete leftovers)

As-of the C-hook audit taken before `worry_dream_repl.c` was deleted (the slot addresses
still describe what the seed pokes today):

- [x] **`ErrGo`:** HolyC `ErrGo` in `seed/sym.hc` reads published err metadata
  slots (`HC_SLOT_ERR_*` @ `0x87001158..170`); **zero** `RuntimeRegister`.
- [x] **Unused host slots:** stopped publishing `MEMFS` / `CWD` /
  `TERM_PROBE` / `TERM_ROWS` / `TERM_COLS` / `TERM_FLAGS`.
- [x] **`HolyRtSeedOwned`:** deleted (unused).
- **Real leftover mass:** `HostSlotsInstall` + C helpers (compile slot, UART
  ring, fmt, hash, srcmap, editor repair hatches) — not a `RuntimeRegister`
  table.
- **Boot** is still per-seed `Run` (`repl_boot_blob` embed is unused for boot).
- **`holy_rt`** = AOT / oracle helpers — **not** REPL OS APIs.

### MEASURED (2026-09-26): what `holy_rt` actually supplies, and it is not only AOT/oracle

The audit above says "`holy_rt` = AOT / oracle helpers — **not** REPL OS APIs." That is
understated, and the correction is measurable rather than arguable. `tools/blob_imports.py` reads
the HOFYIMP1 trailer of the LINKED image (`build/aot/win/win_tos.blob.bin`) — every name the image
calls that no HolyC unit defines. `tests/portability_seam.tsv` pins the set and
`make portability-seam-check` fails if it moves in either direction.

**29 names, of which 20 are `platform`** — trap/IRQ/timer/task primitives the kernel calls and
`bootstrap/holy_rt.h` + `tests/exec/harness/crt0.S` answer:

```
RVTaskSwitch RVYieldInit RVPreemptReal RVJiffies RVJiffiesInit RVTrapInit
RVTrapRecoverArm/Cause/Disarm/Epc/Ra/Tval RVUartIrqInit RVUartIrqOff
RVUartGetBuffered RVVirtioPciIsrReg RVCrashMon RVCrashMonInit Yield TaskEndNow
```

**This is the C runtime a new ISA would otherwise have to rewrite**, which is exactly what §2
forbids. So the pin is this section's checklist, not a curiosity: every `platform` row either
moves into the kernel as HolyC/asm, or the mandate gets revised deliberately.

Progress so far: `Call` and `SysHlt` moved (tier 1, commit `21bd66a2`), and the `libm` five
(`Sin Cos Tan ATan Ceil`) and `strmem` three (`MemCmp StrCat MinI64`) are gone entirely — both
of those categories are now zero.

**There is a second, stronger reason than the mandate.** The C copy is a *divergent board
description*. Every device address in `holy_rt.h` is hardcoded while `Kernel/RVAutoConf.HH` has a
Kconfig-generated equivalent, and two concepts the C lacks entirely:

| | `holy_rt.h` | `RVAutoConf.HH` |
|---|---|---|
| UART base | `0x10000000` | `CONFIG_UART_BASE` — differs on 6+ of 14 boards |
| CLINT base | `0x02000000` | `CONFIG_CLINT_BASE` — differs on XiangShan; absent on OpenTitan and MicroBlaze-V |
| PLIC | `0x0C000000` | `CONFIG_PLIC_BASE` |
| UART register stride | **no such concept** | `CONFIG_UART_REG_SHIFT` — 2 on Icicle, Milk-V Mars, VisionFive2, XiangShan |

`HolyRVUartIrqInit` writes `HOLY_UART_BASE + 1` as the interrupt-enable register: the NS16550
layout, applied to all seven drivers in `Kernel/Drv/` (5 boards select 16550, 3 SiFive, 1 HTIF).
On a SiFive UART that is not the IE register; with stride 2 it is not even the right offset on a
16550. The kernel has always had this right — `Kernel/Drv/RVUart16550.HC`'s `RVUartOut` applies
the shift and widens to U32 when it is >= 2.

### Staging, and the one that already failed

Group by **shared state**, not shared implementation — learned by getting it wrong:

| tier | rows | note |
|---|---|---|
| 1 — done | `SysHlt`, `Call` | one instruction each; `wfi` and `fence.i` were already in the assembler |
| 2 — **reverted** | `RVJiffies`, `RVJiffiesInit` | belongs to tier 4; see below |
| 3 | `RVTrapInit` + 6 `RVTrapRecover*` | indivisible: the readers are accessors over globals the `crt0.S` vector writes. Taking this means the kernel owns the trap vector, including what handles a fault before HolyC is up |
| 4 | `RVTaskSwitch`, `Yield`, `TaskEndNow`, `RVYieldInit`, `RVPreemptReal`, and tier 2 | |
| 5 | `RVUartIrqInit`/`Off` (independent of tier 3), `RVUartGetBuffered` (tier-3 coupled), `RVVirtioPciIsrReg`, `RVCrashMon`/`Init` | where the divergent board description actually bites |

**Tier 2 was tried, gated 11/11, shipped, and reverted** (`34462dc3` → `0d483f00`). Moving
`RVJiffies`/`RVJiffiesInit` into HolyC broke `kernel-ctask-sleep-smoke`, because
`bootstrap/holy_rt.h:1506` is `if (holy_jiffy_div && wake > HolyRVJiffies())` — **the C scheduler
reads the global the Init sets**. Move the setter and it stays 0 forever; every sleeping task
becomes runnable.

Three rules fall out of that, and they apply to every row above:

1. **Grep `bootstrap/holy_rt.h` for the globals a row WRITES**, not just for its callers. The
   trailer shows what the image does not provide; it cannot show who else consumes what a row sets.
2. **A property test of the moved function cannot see what the move orphaned.** The jiffies test
   asserted the clock reads 0 uninitialised, is non-zero after init, moves, and never goes
   backwards — all still true after the breaking change. Only the full suite caught it.
3. A targeted gate chosen for "what the change drives" is not a substitute for
   `make -k qemu-integration` on anything touching the seam.

### A prerequisite the seam work does not cover: `_extern SYMBOL` does not bind

`host/parser.c` skips the link symbol in `_extern _LABEL type Name(...)` instead of binding to it,
so the TempleOS idiom for making an `asm{}` routine C-callable produces an import slot rather than
an alias. **117 such declarations across 20 files.** The RV port works around it by naming asm
labels after the HolyC function (`StrCmp::`, not `_STRCMP::`), which every new ISA would have to
repeat. Asm `::` labels already become first-class `CHashFun` entries with `entry_label` set
(`parser.c:4529-4543`), so the fix is to alias rather than fall through to `MakeImportSlot`.

### Kill order (prioritized)

| # | Kill | Notes |
|---|------|-------|
| 1 | UART drain / get → HolyC MMIO | In progress / `uart.hc` (and board `Kernel/Drv/*`) |
| 2 | `ErrGo` → slot metadata + HolyC | **done** — HolyC `ErrGo` + `HC_SLOT_ERR_*`; no `RuntimeRegister` |
| 3 | Unused host slots / `HolyRtSeedOwned` | **done** — dropped unused publishes; deleted `HolyRtSeedOwned` |
| 4 | `Run` / `HcCompile` prefer `ExePutS` | When `Compiler_RV` (or arch Cmp) is linked; boot still per-seed `Run` today |
| 5 | Move RX ring / hash / srcmap ownership into HolyC | Out of C bootstrap (`HostSlotsInstall` mass) |
| 6 | Delete host compile slot | When guest Cmp owns the REPL loop |
| 7 | Retire `holy_rt` as REPL OS surface | Keep as AOT/oracle only — not TempleOS APIs |

### Non-goal

Deleting the **`host/` C compiler** (AOT front-end). That is the **bootstrap
compiler**, not the guest runtime. Multi-arch still means one host binary +
backend trait — not a second guest libc. `holy_rt` stays in that AOT/oracle
role; do not grow it into REPL OS APIs.

### Per-arch rule

New ARM / PPC / … ports inherit this kill list. P0–P3 land HolyC drivers +
guest Cmp; they do **not** grow a parallel C runtime or expand `jit.hc`.
Details for the RV baseline: [ARCHITECTURE.md](ARCHITECTURE.md),
[REPL.md](REPL.md), [COMPILER_RV.md](../templeos-riscv/COMPILER_RV.md).

---

## 3. Port order

Finish and keep green the **RV64** baseline first.

### Status 2026-11-08 (second entry): x86-64 is authorized and STARTED

The owner lifted the hold — *"it's okay to do x86 now that riscv works. we want
to support common boards and qemu."* Three consequences, written here rather
than discovered later:

**1. The gate splits; it does not vanish.** §3b argued M4c-core+M4d is "THE
GATE — nothing below can start". That is correct **for the heterogeneous JIT**
and overstated for a host AOT cross-compiler. `Em` (M4d) exists for
*reentrancy* — two live backends in one process. A host compiler that selects
one target per invocation (`--target x86-64`) needs no reentrancy. So:

| Consumer | Real prerequisite |
|----------|-------------------|
| host AOT cross-compile to x86-64 | **M4c-core** (the vtable) |
| two backends live in one process, heterogeneous guest JIT | **M4d** (`Em` context) — still blocking |

M7 therefore moves **ahead of M6**, and M4d is demoted to the JIT gate. An x86
encoder + its byte-oracle is further independent of both: it is a standalone
unit, exactly as M3's `relax.c` is.

**2. The boards criterion.** Priority is now *axis cost × board availability*,
not axis cost alone. This demotes the axis-cheap-but-boardless ISAs
(LoongArch64, MIPS, s390x, m68k — §3a Tier A/B keeps them priced, unscheduled).
It does **not** demote ARM32 or Thumb-2: RPi 2/3 in 32-bit mode, the
Allwinner/Rockchip SBCs and every STM32 are more numerous by board count than
AArch64 parts. The criterion reshuffles the tail, not M6–M11.

**3. Measured today, not assumed** (this host, 2026-11-08):

| Fact | Consequence |
|------|-------------|
| `qemu-system-x86_64` **and** `qemu-system-i386` installed (homebrew) | P0 is smokeable now; no new CI package to argue about locally |
| `clang` + `otool -s __TEXT __text` round-trips; `objdump` is LLVM 21 | the oracle uses clang + objdump. Verified: `mov rax,rbx / add rax,0x1234 / push rbp / ret` → `48 89 d8 48 05 34 12 00 00 55 c3`. **Correction:** an earlier revision of this table said `llvm-mc` was absent. It is not on `PATH` and not in the CLT, but it **is** installed at `/opt/homebrew/opt/llvm/bin/llvm-mc`. The oracle does not use it anyway — see §3e on why decoded text beats a byte diff — but the stated fact was wrong. |
| `x86_64-elf-gcc` **and** `x86_64-elf-ld` installed (homebrew) | a real ELF32 multiboot image can be linked on this host, so P0 needed no hand-written ELF writer |
| `Compiler/OpCodes.DD` = 1298 lines, **325 `OPCODE` entries**, plain text | the host encoder is **generated** from the table, never hand-written |
| `CInst` (`Kernel/KernelA.HH:1758`) is the row shape; `IEF_*` are at `:1739` | the generator's output struct and flag set already have a normative definition in-tree |
| **`OpCodes.DD` contains no SSE2** | see below — this is the one real gap |

**The SSE2 gap.** §7 said "a complete working variable-length encoder already
exists in this repo; do not invent one." That is true for **integer and x87**
and false for F64-as-SSE2. The table's only `MOVSD` is the *string move*
(`0xA5`); the float set is x87 (`FLD`, `FADD`, `FSTP`, `FLDCW`, `FLDPI`, …,
flagged `IEF_STI_LIKE`). RV64's F64 path is a soft-float bridge through
`ROLE_FSCR0/FSCR1` — register-shaped — and **does not map onto an x87
operand stack**. So x86-64 F64 is a *decision*, not a port:

- add the ~15 SSE2 scalar-double forms to the table (`movsd`/`addsd`/`subsd`/
  `mulsd`/`divsd`/`sqrtsd`/`ucomisd`/`cvtsi2sd`/`cvtsd2si`/`xorpd`/`movq`), which
  keeps `ROLE_FSCR*` meaningful and is the recommendation; **or**
- lower F64 onto x87 and accept a stack machine inside a register-role backend.

Pick it in x86 P0 and record it here. Either way it is new encoder work, so
"the encoder already exists" must not be quoted as if F64 were covered.

**Explicitly out of scope for x86 P0**, stated so neither is quietly skipped:

- **x86 `asm{}` dialect.** M5 (`AbiDesc` + `IC_RAW`) touches `host/parser.c`,
  which carries another session's uncommitted work. The host and guest
  assemblers keep speaking RISC-V; foreign mnemonics must be rejected, not
  half-accepted (§3a floor, `asm{}` dialect gate).
- **The §3c 20-row platform seam.** x86 P0 (UART hello) does not need it; x86
  **P2** (thin kernel) does, and the §3c decision is still owed *before* a
  second ISA pays that seam twice.


**This section was rewritten 2026-11-08.** The 2026-09 version ordered whole
ISAs (RV32 → AArch64 → ARM32 → PPC64 → PPC32) and listed x86 as a non-goal.
That is superseded: the 2026-10-08 interface rewrite found that the old
`holyc_target` descriptor **does not generalize** — it is RISC-V-family-only,
~90% dead (only `xlen` is read), and RV32 actually ships through
`host/rv32_lift.c`, a post-encoding word rewriter that works *only* because
rv32 and rv64 share opcodes, register file, and a 4-byte stride. Three of its
assumptions break for x86 and Thumb: fixed 4-byte stride (`rip += 4`),
byte-count peephole rewinds, and always-2-word branches.

So the order is now **milestone-driven**: shared interface work lands first and
each ISA is admitted when the axis it needs exists (§3a). ISAs are no longer a
queue — after M11 several become near-simultaneous.

| M | Shared work | Axis it unlocks | Status |
|---|-------------|-----------------|--------|
| **M0** | `make codegen-bytediff` — RV64 byte-identity gate, 891 rows | the safety lever for every later M | **DONE** `203c84b6` |
| **M1** | `emit_bytes` (append n LE bytes, `rip +=` actual) + `StreamRewind` | variable-length encoding becomes expressible | **DONE** `e5641ef5` |
| **M3** | `host/backend/relax.{h,c}` — monotone-growth branch relaxation, unit-tested via `make relax-test` | label distances for variable-length ISAs | **DONE** `e5eb3fd7`; **CONSUMED 2026-11-08** by `host/backend/x86/x86_asm.c` — the neutral interface needed no change (§3g) |
| **M4a/b** | `riscv/regs.h`; `target_backend.h` = `RegRole`/`RegFile` + the RISC-V role map | role-addressed registers | **DONE** `31aa034f`, `350123e2` |
| **M4c (1–4)** | decode predicates, load/store + AMO encoders, O1 slot-forwarding → `be_riscv.c`; portable byte-stream → `backend/emit.c` | the portable↔ISA boundary, structurally | **DONE** `9bc810c1`, `da6901b4`, `459a8bdd`, `93643e97` |
| **M4c-core** | the `TargetBackend` vtable + every codegen path dispatching through it | **the gate for a `--target` AOT cross-compiler** | **BOUNDARY LANDED 2026-11-09** — see §3h. RISC-V reached through adapters, NOT relocated; the file move is tracked as debt below |
| **M4d** | the same state (`g_xlen`, `g_wd3`, `g_pp_*`, the O1 slots) **migrated into an `Em` context** (zero global codegen state) | reentrancy → **the gate for the heterogeneous JIT only** (status 2026-11-08) | planned |
| **M4e** | the neutral walker addresses registers by `RegRole` | — | planned |
| **M5** | `AbiDesc` + `IC_RAW` (**touches `host/parser.c`** — concurrency) | per-ISA calling conventions, `asm{}` seam | planned |
| **M7** | **x86-64** — generate the encoder from `Compiler/OpCodes.DD` + port `Asm.HC`'s selection logic | **variable-length encoding** (wires M3 in for the first time) | **ENCODER + P0 GREEN 2026-11-08** (`make x86-asm-stress`, `make x86-p0-smoke`); moved ahead of M6. Still standalone — see §3f |
| **M6** | **AArch64** | flags/condition-codes instead of compare-and-branch; no hardwired-zero register | planned |
| **M8** | the **stack argument block** shared by arm32 and m68k: the caller's eval-stack slots ARE the callee's incoming arguments, and m68k's prologue stores each parameter at its own WIDTH | calls with arguments on both pair arms; arm32 11→14/20 and m68k 11→15/20 exec-oracle cases | **done** 2026-11-10 — §3w |
| **M13** | the neutral **system-op group** (`IRQ_*`, `WAIT_FOR_IRQ`, `SPIN_HINT`, `CACHE_SYNC`, `ADDRESS_SPACE_SET`) replacing the x86-mnemonic ICs, with the x86 barewords kept as source aliases; rv64 already lowers the group, so this is four arms plus the spelling | privileged operations become portable; `PUSHFD`/`POPFD` becomes an **opaque** interrupt-state token that survives a call, and `FnParksFlags` disappears | planned — §3v X-L0/X1/X3 |
| **M9** | retire `host/rv32_lift.c` — RV32 goes through the real backend | removes the word-rewriter hack | planned |
| **M10** | **Thumb-2** | mixed 2/4-byte encoding (relaxation size classes) | planned |
| **M11** | **x86-32** | pairs × variable-length together | planned |

**Where M2 went.** The original plan had M2 = "register roles" as a standalone
step. Code evidence killed it: of 424 `RV_*` uses, roughly 250 are *inside*
RISC-V encodings — field-packing a register **number** — and must stay raw in
`be_riscv.c`. Roles only matter at the walker↔backend boundary, so M2 folded
into M4 (define `RegRole`/`RegFile` while extracting the backend). There is no
missing milestone between M1 and M3.

Difficulty, measured against the interface rather than familiarity:
RV refactor < AArch64 < x86-64 < ARM32 < Thumb-2 < x86-32. x86-64 deliberately
precedes x86-32 (no pairs); ARMv7-A uses `movw`/`movt` and Thumb-2 a no-literal-pool
floor.

### What happened to PPC64 / PPC32

The 2026-09 order had them at positions 4 and 5. The 2026-10-08 rewrite lists
seven targets and **PPC is not among them** — it was dropped, not deferred, and
this doc said otherwise for a month. Under §3a PPC64 LE is a **Tier A** candidate
(fixed 4-byte, little-endian in ELFv2, condition-register branching that M6's
flags work already covers) so it is cheap to re-admit *after* M11 — but it is
not scheduled, and nothing depends on it. PPC **BE** needs M12.

Do **not** stand up a second *live* backend in one process while **M4d** is
open. That is not a style preference: the `Em`-context migration is what
removes global codegen state, and without it two backends cannot coexist — let
alone the heterogeneous JIT (§3b). A `--target`-selected AOT cross-compiler is
a different consumer and needs **M4c-core** only; see the 2026-11-08 status
block above for why the single gate was split.

---

## 3a. The admission rule: axes, not a list

"Which ISAs do we want?" is the wrong question to answer with a list, because a
list rots and says nothing about cost. Every ISA costs a **floor**, and then one
**shared milestone per axis** it introduces that no admitted ISA has.

### The floor — paid by every target, no exceptions

| Floor item | Note |
|------------|------|
| Instruction encoder | the only part people think of; usually the smallest |
| `RegFile` role map | `ROLE_ACC`/`SCR`/`ARG`/`SP`/`FP`/`LR`/`RET`/`ZERO`; absent roles are `phys == -1` |
| `AbiDesc` | arg registers, stack align, return regs, soft-`F64` bridge (M5) |
| `link_*.ld` + one frozen harness map | §6: the `0x80000000` virt map is RV-shaped |
| Trap frame + boot entry | §6: `mtvec`/`mret` ≠ EL1 ≠ ARM modes ≠ PPC vectors |
| **The 20-row platform seam** | see §3c — the real per-ISA multiplier |
| `asm{}` dialect gate | host and guest assemblers speak RISC-V today; reject foreign mnemonics early |
| Arch-named artifacts | never `Load` a foreign-ISA blob |
| P0–P4 (§4) | UART hello → host subset → thin kernel → guest Cmp → optional Adam |

### The axes

| Axis | What it changes in the backend | Covered by | Milestone |
|------|-------------------------------|-----------|-----------|
| fixed 4-byte, little-endian, flat register file | the baseline | RV64 | — |
| no hardwired-zero register | `RegFile.phys[ROLE_ZERO] == -1` | AArch64, x86, ARM | **modelled** (M4b) |
| flags / condition codes instead of compare-and-branch | branch lowering, compare materialisation | AArch64 | M6 |
| variable-length encoding | `emit_bytes` + the relaxation table | x86-64 | M7 (wires M3) |
| register pairs for `I64` | one shared expander, not per-ISA | ARM32 | M8 |
| mixed 2/4-byte encoding | relaxation **size classes** | Thumb-2 | M10 |
| **big-endian** | byte order in the stream **and** struct/field layout | m68k (probe, §3n) | **M12 — initialised DATA built 2026-11-30** (below the §3n guard); the code stream is each backend's |
| **split register classes** | `RegFile` stores a number per role and no class, so it cannot say which file the register is in — and the class picks the OPCODE | m68k (probe, §3n) | **M15 — unbuilt, found 2026-11-10** |
| **no argument registers at all** | every argument goes on the stack | m68k (probe, §3n) | within the call lowering |
| **branch delay slots** | relaxation must fill or `nop` the successor | **nothing** | **M13 — unbuilt** |
| **constants only via a literal pool** | `RelaxFrag` must gain a fragment kind the engine PLACES within reach, not merely sizes | **nothing** (SuperH) | **M16 — unbuilt, found 2026-11-10 (§3aa)** |
| **the return address is not in the frame** | a call that saves context to a memory list (TriCore CSAs) has no link register and no pushed return address | **nothing** | unpriced — admit with a reason (§3aa) |
| **separate code and data address spaces** | `IC_STR_CONST` is a data address, and the self-hosting JIT writes code to a heap and jumps to it | — | **non-goal** — AVR; this, not the word size, is what rules it out (§3aa) |
| **register windows** | prologue/epilogue and the whole ABI | **nothing** | **M14 — unbuilt** |
| sub-32-bit word size | every `I64` operation becomes a libcall | — | **non-goal** |
| not a register machine | there is no `RegFile` to map | — | **non-goal** (§3d) |

§6 already lists endianness as a pitfall. Worth stating plainly: **not one of
the seven planned targets is big-endian**, so M12 is entirely unbuilt and every
BE ISA is gated behind it.

**Updated 2026-11-10 (§3n).** m68k is now *registered* — not ported — precisely to test that
claim, and it held: the trailer's words needed the target's byte order (fixed), the linker
needed to say it reads that directory little-endian only (it does now), and the globals data
section is still laid out in host order, so a unit with a non-zero multi-byte global is refused
by name. The probe also added the "split register classes" row above, which this table did not
have.

### Candidate ISAs by axes added

Axis assignments below are from the ISA manuals and are **to be confirmed in
that ISA's P0**, in keeping with this doc's habit of separating measured from
assumed.

**Second criterion, added 2026-11-08: a common board.** Axis cost alone ranks
LoongArch64 first among new targets, and nobody here owns one. Tiers below still
price each ISA correctly — read them as *cost*, not as a queue. Scheduling takes
cost **and** whether a board exists that someone runs: that is why the scheduled
set is x86-64, AArch64, ARM32 and Thumb-2 (PCs, RPi, SBCs, STM32) while Tier A/B
stay priced-but-unscheduled.

**Tier A — adds no new axis. Floor cost only, after M11.**

| ISA | Why it is cheap |
|-----|-----------------|
| **LoongArch64** | fixed 4-byte, LE, `$r0` hardwired zero, compare-and-branch, no delay slots — structurally the closest thing to RV64 outside RISC-V. The cheapest new 64-bit target. |
| **PPC64 LE** | fixed 4-byte, LE under ELFv2; condition-register branching is M6's axis |
| **ARM64 BE** | same backend as M6 plus M12 only |

**Tier B — one new axis.**

| ISA | Axis | Gate |
|-----|------|------|
| **MIPS32 / MIPS64 (LE)** | branch delay slots | M13 |
| **s390x** | big-endian (variable-length already from M7) | M12 |
| **m68k** | big-endian **and** split data/address register files (variable-length already from M7) | M12 + M15 |
| **PPC32 / PPC64 BE, MIPS BE** | big-endian | M12 |
| **Xtensa** | variable-length 2/3-byte from M7/M10; windowed-register variants need M14 | M14 if windowed |

**Tier C — several axes; admit only with a reason.**

| ISA | Axes |
|-----|------|
| **SPARC / SPARC64** | big-endian **and** delay slots **and** register windows — M12 + M13 + M14. **M14 may be priced too high (§3aa):** the windows rotate only when `save`/`restore` execute, and an image we own end to end can run flat. Confirm in SPARC's P0 before paying it. |
| **RV128** | pointers wider than 64 bits, which the `I64`-centric model and the `HOFYIMP1` trailer both assume; speculative |

**Explicit non-goals, with the reason rather than a bare "no".**

| Target | Why not |
|--------|---------|
| AVR, MSP430, 8051 | 8/16-bit: every `I64` op becomes a libcall and `TypeSize` assumptions break everywhere. A different compiler, not a backend. **AVR has a second and better reason (§3aa):** code and data are separate address spaces and SRAM is not executable, so the self-hosting JIT has nowhere to run. |
| x86-16 / real mode | segmented addressing; no flat address space |
| WebAssembly, eBPF | not register machines — no `RegFile` to map, no `emit_bytes` stream in the same sense, and no bare-metal board. A *separate* track if ever wanted, not an entry in this table. |
| Alpha, ARC | no axis trouble, but no user. Alpha is LE, 64-bit, fixed 4-byte and has no delay slot; QEMU's `clipper` implements the BWX byte/word extension, so its one historical quirk is gone. Cheap on paper; admit on request. |
| ~~HPPA, SuperH, OpenRISC~~ | **moved out of this table 2026-11-10 (§3aa): all three have branch delay slots (M13), and SuperH additionally reaches a 32-bit constant only through a PC-relative literal pool the assembler must place (M16).** They were never cheap; the row said so because the table was built from a list of ISAs rather than from this tree's assumptions. |

## 3b. Why the JIT's gate is `Em`, not an encoder

The heterogeneous-JIT requirement (2026-10-08) makes the target a **runtime
value** — a `TargetBackend *` per compile, never `#ifdef ARCH` — so a JIT on
one core can emit another core's ISA. That forces M4d: the module-static
codegen state (`g_xlen`, `g_wd3`, `g_pp_*`, the O1 slots) must move into the
`Em` context, or two cores JITing for two targets stomp each other.
Reentrancy is a **precondition**, not a nicety, for *that* consumer — which is
why M4d blocks the JIT and every two-backends-live arrangement. It does not
block a one-target-per-invocation AOT compile (2026-11-08 status block, §3).

Cross-ISA execution is compile-here/run-there: `ExecuteJIT` (cast → call) is
same-ISA only. Heterogeneous means shipping code to the target core, relocating
against its symbol map (`HOFYIMP1` already resolves by name), i-cache syncing,
and IPI-ing it. The thorniest part is not codegen at all — it is mixed
ILP32/LP64 cores sharing pointer-bearing structs, which is data layout.

## 3c. The 20-row C seam is the real per-ISA multiplier

`tests/portability_seam.tsv` pins every name the linked image calls that no
HolyC unit defines. **20 rows are category `platform`** — `Yield`,
`TaskEndNow`, `RVTaskSwitch`, `RVYieldInit`, `RVPreemptReal`, `RVJiffies`,
`RVJiffiesInit`, `RVTrapInit`, the six `RVTrapRecover*`, `RVUartGetBuffered`,
`RVUartIrqInit`, `RVUartIrqOff`, `RVVirtioPciIsrReg`, `RVCrashMon`,
`RVCrashMonInit` — and they live in `bootstrap/holy_rt.h` and
`tests/exec/harness/crt0.S`, **in C**.

That collides with §2's own decision, "no new per-arch C runtime". As it
stands, **every new ISA needs its own C runtime for those 20**, which is a
multiplier on the floor and dwarfs writing an encoder. The choice — move them
into the kernel as HolyC plus per-ISA `asm{}`, once, or revisit §2 explicitly —
is worth more than three ISAs on the list, and should be made **before M6**, not
after the third backend has copied the seam twice.

`make portability-seam-check` fails in both directions, so the list cannot
drift while that work happens. (The file's other categories are not this
problem: the 7 `MISSING` rows are unimplemented HolyC — `DocDataFmt`,
`DocFormBwd`, `PopUpPickLst`, `DocInsDoc`, `RVSifiveGemRd` — and 3 are
`x86-only`.)

## 3d. What "all the ISAs" does not mean

Two things are often grouped with ISA support and are different work:

- **A second HOST** (run the compiler on Linux/macOS userspace) is
  [HOSTED_JIT.md](HOSTED_JIT.md), not an ISA. It exercises those ABIs; it does
  not fork `jit.hc`.
- **A second GUEST compiler** per ISA mirrors this same interface in HolyC
  (`Back*_<arch>.HC` + `Asm_<arch>.HC` + `<arch>Regs.HH` +
  `Compiler_<arch>.PRJ`). The host is the reference; mirror after M4–M7, never
  before.

---

## 3e. Upstream `OpCodes.DD` findings (2026-11-08)

Generating the host encoder from `Compiler/OpCodes.DD` meant reading all 923 forms and
then *running* them against an oracle. Five things came out. They are recorded here
because `host/backend/x86/x86_enc.c` and `tests/x86/cases/golden.txt` cite this section.

**Scope first, because the first write-up of finding 1 overreached.** `OpCodes.DD` +
`Asm.HC` is the **`asm{}` assembler** path. TempleOS **codegen does not use this table at
all**: `Compiler/BackLib.HC` hand-packs bytes through `ICU8`/`ICRex`. And in *this* repo
nothing executes the table either — `AsmHashLoad` was changed for the RV port and
soft-loads keywords instead of reading `OpCodes.DD`. So findings 1 and 2 are **inferred
from the table plus `Asm.HC`**, not observed running upstream; what was run is the new host
encoder, which is how they were found.

| # | Finding | Status |
|---|---------|--------|
| 1 | `IEF_REX_ONLY_R8_R15` (the `` ` `` flag) is honoured unconditionally by `Asm.HC`, both when suppressing REX and when clearing REX.W. Correct for a **register** destination (writing r32 zero-extends into r64, so `mov rax,1` may be encoded `mov eax,1`). **Wrong for memory**, where nothing zero-extends: `0xC7, 32 `` ` ``RM64 UIMM32` takes memory, so `MOV U64 [RBX],1` in an `asm{}` block assembles to a **4-byte store** into a qword. | **not reproduced** — `x86_enc.c` honours the flag only when the r/m operand is a register. Both halves pinned in `golden.txt`. |
| 2 | `JMP`'s `RM64` row lacks the `` ` `` flag that `CALL`'s has, so `JMP RAX` carries a redundant `REX.W` — 3 bytes where `CALL RAX` takes 2. Correct, just a byte larger. | **kept verbatim**, pinned in `golden.txt` |
| 3 | `XMM0..XMM7` and `MM0..MM7` are declared as register **names** while **zero** opcode forms use them. There are no SSE/SSE2 instructions in the table at all, and even the names stop at XMM7. This is the sharp form of the SSE2 gap in §3's status block. | the F64 decision stands |
| 4 | Exactly one `OPCODE` line carries a stray trailing comma with no opcode bytes (`OPCODE REP_OUTSB,`, line 921). | dropped by the generator, **count pinned** |
| 5 | Not a defect but a convention a port must know: the table **splits mnemonics by operand count** rather than overloading them — `IMUL`/`IMUL2`, `SHL`/`SHL1`, `MOVSX`/`MOVSXD`. The table's header says so for `IMUL`; the others are only visible by reading it. | `tests/x86/cases/*` use the table's spellings and map to clang's where they differ |

**One encoder lesson worth the same billing**, because it was a silent wrong encoding
rather than a refusal: **AH/CH/DH/BH become unreachable the moment a REX prefix is
present**, since ModRM field 4–7 then mean SPL/BPL/SIL/DIL. `OpCodes.DD` encodes exactly
this collision in its numbering — AH..BH are 4..7 and `RSPu8..RDIu8` are 20..23, both
reducing to 4..7 under `& 7` — and the REX byte is the only thing that separates them.
`mov ah, r8b` encoded as `41 8a e0`, which **is** `mov spl, r8b`: a different instruction,
no diagnostic. Such pairings are now refused, and `tests/x86/cases/negatives.txt` is a
third oracle leg for exactly this class, because a gate that only checks what an encoder
*accepts* cannot see a plausible wrong encoding of something it should have rejected.

**State of M7's encoder:** 325 mnemonics / 923 forms generated; the oracle runs 149
decode comparisons, 26 hand-pinned byte goldens and 10 required refusals, and **7
mutations** (REX.R→REX.B, the finding-1 bug reinstated, the AH check removed, never-disp8,
a shifted SIB scale, an off-by-one `imm8` boundary, a hand edit to the generated table) each
fail the leg that should catch them. Still **standalone**: not in `COMPILER_SOURCES`, no
`--target`, no ABI, no F64, and `mode=32` has no coverage at all.


## 3f. x86-64 P0 is green — what it proves and what it does not

`make x86-p0-smoke` boots **our own encoder's bytes** under QEMU and gets a marker back on
the serial line. The measured shape, so the next ISA's P0 does not rediscover it:

| Item | Value |
|------|-------|
| Machine | `qemu-system-x86_64 -M q35 -kernel … -nographic` — **frozen** per §7 |
| Boot protocol | **multiboot1**, ELF32, header 4-byte aligned in the first 8 KiB of the *file* |
| Load address | `0x00100000` (1 MiB) — `tests/x86/harness/link_x86_64.ld`; below it is BIOS/VGA/legacy |
| Console | **port I/O**, `out dx, al` on COM1 `0x3F8` — not a `MEM_UART` store (§6) |
| Trampoline | 32-bit entry → identity-map 1 GiB with 2 MiB pages → `CR4.PAE`, `EFER.LME`, `CR0.PG` → `lgdt` + far jump to 64-bit |
| Payload | 65 bytes for an 18-char marker, emitted by `host/backend/x86/x86_enc.c` |

**What makes it more than a toolchain check.** The 64-bit payload comes from the encoder
(`tests/x86/p0_emit.c`), not from `x86_64-elf-gcc`. The assembler builds only the multiboot
+ long-mode shim — deliberately, because that code is 32-bit and the encoder's `mode=32`
path has **no oracle coverage at all**. Five mutations confirm the smoke depends on the
right things: `put_le` writing big-endian, `imm8` emitted as two bytes, the payload writing
to the wrong port, a broken multiboot checksum, and the payload never being called — each
fails it.

**Two traps worth writing down**, both of which read as a hang rather than an error:

- A wrong multiboot **checksum** (or a header past 8 KiB) makes QEMU fall through to **PXE
  boot** with no diagnostic — the downstream symptom is only "the marker never appeared".
  The smoke now verifies magic, alignment *and* `magic+flags+checksum == 0` before booting.
- The shim is assembled `-m32`, so a 64-bit absolute such as `movq $stack_top, %rsp` needs
  `BFD_RELOC_X86_64_32S`, which `elf_i386` cannot represent. Use `movl $imm, %esp`: it
  zero-extends into `%rsp` and the stack is below 4 GiB.

**What P0 does NOT prove.** No `--target` flag, no `AbiDesc`, no F64 (§3's SSE2 gap), no
`asm{}` dialect, no relative branches at all (REL8/16/32 need M3's relaxation and have no
coverage), no 32-bit-mode coverage, and the encoder is still **not in `COMPILER_SOURCES`**.
P1 (a host subset compiling through the vtable) is what M4c-core unlocks; this is P0.

## 3g. Branches, and M3's first consumer (2026-11-08)

`host/backend/relax.c` landed at M3 (`e5eb3fd7`) and had **no consumer** — §3 even called it
"built standalone, NOT in `COMPILER_SOURCES`; first consumer is M7". That is now
`host/backend/x86/x86_asm.c`: labels, branches and the relaxation fixed point on top of the
pure `x86_encode()`.

**The neutral interface turned out to be adequate, unmodified.** Worth saying, because the
expectation was that a fixed-stride design would need widening. `RelaxArch.branch_size(kind,
class)` is per-kind, so x86's **asymmetric growth** needs no special case:

| Mnemonic | class 0 | class 1 | growth |
|----------|---------|---------|--------|
| `Jcc` | 2 (`74 rel8`) | 6 (`0F 84 rel32`) | +4 |
| `JMP` | 2 (`EB rel8`) | 5 (`E9 rel32`) | +3 |
| `CALL` | **5** (`E8 rel32`) | — | one class only |
| `LOOP`, `JRCXZ`, `JECXZ` | **2 (`rel8`)** | — | one class, and it is the SHORT one |

The classes are **derived from the generated table** (`x86_rel_classes`), not hardcoded, so
the table decides how many a mnemonic has. Two consequences fell out of that:

- `CALL` really does have no short form (`0xE8, !&CD REL32` and no `CB` row), so a model that
  assumed "every branch has a 2-byte class" would under-budget every call by 3 bytes.
- `LOOP`/`JRCXZ`/`JECXZ` are **rel8-only**. Relaxation converges with the branch still out of
  range and there is nothing to grow into, which produced a useless "no form of LOOP matches
  these operands". `x86_asm.c` now says what happened: *"LOOP cannot reach label 1: rel=-202
  needs more than 1 byte(s), and this mnemonic has no wider form in the table."* **Any
  backend reaching a label with a short-only branch has this hazard.**

**A table flag that was present and unread.** `IEF_DONT_SWITCH_MODES` (the `!` flag) means
*do not choose this form if it would need an operand- or address-size prefix* — Asm.HC applies
it at selection time. The generator stored it and `x86_encode` ignored it, so `jz` picked a
5-byte `66 0F 84 rel16` and `call` a 4-byte `66 E8 rel16`: 16-bit near branches, in long mode.
Now applied generally, which also removes the ad-hoc rel16 skip that would otherwise be
needed in `x86_rel_classes`.

### How branches are checked, and why not against clang

The decoded-text trick from §3e does **not** extend to branches. clang defers a forward local
branch to a **relocation** (`0f 84 00 00 00 00`), and once the two assemblers choose different
widths their layouts diverge, so neither bytes nor text line up — and it also picks
equal-length alternates for ordinary instructions (`48 89 fe` where we emit `48 8b f7`).

So the block leg verifies the property that actually matters, against our own stream: every
branch must **decode to the address its label landed at**, must occupy exactly the byte count
relaxation budgeted, and — if it grew — the narrower class must genuinely not have reached
(a minimality check, so "always use rel32" cannot pass). Three blocks additionally pin exact
bytes by hand. 16 blocks, including:

- the rel8 boundary from both sides (forward pad 127/128, backward pad 126/127);
- **a cascade sentinel** that must take **exactly 3 passes**: a backward `JMP` grows in pass 1,
  which pushes a forward `JZ` out of rel8 range so it grows in pass 2, settling in pass 3. A
  loop that assigned offsets once would leave the `JZ` short and corrupt every later offset.

Six mutations fail it: dropping the end-of-instruction convention from `reaches`, stopping
`relax_run` after one pass, sorting the size classes widest-first, pinning `max_class` to 0,
an off-by-one displacement, and removing the `!`-flag rule.

**The minimality check is unexercised, and provably cannot fire.** Stated here rather than
counted as coverage. Two properties shadow it: `x86_encode` always picks the smallest matching
form, so a branch budgeted wider than it needs trips the size-agreement check first — that is
what caught the "never reach at class 0" mutation — and under **monotone growth layouts never
shrink**, so distances are non-decreasing and a branch that once needed the wide class keeps
needing it. Minimality therefore holds *by construction*. The check stays as a tripwire for the
day either property changes (a backend that honours a budgeted width, or a non-monotone
relaxation engine).

**`x86_asm.c` is not reentrant.** `RelaxArch`'s callbacks take no context pointer, so the
instance in flight is reachable through a file-static for the duration of `relax_run`. It is
set and cleared inside one call and never outlives it, but two threads relaxing at once would
collide — and relying on it once already cost a silently-dead diagnostic (the `LOOP` message
called `rx_reaches` after the static was cleared, took the null guard, and never fired). This
is a **second** instance of exactly the global codegen state M4d's `Em` context exists to
remove; when M4d lands, `RelaxArch` should grow a `void *`.

**One bug this found in itself**, worth recording because no static reading would have: the
branch-kind cache held the caller's `const char *mn`, which pointed into a reused stack
buffer — so a `JMP` matched the slot a `JZ` had registered and took its size classes
`{2,6}` instead of `{2,5}`. The only thing that caught it was `x86_asm_finish`'s check that
the encoded size equals what the class budgeted.

### P0 now runs a loop — and what that does NOT cover

`make x86-p0-smoke`'s payload is a real string loop (forward `JZ`, backward `JMP`), **21
bytes** rather than the 65 of the unrolled version, so branch emission is exercised on the
board. Being precise about the limit: the payload is small enough that **both branches fit
rel8 either way**, so P0 does *not* cover relaxation class selection. Mutating the
displacement breaks P0; mutating the reach model does not. The block leg is the coverage for
that, and P0 should not be cited as if it tested relaxation.

**Still missing for a usable target:** no RIP-relative addressing (which is why the payload
takes its string pointer in RDI rather than reaching its own data), no `--target`, no
`AbiDesc`, no F64, and `mode=32` still has no coverage.

### 3h. M4c-core: the vtable boundary (2026-11-09)

`--target x86-64` now reaches a real x86-64 backend. It lowers no IC yet; it
refuses each one by name. That is the milestone: the seam carries a non-RISC-V
target end to end, and the compiler cannot yet emit a single wrong x86 byte.

**The interface is coarse on purpose.** `host/backend/target.h` is a descriptor —
widths, ABI facts, and two RISC-V `funct3` fields. It was designed as "mostly DATA
+ a few op hooks, NOT a 93-entry vtable", and for the RISC-V family that was right.
It does not reach a second ISA: x86-64 shares no encoding, no register numbers, and
not even the notion of a hardwired-zero register. `ld_funct3` is simply un-fillable
for x86, and that un-fillability is the evidence that what a second ISA needs is not
more data fields but its own **lowering**. So `TargetBackend` has one entry point per
IC, not one per machine operation: a finer interface would have to presuppose an
instruction repertoire, which is the same mistake one level down.

**Five hooks, found by reading rather than guessing.** `CompileAOT`'s two emit loops
are almost entirely neutral — string-literal layout, the global data section, the
import directory trailer, the convergence check. Exactly five things in that driver
were RISC-V: a per-compile reset, a per-pass reset, the frameless-expression
prologue, the out-of-line helpers, and `EmitOneIC`. Everything after the final emit
pass was checked to be neutral, not assumed.

The per-compile and per-pass resets are **separate hooks** and must stay separate:
the peephole window and the O1 slot cache are per-pass, and folding them into the
per-compile hook lets a window carry across passes, which makes the sizing loop and
the emit loop disagree about sizes.

**One dispatch point covers all three compile paths.** `EmitOneIC` had exactly two
call sites, both inside `CompileAOT`; `CompileExpression` and `CompileJIT` funnel into
`CompileAOT` on every path. So AOT, expression and JIT compilation cannot diverge by
construction — there is no second walker to keep in step.

**RV64 is reached by adapters, not relocated.** Every `rv_backend` hook calls the
RISC-V code already in `host/compiler.c`, unchanged and in place. No lowering moved,
so rv64's bytes cannot change — and `make codegen-bytediff` proves it: **981 outputs
byte-identical** across the optimizer-env matrix. The doc previously specified
M4c-core as a mechanical relocation of ~1,500 lines into `be_riscv.c`; that was
re-scoped, because the **boundary** is what a second ISA needs and the file move
carries no capability. The move remains debt, not a milestone.

Doing it this way also required the gate to work. It did not: `codegen-bytediff` had
been **red in-tree since 2026-10-09** — its golden was recorded from the pre-fix
compiler and committed in the same commit as the codegen fix that moved those bytes —
and it sat in no aggregate target, invisible to `check_unwired_gates.sh` because its
name ended one suffix outside that script's candidate regex. A gate that guards a
refactor has to be run *before* the refactor. It and `relax-test` are now in `make ci`.

**What this does NOT prove.**

- **No x86 IC lowering exists.** The refusal fires on the first IC (`IC_LABEL` for a
  trivial unit). ~131 IC codes are defined; ~18 are F64 and several more are
  x86-flavoured system ops, so roughly **60** are needed for a boot+UART REPL.
- **The encoder is not linked into the compiler.** `be_x86.c` is in
  `COMPILER_SOURCES`; `x86_enc.c`/`x86_asm.c` deliberately are not, until the first
  IC is lowered. They are gated standalone by `x86-asm-stress` and on QEMU by
  `x86-p0-smoke`.
- **One backend per invocation.** The hooks still reach `host/compiler.c` module
  statics, which is enough for `--target` AOT and not enough for two live backends
  (M4d).
- **rv32 is not in the byte-diff matrix.** `begin_compile` carries the rv32 lift
  state, so `make rv32-uart-smoke` is the check that covers it; it passes.

**Open: how HolyC source reaches a port-I/O instruction.** x86's console is `out dx,
al`, not a `MEM_UART` store, so unlike RISC-V it cannot be written as
`*(U8*)ADDR = c`. Upstream TempleOS declares `public _intern IC_OUT_U8 U0 OutU8(I64
port, I64 val);` in `Kernel/KernelB.HH` — the name→IC mapping lives in the HolyC
declaration. **This host compiler does not implement that mapping**: the `_intern`
handler skips the symbol into `pending_link_symbol`, and the real IC mapping for
`CLI`/`HLT`/`PUSHFD` is a hardcoded `strcmp` chain over bare all-caps statements in
`host/parser.c`. Extending either requires `parser.c`, which is M5.

`emit_helpers` is **not** the answer, which was checked rather than assumed: it plants
bytes reached by a compiler-emitted call to a recorded blob offset (`g_rv32_divmod`
via `Rv32LiftEnv`), with no connection to a HolyC-source name. A declared-but-undefined
`OutU8` would instead compile clean and `call` through an import slot left at 0.

Two parser-free candidates remain, to be decided when the first ICs are lowered:
(a) intrinsify by callee name at `IC_CALL` inside x86's `emit_one_ic`, which sees the
callee's hash entry; (b) the `_extern SYMBOL` alias path, if the backend can define
the label. **SETTLED 2026-11-15 in §3ay, and NEITHER candidate as written:** the call
sites rule out making the name itself the instruction, because 326 of them pass an
MMIO address through it and `in`/`out` take a 16-bit port. The threshold stays in
HolyC source and only its low branch becomes an intrinsic.

### 3i. x86-64 executes: the IC core and a cross-ISA exec oracle (2026-11-09)

HolyC compiled with `--target x86-64` now RUNS on QEMU and computes the same answers as
rv64. The deliverable is not the instruction selection, it is the oracle that holds it down.

**The subset was chosen by measurement.** `HOLYC_IC_SURVEY=1` (then `HOLYC_X86_SURVEY`, before
it was hoisted into the neutral driver — §3m) makes the compiler record every
distinct IC a unit needs and report the set instead of stopping at the first missing one — the
difference between "what is the first gap" and "how much is there". Across the 113-unit exec
corpus: **90 distinct ICs**, of which 13 appear in ~110 units and the tail is long and mostly
F64. Those 13 and their neighbours are what is implemented.

**The frame is the interesting part.** RISC-V keeps the return address in a register, x86's
`CALL` pushes it — so the layout cannot be copied, only its *offsets* preserved, because the
parser has already committed to frame-relative offsets for every local. The arrangement that
preserves them:

| | |
|---|---|
| `sub rsp, f` / `mov [rsp+8], rbp` / `lea rbp, [rsp+f]` | `f = 16 + rp*8 + l`, as `EmitIC_ENTER` computes it |
| `[FP-f+0]` | would hold `ra` on RISC-V; **deliberately unused** on x86, because the CALL already pushed the return address at `[FP]` |
| `[FP-f+8]` | saved caller `rbp` |
| `[FP-f+16+i*8]` | spilled argument `i` |
| `[FP-l .. FP)` | locals — which is why `IC_LEA` offsets are negative |

`FP` ends up equal to `RSP` at entry, the same relationship RISC-V's `s0` has. Verified by
disassembly on a two-argument function: `f = 40`, args at `rbp-24`/`rbp-16`, local at `rbp-8`.

**Decisions worth not re-deriving.** ACC=RAX, SCR0/1=R10/R11, args RDI/RSI/RDX/RCX/R8/R9 in
**SysV order** — chosen over inventing an order because self-hosting needs HolyC code to call
and be called by C. RDX/RCX are argument registers *and* division needs RDX, so scratch avoids
both. RISC-V passes 8 arguments in registers and SysV passes 6, so **7+ arguments are refused**
rather than silently truncated. Branches are **always rel32**: the compiler's own
size-convergence loop re-emits until byte sizes stop moving, and a branch whose width depends
on a distance that loop is still changing is how it fails to settle (`relax.c` serves the
`asm{}` path, which has no outer loop). Globals and string literals use **RIP-relative `lea`**,
the direct counterpart of RISC-V's `auipc+addi`, so blobs stay position-independent. Register
promotion is excluded for x86 at the IC level (`host/compiler.c`), because promotion is decided
before any backend is consulted and its map is RISC-V `s1-s8` by construction.

**The oracle is a cross-ISA differential, not a second expectations file.** `make
x86-exec-oracle` compiles each case twice, runs it under `qemu-system-riscv64` and
`qemu-system-x86_64` with their own bare-metal harnesses, and requires the two `ORACLE <hex>`
lines to be identical. rv64 is the trusted side, so no expected value is written by hand — a
hand-written constant that happens to match a wrong result is invisible, whereas the only way
to pass here is to agree with a backend that is already gated. **What it cannot catch:** a
defect in the shared parser/IC/optimizer produces the same wrong answer on both sides and
agrees, so this gate is scoped to the backend; and agreement covers only what is PRINTED, so a
case must make its result depend on the behaviour under test.

**Four negative controls, and the two that did NOT fire are the point.**

| mutation | first result |
|---|---|
| 8-bit store widened to 64-bit | caught — `p[5]`/`p[11]` zeroed |
| `SUB` operands swapped | caught |
| `IC_BR_LESS` `jl` → `jle` | **PASSED** |
| `IC_SHR` arithmetic → logical | **PASSED** |

Both survivors were test gaps, not backend correctness. All six `IC_BR_*` forms were already
generated, which was not enough: every `<` was decided by operands that were never EQUAL, the
only place `jl` and `jle` differ. And nothing shifted a NEGATIVE value right, the only place
`sar` and `shr` differ. `x_cmp.hc` now exercises each operator below, **at**, and above the
boundary including negative operands; `x_shift.hc` shifts negative values right.

Two harness defects are recorded because both read as "the compiler under test is broken":
the reporter was first written in C, which cannot work — the image is ELF32 (multiboot1), so C
must be compiled `-m32` and emits genuinely 32-bit instructions, while it runs *after* the
long-mode jump; assembly can say `.code64` inside an ELF32 object and C cannot. And the ORACLE
line arrives mid-line after SeaBIOS's "Booting from ROM..", so a start-anchored match found
nothing, which is indistinguishable from a guest crash. The gate also now **always rebuilds the
compiler**: `[ -x $HOLYC ] || make` silently tests a stale binary, which during these very
controls made a restored tree look like it was failing on clean code.

**Still refused, by name:** F64 (~18 ICs), `IC_RAW_RV` (RISC-V `asm{}`, structurally not
shareable), try/throw, `IC_LOCK_*`, `IC_REGS_SNAP` (all three since resolved — §3am, §3an),
`IC_BLOCK_COPY`, division and modulo,
compound assignment, increment/decrement, indirect and import calls, and 7+ argument functions.
Port I/O remains open (§3h): these cases compute and return a value, and the HARNESS owns the
console — the same division of labour as the RISC-V side.

### 3j. Calls: one register coincidence, four bugs (2026-11-09)

The 3i suite had a hole big enough to drive through: every case was a single `main()` that
called nothing, so **the entire call path was ungated** while the gate reported 6/6. Writing
`x_call.hc` (0/1/2/6 arguments, asymmetric argument order, nesting, recursion, a call result
feeding an expression) found four defects, and all four come from ONE fact:

> On RISC-V **`a0` is simultaneously ACC, ARG0 and RET0.** The reference backend therefore
> cannot distinguish those three roles, and any line that reads as "the value is already in
> the right place" is ambiguous. On x86-64 ACC=RAX, ARG0=RDI, RET0=RAX — ARG0 splits off, and
> every place the reference relied on the coincidence becomes a bug.

| # | defect | how it hid |
|---|---|---|
| 1 | one-argument calls never wrote RDI | transliterated RV's `arg is already in a0 — drop slot only`. True there; on x86 the callee spilled whatever RDI held |
| 2 | `IC_CALL` never pushed its result on the eval stack | RV's `EmitCallArgsAndInvoke` ends with an unconditional push. `return f(x)` was still RIGHT — `IC_RETURN_VAL` pops nothing at depth 0 and RAX already holds the result. It surfaced only as `f(a) + g(b)` reaching `IC_ADD` at **depth 0** |
| 3 | the declared-return-type conversion was missing | reproduced on a second ISA the exact bug RV's own comment records: an `I32` status returns zero-extended, so `f() < 0` is false for a negative code. Unreachable because every function in the suite returned `I64` |
| 4 | `IC_RETURN_VAL` did not reset the depth | RV sets `*psd = 0` and does not move `sp` (the epilogue restores it). `Fib` survived only because the next `IC_LABEL` carried a recorded depth |

Defect 2 is the one to remember: **ACC and RET0 still coincide on x86**, so "a value-producing
IC forgot to publish" remains masked in `return f(x)` on *both* backends. The only shapes that
can see it are ones where a second value must survive the first — which is now what
`x_call.hc` and `x_str.hc` are for. A third backend should assume this class is present.

**Finding the stream was the blocker, so there is now a dump.** `HOLYC_IC_TRACE=1` prints the
IC stream with the static eval-stack depth, at the target-neutral dispatch point so **both**
backends can be traced and diffed. There was no IC dump anywhere in the host, and a refusal
can say "IC_ADD at depth 0" but never which earlier IC failed to publish.

**It traces BOTH passes, and that is the whole point.** A backend refusal aborts in the
SIZE-CONVERGENCE pass, so the first version of this dump — wired only at the final pass — was
silent for precisely the case it was built to explain: 53 lines for rv64, **0 for x86-64**,
which says only "x86 stopped earlier". Each line is now tagged `[ic/size]` or `[ic/emit]`. The
fix was verified by re-inducing the bug and checking the dump reaches the refused IC; a
debugging tool that is blind in the failing case is the same defect as a gate that cannot fail.

Reading the RV emitter instead of tracing it led
straight to a wrong conclusion — that `if ((*psd) >= 2) { … }` with no `else` meant rv64
miscompiled `f(a)+g(b)`. Executing it on rv64 returned 6, 55 and 6, all correct: the depth
never reaches 0 there because the call pushes. **Four gate runs' worth of reading replaced by
one execution.**

**A mutation can apply to the WRONG SITE and look applied.** Control B ("delete the call-result
push") was written as a text replacement, matched the *first* `PushVal(..., X_ACC)` in the
file — `IC_STR_CONST`'s — and the suite stayed green. `git diff --numstat` showed a change, as
it always does. Two lessons: anchor a mutation on text unique to the site, and the accident was
informative anyway, because a green suite with `IC_STR_CONST`'s push deleted proved **no case
used a string literal at all**. `x_str.hc` closed that; its first version ALSO passed with the
push deleted, because storing a literal into a local only ever needs the address in ACC. Only
two literals live at once (`Two("ab","cd")`, whose arguments load from slots) can tell the
push apart from its absence. Three assertion shapes, two of which asserted nothing.

Controls now on record: one-argument RDI load removed → `x_call` crashes; call-result push
removed → refused at `IC_ADD`; `IC_STR_CONST` push removed → `x_str` loses exactly bit 0x80;
return conversion removed → `x_narrow` returns `0x1c0` instead of `0x3ff`, losing precisely the
six truncation assertions and the `status < 0` one, keeping the three positive-value ones.

`make x86-exec-oracle CASE=<name>` runs one case; a control costs two emulator boots instead
of eighteen, which is the difference between controls that get run and controls that do not.

**The gate now checks that the compiler it runs is the compiler on disk.** `make` treats a
prerequisite as up to date when its mtime *equals* the target's, and mtimes are one-second
granular — so writing a source and building it inside the same second silently keeps the old
object. That happened during these very controls: a mutation was restored, the file verified,
`make` re-run clean, and the **mutated compiler was still there**, failing two cases in a way
that read as "the rewritten test is wrong". `ls -lT` showing the binary and `be_x86.c` in the
same second is what ended it. `tests/scripts/assert_compiler_fresh.sh` now asserts the binary
is strictly newer than every `host/**/*.{c,h,inc}` and touches + rebuilds otherwise, and
**both** compiler-subject gates call it — `x86-exec-oracle` and `codegen-bytediff`. The second
matters more: a stale binary there would compare the OLD bytes against the golden and **pass**,
in the one gate the whole portable-backend refactor leans on. The existing "always rebuild,
never `[ -x ] || make`" rule does not help, because make itself believes it is finished.

### 3k. The integer surface: division, compound assignment, ++/-- (2026-11-09)

**The refusal list is not the measurement.** §3j's next step was read off the switch statement,
which says what is missing but not what is NEEDED. `HOLYC_IC_SURVEY=1` on the unit `make
hc-repl` actually builds (`tests/exec/cases/kernel_repl_exepubs_demo.hc`) reports the demand
instead: **104 distinct ICs**. This milestone takes the integer ARITHMETIC part of that list —
division and remainder signed and unsigned, the four unsigned comparisons, all ten compound
assignments, and the four forms of `++`/`--` — which brings the backend from 46 to **67 of
those 104**. The **37** that remain are grouped at the end of this section by what each group
costs, and four of them are still integer ICs (`IC_FN_ADDR`, `IC_CHAIN_CMP`, `IC_PC`,
`IC_BLOCK_COPY`), so this is not "the integer set is done".

**x86 division names one of its three operands.** `idiv`/`div` take the dividend in RDX:RAX
implicitly, leave the quotient in RAX and the remainder in RDX. That is why RDX is NOT a
scratch register in this backend even though RISC-V's `t0`/`t1`/`t2` are interchangeable:
SCR0/SCR1 are R10/R11 so that a divide cannot destroy the divisor it was handed. Three
independent mistakes are possible and each is invisible to the obvious test:

| mistake | when it still gives the right answer |
|---|---|
| no `cqo` before `idiv` | whenever RDX happens to hold the correct sign extension — e.g. any non-negative dividend after a zeroed RDX |
| `div` where `idiv` belongs, or the reverse | every operand whose top bit is clear |
| the remainder left in RDX, never moved to ACC | every `%` whose quotient and remainder coincide |

**x86 and RISC-V genuinely DISAGREE at two inputs, and this follows the hardware.** RISC-V
defines `x/0` as `-1` with remainder `x`, and `INT64_MIN / -1` as `INT64_MIN`, neither
trapping; x86 raises `#DE` for both. TempleOS was an x86 operating system whose division
compiled to this instruction, so matching the hardware is matching the original — and
emitting RISC-V's answers would mean a guard branch on every divide. **The consequence is a
limit of the oracle, not a detail:** those two inputs cannot appear in a case, because the x86
side would fault, print no `ORACLE` line, and be reported as a disagreement rather than as the
divergence it is. A reader who adds `1/0` to a case and concludes the backend is broken has
found this paragraph instead.

**Signedness lives in the OPERATION, not in the operand.** Every eval-stack slot is a raw
64-bit word and nothing about it says how to read the top bit. x86 spells the distinction in
the condition code (`setb`/`seta` vs `setl`/`setg`) and RISC-V in the instruction (`sltu` vs
`slt`) — and the two families AGREE for every value whose top bit is clear. So the only values
that can tell them apart are the ones `x_unsign.hc` uses: at least one operand ≥ 2^63.

**Compound assignment is a read-modify-write, which is three chances to be wrong**: the
operand order (invisible for `+=`, fatal for `-=`, `/=`, `>>=`), the WIDTH, and where the
shift count goes. The width is the one with history: the RISC-V version was width-blind at
first and a `+=` on a narrow struct field became a 64-bit read-modify-write over the
NEIGHBOURING field (`CompoundStoreType` in `host/parser.c`). `x_compound.hc` is built around
that shape — a `U32` next to an `I64` holding `0x1122334455667788`, a value no partial write
survives. And x86 takes a shift count only in CL, so `<<=` by a variable has to move it there.

**`++`/`--` differ only in which value the expression YIELDS**, so `x++;` as a statement cannot
tell pre from post — every check in `x_incdec.hc` uses the value. Two more things ride along:
the target's width (`member++` on a `U32` beside an `I64` must be a 32-bit RMW, which is what
`EmitIncDec`'s comment records about `CDoc`'s `cur_bin_num`), and the POINTER STEP, which the
IC carries as its data: 8 for an `I64*`, a whole class for a class pointer, 1 only for a
scalar.

#### The differential is blind to the frontend, and a case proved it by being WRONG

`x_compound.hc` asserted that `got = (a += 5)` yields 25. The oracle reported rv64 and x86-64
**agreeing** on a value with that bit clear — and agreement is the pass condition, so the gate
was green and the fault was in the case's own expectation. The IC trace showed why: the pushed
`IC_LEA` is the OUTER destination's address, `IC_ADD_EQU` consumes it, and the outer
`IC_ASSIGN` writes the result to the INNER slot. Measured: `c=20, d=99; d = (c += 5);` leaves
**both at 104**. The two lvalues swap.

That is now HolyC limit **#33** (`docs/HOLYC_STRUCT_LIMITS.md`), with the shapes that still
work (`b = (a = 7)`, `d = c++`, a compound assignment anywhere inside a larger expression) and
its two in-tree call sites — `Kernel/Mem/MemPhysical.HC:115` and
`Demo/WebLogDemo/WebLogRep.HC:92`, both stock TempleOS spellings. It is in `host/parser.c`,
shared by both targets, so this gate can never see it: **what a cross-ISA differential cannot
catch is not a theoretical caveat, it is the thing that happened.** The §3i header already said
so; this is the first instance.

#### Controls, and the one that did not fire

Twelve new mutations plus a re-run of 3j's, each run with `make x86-exec-oracle CASE=<name>`
and each with a predicted signature:

| mutation | signature |
|---|---|
| `cqo` removed before `idiv` | `x_div` disagrees |
| signed divide uses `div` | `x_div` disagrees |
| remainder left in RDX, never moved to ACC | `x_div` disagrees |
| unsigned divide uses `idiv`, high half still zeroed | `x_div` **faults** — no ORACLE line |
| unsigned divide inherits RDX instead of zeroing it | `x_div` **faults** |
| unsigned comparisons use the signed condition codes | `x_unsign` disagrees |
| compound assignment ignores the destination width | `x_compound` disagrees |
| compound `-=` with the operands reversed | `x_compound` disagrees |
| compound `>>=` as the logical shift | `x_compound` disagrees |
| `++`/`--` pre and post swapped | `x_incdec` disagrees |
| `++`/`--` ignores the target width | `x_incdec` disagrees |
| `++`/`--` steps by 1, ignoring the pointee size | `x_incdec` disagrees |
| `IC_CALL`'s result push deleted (3j's control, re-run) | `x_call` refused at `IC_ADD` |

**The fourth row is there because it did not fire the first time, and that was the useful
result.** `x_div` originally divided `0x8000000000000003` by 3 and the control swapping `div`
for `idiv` passed. The reason is arithmetic, not an oversight in the mutation: with the high
half zeroed, `idiv` of a non-negative 128-bit dividend computes exactly what `div` computes.
The two instructions differ ONLY when the quotient has no signed 64-bit representation, and
there `idiv` raises `#DE` rather than returning a wrong number. So the discriminating input is
a quotient ≥ 2^63 — `0x8000000000000005 / 1` — and the control's signature is the x86 side
FAULTING. The case now carries that value and the explanation, because "the top bit is set so
signed and unsigned must disagree" is the obvious reasoning and it is wrong here.

That is the second time in two milestones that a control which did not fire was worth more
than one which did (3j's misplaced mutation was the first), and the same shape both times: the
assertion could not distinguish the two behaviours. A control that fires confirms a gate; a
control that does not fire teaches you what your case actually measures.

#### What the REPL image still needs, measured

The survey now counts OCCURRENCES, not just distinct codes, because "IC_RAW_RV appears" and
"IC_RAW_RV appears 984 times" are different facts and only the second one orders the work.
`kernel_repl_exepubs_demo.hc` is **525,036 ICs over 104 distinct codes**; this backend handles
**67 of those 104**, and the 37 that remain group like this:

| group | ICs | occurrences | what it costs |
|---|---|---|---|
| `asm{}` blocks — `IC_RAW_RV` | 1 | **984** | the structural wall: these carry NATIVE RISC-V instruction words. There is no x86 lowering of a RISC-V opcode; the kernel's `asm{}` bodies need per-ISA variants, and the mapping lives in `host/parser.c` (M5), which another session holds dirty |
| F64 — `IC_IMM_F64`, `IC_TO_F64`/`IC_TO_I64`, the 14 `IC_F*` ops, 4 `IC_F*_EQU` | 19 | 1,523 | SSE2 (`movq`/`addsd`/`cvtsi2sd`/`cmpsd`) plus a second register file in the register-role table. Mechanical, but it is a new encoder family |
| system/privileged — `IC_CLI`, `IC_PUSHFD`, `IC_POPFD`, `IC_PAUSE`, `IC_HLT`, `IC_INT`, `IC_LOCK_ENTER`/`LEAVE`, ~~`IC_REGS_SNAP`~~ | 8 | 230 | all eight are DONE on all five arms (§3al, §3am). `IC_REGS_SNAP` is **gone**, not done: it lowered to zero bytes on the reference arm and was removed (§3an). A real per-arm register snapshot still needs a trap frame this backend does not have |
| indirect and import calls — `IC_CALL_INDIRECT`, `IC_CALL_INDIRECT2` | 2 | 306 | the REPL's own call shape. `CALL_INDIRECT` is `call r/m64` (`FF /2`) and is testable today; `CALL_INDIRECT2` resolves through an import slot, and the x86 exec harness has **no import resolver at all** — the rv64 side calls `holy_resolve_imports` from `oracle_out.c` before entering the blob, and the x86 harness is pure assembly that just calls it. So imports are a HARNESS project, not a backend one |
| `IC_FN_ADDR`, `IC_CHAIN_CMP`, `IC_PC` | 3 | 682 | cheap and needs no new design: a label address via `lea rip`, HolyC's chained comparison, and `$$` |

So the honest ordering for the REPL is: `IC_FN_ADDR` + `IC_CALL_INDIRECT` + the
frameless-expression prologue (which is what `X86EmitExprPrologue` still refuses), then F64,
then the 984 `asm{}` words — and that last group is not a lowering job at all.

*(The counts above are as of this milestone. 3l lands `IC_FN_ADDR`, `IC_CALL_INDIRECT`,
`IC_CHAIN_CMP` and `IC_PC`, taking 67 to 71 and leaving 33 — so the last row of the table is
gone and the import row is down to `IC_CALL_INDIRECT2` alone.)*

### 3l. Function pointers, chained comparison, and a prologue with no caller (2026-11-09)

`IC_FN_ADDR` (491 occurrences in the REPL unit), `IC_CALL_INDIRECT` (149), `IC_CHAIN_CMP` (190)
and `IC_PC` now lower: **71 of the REPL image's 104 ICs**, 33 left over 3,111 occurrences.
`x_fnptr.hc` covers them with 19 assertions, all firing, and 8 controls.

**The a0 coincidence, fifth instance.** RISC-V's `IC_CALL_INDIRECT` loads the target pointer
into `t1`, then for a one-argument call pops the argument into `a0` with the note that "the
pointer load above clobbered a0". On x86 the target, ACC and ARG0 are three different places,
so the pointer must be popped somewhere that argument setup cannot destroy: SCR0 = R10, which
is caller-saved, not an argument register and not RDX. Popping it into ACC instead is control
M below and the guest never returns. Note the mechanism, because the obvious guess is wrong:
the call does not go to the argument. `CallReg` still reads R10, which that mutation leaves
NOBODY having loaded, so the guest jumps through whatever R10 last held.

**`$$` is the one value in this suite that cannot cross ISAs.** It is an address, and the two
harnesses load their blobs at different places, so the case asserts only RELATIONS: that it is
nonzero, and that a later `$$` exceeds an earlier one. x86 has no "read the PC" instruction, so
where RISC-V says `auipc a0, 0` this is a RIP-relative `lea` whose target is the instruction's
own address — RIP is already 7 bytes past, so the displacement is -7.

**Chained comparison is HolyC, not C.** `a < b < c` means `(a<b) && (b<c)`; C reads the same
text as `((a<b) < c)`. The lowering is odd-looking for a good reason: `b` is used TWICE, so
`IC_CHAIN_CMP` pops `b` and `a`, pushes its result, pushes `b` AGAIN, and leaves `b` in ACC for
the comparison that follows — net depth change zero. **The AND is not part of it:** an ordinary
`IC_AND` follows the second comparison and combines the two results. That was read off the
rv64 stream, not assumed, which is also why `IC_CHAIN_AND` stays REFUSED: nothing in the REPL
image emits it, and an untested lowering is worse than a refusal that names itself.

The five chain expectations in the case were MEASURED on rv64 before being written, because
"what C would do" is the wrong answer here and an assertion derived from it would be wrong on
BOTH sides — which is exactly the class this differential cannot see (limit #33, 3k).

#### The frameless-expression prologue is implemented and UNEXERCISED BY CONSTRUCTION

`X86EmitExprPrologue` no longer refuses. It is `IC_ENTER` with n=0 and l=0 — the same three
instructions and the same slot assignment, so the expression path and the function path share
one frame shape. `IC_RET` is the matching epilogue, mirroring `IC_LEAVE` with f=16, and emits
nothing when `is_function` (a function's epilogue is `IC_LEAVE`; a stray `ret` after it would
be unreachable bytes).

**No gate can reach these bytes, and the reason is structural, not an oversight:**

- `CompileAOT` computes `is_function` over the **whole** IC stream — any `IC_ENTER` anywhere
  sets it. A file's own top-level statements are wrapped in a module-entry function that has
  `IC_ENTER`, measured on both `I64 Five(){…} Five()+1;` and a file with no definition at all.
  So **no `.hc` file can produce a frameless stream.**
- The only caller that would is `CompileExpression`, and **nothing in the host reaches it**:
  its call sites are all under `bootstrap/archive/` and `tests/c/`, neither of which any make
  target builds.
- The REPL's actual JIT is the **guest** compiler (the `Compiler/` HolyC tree) with its own
  backend. This hook is the host's half of that story, not the REPL's.

What gating it would take, concretely — worth writing down because it is three things, not one:

1. **An absolute-address call path.** A frameless expression only gets a prologue when it makes
   a call (`has_call`), and a call in an expression compiled separately from its callee reaches
   `IC_CALL_INDIRECT2` with a host pointer rather than a label. x86 refuses that branch today.
   It is `mov r10, imm64; mov r10, [r10]; call r10` — and it is a REAL JIT requirement, not a
   test fixture: that is how a REPL calls a function it compiled a minute ago.
2. **A driver**, because there is no CLI path: `HOLYC_ARCH=x86-64` plus `CompilerNewBuf` +
   `ParseStatement` + `CompileAOT`, writing the bytes out. `tests/c/test_compile_call_args.c`
   is the existing shape of this.
3. **A harness slot at a known address** for the callee, since the expression's call target
   would be an absolute address and the bare-metal harness has no loader.

Until those exist, the prologue's bytes are asserted by nothing. Saying "the REPL/JIT shape now
compiles" would be the overclaim this file keeps warning about.

#### Controls

| mutation | signature |
|---|---|
| M indirect-call target popped into ACC instead of SCR0 | no ORACLE line — the call goes through an R10 nobody loaded |
| N indirect call does not publish its result | `0x186f90` instead of `0x7ffff` |
| O `IC_FN_ADDR` does not push the address | no ORACLE line |
| P `IC_FN_ADDR` off by one slot (`lb->addr + 8`) | no ORACLE line |
| Q `IC_PC` uses a fixed target, so two `$$` compare equal | `0x3ffff` — exactly the `p2 > p1` bit lost |
| R chained compare does not push the middle operand back | `0x80000` — the chain results become garbage |
| S chained compare uses `<=` where `<` belongs | `0x6ffff` — exactly the `2 < 2 <= 2` bit lost |
| T `call r/m64` encoded `/3` (far call) instead of `/2` | no ORACLE line |

Q and S are the two that name a single bit, which is the signature worth predicting in advance:
a control that merely "fails" could be failing for any reason, including a broken harness.


### 3m. Every arm at once, and the one hack it found (2026-11-10)

The instruction that produced this section: *do all the different ISAs at once as a way of
ensuring that weird hacks aren't done in the name of portability.* It is a statement about
method, not about scheduling, and it is right for a reason this port can point at: a lowering
written against one ISA can be that ISA's shape without anyone noticing, and the shared code
can grow an escape hatch that looks local. One already had — see "the hack that was there"
below.

**What "all the arms" means here, and what it does not.** §3a prices ISAs by AXIS and then
schedules on a second criterion, a board someone actually runs: x86-64, AArch64, ARM32,
Thumb-2. That set plus rv32, which has been registered since M0, is what "all" means. Tier A
and B (LoongArch64, PPC64 LE, MIPS, s390x, …) stay priced-but-unscheduled; nothing about
them changed. **Thumb-2 is not a fifth descriptor**: it is a second encoding of the same
register file and ABI as ARM32, so it lands with that arm's encoder (axis M10, relaxation
size classes) rather than as another row in `holyc_targets[]`.

**What landed.**

| arm | state after this increment |
|-----|---------------------------|
| rv64 | reference. 981 byte-identical codegen outputs, 14/14 exec oracle |
| rv32 | **14/14**, measured here for the first time — a working ILP32 **pair** arm, not a P0 subset |
| x86-64 | 71 of 104 ICs (§3k, §3l); **14/14** agreeing with rv64 hex for hex |
| **arm64** | registered: descriptor, role map, exec harness, **0 ICs lowered** |
| **arm32** | registered: descriptor, role map, exec harness, **0 ICs lowered** |
| **m68k** | registered: descriptor, role map, exec harness (**d0:d1 high half first**), **0 ICs lowered**; the one BE target, so a unit with a non-zero multi-byte global is refused by name — §3n |

**rv32 belongs in the differential, and nobody had put it there.** It was registered at M0 and
gated by its own progress meter (`run_rv32_oracles.sh`, against the rv64 manifest), but it had
never been compared against rv64 on the cases written for the backend seam. It compiles all 14
and agrees on all 14, which makes it the SECOND independent non-reference arm and the only one
today where an `I64` does not fit in a register. The first draft of this section said rv32
"refuses wide `I64` by construction" — that was simply wrong, and it was wrong in the direction
that would have let an ILP32 assumption through unexamined.

Both new arms refuse every IC by name and write no artifact. That is the whole of their
behaviour, and saying so plainly matters more than the two new directories: `--target arm64`
today prints `no lowering yet for -- IC_ENTER (0x57)` and exits 1.

**The hack that was there.** `host/compiler.c`'s O1 register-promotion pass carried

```c
if (cc->tgt->xlen == 32) return;                      // s1-s8 hold 32 bits
if (cc->tgt->arch == HOLYC_ARCH_X86_64) return;       // no x86 map for ICF_REG_LOCAL
```

— two tests for one question, one of them naming an ISA. It was correct when it was written
and it was already the wrong SHAPE: a third arm makes it an `||` chain and a fourth makes it
a list someone forgets to extend. Both new arms would have been promoted for by default and
each handed an IC it must refuse. It is now one question to the target,
`if (!cc->tgt->lowers_reg_local) return;`, which a new arm answers `0` by omission — the
safe direction — and `make arch-neutral-check` fails the build on a new `tgt->arch ==` in
neutral code, on the same hack spelled as a string comparison against the target's name, and
on the single target lookup being bypassed. Three negative controls, all fired.

**The first version of that gate passed its own control**, which is the part worth recording.
Its comment filter was `case "$text" in [ \t]*\* *) continue ;; esac` — intended as "skip
comment lines", actually "skip any line containing `* `" — so the planted
`if (cc->tgt->arch == HOLYC_ARCH_ARM64) return;   /* PLANTED CONTROL */` was filtered out by
its own trailing comment and the gate reported OK while looking at nothing. It now strips
leading blanks and tests the first non-blank characters. Nothing but running the control would
have found that: the gate was green on clean code, green on mutated code, and green for the
same reason both times.

rv64 byte-identity across the optimizer matrix is what proves the rewrite changed no RISC-V
behaviour: `make codegen-bytediff`, 981 outputs.

**`HOLYC_X86_SURVEY` was a target-independent counter living in an ISA's backend.** The
demand it reports — which ICs a unit needs, with counts — is a property of the IC stream, so
it is now `HOLYC_IC_SURVEY` in the neutral driver and every arm, including a day-old skeleton,
gets the same answer for free. Had it stayed where it was, the two new arms would have needed
their own copies.

**Three findings that came from breadth, not from depth.**

1. **An AArch64 eval-stack slot must be 16 bytes, and QEMU cannot tell you so.** rv64 and
   x86-64 both push 8-byte slots on `sp`. With `SCTLR_EL1.SA` set, AArch64 faults on any load
   or store whose base is an `sp` that is not 16-byte aligned. Measured: on
   `qemu-system-aarch64 -M virt` with `-cpu cortex-a57`, `-cpu cortex-a72` and `-cpu max`,
   SCTLR_EL1 reads `0x00c50838` at harness entry — SA (bit 3) **is set**, SA0 (bit 4) too —
   and an 8-mod-16 `sp` used as a base does **not** fault. QEMU simply does not raise this
   check; whether its A64 translator omits it or implements it differently was not verified
   here, and it does not matter, because either way **a green QEMU run is not evidence about
   this constraint**. The emulator cannot answer the question in either direction. `holyc_target_arm64.slot_size` is 16, following the ARM ARM;
   the arm that would have disagreed is a real board, months later, in the company of the
   other six board-only bug classes QEMU cannot show. Writing the lowering first and the
   harness second would have buried this decision inside working-under-QEMU code.
2. **`RegFile` cannot express a register pair, and rv32's solution does not transfer.** On
   ARM32 an `I64` is `(r0, r1)` and the role map has one physical register per role;
   `ROLE_RET0`/`ROLE_RET1` describe the AAPCS 64-bit return only because two roles already
   existed for an unrelated reason, and `ROLE_ACC` cannot name `(r4, r5)` at all. The obvious
   move — "reuse what rv32 does" — is wrong, and seeing why took having both arms registered:
   rv32 lifts **per word, below the IC walker** (`host/rv32_lift.c`: compiler.c still emits
   rv64 words, and each is rewritten into rv32 words with lo/hi pairs a0:a1, t0:t3, …, keeping
   the 8-byte slot stride as {lo @+0, hi @+4}). That works only because rv32 and rv64 are the
   SAME ISA, so a 64-bit word stream exists to rewrite. ARM32 has no 64-bit sibling stream, so
   its pairs must be produced at the IC level — precisely where the one-phys-per-role map
   bites. What transfers from rv32 is convention, not code: the slot layout, call arguments as
   pairs, and the sizing invariant that an expansion's word count may depend only on
   opcode/registers/shift amount and never on an immediate.
3. **The arms now disagree about every register role, on purpose.**

   | arm | ACC | ARG0 | RET0 | eval slot | arg regs | stack align |
   |-----|-----|------|------|-----------|----------|-------------|
   | rv64 | `a0` | `a0` | `a0` | 8 | 8 | 16 |
   | x86-64 | `rax` | `rdi` | `rax` | 8 | 6 | 16 |
   | rv32 | `a0:a1` | `a0` | `a0:a1` | 8, {lo@+0, hi@+4} | 8 pairs | 16 |
   | arm64 | `x9` | `x0` | `x0` | **16** | 8 | 16 |
   | arm32 | `r4` | `r0` | `r0:r1` | 8 | 4 | **8** |

   RISC-V's one coincidence (`a0` is all three roles) hid four call bugs, and x86's
   `ACC == RET0` would hide a fifth class. On arm64 all three differ, so a lowering that
   returns "whatever I just computed" is wrong on exactly one arm — and the AArch64 harness
   reads `x0` because AAPCS64 says so, not because the backend happens to leave the value
   there. arm32's harness assembles its ORACLE value from `r1:r0` for the same reason: a
   lowering that fills only the low half agrees with every 64-bit arm.

**The gate.** `make cross-exec-oracle` compiles one source per arm and requires every arm's
`ORACLE <hex>` line to equal rv64's, with three rules worth stating:

- A **refusal is reported, not failed** — otherwise the gate is red for a month on account of
  work that has not been done, and a red gate teaches people to ignore it.
- `tests/exec_oracle_floor.tsv` is the ratchet: a per-arm LOWER BOUND on agreeing cases that
  may rise and must never fall. A lowering that stops working (agreeing → refusing, the quiet
  direction) fails the gate; a lowering not yet written does not. A pinned exact count would
  rot the moment a case is added.
- A **compile that produced a blob and then printed nothing is a failure**, never a skip:
  that is the shape of a blob with a hole in it. A **missing toolchain is also a failure**,
  per this tree's rule that platform skips are not a success outcome; `ARMS=` chooses arms
  explicitly instead.

And one process finding, because it cost a run: the gate was first added as `exec-oracle`,
which is **already** the rv64 behavioural oracle's target name. make took the last recipe,
printed `warning: overriding commands for target` into a log nobody reads, ran the other gate,
and exited 0 — which reads exactly like a pass for a gate that never ran.
`make unwired-gates-check` checks that scripts are reachable, not that target names are
unique, so nothing else would have caught it. Hence `cross-exec-oracle`.

Both new harnesses were verified end to end with a HAND-ASSEMBLED blob before any backend
existed — `ORACLE 00000000deadbeef` on arm64 and `ORACLE 12345678deadbeef` on arm32, the
latter proving the pair is read in the right order. The reason is narrow: when a lowering
first lands, exactly one half of the pipeline should be suspect.

**What this does not move.** `IC_RAW_RV` — 984 occurrences in the unit `make hc-repl` builds,
pre-assembled RISC-V instruction words from `asm{}` bodies — is the wall for every arm
equally, and its name→IC mapping lives in `host/parser.c` (M5). Registering three more arms
does not bring the REPL one instruction closer to booting on any of them.

**Next increment**: one IC group across all arms at once — frame, eval stack, immediates,
integer add/sub — then diff the arm64 and x86 lowerings of it. Sequencing that is identical
apart from register numbers and encoder calls is neutral and should be lifted out; that is a
decision to make from the diff, not in advance.

### 3n. The 68k, as a sanity check (2026-11-10)

Asked for in those words: *also do the 68k as a sanity check.* Not a port — m68k is Tier B in
§3a and gated behind an unbuilt milestone — but a **probe**, and the right one, because every
arm admitted so far is little-endian, keeps its arithmetic in one undifferentiated register
file, and passes at least four arguments in registers. m68k is none of those. Writing down its
descriptor and role map therefore asks the shared code a question no scheduled arm can:
*does it assume any of that?* It does — in **five places across two files**, all measured rather
than argued. Three were found by writing the descriptor and reading `CompileAOT`; the other two
by then auditing the tool `CompileAOT` feeds, `host/aot_link.c`, which an earlier draft of this
section claimed nothing about because it had not been looked at. **The three numbered findings
below are the ones in `CompileAOT`**; the linker's two appear inside finding 2, which is where
auditing it belonged. Of the three: two are fixed, one is refused by name. Of the linker's two:
both are stated by the linker itself, since it has no `--target` to fix them with.

**1. `holyc_target.little_endian` had ZERO readers.** The field has been in the descriptor
since M0, documented as "1 = LE (all current targets)", and nothing in `host/` consulted it.
A descriptor field that describes nothing is worse than a missing one: it reads as though the
question has been handled.

**2. The import directory trailer is written little-endian by construction.** In `CompileAOT`:

```c
U64 slot = (U64)(data_base + g->data_addr_rip);
for (int k = 0; k < 8; k++) dp[k] = (U8)(slot >> (8 * k));      /* and again for cnt, magic */
```

Three words — the slot address, the import count and the `HOFYIMP1` magic — each emitted
low-byte-first. A big-endian loader reading them natively gets them byte-reversed, including
the magic, so the trailer would not even be recognised. (`HOFYIMP1` is the only witness that a
missing symbol was filled by the runtime, so losing it loses that check too.)

**FIXED.** The two genuine numbers now go out in the target's order through one helper,
`PutTargetU64(dp, v, cc->tgt->little_endian)`, and the magic is written as the eight
*characters* `"HOFYIMP1"` — deliberately NOT as an integer in target order, because that would
spell it backwards in a big-endian blob and every tool that greps for the string (the kernel
loader, `tools/read_tosb.py`, `blob-imports-check`) would stop finding it.

That choice has a consequence worth stating, because it cost a wrong fix: **the magic cannot
witness the writer's byte order.** Identical bytes on both targets is the whole point of it,
so the first version of the linker's guard — "if the magic arrives byte-swapped, say so" —
could never fire. The *count* is the word that arrives reversed, and a reversed count is
enormous, so `strip_hofy` now refuses on that and names the cause. Control: byte-reversing the
count word of a real `win_hold.blob.bin` (30 imports, `0x1e00000000000000` reversed) makes the
linker print the byte-order refusal, while the untouched copy gets past that point and dies
later for an unrelated reason (a missing map sidecar) — so the new path is not a catch-all.

**3. Initialised globals are a raw byte copy out of HOST memory.**

```c
U8 *src = g->data_addr, *dst = buffer + data_base + g->data_addr_rip;
for (I64 k = 0; k < sz; k++) dst[k] = src ? src[k] : 0;
```

`g->data_addr` points at the value as the *compiler's own machine* laid it out. For an LE
target that is correct by coincidence of agreement; for a BE target every multi-byte scalar in
the data section is reversed. This is the half of M12 that is easy to forget: not byte order in
the instruction stream, which each backend owns anyway, but **data layout**, which is neutral
code's job. A big-endian blob could have perfectly lowered code and wrong constants — a blob
that links, boots and is quietly wrong, which is the failure mode this tree has paid for more
than once.

**So the compiler refuses the unit whose DATA it cannot write**, naming the offending global
and M12. That guard is `little_endian`'s first reader; it asks the *target*, not the arch, so a
second BE ISA inherits it and `make arch-neutral-check` would have rejected the version that
named m68k.

It began as "any data at all, before the IC walk" and **measurement narrowed it twice.** The
first version refused every unit, including a source that declares nothing, and the reason is
that `data_total` is ~2.3 KB for *any* compile: the compiler's own runtime globals live in that
section. "No file-scope data in this case" was simply false, and the only reason it was caught
is that the negative control printed the byte count instead of just the verdict — the guard was
*firing for the wrong reason*, which a pass/fail control reports as working. The guard now
walks the global hash table and refuses only on a global with a non-zero multi-byte initialiser,
which is the thing actually mis-laid-out:

```
holyc: --target m68k: the global 'g_val' has 8 non-zero byte(s) in 8 ... (M12)
```

Negative controls, both run: a source with such a global is refused and the message names it;
`tests/exec/cases/x_arith.hc`, which has none, compiles to 4368 bytes and reaches the per-IC
refusal instead. Flipping m68k's descriptor to `little_endian = 1` also makes the guard stop
firing, so it is the guard that fires and not something else.

**Built 2026-11-30: initialised data in target byte order.** The m68k kernel (`Kernel_m68k.PRJ`,
docs/SELF_HOST_PER_ISA.md 5.5) has initialised tables everywhere (the first refused was
`char_bmp_alpha_numeric_no_at`, a `U32[]`), so the guard had to become a conversion. Each literal
initialiser store now records its WIDTH where it is parsed (`InitWidthNote` in host/parser.c, into
`CHashGlblVar.init_w`, one byte per data byte: the width of the store that starts there). The
bytes in `data_addr` stay in HOST order, because the compiler may read them back; the AOT copy into
a big-endian blob reverses each recorded span. The guard stays, narrowed to what is still
unknowable: a non-zero byte that no recorded store covers is refused, naming the global and the
offset. Held by `tests/x86/exec/x_glblinit.hc` (every width: I8/U16/U32/I64/F64 scalars, arrays
of each, a class with mixed members and a string), which all six arms agree on; with the
reversal disabled m68k answers 0x10 (only the byte array right) where rv64 answers 0xFFF.
The import trailer's COUNT is a number in target order too: `tools/blob_imports.py` reads it in
whichever order fits the file, as `aot_link.c` already diagnosed.

**M12b, built 2026-12-01: the bit-string family on a big-endian target.** `Bt`/`Bts`/`Btr`/`Btc`,
the `LBt*` forms (and the `*Prim` intrinsics under them), `BEqu` and `LBEqu` address bit n as bit
`n & 7` of BYTE `n >> 3` (§3aw: the bodies are byte-addressed on purpose). TempleOS then uses them
on wider integers that it also reads as VALUES: `Bts(&t->task_flags, n)` beside
`t->task_flags & 1 << n`, and the `U32 char_bmp_*` tables, initialised as literals and probed
with `Bt(bmp, ch)`. On a little-endian arm the byte view and the value view coincide; on m68k
they do not. The first sighting was K3: Spawn's `Bt(&flags, JOBf_ADD_TO_QUE)` read byte 0 of an
I64 and never queued the task, and `Bt(char_bmp_alpha_numeric, '!')` answered 1.
The call site knows the first argument's pointee width w, so on a big-endian target (the
descriptor's `little_endian`, not an arch test) it rewrites the index to `bit ^ ((w-1) << 3)`:
same element, same bit within the byte, the byte mirrored within the element. Bit n of an array
of w-byte integers is then value bit `n % 8w` of element `n / 8w` on every arm, which is what the
byte view already says on a little-endian one (nothing changes there; w = 1 changes nothing
anywhere). The width comes from the declared type of a named variable or member, from the load
that `&` retracts when there is none (`&a[i]`, `&p->hp[2]`), or from a cast applied after
everything else. An AGGREGATE (a class with members, not one of the integer unions `I64`, `U32`,
... that the kernel declares) keeps the byte view: `&sys_semas[i]` is a CSema whose first member
is a Bool. A width the parser cannot name is a compile ERROR on a big-endian target, never a
default: no little-endian arm could catch a wrong guess. `HOLYC_BITW_TRACE=1` prints every site
with its width (the kernel has 342; all were read), `HOLYC_BITW_AUDIT=1` lists the unknown ones
instead of stopping at the first. Held by `tests/x86/exec/x_bitwidth.hc` (each shape at each
width, both directions; value pinned in tests/exec/oracle_manifest.tsv): all six arms answer
0x7FFF; with the rewrite off m68k answers 0x5000 (only the aggregate and byte-array rows).
The GUEST compiler applies the same rule since 2026-12-01 (below, after M12d).

**M12c, built 2026-12-01: integer-union sub-elements on a big-endian target.** The kernel declares
every integer type as a union of its parts (`I64i union I64 { U8i u8[8]; U16 u16[4]; I32 i32[2];
... }`, Kernel/KernelA.HH), and TempleOS means `v.u16[k]` as VALUE bits 16k..16k+15:
`i.u16[0]` is the low half. Compiler/Lex.HC matches every two-character token that way
(`i.u16[0]==j` over the `dual_U16_tokens` tables), so on m68k, where offset 0 is the HIGH half,
the guest lexer never saw `<<` and K4 failed with "Missing expression at '<'". The `.` and `->`
paths note an array member of one of the integer unions (the class's NAME, as M12b's
`AggregateClass` does), and the subscript that follows rewrites its index to `k ^ (n-1)` (n = the
member's element count, a power of two): same element width, mirrored within the integer. A
constant index is rewritten in place, so no IC is added for the common `.u8[1]`. Only on a
big-endian target (`little_endian`, not an arch test); nothing changes on the other arms. An
integer-union array member that is NOT subscripted (`v.u8` as a pointer) is a compile ERROR there:
its byte view differs and no index exists to rewrite. `HOLYC_SUBW_TRACE=1` prints every site, and
also every `.u8`-style access whose base class the parser does not know: such an access names no
member and compiles rc=0 as a load from the VALUE's address (the first version of the gate case,
without the union declarations, trapped on rv64 exactly so). The m68k K4 image has 195 mirrored
sites and 0 unresolved. Held by `tests/x86/exec/x_subelem.hc` (local, narrow local, parameter,
global, member, through a pointer; load, store, compound, ++; constant and variable index; 0xFFFFF
pinned). With the mirror off, K4 goes red with the original "Missing expression".
**Not covered, and still wrong on m68k:** a byte view taken through a CAST, e.g. StrPrint's
`tmp_buf[0](I64)=argv[i]` for `%c`, so a multi-character constant prints reversed (`'Compiler'`
reads `relipmoC`). The GUEST compiler applies M12c's rule too (below, after M12d).

**M12d, built 2026-12-01: named members of a scalar-typed class on a big-endian target.** The
kernel also declares classes that ARE an integer, with named parts: `U16 class CICType { U8
raw_type, mode; }`, `CDate` (time, date), `CBGR24`/`CBGR48`, `CColorROPU16/U32`,
`CAbsCntsI64`. It writes them as the integer (`type = MDF_DISP + RT_U8`, mode<<8 | raw) and reads
the member, so member offset o means VALUE bits 8o.. -- on a big-endian arm, offset n-o-w.
host/parser.c `ParseClass` mirrors each such member's offset once, when the class is declared
(arrays keep M12c's index mirror; a bit field or a member past the scalar is left alone).
`HOLYC_SUBW_TRACE=1` lists the 19 members. Found by m68k K5: without it the guest compiler's
`tmpi->arg1.type.raw_type` read the MODE byte, so every narrow local was accessed as 8 bytes and
a `U8` at fp-1 overwrote the saved frame pointer. Held by the m68k K5 line `U8 Nw(U8 a,U16 b)`.

**M12b/c/d in the GUEST compiler, built 2026-12-01.** The guest front end applies the same three
rules to the code IT compiles, so a flag, a union element or a scalar-class member means the same
bytes to host- and guest-compiled code. `CONFIG_BIG_ENDIAN` (the board header,
Kernel/Drv/M68kVirtConf.HH) turns them on; the other arms compile them to nothing. M12b:
Compiler/PrsExp.HC `PrsFunCall` XORs the second argument of a `Bt`-family call by `(w-1)<<3`, w
from the first argument's class (an unknown width is a compile error, as on the host); the family
with HolyC bodies (Bt, Bts, Btr, BEqu, LBts, LBtr, LBtc, LBEqu) is planted for the stack arms by
Compiler/StkPubs.HC. M12c: the member access notes an array member of a class named like an
integer type and the `[` that must follow XORs the index by n-1. M12d: Compiler/PrsVar.HC
`PrsClassBeMirror` mirrors a scalar-typed class's members when `U16 class X {...}` is declared.
Held by three K5 lines in tests/kernel/k5_body.hc (each against its host-compiled twin) and three
m68k controls (`tests/m68k/kernel/kernel_k5_no_m12{b,c,d}.hc`, `CMP_NO_M12B/C/D`): with one rule off,
its line answers the unmirrored byte view exactly and the other two stay ok. The guest's own
integer types are memberless, so the M12c line declares `U32i union U32 {...}` itself, as
KernelA.HH does.

**And the probe found an axis this document did not have.** m68k has two register *files* —
`d0`-`d7` for arithmetic, `a0`-`a7` for memory bases, with `a7` the stack pointer — and they
are not interchangeable. In the encoding each file is numbered 0-7 in its own field, and the
class picks the **opcode**, not just the field, so a role's number alone does not say what to
emit: `phys[ROLE_SCR0] == 1` could mean `d1` or `a1`, and `RegFile` has nowhere to record
which. A neutral path taking `ROLE_SCR0` as an addend and `ROLE_SCR1`
as a memory base would be right about one and wrong about the other, and nothing in the type
would object. `RegFile` stores a number per role and no class at all; m68k's role file smuggles
the class in by writing address registers as 8+n, which disambiguates for a reader who knows
that one file's private convention and for nobody else — a witness to the gap rather than a fix.
That is the new **M15 (split register classes)** row in §3a, and it is a second
finding about `RegFile` from the same day as the register-pair one (§3m) — both are the role
map claiming to be more portable than it is. m68k also has **no argument registers at all**
(SysV m68k passes everything on the stack), which no admitted arm has, and no link register,
like x86.

**What this arm now has, and what it does not.** The paragraph that stood here said "no
harness, no `m68k-elf-gcc` (not installed)" and that m68k must stay out of the oracle's arms.
Both halves are gone: `m68k-elf-gcc` is installed, `tests/m68k/harness/` exists, and m68k is a
full arm of `cross-exec-oracle` — which on this arm means its 14 cases are all **refused**, by
name, one per IC, because there is still **no encoder and no lowering**. The distinction the
old text missed is that a refused arm and an unexercised harness are not the same state:

* `make arm-harness-check` boots `qemu-system-m68k -M virt`, carries a hand-assembled blob of
  known value through this arm's link script, and reads back `ORACLE 12345678deadbeef` from
  `d0:d1` — **high half first**, the opposite of arm32, which is the one ordering fact a
  32-bit-pair lowering must get right and the only one a differential can check before the
  lowering exists.
* Getting there took one real discovery: `goldfish_tty` at `0xff008000` on
  `qemu-system-m68k -M virt` accepts only **32-bit** stores. A byte store to the data register
  is silently dropped, so the harness printed nothing at all and looked like a bad link or a
  bad entry point. `info mtree` plus `-d in_asm` named it; guessing did not.
* `tests/exec_oracle_floor.tsv` records `m68k 0`, so the refusals cannot quietly become a
  regression: the first IC that lowers raises the floor, and a lowering that stops working
  fails the gate.

So the claim is: **registered, described, harness-verified end to end, every IC refused.** Not
"m68k works", and no longer "nothing but a refusal".

### 3o. What blocks arm64's first lowering, and the three strides it is not (2026-11-10)

arm64's eval slot is 16 bytes (§3n's sibling finding, `SCTLR_EL1.SA`), and `slot_size` in the
descriptor records it — **with no reader**. Before writing an arm64 lowering it is worth knowing
how far the "8 bytes per slot" assumption reaches, because discovering that mid-lowering is how
it gets baked in a second time. What follows is measured; where it is bounded by the method
used, that is said.

**The eval stack is counted in SLOTS almost everywhere.** `stack_depth` / `*psd` is a count of
values; the `addi sp,-8` that implements a push lives inside an emitter, where it belongs.

**One IC's operand is eval-stack BYTES: `IC_EVAL_DROP`,** and its only ever value is the
literal `8`:

| Role | Where | Count |
|------|-------|-------|
| producers | `host/parser.c` — `ICAdd(cc, IC_EVAL_DROP, 8, RT_I64)` | **9** |
| producer | `host/compiler.c` if/else-arm merger — `br->ic_data = 8` | 1 |
| consumer | `host/compiler.c` O1 depth-delta — `p->ic_data / 8` | 1 |
| consumer | `host/compiler.c` rv64 emitter — `addi sp,sp,adj; *psd -= adj / 8` | 1 |
| consumer | `host/backend/x86/be_x86.c` — `AddRegImm(..., adj, 0); *psd -= adj / 8` | 1 |

Thirteen sites, one IC. The scope of that claim is exactly its method: a grep for `ICAdd` with
a **literal** operand, plus every `ic_data` consumer scaled by 8 in the two files a backend
reads. It does not rule out a computed operand somewhere, and `IC_PUSH_ARG` / `IC_PUSH_RES`
were checked by hand (both carry `0`).

**THREE OTHER 8-BYTE STRIDES EXIST AND NONE OF THEM IS THE EVAL SLOT.** This is the part that
matters for the design choice, and it is why the first draft of this section was wrong to call
the rescale obviously sufficient:

1. **The varargs `argv` block is a caller FRAME temp at 8 bytes per extra argument**
   (`host/parser.c`: `va_base = cc->locals_size; HOLY_LOCAL_MARKER(va_base + 8 * va_cnt)`).
   The callee receives `I64 *argv` and **guest HolyC source** indexes it, so that stride is
   `sizeof(I64)` and must be 8 on every target forever. `slot_size` was documented as
   "eval-stack / frame GPR slot bytes" — one field for two numbers that disagree on arm64 — and
   widening it to 16 there would silently break every varargs call in the image. The field note
   in `host/backend/target.h` now says eval stack **only**.
2. **Stack-passed arguments (the 9th onward) are at `(i - 8) * 8`,** computed in the frontend
   (`host/parser.c` `IC_ENTER` param patching) and matched by the caller-side copy block in
   `EmitPrepareGt8CallArgs`. That is an ABI stride: 8 is right for AAPCS64 and would be 4 for
   arm32, and on m68k — which passes **every** argument this way — it is the whole call
   lowering. Unrelated to `sp` alignment.
3. **`EmitLoadArgsFromEvalStack` reads the eval stack as memory at `(n-1-k) * 8`** and then
   pops `arg_count * 8`. This one IS the eval stack, and it is RISC-V emitter code that still
   lives in the neutral file (the relocation debt tracked above), so it is the backend's own
   slot size and correct — but it is the shape to look for when that code moves.

**So the choice is still open, and this is what decides it.** Rescaling `IC_EVAL_DROP` in the
backend is necessary either way, and it is cheap. Whether it is *sufficient* depends on whether
arm64's eval-stack slots are ever the same memory as an argument block that something else
reads at stride 8 — (1) says the varargs block is frame memory, not eval memory, and (3) says
the register-argument path pops eval slots rather than handing their addresses out, which is
the encouraging direction. The way to settle it is to lower `IC_ENTER`, `IC_PUSH_ARG` and
`IC_CALL` on arm64 with slots of 16 and run the oracle's `x_call.hc` case, which is already in
the differential: a leak of the 16-byte stride into an 8-strided reader shows up there as a
wrong ORACLE value rather than as a crash. Do not write a dedicated eval-stack register until
that case has actually failed.

**The operand fix, when it lands:** make `IC_EVAL_DROP` carry a slot COUNT — `1`, not `8` —
and let each backend multiply by its own `slot_size`. That deletes the unit from the frontend
instead of teaching nine call sites a second number, and rv64's bytes cannot move
(`slot_size * 1 == 8`), which is what `codegen-bytediff` is for. It waits because nine of the
thirteen sites are in `host/parser.c`, which carries another session's uncommitted work, and
because it must land as one change across producers and consumers.

### 3p. `xlen` and `ptr_width`: who reads them, and what they actually mean (2026-11-10)

Asked before writing the first lowering for the three refusing arms, because both fields are
target FACTS that neutral code could be consulting for the wrong reason — the same shape as
the `arch ==` hack in §3m. Every reader was classified, not sampled.

**The IC stream is the same on every target.** `HOLYC_IC_SURVEY` over all 14 oracle cases for
rv64, arm64, arm32 and m68k produces byte-identical output apart from the target's name in the
header line. No arm gets an easier stream, and the frontend's width guards do not change which
ICs a backend must lower. (Before measuring this it was reasonable to expect the ILP32 arms to
diverge; they do not.)

**Every `xlen` reader is RISC-V code that happens to live in a neutral file.**

| Reader | What it is | Keyed correctly? |
|--------|-----------|------------------|
| `parser.c` `RvExpandLiGas32` / `RvExpandLi` | the RV inline assembler's `li` expansion: `addiw` vs `addi`, and the constant range | For RISC-V, yes — it is an ISA-variant fact. For `--target arm32` it would apply **rv32's** rules to `asm{}`, which only never happens because `IC_RAW_RV` is refused there |
| `compiler.c` `RvEmitWord` (`g_xlen == 32 && !g_rv32_raw`) | **turns on the rv32 word lift** | NO — this is "the lift is active", not "the target is 32-bit" |
| `compiler.c` `EmitRv32Helpers` (`g_xlen != 32`) | emits the rv32 divmod thunk | NO — same conflation |
| `compiler.c` `RvBeginCompile` (`g_pp_on = optimize && g_xlen == 64`) | the RV **word-stream** peephole | NO — it means "rv64", and it is also process-global state (M4d) |

So `g_xlen` is **RISC-V backend state wearing a target-width name**, and it is set only in
`RvBeginCompile`, which is `rv_backend`'s hook. A non-RV compile never updates it and never
reaches any of its readers. That makes today's behaviour correct and the *discriminator* wrong:
arm32 and m68k are `xlen == 32` and would be handed rv32's lift if they ever did reach that
code. `make arch-neutral-check` cannot see this — it rejects `arch ==` and `strcmp(name)`, and
these are neither. The fix, when the RISC-V emitters are relocated out of `host/compiler.c`, is
for the lift to be the RV backend's own state, not a width comparison.

**`ptr_width` has ZERO readers, and the value it holds is contradicted by the one ILP32 arm
that passes.** `host/backend/target.h` says the field "Drives pointer TypeSize"; nothing reads
it, and `PrimitiveTypeSize` in `parser.c` takes **no target at all** — a pointer is 8 bytes on
every target, rv32 included. rv32 nevertheless agrees with rv64 on all 14 cases, `x_mem.hc` and
`x_probe.hc` among them, because its real model is:

> a pointer occupies an **8-byte slot** of which the low 4 bytes are the address.

That is a coherent ILP32 model and it is the one the port implements; `ptr_width == 4` is a
claim about a model that does not exist yet. Two consequences for the arms being brought up:

1. **arm32 should follow rv32's model, not its own declared `ptr_width`** — 8-byte pointer
   slots, 32 significant bits — because that is what the frontend's type sizes require.
2. **m68k cannot copy rv32's slot layout.** rv32 puts the significant half at **+0** because it
   is little-endian; on big-endian m68k the low half of an 8-byte quantity is at **+4**. Any
   "the pointer is the first word of the slot" shortcut is therefore an LE-only shortcut, and
   it is the same class of mistake as the globals data section in §3n.

Neither field is changed here: `ptr_width`'s field note is the only thing that was wrong (it
promised a reader), and a width field with no reader is better left stated than quietly
deleted, since an ILP32 arm with real 4-byte pointers is a legitimate future model. What is
recorded is the **rule**: on these arms, trust `PrimitiveTypeSize` and the slot layout, not
`ptr_width`.

### 3q. First light on three arms, and the gate that made it safe (2026-11-10)

Three instruction encoders — AArch64, ARM32 and m68k — written in one increment, from memory
of the architecture manuals, because the arms are being brought up together. That is three sets
of coin flips, and a wrong opcode bit is indistinguishable from a wrong lowering once a blob
fails to print. So the encoders came with their own oracle first.

**`make encoder-check`: every encoder, byte for byte against the ISA's own assembler.** Each
backend prints a catalog of `<hex>\t<GNU as source>` rows through a new `TargetBackend` hook
(`--encoder-catalog <arm>`), and `tests/scripts/check_encoder_catalog.sh` assembles each row's
text with that arm's `as` and diffs the bytes. It is a hook rather than a name test in
`main_stub` so that it dispatches through the table that already exists — the §3m hack has one
fewer place to reappear. **138 rows across three arms** (arm64 74, arm32 32, m68k 32), and it
earned its place on the first run:

| What it caught | How it would otherwise have surfaced |
|----------------|--------------------------------------|
| arm64 `movz x9, #0` encoded with `hw = 3` (`#0, lsl #48`) — the right value, the wrong bytes | never: every test that returns 0 would still pass |
| m68k passed `K_A7` (which is **15**, the 8+n role-map convention of §3n) straight into a 3-bit register field | a `lea` aimed at the wrong register, as "the arm does not boot" |
| m68k emitted the two-word `(0,%an)` form where `as` uses the one-word `(%an)` | not a bug, but every leaf frame save is at displacement 0 |

22 of arm64's first 23 rows were right; one was not; no execution test could have told them
apart.

**The gate's own blind spot, found the same day — and then found again, in the fix.** The byte
diff checks what the catalog *declares*, and the first draft of arm32's `~x` packed an opcode
word inline in the IC case, where no row could reach it. The first fix demanded that every
`static … Name(U8 *b, …)` function be named in that backend's catalog, which flagged the
composite helpers (push, pop, 64-bit immediate) — those deserved rows rather than an exemption,
because a row for `sub sp, sp, #16; str x9, [sp]` pins **the slot size** in bytes the assembler
agrees with, and m68k's pair row pins that the high half is at **+0**.

That rule was **both too wide and too narrow, in the same sentence**. Too wide: a helper that
only *calls* other encoders (the narrow-width dispatcher, the eval-stack composites) packs no
bits of its own, so demanding a row for it demands a second spelling of rows that already
exist. Too narrow, and this is the part that matters: it walked functions whose first parameter
is `U8 *b`, and `A64EmitOneIC`'s first parameter is `Compiler *cc` — **so the rule written to
catch an inline opcode word in an IC case could not see an inline opcode word in an IC case.**
A check keyed on the shape of the containers it expects does not cover the container the bug
was actually in.

The rule is now keyed on **the word**: wherever a backend calls its raw word writer (`A64W`,
`A32W`, `M68W`, `M68L`), the function containing that call must be named in the catalog — the
encoders, and the IC switch, and anything added later, with no signature to match. A composite
may still have a row and several do, because a row is the only place a sequence's intended
*order* is written down in text: `A64CompoundAssign`'s `-=` row would catch `sub x9, x11, x9`
for `sub x9, x9, x11`, which every helper here accepts silently since all its registers are
plain `int`.

**Four controls, and the one that matters is the one the first fix would have failed.** An
inline `A64W`/`A32W`/`M68W` inside *each* arm's IC switch now fails, naming the switch and the
line — run on all three arms, because that is the shape the gate was built for and the shape no
earlier version of it could see. Then: a one-line function that packs a word and has no row
fails; a one-line composite with no row passes (this is the control that exposed the first
fix's body extraction running on into the *next* function, so a composite was failed for its
neighbour's words); and a wrong width in the dispatcher — `RT_I16` reaching the 8-bit encoder —
fails on the dispatcher's own rows while every leaf row stays green.

**THE SIZING PASS MUST NOT REFUSE ON A VALUE IT CANNOT KNOW YET.** The first arm64 compile died
with `branch target 1 is not 4-byte aligned from 172`: during the sizing passes an unresolved
forward label holds a *sentinel*, and `lb->addr` was literally 1. A range or alignment check in
that pass rejects valid programs. The rule, now in each backend: the encoder **always emits**
(the instruction is a fixed size whatever the distance) and merely *reports* an out-of-range
displacement; the caller refuses only when `buf != NULL`, which is the neutral discriminator
for the final pass. x86-64 never hit this because its 32-bit displacement is wide enough to
swallow a sentinel — luck, not design.

**What the three arms disagree about, now that they run.**

* **The eval slot.** arm64 is **16 bytes** (SCTLR_EL1.SA, §3n) with the value in the low 8;
  arm32 and m68k are 8. `slot_size` finally has a reader — `A64BeginCompile` — and
  `IC_EVAL_DROP`'s frontend byte count is rescaled through it, which is the conversion §3o
  says has to exist somewhere.
* **The pair's order.** arm32 returns an `I64` in **(r0 low, r1 high)**; m68k returns it in
  **(d0 high, d1 low)**. Two 32-bit arms in one differential that disagree is what makes a
  pair-order bug fail on exactly one of them — and `tests/x86/exec/x_imm_wide.hc` exists to
  name which half went wrong, because its halves differ.
* **The slot's layout in memory.** `{lo@+0, hi@+4}` on arm32, `{hi@+0, lo@+4}` on m68k. rv32's
  convention is a little-endian fact and does not transfer (§3p).
* **The link register.** m68k has none: `jsr` pushes the return address, so its frame follows
  **x86-64's** shape (save only the caller's frame pointer, `rts` pops the address) while
  arm64 and arm32 save a register. One IC, three genuinely different prologues.
* **Carry.** A 64-bit add on arm32 is `adds` then `adc`; on m68k `add.l` then `addx.l`, low
  half first because the X flag is what carries. Dropping the carry gives the right answer for
  every operand below 2^32 — most of a test corpus.
* **The accumulator ate a scratch register.** m68k's ACC pair is (d0, d1), and the role map's
  first draft had `ROLE_SCR0 = d1` — on top of the accumulator's own half. `RegFile` maps a
  role to one register and cannot object. The pairs are named in `regs.h` now; it is the same
  finding as M15, from the other end.

**Two new first-light cases, both deliberately hostile to a 32-bit arm:**
`x_imm_wide.hc` returns `0x1122334455667788` (asymmetric halves, so a swap or a zeroed high
half is named rather than hidden) and `x_imm_neg.hc` returns `-2` (the inverted-immediate
encoder path — MOVN / MVN / `moveq` — and a negate that must carry the borrow between halves:
`rsbs`+`rsc` on arm32, `neg.l`+`negx.l` on m68k). Neither perturbs `codegen-bytediff`, which
reads a different corpus (`tests/exec/cases`) — checked, not assumed.

**THE ARM THAT COMPILED EVERYTHING AND PRINTED NOTHING: HolyC NEEDS THE MMU ON, ON AArch64.**
With every IC lowered, arm64 agreed on 14 of 16 cases and printed *nothing at all* for the
other two — `x_compound` and `x_incdec`, which are precisely the two cases that had just
gained a lowering. The obvious reading is a codegen bug in the new code, and it is wrong.

Both cases contain `class CPair { U32 lo; I64 hi; }`. HolyC packs classes with **no padding**,
so `hi` sits at offset **4**, and `p.hi` is an 8-byte access to a 4-byte-aligned address. The
fault is an **alignment fault** (ESR `0x96000061`, DFSC `0x21`), and the reason is not the
instruction and not the ISA: with the MMU off, AArch64 treats *all* of memory as
**Device-nGnRnE**, and a Device access must be naturally aligned whatever `SCTLR_EL1.A` says.
The harness said in a comment that there was "nothing to set up" because QEMU enters at EL1
with the MMU off and a flat binary runs as-is — true of every instruction the backend emits,
false of the memory model it runs in.

`tests/arm64/harness/exec_arm64.S` now identity-maps the low 4 GiB (the first GiB Device for
the PL011, the rest Normal write-back) and sets `SCTLR_EL1.M` before calling the blob, leaving
`A` clear (unaligned data access permitted on Normal memory) and `SA` **set** (the stack
pointer stays checked, which is the §3n invariant). Both cases then agree.

This is a **porting constraint, not a harness detail**, and it is the first thing this exercise
has found that a board will hit and QEMU's other arms will not: a TempleOS kernel on AArch64
must bring up translation with Normal memory *before* it runs any HolyC code, because HolyC's
own struct layout rules guarantee unaligned 8-byte accesses. rv64 and x86-64 never notice.

**AND THEN THE SAME QUESTION WAS ASKED OF THE OTHER TWO ARMS, WITH BLOBS RATHER THAN
REASONING.** An earlier draft of this section said the mechanism was "latent on arm32" and
"cannot be demonstrated there yet, since arm32 still refuses `IC_LEA`". Both halves were wrong.
It needed no lowering at all — a hand-assembled blob is enough, which is the same trick
`make arm-harness-check` already uses — and `CPair` would never have demonstrated it on arm32
anyway, because there an I64 member is **two 4-aligned 32-bit accesses**, not one 8-byte access.
Measured, each against its own control:

| Arm | Hand blob | MMU off | After the fix |
|-----|-----------|---------|---------------|
| arm32 | `ldr r0, [r2]`, r2 odd | **silence** (aligned control: `ORACLE 0000000044332211`) | `ORACLE 0000000055443322` |
| m68k | `move.l (%a0), %d1`, a0 odd | **`ORACLE 0000000022334455`** — no fault | unchanged, no MMU needed |

So arm32 gets the same treatment as arm64 — a short-descriptor identity map, Strongly-ordered
Device below `0x40000000` and Normal write-back above, `SCTLR.M` set and `SCTLR.A` clear — and
it was written with a **red probe in hand** rather than on the strength of the mechanism.
m68k needs nothing: the 68040 performs the unaligned access. "All three arms need the MMU" was
the plausible generalisation and it is false, which is why the m68k harness now says so in a
comment instead of leaving the next reader to re-derive it.

**All three new arms now name their own faults.** The arm64 vector table is described above;
the other two follow it, and each printer was controlled with a deliberate fault:

| Arm | Control | Printed |
|-----|---------|---------|
| arm32 | store into the guard section | `TRAP vec=4 cpsr=0x600001d7 dfsr=0x00000805 dfar=0xfff00000 lr=0x4080000c blob+0x00000004` |
| arm32 | `udf #0` | `TRAP vec=1 cpsr=0x600001db … lr=0x40800004 blob+0x00000000` |
| m68k | `illegal` | `TRAP vec=0x0010 pc=0x00080000 sr=0x2719 blob+0x00000000` |
| m68k | `divu.w #0` | `TRAP vec=0x2014 pc=0x00080008 sr=0x2710 blob+0x00000008` |

Three details are worth keeping because each was a way to get it wrong. ARM's table holds
**instructions**, not addresses, so each of the eight vectors is a stub that records its own
number — and the `lr` adjustment is **per vector** (PC+8 for a data abort, PC+4 for the other
seven), so one constant would misreport the blob offset for seven of the eight. m68k's table
holds **addresses** at `VBR`, and its handler must read the exception frame through a saved
pointer *before* moving `sp`, since the frame is on the old stack; the three fields it prints
(SR at +0, PC at +2, format/vector at +6) are at those offsets in every 68020+ frame format,
so no format decoding is needed. And on arm32 the **whole** address space is mapped, domain 0
is a manager, so nothing could have produced a data abort at all — the top section is left
invalid deliberately, or that printer's DFSR/DFAR fields would be claims it had never shown.

**AND THE HARNESS NOW NAMES ITS OWN FAULTS.** The cost of the above was a bisect from "arm64
printed nothing" down to a two-line probe, because a fault with `VBAR_EL1` at 0 jumps to an
address that is not code and the symptom is silence — and silence is the one outcome this
differential cannot interpret, since it looks exactly like a refusal that forgot to print. The
arm64 harness installs a vector table whose single handler prints

```
TRAP esr=0x0000000096000045 elr=0x00000000408000f0 far=0x0000000500000000 blob+0x00000000000000f0
```

mirroring the rv64 harness's `TRAP mcause=… mepc=… mtval=… blob+…` so one reflex reads both,
and running on its own stack because the faulting `sp` may be what is broken. The `blob+`
offset is what names the IC. Controlled by a deliberate store through `0x500000000`, which is
the line above.

**Where the five arms stand on one source, after this increment** (`make cross-exec-oracle`,
16 cases in `tests/x86/exec`, every arm's ORACLE line compared with rv64's hex for hex):

| Arm | Agreeing | Refused | Floor | What the refusals are |
|-----|---------:|--------:|------:|-----------------------|
| rv64 | reference | — | — | the oracle's own answer |
| x86-64 | **16/16** | 0 | 16 | — |
| rv32 | **16/16** | 0 | 16 | — |
| arm64 | **16/16** | 0 | 16 | — |
| arm32 | 2/16 | 14 | 2 | most of the IC set: see the tally below |
| m68k | 2/16 | 14 | 2 | the same tally, instruction for instruction |

arm64 went from 0 to the whole corpus in one increment: markers, the frame, immediates, the
eval-stack push/pop pair, `IC_LEA`/`IC_DEREF`/`IC_ADDR`/`IC_STR_CONST`/`IC_FN_ADDR`, the
arithmetic and logical group, shifts, the signed *and* unsigned comparison sets (`LT`/`GT` vs
`LO`/`HI`, which rv64's `slt`/`sltu` split differently), division and modulo via `sdiv`+`msub`,
the compound-assign group, `++`/`--` in all four spellings, direct and indirect calls, chained
comparison and `$$`.

**THIS INCREMENT ADVANCED arm64 ALONE, and the two 32-bit arms are not held by one thing.** The
first refusal per case, counted rather than assumed (`--target arm32` and `--target m68k` over
the 16 cases, identical on both arms):

```
4 IC_LEA   3 IC_BR_GREATER_EQU   1 each: IC_BR_LESS IC_EQU_EQU IC_UGREATER
                                         IC_DIV IC_SHL IC_STR_CONST IC_FN_ADDR
```

So what the pair arms lower today is the **constant-return path** — the frame, immediates, the
eval-stack pair, pair add/sub and negate, `IC_RETURN_VAL` — and what they refuse is the local /
memory group, every comparison, every branch, division and shifts. **M8, the pair-aware
argument layout, is a *later* wall, not the current one**: it is what `x_call.hc` needs, and
`IC_ENTER` on both arms refuses a function with parameters by name, but no case in this corpus
reaches that refusal first. An earlier draft of this section said M8 was the single wall; the
tally above says the local/memory/compare group comes first and should be lowered on both arms
together before it. Both arms also still want the trap printer arm64 just gained, for the
reason the alignment fault above gives.

The floors in `tests/exec_oracle_floor.tsv` are raised to those counts in the same commit: a
lowering that goes from agreeing to **refusing** — the quiet direction — then fails the gate,
while an arm that has not reached a case yet is merely reported.

**What the pair arms refuse, and why it is not a gap to paper over:** `IC_ENTER` on arm32 and
m68k refuses any function **with parameters**. The frontend gives every argument one 8-byte
slot and assumes argument *i* arrives in register *i*; an `I64` argument is a register pair on
these arms, and m68k has no argument registers at all. Inventing a per-arm layout here would
make the arm agree with rv64 for the wrong reason. The right answer is one pair-aware argument
layout shared by both arms (M8), and it is the next thing to build, not a detail — it is what
`x_call.hc` needs.

### 3r. The pair ALU, derived twice (2026-11-10)

The two 32-bit arms were advanced **together** in one increment — `~x`, `&`/`|`/`^`, the
64-bit multiply, all ten comparisons, `IC_BR_ZERO`/`IC_BR_NOT_ZERO` and the six fused
compare-and-branch forms — and the point of doing it together is that **not one of those
sequences is shared**. Each was derived from its own arm's rules, and where the two arms look
alike the resemblance is a coincidence worth distrusting.

**THE CARRY FLAG MEANS THE OPPOSITE THING ON THE TWO ARMS.** A 64-bit compare is a subtract of
the low halves and a borrowing subtract of the high halves — `subs`+`sbcs` on arm32, `sub.l`+
`subx.l` on m68k — and after it, N, V and C describe the whole 64-bit subtraction. But **ARM's
C is NOT-borrow and m68k's C is a borrow**, so unsigned less-than is `lo` (C clear) on arm32
and `cs` (C set) on m68k. Transliterating one arm's condition table to the other produces code
that assembles, runs, and is wrong for exactly the operands a small test corpus does not have.

**Z IS NOT USABLE FROM EITHER SEQUENCE, FOR TWO DIFFERENT REASONS.** `sbcs` sets Z from the
high half alone; m68k's `subx.l` leaves it describing the high half likewise. So `eq`/`ne` are
not read from those flags at all — equality is a flagless `eor`/`eor`/`orrs` (arm32) and
`eor`/`eor`/`or` (m68k) over both halves, which is also the only form that calls
`0x100000000` and `0` *different*. And `gt`/`le` are expressed by **swapping the operands** and
using `lt`/`ge`, because those two conditions need Z and the others do not.

**THE MULTIPLY IS WHERE REGISTER PRESSURE WRITES THE ALGORITHM.** The low 64 bits of a 64x64
product are one 32x32 wide multiply plus two cross terms; the fourth term lands entirely above
bit 63 and is never computed. On arm32 that is `umull` and two accumulating `mla`s. On m68k the
cross terms must come **first**, because `mulu.l Dy,Dh:Dl` overwrites its own `Dl` with the low
half of the product and `xlo` is read by two of the three terms — and only `d0`–`d4` are
available, so the order is forced rather than chosen.

**A FOURTH SCRATCH REGISTER THE ROLE MAP CANNOT EXPRESS.** `umull` needs two *distinct*
destination registers plus both operand pairs: five live registers, and `RegFile` stops at
`ROLE_SCR2`. arm32 takes `r3` (`M_SCR3` in its `regs.h`) on the stated grounds that no value
lives in `r0`–`r3` *between* ICs on this arm — the argument registers are loaded from the eval
stack immediately before the branch that uses them. That sentence is a **constraint on M8**,
not a detail: a pair-aware argument layout that parks a value in `r3` across an IC boundary
breaks every multiply. It is the same finding as M15 and §3n's role-map note, from a third
direction: one role, one register is the wrong shape for a pair arm.

**`tests/x86/exec/x_pair_wide.hc`: the witness the encoder catalog cannot be.** The catalog
(§3q) compares *bytes*; it has nothing to say about whether a sequence of correct instructions
computes the right 64-bit answer. So this case is written entirely out of shapes where a pair
arm can be wrong and a 64-bit arm cannot tell: equality that reads only the low half (`0` vs
`0x100000000`), a signed compare whose answer lives in the low halves read **unsigned**
(`0x180000000 > 0x17FFFFFFF`), truthiness of a value whose low word is zero, a multiply that
crosses 2^32 in both operands, shift amounts of 0, 31, 32, 33 and 63, and a boolean whose high
half must be zero or `(a < b) * 4` is enormous.

**And two of its expected constants were wrong — mine, not the compiler's.** The first run
returned `0x0FEF7FFF` where every set bit is a passing check, and the two clear bits were
`a << 31` and `a >> 33`: all four working arms agreed with each other and disagreed with me.
**A differential cannot catch that shape.** It shows up only as a bit that never sets, which is
indistinguishable from a check that cannot pass — so the case now states its own answer in its
header (a full pass returns a named constant) rather than leaving a reader to recompute it.

**Where the five arms stand after this increment** (`make cross-exec-oracle`, now **17** cases):

| Arm | Agreeing | Refused | Floor |
|-----|---------:|--------:|------:|
| x86-64 | **17/17** | 0 | 17 |
| rv32 | **17/17** | 0 | 17 |
| arm64 | **17/17** | 0 | 17 |
| arm32 | 5/17 | 12 | 5 |
| m68k | 5/17 | 12 | 5 |

Both pair arms gained `x_arith`, `x_cmp` and `x_branch` on top of the two immediate cases, and
the first-refusal tally moved off comparison entirely — measured again rather than assumed,
and identical on both arms:

```
6 IC_LEA   2 IC_SHL   1 each: IC_USHR IC_DIV IC_STR_CONST IC_FN_ADDR
```

So the local/memory group (`IC_LEA`, six cases) is now the wall, with the variable-amount pair
shifts behind it and division behind that; M8 is still later than all of them. The catalog
stands at **170 rows** (arm64 74, arm32 49, m68k 47) — every word-packing encoder on all three
arms, checked against that arm's own `as`.

### 3s. The branchless pair shift, and the one form that needs a select (2026-11-10)

A 64-bit shift by a **variable** amount on a 32-bit arm. Each half of the answer is an OR of up
to three terms, and the terms that must not contribute are made to vanish **on their own**
rather than being branched around:

```
    hi' = (hi << n) | (lo >> (32-n)) | (lo << (n-32));    lo' = lo << n
    lo' = (lo >> n) | (hi << (32-n)) | (hi >> (n-32));    hi' = hi >> n
```

n = 0, 31, 32, 33 and 63 each land on a different pair of surviving terms, which is why
`x_pair_wide.hc` shifts by all five.

**THE SAME ALGEBRA, THREE INCOMPATIBLE REASONS IT WORKS.** The vanishing depends entirely on
what the ISA does with an out-of-range shift amount, and no two of these arms agree:

| Arm | Amount taken from | A term shifted by 32..63 | A NEGATIVE amount |
|-----|-------------------|--------------------------|-------------------|
| arm32 | the low **byte** of Rs | 0 (LSL/LSR), sign (ASR) | low byte ≥ 0xE0, so also ≥ 32 |
| m68k | the register **modulo 64** | every bit shifted out | low six bits, so also ≥ 32 |
| RISC-V | masked to **5 bits** | *impossible to express* | wraps into 0..31 — wrong |

So rv32's lifter has to **branch** on `n < 32` and emit fixed-size blocks for both sides
(`host/rv32_lift.c`), and the branchless form is simply not available to it. Three arms, three
rules, one algebra — derived per arm, with nothing shared. This is the clearest instance so far
of what running the ISAs together is *for*: had arm32 been written by transliterating rv32's
sequence it would have inherited a branch it does not need, and had rv32 been written from
arm32's it would be wrong for every amount ≥ 32.

**THE ARITHMETIC RIGHT SHIFT IS THE ONE FORM THAT CANNOT BE DONE THIS WAY.** Its low half is
`(lo >> n) | (hi << (32-n))` for n < 32 and `hi ASR (n-32)` for n ≥ 32 — and that second
candidate is **not zero when it should be silent**, it is all sign bits. So both are computed
and one is selected, branchlessly:

```
    sel = -((n >> 5) & 1)         0 when n < 32, -1 when n >= 32
    lo' = A ^ ((A ^ B) & sel)
```

The *high* half needs no select: `hi ASR n` with n ≥ 32 already saturates to the sign on both
arms. And the mask is built with `n >> 5` plus a negate rather than "shift bit 5 up to bit 31
and shift it back arithmetically", because **m68k's immediate shift amount holds 1 to 8 only**
and that trick is unencodable there — so arm32 is written the portable way instead of its own.

The amount is masked to 63 **first**, which is RISC-V's `sll`/`srl` rule and therefore HolyC's:
it is what rv64 does, and rv64 is what the differential compares against.

**WHAT THE TWO ARMS PAY.** arm32 spends 8 instructions on a left shift and 13 on the
arithmetic right, because every data-processing instruction there can shift its second operand
— `orr r3, r3, r4, lsr r12` is one term for free. m68k spends 14 and 19: no shifted operand, so
every term is its own instruction with its own temporary, and only `d0`–`d4` are available. The
value's reused half is copied to the scratch register **before anything else**, because three
of the four terms read it and the first shift destroys it. The amount arrives as a pair whose
high half is dead, and that dead half is where both intermediate counts live — so no fifth
register is needed.

**THE CASE HAD TO BE EXTENDED BEFORE IT COULD WITNESS ANY OF THIS.** Every shift row in
`x_pair_wide.hc` was on an `I64`, so the compiler emitted `IC_SHL` and `IC_SHR` and **never
`IC_USHR`** — the entire logical branch would have shipped unexecuted on both arms while the
case passed. It now carries `U64` rows with the top bit set at n = 0, 1, 31, 32, 33, 63, which
is the only way the logical and arithmetic forms can tell each other apart, plus arithmetic
rows at n = 31, 33, 63 on `0xFEDCBA9876543210`: `-16 >> 32` is `-1` whichever candidate a
broken select picks, so the old rows could not see a select at all. Measured, not assumed —
`HOLYC_IC_SURVEY` reports **IC_SHL 6, IC_SHR 8, IC_USHR 6** for the case.

**Three mutation controls, both arms.** Each deletes one term and the failing bits name exactly
the rows that term feeds:

| Mutation | arm32 | m68k | The bits that went out |
|----------|-------|------|------------------------|
| drop the select's `and` | `0x1BFFBFFFFF` | `0x1BFFBFFFFF` | the two n < 32 arithmetic rows — without the mask the select always takes `B` |
| drop the logical third term | `0x1CFFFFFFFF` | `0x1C8FFFFFFF` | `U64 >> 33` and `>> 63` |
| drop the left third term | `0x1FFFFDFFFF` | `0x1FFFF93FFF` | `I64 << 33` |

A passing run returns `0x1FFFFFFFFF`, which the case states in its own header — the §3r lesson
about a bit that never setting looking exactly like a check that cannot pass.

**Both pair arms are now 8/17** (`x_pair_wide`, `x_shift` and `x_unsign` gained together),
floors raised to 8, and the catalog is at **182 rows** (arm64 74, arm32 55, m68k 53). The
first-refusal tally is down to one group:

```
6 IC_LEA   1 each: IC_DIV IC_FN_ADDR IC_STR_CONST
```

The local / memory group is the next batch: `IC_LEA`, `IC_DEREF`, the narrow widths in
assignment, `IC_STR_CONST` and `IC_FN_ADDR`. **An earlier draft of this paragraph said that
group unblocks six cases. It unblocks two** — see §3t: the count came from which ICs each case
*contains*, and three of the six refuse inside an IC that is already handled (`IC_ENTER`, for a
function with parameters), which no IC survey can see.

### 3t. The memory group, and three things the corpus could not see (2026-11-10)

`IC_LEA`, `IC_DEREF`, `IC_STR_CONST`, `IC_FN_ADDR` and the five access widths in `IC_MOV` /
`IC_ASSIGN`, on arm32 and m68k together. The lowering is the smaller half of this increment;
what it turned up is the larger.

**THREE MEMORY ENCODERS FOR FIVE WIDTHS ON arm32.** `ldr`/`str` and `ldrb`/`strb` are one
class (bit 22 is the width, offset ±4095); `ldrh`/`ldrsh`/`ldrsb`/`strh` are a **different**
class whose offset is only ±255 and is **split into two nibbles** either side of the operation
field; and there is no signed-byte or signed-halfword *store*, because a store does not extend.
rv64 does all five with one `funct3` and arm64 with one size field. m68k needs one encoder and
three opcode constants that are **not in size order** — byte 0x1000, long 0x2000, word 0x3000 —
and, more importantly, **has no zero-extending load at all**: a byte or word move into a data
register leaves the rest of the register untouched, so an unsigned narrow load must clear the
register first (`moveq #0`) and a signed one must follow the move with `extb.l` or `ext.l`.
Three arms, three shapes, one question.

**A POINTER'S HIGH HALF MUST BE ZEROED, AND THE BUG IT HIDES IS NOT THE DEREFERENCE.** A
pointer occupies a whole 8-byte slot with the address in its **low** half (§3p). `IC_LEA` that
leaves the high half as whatever was there still *dereferences* correctly — the deref reads the
low half — while every pointer comparison, and the pair add that implements `ptr + n`, reads
garbage. It is written out in both backends rather than left for the next lowering to find.

**AND THE DEREF HAS A HAZARD A ONE-REGISTER ARM CANNOT HAVE.** The address arrives in the
accumulator's low half, which is also where the loaded value's low half goes — so an 8-byte
load would use a base register that its own first load has already overwritten. arm32 moves the
address to a scratch first; m68k gets it for free, because the address has to be moved into an
**address register** to be dereferenced at all (M15 again).

**THE SIZING RULE CAUGHT TWO MORE ENCODERS.** `A32AdrAdd` and `M68LeaPC` both returned a
refusal *without emitting* when the displacement did not fit. During the sizing passes a label
is still a sentinel, so that silently changes the size of everything after it (§3q). Both now
always emit and only *report*, and `A32AdrAdd` also gained the backward direction (`sub rd, pc,
#imm`): a string literal is after the code and a function entry usually before it, so a
one-directional version refuses half the real cases.

**FINDING 1: THE ORACLE'S ONE-REFERENCE MODEL CANNOT EXPRESS A PER-ARM FACT, AND BYTE ORDER IS
ONE.** `x_mem.hc` asserts that a 16-bit store of `0x1234` leaves `0x34` at `+0` — true on four
arms and **false on m68k by design**, which is the whole reason a big-endian arm is in this
port. m68k returned `0x3fcff` against rv64's `0x3ffff`, differing in exactly the two
little-endian rows. Weakening the case to an order-independent assertion would have thrown away
the little-endian claim on the four arms where it holds, so the difference is **stated**
instead, in `tests/exec_oracle_differs.tsv`, and the runner prints `ok*` for a case that agrees
with its own stated answer rather than with rv64.

It is a claim in **both** directions, not a waiver: the stated value is compared exactly, so any
other deviation on that arm still fails, and a row whose value equals rv64's own answer fails as
**stale** — which is what happens when the case changes underneath the row or the arm stops
differing. Both controls were run: a row stating rv64's value prints `STALE-ROW`, and a row
stating a wrong value fails naming both numbers.

**FINDING 2: THE SIGNED NARROW LOAD WAS EXECUTED BY NOTHING, ON ANY ARM.** `x_narrow.hc` covers
narrow *return* types and `x_mem.hc` covers a store's *width* and the neighbours it must not
touch — but every narrow value either case reads back is small and positive, so the
sign-**extension** half of a typed load was never run. Measured, not guessed: making every
signed narrow load zero-extend on both pair arms left `x_mem` and `x_probe` **green**. A path
that three backends implement and nothing executes is a path that is right by assumption, so
`tests/x86/exec/x_narrow_load.hc` now asks — every width through a pointer and through a
**frame slot**, with the narrow type's sign bit set, each checked against the same bytes read
unsigned, and the last two rows arithmetic (`*bp + 1 == 0`, `*wp >> 1 == -1`) because an
extension that stops at the low word still *looks* negative there.

**FINDING 3: AND IT IMMEDIATELY FAILED ON THE ARM THAT WAS 17/17.** arm64 refused the new case
at `IC_ASSIGN`. `A64MemNarrow` only ever encoded the **scaled, unsigned** immediate form, whose
offset cannot be negative — and every local's offset from `fp` is negative. So **a narrow local
had never worked on arm64**, while every narrow access through a pointer (offset 0) did, and the
corpus contained no narrow local at all. `A64MemImm` has carried the `ldur`/`stur` fallback
since the first increment; the narrow encoder said "the unscaled signed forms are a second
encoding; not needed yet" and was wrong about which offsets exist. Seven new catalog rows, and
the arm64 refusal before the fix is the control.

**Where the arms stand** (`make cross-exec-oracle`, now **18** cases):

| Arm | Agreeing | Refused | Floor |
|-----|---------:|--------:|------:|
| x86-64 | **18/18** | 0 | 18 |
| rv32 | **18/18** | 0 | 18 |
| arm64 | **18/18** | 0 | 18 |
| arm32 | 11/18 | 7 | 11 |
| m68k | 11/18 | 7 | 11 |

*(Superseded by §3w: M8 and its two cases took the corpus to 20 and the pair arms to 14 and 15.
Left as it stood, because this section's argument is about the increment that produced it.)*

`IC_STR_CONST` and `IC_FN_ADDR` are **catalog-checked and not executed**: the cases that need
them (`x_str`, `x_fnptr`) refuse earlier, at `IC_ENTER` and `IC_CALL_INDIRECT`. They are stated
here as unrun rather than counted as working, and one is already known to be incomplete —
arm32's `add rd, pc, #imm` holds only a rotated 8-bit value, so an arbitrary string offset will
need a fixed-size two- or three-instruction form the moment M8 lets `x_str` through.

The first-refusal tally, re-measured, is now **M8 and three singles**:

```
3 IC_ENTER (a function WITH PARAMETERS -- M8)   1 each: IC_ADD_EQU IC_CALL_INDIRECT IC__PP IC_DIV
```

So M8 has become the wall it was predicted to be two increments early, and **the prediction was
right for the wrong reason**: it is the wall now because the memory group moved out of the way,
not because the first-refusal tally ever said so. The tally cannot see it at all — `IC_ENTER`
is a *handled* IC that refuses on a condition, and an IC survey only knows which ICs a case
contains. Every "what is left" count in §3q and §3s was measured that way, which is why one of
them said six cases and meant two.


**AND A FOURTH LITTLE-ENDIAN ASSUMPTION, IN THE PARAMETER SLOT.** Disassembling what arm64
already emits for a narrow parameter: the prologue spills the whole register
(`stur x0, [x29,#-16]`) and the body reads one byte **at the same address**
(`ldurb w9, [x29,#-16]`). That only agrees because the low byte of a little-endian 8-byte slot
is at offset 0. On m68k the low byte of a 4-byte slot is at **+3**, so the same shape reads the
wrong byte. m68k's slot is **8 bytes** (`g_slot = 8` in `be_m68k.c`), big-endian, `{hi@+0,
lo@+4}` — so the low byte of a parameter is at **+7**, and a body that reads one byte at the
slot's own address gets the **top byte of the high half**, which is 0 for every small positive
value and so would pass a corpus made of small positive values. That is why `KTypedLoad` puts
the high half at `+0` (§3t above) and why M8 must carry each parameter's **width**, not just its
index. Stated as what it is: a disassembly of
arm64's working code plus the frontend's shape. **Confirmed by M8 (§3w)**: m68k now runs
functions with parameters, and forcing its prologue back to a blind 8-byte copy kills exactly
the narrow rows and nothing else (`0xbc07`). The correction to the prediction is the slot size
— m68k's is **8 bytes** (`g_slot`), big-endian `{hi@+0, lo@+4}`, so the low byte is at **+7**
and a body reading one byte at the slot's own address gets the top byte of the HIGH half.

### 3u. Which ICs are x86-isms, measured — and what the first counts got wrong (2026-11-10)

Asked directly: does the IC set carry x86-isms like `IC_LEA` that have to go? Counted rather
than read, because the answer is not where the names point. **Every count in the first version
of this section was a `grep` upper bound presented as a measurement; they are corrected below,
and the method that produced them is named each time, because a wrong number in a plan is worse
than no number.**

**THE NAME TABLE, WHOLE.** 132 ICs; **14** carry a machine mnemonic:

| Group | Names | Verdict |
|-------|-------|---------|
| shared by all five ISAs | `IC_MOV` `IC_SHL` `IC_SHR` `IC_JMP` `IC_RET` `IC_CALL` | keep — rv has `mv`/`j`/`ret`, m68k `move`/`bra`/`rts`, ARM `mov`/`b`/`bl` |
| **x86-only** | `IC_LEA` `IC_RBP` `IC_INT` `IC_CLI` `IC_STI` `IC_PUSHFD` `IC_POPFD` `IC_PAUSE` `IC_HLT` | **9 names, and the step that renames them is X-L0** |
| **RISC-V-only** | `IC_RAW_RV` | **this port's own ISA-ism**, the same mistake inherited from the other direction |

That table is what reading all 132 names gives. A **regex** gives seven: the first pass pattern
had no register names, so it missed `IC_RBP` — an x86-64 register — and `IC_INT`, x86's
software-interrupt mnemonic, both of which a reader spots immediately. A name audit done by
grep misses exactly the names whose spelling you did not already suspect.

`IC_LEA`'s *operation* really is neutral — `acc = fp + frame_offset`, which every arm lowers, and
`lea` is **m68k's own mnemonic** for exactly that. That is why the first version of this section
concluded "a name, not an x86-ism" and stopped. It is also the weakest member of the list, and
stopping there missed the larger naming surface: **`rip` (332) and `prip` (194) — 526
occurrences in neutral host code**, for the emit pointer. There is no x86-64 register in this
compiler and no m68k register called `rip`.

**Where those 526 are matters, and "every emitter signature on all five arms" is wrong**:

```
497  host/compiler.c          7  be_x86.c   7  be_arm64.c   6  be_m68k.c   6  be_arm32.c
  3  backend/target_backend.h  1 each: rv32_lift.{c,h}, lexer.c
```

**94% of it is `host/compiler.c`**, the rv64 emitter that descends from the x86 one. The four
newer backends carry six or seven each, and their own helpers (`A64W`, `A32AdrAdd`, `M68W`) take
`r`. So this is one file's rename plus a seam, not a five-arm sweep — a materially smaller and
better-targeted job than the first count implied.

**THE SOURCE LANGUAGE ADMITS x86 STATEMENTS**, so `host/parser.c:5418` maps the barewords `CLI`,
`STI`, `PUSHFD`, `POPFD`, `HLT`, `PAUSE` and `NOP` straight to ICs. Two different numbers get
confused here and only one of them is a fact about the port:

Counted by **walking the `.hc`/`.hh` sources**, skipping `asm{}` bodies and `//` comments, over
`Kernel/`+`Compiler/`+`Adam/` (`tests/scripts/` has no copy of this; the walker is 30 lines):

| word | **statement** | inside an `asm{}` body | in a comment |
|------|--------------:|----------------------:|-------------:|
| `CLI`    | **113** | 16 | 1 |
| `POPFD`  | **113** | 14 | 0 |
| `PUSHFD` |  **98** | 11 | 0 |
| `PAUSE`  |  **39** |  2 | 0 |
| `HLT`    |   **6** |  2 | 7 |
| `STI`    |   **1** |  5 | 0 |
| `NOP`    |   **1** |  0 | 3 |

**371 statements**, and the distribution is the interesting part: `POPFD` equals `CLI` exactly,
`STI` occurs **once**, and `HLT` six times. The kernel does not re-enable interrupts with `STI`;
it restores them with `POPFD`. A plan that treated the six barewords as comparable work would
have been planning mostly for `CLI`/`POPFD`/`PUSHFD`.

**`grep` gets this wrong in BOTH directions and the first version of this section was caught by
both.** Too high, because the trees hold `Compiler/OpCodes.DD` — the x86 **opcode table**, where
`STI` is the FPU stack register `ST(i)` — plus comments and the bodies of dropped x86 blocks.
And too **low**, because many `.HC` files are DolDoc and contain control bytes, so `grep` calls
them binary and collapses each to one line: `grep -rw PUSHFD` gives **89** where `grep -arw`
gives **110**. `Compiler/Compiler.BIN`, a compiled binary, matches too.

The first version's retraction was also wrong about which grep was at fault. `CLI` as 106 was a
`-w` count over `Kernel/`+`Compiler/`+`Adam/`; 109 is the same `-w` count **with `Demo/` added**.
The grep that lacked `-w` — and so matched `CLICK` and `CLIP` — was the **adjacency** one below.
Correcting a number is not the same as correcting the reason, and getting the reason wrong leaves
the next measurement exposed to the same mistake.

**THE NUMBER THAT IS A FACT IS THE COMPILE-TIME ONE.** `HOLYC_ASM_SKIPS=1` on the unit
`make hc-repl` builds drops **15** constructs, by file and line:

```
12 x86 asm{} block(s): StrA.HC:20 Sched.HC:54 Mem/PageTables.HC:1 Mem/MAllocFree.HC:1
                       KExcept.HC:1 SerialDev/Keyboard.HC:1 KTask.HC:121 KTask.HC:141
                       PCIBIOS.HC:1 KMain.HC:229 Compiler/Templates.HC:1 Compiler/CMisc.HC:11
 2 CLD:                SerialDev/Keyboard.HC:413  SerialDev/Mouse.HC:92
 1 MOV_RAX_CR2:        KDbg.HC:628
```

**rv64 ALREADY LOWERS THE WHOLE GROUP** — `EmitSysIntrinsic` (`host/compiler.c:1126`) gives
`CLI` → `csrci mstatus,8`, `STI` → `csrsi mstatus,8`, `PUSHFD` → `csrr t0,mstatus` parked on
`sp`, `POPFD` → unpark + `csrw mstatus,t0`; `HLT` → `wfi` (2595) and `PAUSE` → `nop` (2582). So
these statements are **not unimplemented**: they have a per-arm meaning on one arm, under an x86
name. What is missing is a neutral spelling and the other four arms — and the parking has
**already cost this port a bug**. `FnParksFlags` (`host/compiler.c:1521`) exists because `PUSHFD`
pushes a slot `stack_depth` does not track, so `IC_END_EXP`'s exact `sp = s0 - frame` restore
silently ate `Spawn`'s and `TaskExe`'s saved `mstatus`. **That is the portability wart in this
group, and it has nothing to do with the name.**

**THE `PUSHFD`/`POPFD` PAIR, RE-MEASURED.** A FLAGS doubleword is not a value any other ISA has,
so what the pair *means* decides whether it is portable at all. Counting statement sites with
comments stripped and the following statement resolved across lines:

* **98** `PUSHFD` **statements** (`asm{}` bodies and comments excluded).
* **96** are immediately followed by `CLI`.
* The **2** exceptions are `Kernel/Job.HC:88` and `:135` — the same save/disable/restore idiom
  with statements in between, **including a `Spawn()` call**.

An intermediate version of this count said 109 and 99, from a walker that stripped comments but
**not** `asm{}` bodies; the 10 non-`CLI` sites it reported were 8 x86 asm bodies plus these 2.
Same answer, worse denominator.

**AND THE SHAPE PER FUNCTION, WHICH DECIDES WHETHER A FRAME TEMP WORKS.** Of 7,039 top-level
blocks, exactly **96** hold the pair:

| shape | functions |
|-------|----------:|
| 1 `PUSHFD`, 1 `POPFD` | 79 |
| 1 `PUSHFD`, **2** `POPFD` | 15 |
| 2 `PUSHFD`, 2 `POPFD` | 2 |

**Zero functions hold a `POPFD` with no `PUSHFD`**, so the token never crosses a frame; the two
double-`PUSHFD` functions (`Kernel/KMisc.HC:99`, `Adam/Ctrls/CtrlsA.HC:58`) are **sequential, not
nested**, so one slot per frame is enough everywhere. And the 15 one-push-two-exit functions are
the positive argument for a frame temp over a stack push: a temp is **idempotent** across several
exits where a pop is not, which is the exact hazard `FnParksFlags` was written to dodge.

Two design facts fall out, both measured: nothing reads the flags word **as a value**, so the pair
can be an *opaque interrupt-state token*; and the token must **survive a call**, which is exactly
why rv64 parks it and why the parking cannot simply be deleted without a frame slot to replace it.
The first version of this section said "52 of the 60 `PUSHFD` sites", from the `-w`-less grep
above — both numbers were wrong, and the conclusion they supported happens to be right for a
stronger reason than the one given.

**AND TWO ICs ARE SIMPLY DEAD**: `IC_PUSH_REGS` and `IC_POP_REGS` (0x58, 0x59) appear nowhere but
`host/ic_names.inc` — emitted by nothing, lowered by nothing, on any arm.

**The portability hazards that have actually cost this port time carry no x86 name at all**:
`IC_EVAL_DROP`'s operand is a byte count (§3o), `IC_ENTER`/`IC_CALL` assume argument *i* arrives
in register *i* (M8, §3t), and `IC_RAW_RV` puts **RISC-V** words in the neutral stream (M5, 984
occurrences) — the same mistake as an x86-ism, made by this port rather than inherited from
TempleOS.

### 3v. Cleaning out the x86-isms: the plan (2026-11-10)

The goal is not a neutral-looking IC list. It is that **a developer or a student can take one
line of HolyC and see exactly what it becomes on five machines — and that the compiler says so
when it cannot.** Every step below is scored against that.

**THE SURFACE, MEASURED** (§3u has the method, and says which of its own earlier numbers were
grep artefacts):

| # | Layer | What it is | Measured |
|---|-------|-----------|---------|
| L0 | IC and emitter **names** | 9 x86-only IC names, 1 RISC-V-only (`IC_RAW_RV`), and `rip`/`prip` for the emit pointer — 94% of it in `host/compiler.c` | 10 names + **526** sites |
| L1 | System **statements** → ICs | `CLI` `STI` `PUSHFD` `POPFD` `HLT` `PAUSE` `NOP`: portable operations under x86 names, **already lowered on rv64** | **371** statements; 96 of 98 `PUSHFD` are critical sections |
| L2 | x86 barewords **dropped by name** | `CLD` `STD` `WBINVD` `INVD` `MOV_RAX_CR2/3` `MOV_CR2/3_RAX` — semantics discarded, but **recorded** | 8 spellings; 3 sites + 12 blocks in the hc-repl unit |
| L3 | The **all-caps catch-all** | an unknown ALL-CAPS name at statement start, under three guards; also recorded | bounded — see below |
| L4 | `asm{}` → `IC_RAW_RV` | **RISC-V** words planted in the *neutral* IC stream | 984 words / 100 blocks; **72 words privileged**, **63 blocks candidate-convertible** |

**L3 IS NOT UNBOUNDED.** The first version of this plan said it was, from a `sed` that stopped
mid-branch at `host/parser.c:5440`. Read whole (5437–5486), the catch-all fires only when the
name has **no hash entry** (so never a global), **`SymbolLookup` does not know it** (so never a
local), it is **all upper case**, and the next token is **not** one of `(` `=` `;` `.` `->` `,`
`)` `++` `--` or any of the eleven compound assignments. It then calls `HolyAsmSkipNote`, so the
line is **recorded, not silent**. Its real cost is narrower and still real: an *undeclared*
all-caps name becomes a dropped line instead of an error.

So **L2 and L3 are a defect of loudness, not of silence** — the record exists and nothing gates
it — and **L4 is the same mistake as an inherited x86-ism, committed by this port.**

#### X0 — make the record a gate (it already is a report) — **DONE 2026-11-10**

The first version of this plan said "none of it is reported". That was wrong:
`HOLYC_ASM_SKIPS=1` has printed file, line and construct for every drop since the registry
landed (`host/main_stub.c:315`), and `docs/ASM_PORTABILITY.md` documents it.

**What is actually broken is its one consumer.** `tests/scripts/run_repl_unmatched_smoke.sh:282`
captures the output and then prints it only `if grep -qi 'skip'` — and **no line of that output
contains the word "skip"**. The header says "dropped"; the rows say "asm{} block", "CLD",
"MOV_RAX_CR2". Measured: `grep -ci skip` on the real 16-line output is **0**.

**It has never been able to match, and that is from the history rather than from today's tree.**
The note said "asm block(s) **skipped**" until `3dfe519f` reworded it to "construct(s)
**dropped**" at 06:50 on 2026-09-26; the predicate was written in `3fefabc3` at 19:00 **the same
day**, twelve hours later. The one gate wired to the registry has never printed a row, and the
reason it reads plausibly is that it was copied from a world that had ended that morning.

**What was built**, which differs from this plan's first draft in three places:

* `make asm-skip-manifest` pins **the SET, not a count** — `tests/asm_skips.tsv`, 28 rows across
  two units, keyed on unit + file + construct + label and never on line number. A count ceiling
  passes on the day one drop is fixed and another appears, which is the regression it is for.
* **Both directions fail**, named differently: a row not pinned is a REGRESSION, a pinned row
  that no longer happens is PROGRESS whose row must be deleted. The second fails on purpose,
  because a manifest that keeps stale rows would welcome the drop back in silence.
* **No known/unknown column.** It would be a second copy of `host/parser.c`'s opcode list, in a
  file this session may not edit, and a copy that cannot be checked against its original is a
  claim rather than data.
* **The self-test runs first** (three fixtures, 0/1/2 known drops) and demands the compiler's own
  header count equal the rows this script parsed. Two components agreeing about a number is the
  cheapest check that they are still talking about the same thing — and its absence is exactly
  what let the broken predicate live.
* **Five controls** (`make asm-skip-controls`), on scratch copies, never the tracked tree. The
  first version had only four and **two of them were vacuous**: their scratch manifests held
  absolute paths while the gate normalises against its root, so no row could match and a tree
  that agreed perfectly was reported as both REGRESSION and PROGRESS. That is why **control 0
  now asserts the gate PASSES a tree that agrees** — until something passes, no "it failed"
  result means anything.
* The smoke's predicate is fixed, and the control for the fix is the real unchanged report: the
  old predicate prints nothing on it, the new one prints all 16 lines.
* **Why first** it needs no change to the off-limits parser, and every later phase is scored
  against its number. For a student it is the honest first page: *here is exactly what your
  compiler is pretending not to see.*

#### X-L0 — rename what is named after one machine

Asked for by name, and the step the first version of this plan declined. Three names with
neutral semantics was the wrong count; reading all 132 IC names gives **9** x86-only ones, plus
`IC_RAW_RV` from the other direction, plus 526 `rip`/`prip` sites concentrated in one file.

* **ICs** `IC_LEA`→`IC_FRAME_ADDR`, `IC_RBP`→`IC_FRAME_PTR`, `IC_INT`→`IC_TRAP`,
  `IC_CLI`/`IC_STI`→`IC_IRQ_DISABLE`/`IC_IRQ_ENABLE`,
  `IC_PUSHFD`/`IC_POPFD`→`IC_IRQ_STATE_PUSH`/`IC_IRQ_STATE_POP`, `IC_HLT`→`IC_WAIT_FOR_IRQ`,
  `IC_PAUSE`→`IC_SPIN_HINT`, `IC_RAW_RV`→`IC_ASM_WORD`. `host/ic_names.inc` is the single mapping
  table, so the IC half is one header plus a mechanical `sed`.
* **Emitters** `rip`/`prip` → `pc`/`pcp` (*not* `ppc`, which reads as PowerPC), 526 sites — but
  **497 of them are `host/compiler.c`** and the four newer backends hold six or seven each
  (§3u). So this is one file's rename plus the `target_backend.h` seam, not a five-arm sweep. It
  is still the half that matters for reading the code: there is no register called `rip` on any
  machine this compiler targets.
* **Gate** `codegen-bytediff`'s 891 rows and `make encoder-check`'s 205 rows must **not move**. A
  rename that changes a byte is not a rename.
* **Note, kept from the earlier objection:** six of the fourteen mnemonic-named ICs (`MOV` `SHL`
  `SHR` `JMP` `RET` `CALL`) are shared by all five ISAs and renaming them buys nothing, and
  `IC_LEA` is the weakest member of the list it does belong to, because `lea` is m68k's own
  mnemonic for that operation. It is also the first name a reader asks about, which is the point.
* **Cost** concentrated in `host/parser.c` — sequence against that file's other work, and never in
  the same commit as a behaviour change.

#### X1 — lower the system group on five arms

Not "give them a meaning": rv64 has one (§3u). The work is the other four arms, the neutral
spelling, and **removing the parking**.

* The group: `IRQ_DISABLE`, `IRQ_ENABLE`, `IRQ_STATE_PUSH`, `IRQ_STATE_POP`, `WAIT_FOR_IRQ`,
  `SPIN_HINT`, `TRAP_TO_SYSTEM`, `CACHE_SYNC`, `ADDRESS_SPACE_SET`, `FAULT_ADDR_GET`.
* **The x86 barewords stay as source-level aliases.** The language *has* x86 instruction
  statements; a port that deletes them is less honest, not more portable. Not one line of HolyC
  changes.
* **`IRQ_STATE_PUSH`/`POP` carries an opaque token** — measured in §3u, not chosen: 96 of 98
  statements are a critical-section bracket, the 2 that are not are the same idiom spread out, and
  nothing reads the value. Each arm picks its own token (`mstatus.MIE`, `DAIF`, `SR`), **nothing
  may inspect it**, and it must **survive a call** (`Kernel/Job.HC:88`).
* **The measurable is that `FnParksFlags` disappears**, and §3u's per-function census says one
  frame temp is enough to do it: no function nests the pair, none holds a `POPFD` without a
  `PUSHFD`, and the 15 one-push-two-exit functions are precisely where a temp beats a pop. A
  lowering that keeps the parking has not done the portable thing.
* Delete `IC_PUSH_REGS` / `IC_POP_REGS`: dead, present only in `ic_names.inc`.
* **Gate** extend `make arch-neutral-check` — which already forbids `tgt->arch ==` — to forbid an
  x86 mnemonic as an IC *name* in neutral code, which also locks X-L0 in.

#### X3 — a witness per privileged operation

The encodings are the easy half. The hard half is that **you cannot observe `CLI` from a return
value**, so each operation needs a driver that only moves when it really happened:

* `IRQ_DISABLE`/`IRQ_ENABLE`: arm a timer, disable, spin past the deadline, assert the handler did
  **not** run; enable, assert it **did**. A lowering that no-ops in either direction fails.
* `WAIT_FOR_IRQ`: the same timer with the spin replaced by the wait — the case **hangs** if the
  instruction is a no-op, so the harness timeout *is* the assertion and must be stated as one.
* `ADDRESS_SPACE_SET` / `CACHE_SYNC`: two pages with different contents, switch, read. Needs the
  MMU, which arm64 and arm32 already bring up (§3q).
* Each lands with a mutation control: make the lowering a no-op and the case must go red.

#### X2a — most of the escape hatch is not an assembly problem

> **Superseded in part by §3ao (2026-11-13).** The portable HolyC for most of the candidate
> list already exists in `bootstrap/seed/str.hc`, so X2a is a RECONCILIATION, not a rewrite —
> and the asm and the HolyC disagree, with the HolyC matching stock TempleOS. The candidate
> count below also predates putting atomics in the privileged predicate.

`asm{}` assembles native RISC-V and plants `IC_RAW_RV` in the neutral stream: 984 words in the
unit `make hc-repl` builds. **Classified by opcode field rather than counted**, what those words
do changes the plan:

| group | words | | group | words |
|-------|------:|-|-------|------:|
| OP-IMM | 377 | | OP (reg ALU) | 62 |
| JALR | 142 | | **SYSTEM (CSR/wfi/mret)** | **59** |
| STORE | 80 | | JAL | 31 |
| BRANCH | 76 | | **AMO** | **10** |
| FP-OP | 75 | | **FENCE** | **3** |
| LOAD | 65 | | LUI / AUIPC | 4 |

**Only 72 words (7.3%) are privileged or atomic.** But *what an opcode is* does not say whether
a **block** can be HolyC — a trap entry is sixty `sd`/`ld` and one `mret`, and none of it can be.
So the blocks were walked too, over the unit's real include closure (**284 files**, resolved the
way the compiler resolves `"/Kernel/…"` and extension-less `.PRJ` includes):

| | blocks | source lines | privileged lines |
|---|------:|-------------:|-----------------:|
| x86-majority blocks (dropped, or guarded out) | 16 | 2,771 | — |
| **RISC-V blocks** | **100** | **899** | **67 (7.5%)** |

899 source lines against 984 emitted words is the pseudo-instruction expansion (`li` of a wide
value, `la`), and the two methods agreeing on the privileged share — 7.3% of words, 7.5% of
lines — is the cross-check that the classification is not an artefact of either.

**Per block**, requiring *no privileged or atomic op* **and** *a last instruction of `ret`/`jr`/
`jalr`* — a necessary condition, not a sufficient one — the candidates are **63 blocks / 590
lines, 66% of the RISC-V asm**, and they are concentrated:

| file | lines | blocks | privileged | candidate |
|------|------:|-------:|-----------:|----------:|
| `Kernel/Arch/riscv/ArchUtils.HC` | 631 | 64 | 17 | **54 blocks / 538 lines** |
| `Kernel/RVWinSerial.HC` | 157 | 4 | **45** | **0** |
| `Kernel/StrA_RV.HC` | 40 | 6 | 0 | 6 blocks / 40 lines |
| 13 others | 71 | 26 | 5 | 3 blocks / 12 lines |

`RVWinSerial.HC` is the counterexample that keeps the test honest: 157 lines, 45 of them
privileged, **nothing convertible**. And `Arch/riscv/ArchUtils.HC` is 91% of the opportunity, so X2a is
really one file.

An earlier version of this section put the per-file table over `Arch/riscv/ArchUtils.HC`,
`bootstrap/boot_runtime.hc`, `bootstrap/seed/csr.hc` and `bootstrap/seed/trap.hc` — 1,756 lines,
**190 privileged**. Those `bootstrap/` files contribute **nothing to this unit**: the table was
measured over a different corpus than the 984 words it was explaining, and three of its four
files are in a tree another session owns. It also claimed "89% is HolyC written in assembly",
which is the opcode share, not the block share. **66%, by a stated per-block test, is the number
that means what the sentence says.**

* **Deliverable** move the candidate lines into HolyC and let five backends compile it, one
  block at a time, `Arch/riscv/ArchUtils.HC` first. **Started — §3aq (`StrCat`, 984 → 971) and §3ar (the `_extern` string group, 971 → 873).** No new assembler, measurable commit by commit (blocks
  moved, `IC_RAW_RV` count down), and each move checkable against the bytes it replaces. A block
  that passes the test and still cannot be HolyC — because it reads `sp`, or depends on a
  register ABI HolyC does not expose — is a finding to record, not a failure of the step.
* **Gated on M8.** arm32 and m68k must be able to compile ordinary HolyC before 590 lines of it
  can move there — this step buys portability only once the arms that need it exist.
* **Gate** `codegen-bytediff` on rv64 for the functions that change, and the exec oracle for the
  rest.

#### X2b — the residue needs per-ISA blocks (this is **M5**)

Trap entry and exit, context switch and the CSR sequences cannot be HolyC. For those:

* `asm{}` grows a **target selector**. A block that **names this target** and will not assemble
  **refuses by name**, with file and line — X0's rule applied to the hatch itself.
* **A block with no variant for this target keeps today's behaviour: dropped and recorded.**
  Saying "refuses" without that distinction would stop the kernel compiling the moment it landed,
  because the 12 stock x86 blocks rv64 drops today name no target at all. The difference between
  the two cases is the whole content of the selector: *I was asked for this machine and failed*
  is a bug; *nobody wrote this machine's version* is a row in X0's manifest.
* **There is no "five assemblers", and the first version of this plan was wrong to build on one.**
  It claimed the block could be "assembled at emit time by the target's own assembler, which every
  backend now has". Measured: x86 has a text assembler (`host/backend/x86/x86_asm.c`), RISC-V's
  lives in `host/parser.c`, and **arm64, arm32 and m68k have encoder functions plus a 205-row
  catalog and cannot parse a mnemonic at all**. Writing three more text assemblers is a larger
  project than this port needs and should not be a plan's centrepiece. The residue after X2a is
  **~309 lines across 37 blocks**, most of it one serial driver and the CSR sequences, which is a
  small enough target to hand-write per arm.
* **Gate** rv64's bytes must not move while the path changes underneath them —
  `codegen-bytediff`, 891 rows, exists for exactly this.

#### X4 — the teaching surface

* `make asm-tour FILE=… LINE=…` — one line of HolyC, its ICs, and five arms' bytes with
  disassembly side by side, from tools that already exist (`HOLYC_IC_TRACE`, `--encoder-catalog`,
  the oracle's per-arm compile). **This is the teaching centrepiece**, not X2: it shows what one
  line becomes on five machines without anyone writing another assembler.
* The guest `Compiler/` tree mirrors `host/backend/`. Today it is **parallel files**
  (`Asm.HC`/`Asm_RV.HC`, `BackA.HC`/`BackA_RV.HC`, …), which teaches the wrong lesson — that a
  second ISA is a second copy. Same seam as the host's vtable, same argument as §3c.
* A document that **starts from X0's manifest**: every place the compiler cannot yet say what the
  machine does, with the count going down commit by commit.

#### Order, and why

**X0 → X-L0 → X1 → X3 → X2a → X2b → X4.**

X0 first: it is the only step needing no parser change, and it is the number every later step is
scored against. X-L0 and X1 next and in that order, back to back, because both visit
`host/parser.c` and a rename must never share a commit with a behaviour change. X3 immediately
after X1, because a privileged lowering with no witness is a claim, not a result. X2a waits for
M8 — it has nowhere to move 590 lines of computation until arm32 and m68k can compile ordinary
HolyC. X2b is M5. X4 last, because it presents what the others established.

**What this is not:** a product track for TempleOS-on-x86 (§8); or a reason to remove x86
statements from HolyC.

### 3w. M8: the argument layout the two pair arms share, and X0's gate (2026-11-10)

**THE CONVENTION, AND WHY NOTHING TRAVELS IN A REGISTER.** The frontend gives every argument
one 8-byte slot and assumes argument *i* arrives in register *i*. On a 32-bit arm an `I64` is a
register PAIR, so argument 1 would already be `(r0,r1)` and four argument registers would hold
two arguments. Rather than invent a register mapping per arm, **the caller's pushed eval-stack
slots ARE the callee's incoming argument block**: the callee frames BELOW them, copies each
slot into the frame slot the frontend already computed, and the CALLER pops the block after the
branch. m68k's ABI passes everything on the stack anyway, so stack-only is the shape the two
pair arms share — which is the whole reason they are brought up together (§3a).

| | arm32 | m68k |
|---|---|---|
| what the call pushes | `bl` pushes **nothing** | `jsr` pushes **4** bytes of return address |
| so the block starts at | `[fp + 0]` | `[fp + 4]` |
| argument *i* is at | `+ (n-1-i)*8` | `+ (n-1-i)*8` |
| the copy | **8 bytes, every width** | **the parameter's own width** |

The DELTA is written out in each arm rather than shared, because a shared constant hides which
arm the 4 belongs to.

**THE SECOND ROW OF THAT TABLE IS THE FINDING.** The caller pushes 8 bytes; the body reads a
narrow parameter with a typed access **at the slot's own address**. Little-endian puts the low
byte there, so arm32 can copy the whole slot for every width. Big-endian puts the **top** byte
there, so a blind copy hands `U8 a` the most significant byte of the eight — which is 0 for
every small positive value, and therefore passes a corpus made of small positive values. This
is the fourth little-endian assumption the 68k probe has found in code that is supposed to be
neutral (§3n, §3t).

**THE WIDTH COMES FROM THE IC STREAM, AND REFUSES WHEN IT CANNOT.** `IC_ENTER` carries only
counts, so `KParamWidth` walks the body the way `O1LoadMapFromFun` already does and reads the
type off the ICs that address that frame slot. The set of such ICs is **closed and stated**:
`IC_MOV`, `IC_ASSIGN` with `ICF_FRAME_SLOT`, and `IC_LEA`. Matching on `ic_data` alone would be
wrong — `IC_IMM_I64` keeps a *value* there, so an immediate equal to the offset would collide.
It refuses by name in the two cases the stream does not answer: the parameter's **address is
taken** (the width lives in the pointee type, which `IC_LEA` does not carry — correct for an
8-byte parameter, silently wrong for a narrow one, and nothing distinguishes them), and **two
reads disagree**. A parameter nothing references gets the 8-byte copy, which is right because
nothing reads it.

**THE CASES.** `tests/x86/exec/x_call_args.hc` (**0xFFFF**, all five arms) and
`x_call_args8.hc` (**0x7** when written, four arms; x86-64 refused it by name — §3z lowers
that and the case is **0x1F** on all five now). Every multi-argument row is
**asymmetric** — `a - b - c`, never `a + b + c` — because a block read backwards is invisible
to interchangeable arguments. The narrow rows use values whose **low byte differs from the sign
fill** (`-128`, `0x5A`, `0x5A5A`), never `-1`: every byte of `-1` is `0xFF`, so a blind copy on
a big-endian arm returns `-1` correctly and proves nothing. Between them the rows cover every
width, **mixed widths in one call** (a prologue that picks one width for the whole block is the
easiest wrong fix and fails only here), a callee with locals, a parameter written before it is
read, a parameter never read (observed through its neighbour), a call as an argument, and
two-argument recursion — which is where a caller that forgets to pop drifts one slot per level.

**x86-64's SIX ARGUMENT REGISTERS split the case in two.** Its backend refuses a seventh by
name, and a refusing row refuses the whole case, so seven and eight live in their own file. The
refusal is then a stated fact in the tally rather than a surprise.

**THE CONTROLS, AND THEIR SIGNATURES.** Four mutations, each required to turn the cases red —
and *which bits* die is itself the evidence that the rows measure what they claim:

| mutation | `x_call_args` | what survives |
|----------|--------------:|---------------|
| index swapped on arm32 (`i` for `n-1-i`) | `0x1f9` | the one-argument rows only |
| index swapped on m68k | `0x1f9` | the same, on the other arm |
| m68k DELTA 4 → 0 | `0x0000` | nothing — every slot is off by half a slot |
| **m68k typed store → blind 8-byte copy** | **`0xbc07`** | **everything except the six narrow rows, the mixed-width row and the write-before-read row** |

The last is the one that matters: a blind copy is the implementation anyone writes first, it
passes every `I64` row on both pair arms, and `0xbc07` is exactly the set of rows built to
catch it. On `x_call_args8` the same mutation gives `0x3` — `Seven` and `Eight` are all `I64`
and survive; `EightNarrow` is the only row that dies. A corpus of `I64` arguments would have
called this lowering correct.

The mutations were each verified APPLIED (`git diff --numstat`) before the run, because a patch
that fails to apply runs the suite on clean code and comes back green ([[mutation-must-be-
verified-applied]]), and the two backends were restored from pre-mutation copies and diffed
afterwards rather than trusted.

**AND THE WIDTH SCAN HAD AN rv64-SHAPED DEPENDENCE, FOUND BY RUNNING IT WITH O1 OFF.**
`IC_MOV` is **not emitted by the frontend at all**: `IcOptFrameAccess` REWRITES `IC_LEA +
IC_DEREF` into it, carrying the type across — and only when O1 is on **and** the offset fits
RISC-V's 12-bit `ld` displacement. A first version of `KParamWidth` looked only for `IC_MOV`,
which made **this arm's entire argument layout depend on an rv64-shaped optimisation**: under
`HOLYC_NO_OPT=1` — the codegen-bisect flag [AGENTS.md](../AGENTS.md) tells people to reach for —
m68k refused *every* function with parameters, and on a large frame it would have refused
anyway. Reading the pair the optimiser *would have* fused removes the dependence. The frontend's
own predicate for a frame-slot marker (`IcHoldsLocalMarker`, `host/parser.c:2160`) is `IC_LEA`
or an `ICF_FRAME_SLOT` `IC_ASSIGN`, so the closed set covers it and adds the IC that appears
later.

**What still refuses with O1 off**: a function that **assigns to** a parameter. Without
`IcOptFrameAccess`'s second mode the store is `IC_LEA`, the RHS, then a plain `IC_ASSIGN` with
the address on the eval stack — the width is recoverable only by tracking that stack, which is
the fusion's own job. Reads of every width work. No gate is affected: `codegen-bytediff` runs
its `HOLYC_NO_OPT=1` arm on **rv64 only**.

**AND THE NEXT IC WILL WIDEN THIS.** `a++` on a parameter goes through `IC_LEA` followed by
`IC__PP`, not `IC_DEREF`, so m68k refuses it **at `IC_ENTER`, before `IC__PP` is even reached**
— measured, not predicted. arm32 refuses at `IC__PP`. So the moment `IC__PP` lands (it is one
of the four remaining first-refusals), **m68k will refuse every function that modifies a
parameter** while arm32 compiles it. The fix belongs with that IC: `IC__PP` on a frame slot
carries its own type, so it joins the closed set rather than falling through to the
address-taken refusal.

**THE TWO REFUSALS, CHECKED BY HAND**, since a refusing row would cost its whole case:
`Nine(...)` refuses on both pair arms with the `n <= 8` message, and a parameter whose address
is taken refuses on m68k alone — arm32 compiles it, which is right, because its 8-byte copy is
correct for every width.

**WHERE THE ARMS STAND** (`make cross-exec-oracle`, now **21** cases):

| Arm | Agreeing | Refused | Floor | Change |
|-----|---------:|--------:|------:|--------|
| rv32 | **21/21** | 0 | 21 | +3 (the three new cases) |
| arm64 | **21/21** | 0 | 21 | +3 |
| x86-64 | 20/21 | 1 | 20 | +2; `x_call_args8` refuses by name at a seventh argument |
| **m68k** | **16/21** | 5 | 16 | **+5**: `x_call`, `x_str`, and all three new cases |
| **arm32** | **15/21** | 6 | 15 | **+4**: `x_call` and all three new cases |

`make x86-exec-oracle` reports the same 20/21 for that arm, which is worth one line because
the two runners sharing a tally is exactly how this table was briefly wrong: run CONCURRENTLY
they destroy each other's harness objects in `build/execoracle` and report 53 disagreements and
five arms below floor. The tell was an impossible number — `x86-64 31/21 agree` — not any
per-case row. When a gate's summary cannot be arithmetic, suspect the harness; when it blames
every arm at once, suspect something shared.

`x_call` had been refusing at `IC_ENTER` since the pair arms were registered, so none of its
thirteen rows had ever run on either. m68k also picked up `x_str`; **arm32 did not**, and the
reason was predicted two increments ago — `add rd, pc, #imm` holds only a rotated 8-bit value,
so an arbitrary string offset needs a fixed-size two- or three-instruction PC-relative form.
That is now the only case the two pair arms disagree about.

The first-refusal tally is four ICs and one message, the same on both arms:

```
IC_ADD_EQU (x_compound)   IC_DIV (x_div)   IC_CALL_INDIRECT (x_fnptr)   IC__PP (x_incdec)
x_narrow: "narrowing a RETURN value to its declared type needs the pair's high half recomputed"
```

**A VARIADIC CALLEE WAS A COMMENT, AND IS NOW A CASE.** Both backends' `IC_CALL` comment says
that popping in the caller "is what lets one convention serve a callee whose argument count only
the caller knows" — written before any varargs call had been compiled for those arms.
`x_varargs.hc` is the evidence: **0x7D7 on all five arms**, with two call sites of *different*
arity, because a caller that pops a fixed count instead of its own `argc` is right for every
call of one arity and wrong the moment two meet. (HolyC lowers a variadic callee to synthetic
`argc`/`argv` parameters and the caller stores the extras in a temp, so the block needs no
special case — which is exactly the kind of "needs no special case" worth running once rather
than believing.)

**AND X0 LANDED BESIDE IT** (§3v). `make asm-skip-manifest` pins the SET of dropped x86
constructs — 28 rows across two units — keyed on unit + file + construct + label, never on line
number. Both directions fail: a drop that is not pinned is a REGRESSION, and a pinned drop that
stopped happening is PROGRESS whose row must be deleted, because a manifest that keeps stale
rows would welcome the drop back in silence. `make asm-skip-controls` breaks it four ways on
scratch copies. The gate's own self-test runs first and demands that the compiler's header
count equal the rows this script parses — which is exactly the failure the step was built
around, the one consumer that greps its output for a word that output has not contained since
twelve hours before that grep was written.


### 3x. The rest of the pair arms' call surface, and a parameter that is written (2026-11-10)

M8 proved a parameter **arrives**. The cases after it needed four more ICs on both 32-bit
arms, and writing them turned up one thing the corpus had never asked about.

**arm32's PC-relative address was a one-word form that could not reach anything.** `add rd,
pc, #imm` carries an 8-bit **rotated** immediate, so it refused any string literal more than a
rotated constant away from its own instruction — which is every string in a blob of real size,
and is why `x_str.hc` refused on arm32 alone while m68k's `lea d(pc),an` (±32 KiB) compiled it.
It is now three fixed words — `movw`/`movt` of the displacement, then `add rd, pc, rd` — with
no range to check and nothing for the sizing pass to converge, shared by `IC_STR_CONST`,
`IC_FN_ADDR`, `IC_PC` and the global-address path. **A one-word form that works for small
blobs and refuses for real ones is the shape that passes a test suite and fails a kernel.**

**A narrow RETURN is two jobs on a pair arm, not one.** x86 and rv64 shift left and back
inside a single register. Here the narrow value is the LOW half and **the high half has to be
rebuilt**, because what is in it belongs to the wide value that was computed, not to the narrow
one being returned. Leaving it is right for every value that already fitted — most of a corpus.
The two arms spell the truncation from their own ISAs: arm32 through a shift pair (there is no
16-bit `and` immediate), m68k through `extb.l`/`ext.l`/`andi.l`, one word each. **Both refuse
an `F64` return by name** rather than taking a `default:` branch that would return the integer
half of a double and agree with nothing.

**The indirect call is one instruction different from the direct one, under M8.** The target is
on top of the arguments (`host/parser.c:2168` puts it in a frame temp to keep it there), so
popping it first leaves `sp` on the argument block — the state `IC_CALL` branches in. x86's
backend calls dodging the argument registers "the a0 coincidence a fifth time"; **here there
are none to dodge**, because M8 passes everything on the stack. On m68k the one differing
instruction needs the target moved out of the data register it was popped into and into an
**address** register first: the split-register-class gap (M15) showing up in a lowering rather
than in a role map.

**A chained comparison destroys its own middle operand.** `a < b < c` is `(a<b) && (b<c)` in
HolyC, and the link leaves its boolean **and** `b` on the eval stack because `b` is the next
link's left operand. Both pair arms compute a 64-bit relation by SUBTRACTING, and **which
operand survives depends on the relation**: `>` and `<=` are expressed by swapping, so they
clobber the opposite pair from `<` and `>=`. Code that read `b` back from wherever the
comparison left it would be right for two relations out of four. Both arms copy it out first.

**AND THE CASE THAT WAS MISSING: A PARAMETER THAT IS WRITTEN.** Every other read-modify-write
in the corpus happens on a local in `main()`, so a backend could reach the whole suite while
refusing — or silently mangling — every function that assigns to its own parameter.
`tests/x86/exec/x_params.hc` closes that: `++`, `--` and `op=` at all six narrow widths, a
plain assignment, three widths in one frame, a truncating argument, and a post-decrement loop
condition. Two properties are deliberate:

* **Every narrow value's low byte differs from its sign fill** (`0x5A`, `0x5A5A`,
  `0x5A5A5A5A`, `-128`, `-2147483648`). A big-endian prologue that copies the slot blind hands
  the body the slot's **top** byte, which is 0 for every small positive number — so a corpus of
  1, 2 and 3 passes it.
* **The I64 rows cross 2^32 upward.** The corpus's existing `k--` only ever reached −1, which
  exercises the **borrow**; `0xFFFFFFFF + 1` is the carry in the other direction.

`x_params_addr.hc` holds `&param` **separately**, and the split is the point: a prologue that
infers a parameter's width from the IC stream cannot resolve an address-take, and **it refuses
the whole compilation unit when it cannot**, so one such function in the first file would take
every other row down with it on the only arm that needs them measured. m68k refuses the second
file by name; the other four run it. That is the honest shape of the limit — not a wrong
answer, and not a silent one.

Writing `x_params_addr.hc` also reproduced, in miniature, the failure the differential cannot
see: an arithmetic slip in the expected sum (`200 + 107` written as 207) made the case assert
`0x0D`, and **arm32 agreed with rv64 about it**. Only the absolute value, read by a human
against the source, caught it. A cross-ISA oracle checks that the arms agree; it never checks
that they are right.

State after this step, against rv64 hex for hex: **x86-64 21/22, rv32 22/22, arm64 22/22,
arm32 18/22, m68k 18/22** (15 and 16 before it), with `x_params_addr.hc` adding one more to
every arm but m68k. What still refuses on both pair arms is the integer group — `IC_DIV`,
`IC_MOD`, the compound assignments and `++`/`--`.

**And a refusal can move to an EARLIER IC than the one being waited on.** `v++` on a parameter
is `IC_LEA` + `IC__PP`, so m68k's width scan refuses at `IC_ENTER` *before* `IC__PP` is ever
reached — which is why `x_params.hc` reports m68k's limit as a prologue refusal and arm32's as
a missing `IC__PP`, for the same source line.


### 3y. Division without a divide instruction, and a read-modify-write that re-enters (2026-11-10)

The last of the integer group on both 32-bit arms. Three things came out of it that were not
about the ICs being lowered.

**NEITHER PAIR ARM HAS A 64-BIT DIVIDE, AND THE LOOP IS FOUR INSTRUCTIONS PER BIT ON BOTH, FOR
UNRELATED REASONS.** ARMv7-A's `sdiv`/`udiv` are OPTIONAL — the Integer Divide extension is
mandatory only on the R and M profiles — and 32-bit even where they exist; m68k's
`divs.l`/`divu.l` arrived with the 68020 and reach 64/32. So division is a restoring
shift-and-subtract loop on both, and the shift that moves remainder:quotient left as one
128-bit quantity is:

| arm | sequence | why |
|-----|----------|-----|
| arm32 | `adds rd, rn, rn` then three `adcs` | DOUBLING a register leaves the bit that fell out in C; `adc` shifts it back in at the bottom |
| m68k | `lsl.l #1` then three `roxl.l #1` | a rotate THROUGH the X flag, which ARM has only in the right direction (`rrx`) |

Four either way, and the tell that they were derived rather than transliterated is that **X,
not C, is what chains m68k's**: on that arm the two flags are separate, so the loop's `subx`
feeds X while its branch reads C from the same subtraction. m68k cannot predicate, so its
restore is an ADD-BACK behind two branches; arm32 computes the trial difference into scratch
and keeps it with three conditional instructions that do not set flags. The m68k branch
displacements are arithmetic over fixed-size instructions, and **the code checks that
arithmetic against what was actually emitted** rather than trusting it.

Emitted INLINE, not called: `emit_helpers` runs AFTER the IC stream, so a helper would be a
forward branch to an address the sizing pass has not placed. About twenty words per divide, and
size is the thing to revisit there, not correctness.

**TWO MUTATION CONTROLS PASSED, AND THAT WAS A FACT ABOUT THE CORPUS.** Six mutations were run
against the divide. Four fired at once. The two that did not — a dropped `adcs` carry on arm32
and a `roxl` turned into an `lsl` on m68k — **both corrupt the running remainder's HIGH half**,
and every divisor in `x_div.hc` was below 2^32, so that register held zero for the whole
division in every row. The file had eighteen rows about signs, truncation direction, `div`
versus `idiv` and a quotient above 2^63, and not one of them could see half the remainder.
Two rows with a divisor of `0xABCDEF0123` fixed it, and both controls then fired **precisely**:
`0x3FFFF` became `0x3FFF`, which is exactly the four new rows and nothing else.

> A control that does not fire is not a statement about the code. It is a statement about the
> corpus, and the next thing to do is read the corpus, not the lowering.

**COMPOUND ASSIGNMENT RE-ENTERS THE BINARY IC INSTEAD OF RESTATING IT.** `x op= y` holds
[lvalue address, rhs] on the eval stack. The obvious lowering — load, apply a second copy of
the arithmetic, store — is what arm64 does, and on a pair arm it would put every pair rule (the
carry between halves, the three multiply terms, the whole divide loop) in the file TWICE, free
to drift in one copy. Both pair arms instead push the loaded value and the rhs back and call
`…EmitOneIC` again with the plain binary IC. `x += y` and `x = x + y` are then the same
instructions by construction rather than by review.

**AND THE LVALUE ADDRESS IS PEEKED TWICE, NEVER HELD** — the difference from arm64 that a pair
arm forces. A 64-bit divide here uses r0–r7 and r12, which is every register the backend has,
so nothing at all survives the operation. The lvalue slot is still on the eval stack, so it is
read again for the store and both slots are dropped at the end. The mutation that holds the
address instead fails exactly the `/=` and `%=` rows.

**A PARAMETER'S WIDTH, RESOLVED THROUGH THE ACCESS THAT CONSUMES ITS ADDRESS.** m68k's prologue
needs each parameter's width (§3w), and `v++` is `IC_LEA` + `IC__PP` while `v op= x` puts the
whole right-hand side between the two — so a scan that looked only at the NEXT IC refused every
function that writes to a parameter. It now walks forward to the consuming access. **The scan is
deliberately short-sighted, because its failure is silent**: matching the wrong access gives a
plausible width and a prologue that copies the wrong byte — no refusal, no crash, a wrong answer
on the one big-endian arm. Only four ICs may stand between an address and its consumer, each of
which pushes a value and consumes nothing:

* `IC_NOP1` — what `IcOptFrameAccess` leaves where it rewrote an `IC_LEA`
* `IC_PUSH_ARG` — the address being pushed, which is not a consumer
* `IC_IMM_I64`, **except with `ICF_GLBL_ADDR`**, which pushes an ADDRESS and would give the
  next `IC_DEREF` something else to consume
* `IC_MOV`, **with its `IC_DEREF` if one follows it immediately** — that deref consumes the
  MOV's value, not ours. `v += *p` is the shape: skipping the MOV but matching its deref would
  read `*p`'s width as `v`'s.

Anything else ends the scan as unknown, which refuses. What that costs is stated rather than
hidden: `v += a + b` refuses (an `IC_ADD` is not on the list), and so does an assignment to a
parameter under `HOLYC_NO_OPT=1`, where the frontend has not fused `IC_LEA` + `IC_ASSIGN` into
the frame-slot form. The fix for both is to match the consumer by EVAL-STACK DEPTH rather than
by pattern, which needs the per-IC stack effect the emit switch knows and a standalone scan
does not — and the reason it is not done here is that **the frontend records a parameter's
COUNT and its F64 mask on `CHashFun`, and not its widths**, so the IC stream is the only source
there is.

With this the integer surface is complete on both pair arms: **arm32 agrees on every case in
the corpus**, and m68k on every case but `x_params_addr.hc`, which it refuses by name because
`q = &v` is a genuine escape.

**THE CONTROLS ARE A TARGET NOW, AND THE RUNNER LIED THREE WAYS BEFORE IT DID NOT.**
`make backend-controls` breaks one thing at a time in one backend and requires the named
case to go red on the named arm — twenty-two controls, hand-run like every other `*-controls`
target because it reports failures on purpose. Writing it cost three separate wrong verdicts,
each now in the script's header:

* **Restoring with `git checkout --` deleted an uncommitted lowering** between control 1 and
  control 2. Every control after it honestly reported "MUTATION DID NOT APPLY" — for a reason
  a hundred lines from where I was looking. It snapshots to a temp directory now, so the suite
  is safe to run on a dirty tree.
* **The verdict was read from the run's FIRST LINE, not from the mutated case's.** The oracle's
  `CASE` filter is a prefix glob, so `params` also selects `x_params_addr.hc` — which m68k
  refuses by design. Two parameter-width mutations were credited as "fires" on the strength of
  a refusal that had nothing to do with them. Measured properly, `k-blind-8-byte-copy` takes
  `x_params.hc` from `0x1FFF` to `0x3C0`: the four I64 rows survive and all nine narrow ones
  fall, which is the paragraph above turned into a number. Its sibling
  `k-lea-width-always-i64` fires as a REFUSAL rather than a wrong answer — the forced `I64`
  then disagrees with what an `IC_MOV` on the same slot says, and the scan's own
  "two accesses disagree" check catches it. Worth stating because the two controls look alike
  and only one of them exercises the prologue's copy.
* **Control 0 was missing.** A suite whose every result is "it failed" is equally consistent
  with a runner that can only ever report failure — the same defect X0's controls had (§3w),
  arrived at again by a different route, which is why it is now the first thing in the file.


### 3z. x86-64's seventh and eighth arguments, and the bug its own case could not see (2026-11-10)

SysV gives x86-64 **six** integer argument registers where RISC-V and AArch64 give eight and
the two pair arms pass the whole block on the stack. So `x_call_args8.hc` existed as a case
x86-64 *refused by name*: a seventh argument had nowhere to go. Lowering it is one small
window — arguments 0–5 in `kArg[]`, 6 and 7 pushed below them, `rbp` pointing AT the return
address so the callee finds them at `[rbp+8]` and `[rbp+16]` — and it still produced one bug
the corpus had to catch, uncovered one that had been latent for as long as the refusal
existed, and needed one hazard designed around before it could be written at all.

**THE REFUSAL WAS HIDING A FRAME BUG, NOT JUST A MISSING FEATURE.** `X86Frame` sized the
parameter area with `min(n, X86_NARG)` — six — copied from RISC-V's `min(n, 8)` when the
backend was written against eight argument registers. That frame is one slot short at seven
and two at eight, and the prologue's own stores would have run off the end of it. Nothing could
observe that while the IC refused first. The lesson is the one §3w states about asm-skip from
the other side: **a refusal can be load-bearing**, and removing one is not only adding the
code that was missing — it is exposing whatever the refusal was standing in front of.

**THE SET-UP IS SHARED BETWEEN THE DIRECT AND THE INDIRECT CALL, AND THE INDIRECT ONE HAS TO
MOVE ITS TARGET.** `X86CallArgs` carries each stack argument through `X_SCR0`, which is
exactly where `IC_CALL_INDIRECT` had just popped the function pointer. The target moves to
`X_SCR1` when `argc > 6`. This one was seen while writing rather than found by a test — the
same two-purposes-for-one-register shape as the four `a0` call bugs of §3m, and the second
time it has bitten `IC_CALL_INDIRECT` on this arm alone (§3l's "fifth instance" is the POP
into `X_SCR0`; this is the move back out of it). It would NOT have been found by a test:
**nothing in the corpus called more than six arguments through a pointer**, so the branch had
no input. Two rows were added to `x_call_args8.hc` that do, and the control
`x86-indirect-tgt-clobber` is what shows those rows reach the move.

**AND THE BUG THE NEW CASE PASSED.** The caller frees the register arguments' own eval-stack
slots after the branch — `nreg` of them. The first version freed `X86_NARG * 8`, a constant
48 bytes, and the corpus caught it before it left the working tree. That is *correct for every call of six arguments or more*, so the eight-argument
case the code was written for passed, and **seven unrelated cases crashed**: every call
smaller than six left the stack pointer wrong. The shape is worth naming because it inverts
the usual reading of a run — the new feature's own case was the one row that proved nothing,
and the signal was entirely in cases that had been green for weeks. A tally is evidence about
the whole corpus or it is not evidence.

Five controls (`make backend-controls`) hold the window: freeing six slots instead of `nreg`,
the stack block copied in the wrong direction, the callee reading over the return address, the
indirect target left in the register the arguments use, and the frame sized for six parameters
— the latent bug above, which now has a test that would have caught it. **Three of the five
fire as a FAULT, not as a wrong number** (`compiled but printed no ORACLE line`), which is
worth recording because it is the same signature as the `div`/`idiv` control in §3k and the
same signature a BUILD failure would have: the suite distinguishes them by requiring the
build to succeed before it runs the case, and by requiring control 0 — on the same arm and
the same case — to print the right answer first. With them x86-64 is
**23/23**: four of the five arms now agree with rv64 on the entire corpus, and the one
remaining refusal anywhere is m68k on `&param`. Above eight parameters, **four** arms now
refuse by name — x86-64, arm32, m68k and arm64, each with its own reason — while rv32 and
rv64 compile a nine-parameter function today; measured, not assumed, with a nine-parameter
source through `--target`.

| Arm | Agreeing | Refused | Floor | Change |
|-----|---------:|--------:|------:|--------|
| **x86-64** | **23/23** | 0 | 23 | **+1**: `x_call_args8`, the last refusal on this arm |
| rv32 | **23/23** | 0 | 23 | — |
| arm64 | **23/23** | 0 | 23 | — |
| arm32 | **23/23** | 0 | 23 | — |
| m68k | 22/23 | 1 | 22 | — (`x_params_addr`, `&param`; **closed in §3ab — m68k is 23/23 and the floor is 23**) |
### 3ab. The parameter width the frontend never recorded, and the scan that stood in for it (2026-11-10)

m68k's prologue needs each parameter's declared WIDTH (§3t: the caller pushes eight bytes and
a big-endian body reads a narrow parameter at the slot's TOP byte). §3x said the frontend
records no such thing and built an IC scan to recover it, with three stated costs: `&param`,
`v += a + b`, and any assignment to a parameter under `HOLYC_NO_OPT=1`. All three refused by
name, which was the right direction to fail in — and all three were a **workaround for
missing information rather than a missing lowering**.

**WHY IT LOOKED UNAVAILABLE.** `CHashFun` has a `member_lst` field commented *"Parameters"*.
It is set to `NULL` for every function (`host/parser.c:6863`) — parameters live in the symbol
table and die with the scope, which is why `param_has_default[]`, `param_default[]` and
`param_f64_mask` are copied out of them one field at a time just before the scope is popped.
So the comment is a plan, not a record, and reading it is how a backend concludes the
information is not there. The widths were two lines away from the F64 mask the whole time.

**WHAT IT TOOK.** `CHashFun.param_raw_type[16]` (a pointer records `RT_I64`, because what a
backend asks this for is how many bytes the slot holds), filled beside the F64 mask; and
`CIntermediateCode.ic_fun`, set on `IC_ENTER` only, so a backend can reach it — `ic_data` is
`param_count | locals_size << 32` and has no room. Neither names a target.

**ALL THREE REFUSALS ARE GONE, MEASURED BOTH WAYS.** The same two-function source compiled
with the previous commit's compiler prints *"a parameter whose width this prologue cannot
determine"* at `O1` and again under `HOLYC_NO_OPT=1`; with this one it compiles at both. And
`x_params_addr.hc` — the file that existed to state the limit — now runs on **all five arms**,
with a `v += a + b` row added to it, so m68k is **23/23** and the corpus has no refusal left
anywhere.

**THE SCAN STAYS, AS A SECOND ROUTE, AND "UNKNOWN" IS NOT "CONFLICT".** The first version of
this collapsed both into one code, which let the declared width quietly win a question it does
not answer — and quietly retired the control that proves the scan is load-bearing
(`k-lea-width-always-i64` stopped firing, because forcing the scan to `I64` became a
disagreement the declaration overrode). They are separate now. *Nothing in the body says* is
answered by the declaration. *Two accesses say different things* is **refused on any arm that
is big-endian**, and not out of caution: a slot read at one byte and at eight wants the same
address to hold different bytes, so no single prologue store satisfies both. Where both
routes do state a width they must agree, compared on byte COUNT (signedness does not change
the store), and a disagreement refuses rather than picks. This is weaker than it looks and the code says so:
both routes start at the same declaration, so this is not independent evidence about the
*source* — it is a check that the two paths out of the parser agree, which is what a
corrupted path looks like. The scan also still answers alone for a function whose parameters
the parser never read, where `param_raw_type[]` is zero.

**rv64 DID NOT MOVE:** `make codegen-bytediff`, 981 outputs byte-identical. A frontend change
that adds a field and writes it is exactly the shape that *should* be provable this way, and
this is the gate that proves it rather than the argument that it must be so.

**Noticed while looking for somewhere to put the widths, and deliberately not used:** every
`CIntermediateCode` carries `U8 ic_body[1024]`, and **nothing in the tree reads or writes it**
— one kilobyte per IC. It would have been a free side channel for this, which is the reason
to name a field instead and the reason to write the dead array down here rather than quietly
borrow it.


### 3aa. Which QEMU targets would break an assumption, asked from the assumptions' end (2026-11-10)

"Which other ISAs would force the compiler to break assumptions?" answered from a list of ISAs
is the mistake §3a was written against. So this is answered the other way round: **the
assumptions are in this tree and greppable**; each row below names one, then the QEMU target
that violates it. QEMU 10.1.3 as installed here ships **33 `qemu-system-*` binaries**, and
every target named below has at least one machine (measured with `-M help`, not assumed).

**The question to ask of each violation is whether it is in the INSTRUCTION SET or only in a
platform ABI.** This port already picks its own calling convention — M8 passes every argument
on the stack on both pair arms because it chose to, not because an ABI said so — so an
ABI-only property forces nothing on a bare-metal image we own end to end. It matters only
where we call foreign code. Mixing the two is how a list of ISAs over-prices some targets and
under-prices others, which is exactly what the table in §3a does today.

#### Assumptions that are already paid for

| The assumption, in this tree | Violated by | Paid as |
|---|---|---|
| fixed 4-byte instructions | x86-64, m68k, s390x, RX | M7 (`emit_bytes` + `relax.c`) |
| little-endian in the stream *and* in struct layout | m68k, s390x, SPARC, PPC BE, `sh4eb`, `xtensaeb`, or1k, microblaze (BE), HPPA | M12 (§3n, §3t) |
| one flat register file | m68k's data/address split | M15 |
| a register holds a whole `I64` | arm32, and every 32-bit target | M8 |
| an argument arrives in a register | m68k (none by ABI) | the call lowering |
| the divide names its own operands | x86-64's `RDX:RAX` | §3k |

#### Assumptions NOTHING in the plan covers yet

| The assumption, in this tree | Violated by | Forced by | Cost |
|---|---|---|---|
| **a branch takes effect before the next instruction** — `relax.c` sizes fragments and patches displacements; nothing in `RelaxFrag` can say "the instruction after this one runs anyway" | MIPS, SPARC/SPARC64, SuperH, **HPPA**, **OpenRISC**, MicroBlaze | **the instruction set** | **M13**, unbuilt |
| **a constant can be materialised into a register** — every backend has a `MovImm`/`MovImm64`, and arm32's far-address form (§3x) is the closest this tree has come to a pool | **SuperH**: no instruction takes more than an 8-bit immediate, so a 32-bit constant is a PC-relative load from a pool the assembler must PLACE within reach | **the instruction set** | **M16 — new.** `RelaxFrag` has `FIXED`/`LABEL`/`BRANCH`; a pool is a fourth kind, with a reach constraint the engine must satisfy by *emitting* it somewhere legal, not by choosing a size |
| **code and data are one address space** — `IC_STR_CONST` hands back a data address, and the self-hosting goal needs code written to a heap and then jumped to | **AVR** (`lpm` for flash vs `ld` for SRAM; and SRAM is not executable at all) | **the instruction set** | **non-goal, with a sharper reason than "8-bit":** it breaks the JIT, not just `TypeSize` |
| **a call leaves its return address where the epilogue can find it** (a link register or the stack) | **TriCore**: `call` saves the upper context into a linked list of Context Save Areas in memory and `ret` restores it; there is no return address in the frame | **the instruction set** | unpriced; admit only with a reason |
| **the multiply/divide result is in a general register** | MIPS `HI`/`LO`; s390x's even-odd GPR pair for `dsgr` | **the instruction set** | small — the same shape as x86's `RDX:RAX`, already paid once |

#### Things that look like axes and are not

| Property | ISA that has it | Why it is not forced |
|---|---|---|
| the stack grows **up** | HPPA | the direction is in the ABI, not the instruction set. This port already owns its frame layout; HPPA's real cost is its delay slot |
| a function pointer is a **descriptor**, not a code address | HPPA plabels, PPC64 ELFv1's OPD + TOC | an ABI, and only where we call foreign code. `IC_FN_ADDR` can keep meaning "the entry address" in an image we own |
| **register windows** | SPARC/SPARC64 | the windows rotate only when `save`/`restore` EXECUTE. A flat model never issues them (gcc spells it `-mflat`), so M14 may be priced too high; confirm in SPARC's P0 before paying it |

#### The correction this forced

§3a's non-goal table said **"Alpha, HPPA, SuperH, OpenRISC, ARC — no axis trouble, but no
board, no user."** The second half stands; **the first half is wrong**. HPPA, SuperH and
OpenRISC all have branch delay slots, so all three are gated behind M13, and SuperH adds M16
on its own. That row is now split: the delay-slot three are priced where MIPS and SPARC are,
and only Alpha is cheap (LE, 64-bit, fixed 4-byte, no delay slot — the BWX byte/word
extension QEMU's `clipper` implements removes its one historical quirk).

**Everything in the three tables above except the QEMU machine inventory is read from the
ISA manuals and is to be CONFIRMED in that ISA's P0**, in keeping with this file's habit of
separating measured from assumed. The one thing measured here is that each named target has a
machine to boot on: `sh4`/`sh4eb` 2 each, `hppa` 3, `tricore` 3, `avr` 9, `xtensa`/`xtensaeb`
11, `or1k` 3, `microblaze`/`microblazeel` 4, `sparc` 11, `sparc64` 4, `mips` 3, `mips64el` 8,
`s390x` 20, `alpha` 2, `rx` 3, `loongarch64` 2, `ppc64` 36.

**If one is to be registered next, it is SuperH**, and for the same reason m68k was: it is the
cheapest way to buy two unbuilt axes at once (M13 and M16), both of which live in `relax.c` —
the one piece of this backend layer that no arm has yet stressed, because every ISA admitted
so far can size a branch without moving anything. `sh4eb` would buy M12's byte order a second
opinion on top, which is worth something after §3n found four little-endian assumptions with
one probe. The cost is a toolchain this machine does not have: the five arms that run today
each need `<prefix>-gcc` plus an emulator, and the oracle treats a missing toolchain as a
FAILURE and not a skip (`tests/scripts/run_exec_oracle.sh`), so a sixth arm starts with
`brew install sh-elf-gcc` or it does not start.

### 3ac. What stands between each arm and a REPL image, counted (2026-11-10)

The goal is a **complete, self-hosted REPL on every architecture**. The exec oracle says all
five arms agree with rv64 on 23 cases; the product is
`tests/exec/cases/kernel_repl_exepubs_demo.hc`, which pulls in the kernel and the guest
compiler and demands **104 distinct ICs over 525,036 occurrences**. An arm can be 23/23 and
be nowhere near that, so the distance is now measured rather than estimated:
`make repl-arch-gap`.

**COMPILING IT FOR EACH TARGET ANSWERS THE WRONG QUESTION.** A refusal aborts the unit, so all
four non-RISC-V arms report exactly one thing — `IC_IMM_F64` — which is the first IC in the
stream they cannot lower and says nothing about the second. `HOLYC_IC_SURVEY=1` walks the IC
stream and emits nothing, so the demand side is a property of the image and not of any arm.
Intersect that with what each backend has a `case` for, and the gap is a list instead of a
head.

**THE GAP IS THE SAME 33 ICs ON ALL FOUR ARMS**, 3,111 occurrences. That identity is the
method showing up as a number: every lowering since M4 was written for the arms together, so
none of them is ahead of the others by accident. Grouped by what the work actually is, in
weight order:

| Group | ICs | Occurrences | Owner in this plan |
|---|---:|---:|---|
| **floating point** — `IC_IMM_F64`, `IC_TO_F64`/`IC_TO_I64`, `FADD`/`FSUB`/`FMUL`/`FDIV`/`FMOD`, six F-comparisons, `FNEG`, four `F*_EQU` | 19 | 1,523 | **M5** — the soft-F64 bridge, or each arm's own FPU |
| **`IC_RAW_RV`** — RISC-V `asm{}` *in the REPL's own sources* | 1 | **984** | **X0/X3** — portable primitives. Not a lowering: no backend can emit another ISA's instruction words |
| **the system group** — `CLI`, `PUSHFD`, `POPFD`, `PAUSE`, ~~`REGS_SNAP`~~, `HLT`, `INT`, `LOCK_ENTER`, `LOCK_LEAVE` | 9 | 230 | **X1**, already specified in §3v. As built it is **8**: the other eight are DONE on all five arms (§3al, §3am) and `REGS_SNAP` was removed rather than lowered (§3an) |
| **try/throw** — `TRY_ENTER`, `TRY_LEAVE`, `THROW` | 3 | 217 | unowned |
| `IC_CALL_INDIRECT2` | 1 | 157 | unowned |

**THE 984 IS THE INTERESTING NUMBER.** It is not a backend's debt at all — it is 984
RISC-V instruction words written into the REPL's HolyC sources, and it is the exact mirror of
the x86-isms this whole plan started from. A second ISA cannot lower them; they have to become
primitives that every arm can express, which is what X0 measures (`make asm-skip-manifest`, 28
pinned dropped constructs today) and X3 replaces. **Every other row in that table is a
lowering someone can sit down and write; this row is a design change in the product.**

**WHAT THE TABLE DELIBERATELY DOES NOT COUNT**, so that a zero in it is not mistaken for a
REPL:

1. **A refusal INSIDE a handled IC.** A `case` that calls `Refuse()` for some shapes counts as
   handled here, exactly as §3u's survey cannot see a refusal inside a handled IC. Every
   number above is a **lower bound**.
2. **Boot and board.** Entry, linker script, UART, timer, trap frame. Each arm has a bare-metal
   *harness* already (`tests/<arm>/harness/`) because the oracle needs one — including
   AArch64's MMU-on identity map (§3q) — but a harness that prints one `ORACLE` line is not a
   console.
3. **Self-hosting, which is the word in the goal.** The GUEST compiler's assembler is
   RISC-V only (`Compiler/Asm_RV.HC`, and `Compiler/*.HC` keeps upstream TempleOS's IC names
   on purpose). Cross-compiling a REPL *for* arm64 from this host is P1 + P2; a REPL that
   compiles HolyC *on* arm64 is P3 and needs a second guest backend.

**WHAT "SELF-HOSTED" COSTS, MEASURED THE SAME WAY.** The rv64 REPL is not just a compiler: the
guest image links an inline assembler and a disassembler, and both are per-ISA.
`Compiler/Compiler_RV.PRJ` includes `Asm_RV.HC` (**2,666 lines** — the native RISC-V assembler
behind `asm{}`, single-pass with labels and RVC), `RVAsmRepl.HC` (371 — the REPL's `AsmRegs`,
`AsmStep`, `AsmClr`), and `Kernel/RVDisasm.HC` (**1,801** — a native RISC-V disassembler) sits
behind `Dr()` and the explorer. It ALSO still links the upstream x86 stack it inherited:
`Asm.HC` + `AsmInit`/`AsmLib`/`AsmResolve` (1,704 lines together) and `UAsm.HC` (682), whose
`Un`/`Ui` are driven by `OpCodes.DD`'s **x86** table (1,298 lines, the one §3e found upstream
defects in) and contain **zero** RISC-V awareness — so a self-hosted rv64 REPL today carries a
disassembler for a machine it is not running on.

**How bad that is, checked rather than assumed:** `Un` and `Ui` are *not* in
`Compiler/RVExePubs.HC`, so they are not callable from the prompt — the REPL's disassembler
commands are `Disasm`, `DisasmAt`, `Uf`, `Dr` and friends, which are exported and come from
`RVDisasm.HC`, and `make repl-holyc-smoke` calls each one and round-trips `asm{}` → `Disasm`
including RVC and a pc-relative call target. So the x86 half is dead weight inside the image
rather than a wrong answer at the prompt. It is still an x86-ism of exactly the kind this plan
exists to remove, and it is not in the table above because it is not an IC.

So a second architecture's *self-hosted* REPL needs roughly `Asm_<arch>.HC` + `<arch>Disasm.HC`
on top of the 33 — call it 4,500 lines of HolyC per arm on today's shape, before any of it is
shared. Sharing it is the interesting question: the host side already answers it with
`TargetBackend` plus a self-describing encoder catalog (`make encoder-check`, 216 rows across
three arms, every row checked against that ISA's own assembler), and the guest side has no
equivalent.

So the ladder, with the measured rung first: **close the 33 (this table) → boot and console
per board (P0/P2) → a guest assembler, disassembler and backend per arm (P3)**. `tests/repl_arch_gap_baseline.tsv` is a
ratchet in the opposite direction from `tests/exec_oracle_floor.tsv`: that one counts what
works and may not fall, this one counts what is left and may not rise.


### 3ad. Present is not enabled: the FP unit, on four harnesses (2026-11-11)

§3ac counts floating point as the heaviest group left between each arm and a REPL image — 19
ICs, 1,523 occurrences. Before lowering any of them, a question that has nothing to do with
codegen: **does an FP instruction actually run on these harnesses?**

It did not, on any of the four. `-cpu max`, `cortex-a57` and `cortex-a15` all report an FP
unit in their feature registers, and every one of them **traps** the first instruction that
uses it until the OS says otherwise. rv64's `crt0.S` has always known this —
`li t0, (1 << 13); csrs mstatus, t0`, commented "mstatus.FS = Initial: F64 code traps
otherwise" — and the other four harnesses were written without the corresponding line because
nothing had yet emitted an FP instruction to notice.

This is §3q's lesson in a second costume. There, AArch64 needed the **MMU on** before a packed
class worked, and the symptom was two oracle cases that printed nothing. Here the symptom
would have been the same, and the blame would have landed on whichever F64 lowering happened
to be newest.

**Each arm's enable is a different shape, and one of them is not an enable at all:**

| Arm | What has to happen | Where |
|---|---|---|
| rv64 / rv32 | `mstatus.FS` ≠ Off | `crt0.S` (already there — the precedent) |
| arm64 | `CPACR_EL1.FPEN = 0b11` | `exec_arm64.S` `fpu_on` |
| arm32 | **two** gates: `CPACR` cp10+cp11, **and** `FPEXC.EN` | `exec_arm32.S` `fpu_on` |
| x86-64 | `CR0.EM` clear, `CR0.MP` set, `CR4.OSFXSR` set | `exec_x86_64.S` `fpu_on` |
| m68k | *nothing* — the 68040's FPU is integrated and usable from supervisor mode | — |

ARM32 is the one that is easiest to get half-right: open only `CPACR` and the unit still traps;
open only `FPEXC` and the `vmsr` that opens it is itself an undefined instruction.

**m68k has no enable, but it has a knob that is live here and is not on the others' double
path.** `FPCR`'s rounding-precision field defaults to **extended**, so every intermediate is
rounded to 64 significand bits and then again to 53 on the way to memory. (x87 has the same
field, for the same reason — 80-bit internals — but nothing in this port uses x87; SSE2's
`addsd` rounds once to double and has no such control, as do AArch64's `fadd d` and ARM32's
`vadd.f64`.) Double rounding does not fail loudly; it produces an
answer that differs from every other arm in the last bit, with no trap and nothing to point
at. `fpu_on` writes `0x80` (round-to-nearest, precision = double).

**Every claim above was checked by removing the thing and watching what the arm said.** Four
controls, each deleting the enable and keeping the check:

| Control | What the arm said |
|---|---|
| arm64 without `CPACR_EL1.FPEN` | `TRAP esr=0x000000001fe00000` — EC `0x07`, "trapped FP/SIMD access" |
| arm32 without `CPACR` + `FPEXC.EN` | `TRAP vec=1` — undefined instruction |
| m68k on an FPU-less `-cpu m68010` | `TRAP vec=0x002c` — vector 11, the F-line (unimplemented coprocessor) trap |
| m68k without the `FPCR` write | `FPU-ROUND-FAIL` |
| x86-64 without `CR4.OSFXSR` | **nothing at all** (see below) |

**A check that cannot see its own subject is worth nothing, and the first m68k one could not.**
1.5 + 2.25 = 3.75 is exact, so deleting the `FPCR` write still passes it: the control only
fired against a witness kept in a scratch file, which is the shape where a committed gate
quietly asserts less than its comment claims. So the witness is now *in the harness*, on all
four arms: `1.0 + (2⁻⁵³ + 2⁻⁷⁸)` is `0x3FF0000000000001` rounded once to double, and rounded
to a 64-bit significand first it lands exactly on the tie and comes back
`0x3FF0000000000000`. With the write QEMU returns the former, without it the latter — so QEMU
*does* honour the precision field, and the knob is real rather than decorative. All four arms
pass the witness, which is a portability fact worth having stated: **every arm here rounds a
double add once.** The pair is also a free row for the eventual `x_float.hc`.

**`-cpu m68040` is insurance, not a fix, and the difference is measurable.** The `virt`
machine's default CPU and `-cpu m68020` both already provide an FPU — the harness prints its
`ORACLE` line under either. The pin states the requirement so a later default cannot quietly
remove it; `-cpu m68010` shows what that would look like, and it is a named F-line trap rather
than silence.

**The x86-64 control is the finding.** Clearing `OSFXSR` made `addsd` a `#UD` — and the
harness printed *nothing*, not even the `FPU-FAIL` line whose entire job is to name that
failure. x86-64 had **no IDT**. With no IDT a fault is a double fault and then a *triple*
fault, which on `q35` is a CPU reset: the image restarts from its multiboot header and goes
round again, silently. That is a measurement rather than a deduction from the missing output —
the same no-IDT image under `-no-reboot` makes QEMU **exit**, which is what it does on a triple
fault and not on a hang. Three other arms printed a `TRAP` line for the same mutation,
because `crt0.S`, `exec_arm64.S`, `exec_arm32.S` and `exec_m68k.S` all install a vector table
and each says why. x86-64 was the only harness that could not report its own faults, which
also means **every FP bug that was about to be written for it would have been silent**.

So the IDT landed with the enable: 256 gates filled by one loop, the first 32 with their own
stub so the line can say which vector fired, a dummy error-code push for the vectors that do
not push one, and a printer that mirrors rv64's — `TRAP vec= err= rip= blob+`. Three controls,
because each one alone would have passed on a table that is wrong in a different way:

| Control | Printed | What it rules out |
|---|---|---|
| `OSFXSR` cleared → `#UD` | `vec=0x…0006` | the IDT is not installed at all |
| a deliberate `int $3` | `vec=0x…0003` | every entry points at one stub |
| a load above the 1 GiB identity map → `#PF` | `vec=0x…000e`, `rip` = the faulting instruction | the error-code flags are wrong |

The third needs its own negative control, because a `#PF` taken by a supervisor read of an
unmapped page has error code **0** — indistinguishable from the dummy zero a no-error-code
stub pushes. What distinguishes them is `rip`: marking vector 14 as pushing no error code
slides the whole frame by one slot and the same run prints `rip=0x0000000000000000`.

**An invariant that cannot be checked where it is stated is worth removing instead.** The
first draft padded each stub to 16 bytes and walked them with `addq $16`; one extra
instruction in one stub would then have aimed every later vector at the middle of its
neighbour, silently. The natural guard — `.if (stub_other - trap_stubs) != 512` — does not
assemble: a difference of two labels separated by `.balign` is not an assembly-time constant,
and gas says so. So the stride went away rather than the check: `idt_on` now walks a `.long`
table of stub addresses, each entry a relocation the linker fills, and a stub may be any
length. (`.long <symbol>` is an ordinary 32-bit relocation this ELF32 object can represent —
the same constraint that makes `idt_on` build the IDT pointer through a register rather than
writing `movl $idt, idtr+2`, which would need `BFD_RELOC_X86_64_32S`.)

That reframes the self-check itself, honestly: **on its own, `fpu_on`'s comparison is nearly
vacuous.** It can only report a *wrong answer*, and the realistic failure is a *trapped*
instruction, which never reaches the comparison. The check and the vector table are one
mechanism with two halves, and the half x86-64 was missing is the one that fires.

**Two other boot stubs in the tree have no FP enable**, listed here so a zero is not mistaken
for coverage: `templeos-riscv/kernel/boot.S` (25 lines, S-mode, calls `kernel_main`; the legacy
C kernel, reached only from `templeos-riscv/Makefile`) and `tests/x86/harness/boot_x86_64.S`
(used by `run_x86_p0_smoke.sh`). Neither carries an F64 image today. Any per-board stub that
eventually carries a REPL needs the same five-row table above.

`tests/scripts/run_exec_oracle.sh` now also passes `-cpu m68040` explicitly rather than taking
the `virt` machine's default: which CPU a machine defaults to is the machine's business, and an
FPU-less one turns every F64 instruction into an F-line exception. All five arms remain 23/23
with the enables in.

### 3ae. The first floating point on four arms, with no floating-point instruction (2026-11-11)

§3ac counts floating point as the heaviest group between each arm and a REPL image: 19 ICs,
1,523 occurrences. §3ad enabled the FP units so that group could be worked on. **The first two
ICs of it turned out not to need them.**

`IC_IMM_F64` and `IC_FNEG` now lower on all five arms, and `x_float.hc` is the 24th oracle
case. The gap in `tests/repl_arch_gap_baseline.tsv` falls **33 → 31 on every arm**, still in
lockstep.

**WHY NO FP INSTRUCTION.** F64 travels through this compiler as its **raw 64-bit pattern in
integer registers and eval slots** (`host/compiler.c`, `EmitF64Op` / `EmitF64Convert`; rv64
moves it into `fa0` only for the duration of an arithmetic op and moves the bits straight back
out). So `IC_IMM_F64` is `IC_IMM_I64` under another name — rv64 shares the `case` label, and
now so does every arm — and `IC_FNEG` is a flip of bit 63. Four one-line additions and four
short cases.

**THE REFERENCE'S CONTRACT, NOT THE LOCAL CONVENTION.** `IC_FNEG` does **not push**. (This was
read off the `if/else` and is WRONG -- the push is in `EmitF64Op`'s shared tail, so it does. See
3ag, which is where it was caught and what it cost.) Every
integer unary op on every arm pops, works and pushes; rv64's `EmitF64Op` pops and leaves the
result in ACC alone, as its binary F64 ops do. An arm that followed its own local pattern
would have the eval depth off by one from there on. This is the kind of asymmetry that is
invisible until something depends on it, so it is written into each arm's comment beside the
code.

**THREE WIDTH TABLES DID NOT KNOW `RT_F64`, and the arm that REFUSED is the one that found
it.** The first run had x86-64 and rv32 passing and arm64, arm32 and m68k refusing —
`IC_ASSIGN`, "store through an address: width has no encoding here". `F64 t; t = v;` is a
store whose type is `RT_F64`, and:

| | What it did with `RT_F64` |
|---|---|
| x86-64 | fell into `StoreMem`'s `default:` — a silent 64-bit store. Right answer, no row |
| arm64 / arm32 / m68k | explicit `default: return 1` → a named refusal |
| m68k `KParamDeclaredWidth` | returned `K_PW_UNKNOWN`, so `Bits(F64 v)` fell back to the IC scan, which sees `&v` and no width |
| arm32 / m68k return conversion | refused outright — "this arm has no floating point at all" |

The last row is the interesting one. That refusal was **correct when it was written** and
stopped being correct without changing: it reasoned that a default would "return the integer
half of a double", which is true of an FPU register and false of a raw pattern. Under the
contract rv64 actually uses, an F64 return is byte for byte an I64 return and rv64 converts
neither. **A comment explaining why something cannot be done is a dated claim**, and this one
had expired: a limit's "how it fails" goes stale faster than "that it fails".

x86-64's silent `default:` is left as it is, with a comment: it reaches the same answer, and
restructuring it to refuse would be a change to the whole width surface for no measured
defect. But it is why x86-64 passed on the first run and said nothing. **An arm that refuses
teaches you more than an arm that is accidentally right** — §3q's encoder catalog is the same
argument one level down.

**THE CASE WAS WRITTEN AGAINST SPECIFIC WRONG LOWERINGS**, because a row that cannot fail is
worth nothing:

| Row | The wrong lowering it rejects |
|---|---|
| `Bits(0.1) == 0x3FB999999999999A` | a dropped or sign-extended half |
| `Bits(Tenth()) == …` | an F64 **return** that converts |
| `Bits(-a) == 0xBFB999999999999A` | — |
| `Bits(-0.0) == 0x8000000000000000` | an integer negate: `0 - 0` is `0` |
| `-(-a) == a` | **setting** bit 63 instead of flipping it |

`0.1` rather than the usual `1.5`: its two 32-bit halves differ (`0x3FB99999` / `0x9999999A`)
and the low half's bit 31 is set, so on the two arms that carry an I64 as a register pair a
dropped, swapped or sign-extended half cannot agree by luck. Every F64 constant in the
harnesses themselves has a zero low word.

And **not** `Bits(a) ^ Bits(-a) == 0x8000000000000000`, which was the first draft: that
cancels every bit of the constant, so a garbage `IC_IMM_F64` passes it. The same trap as
§3ad's exact-arithmetic rounding witness, one increment apart.

**Six controls, and arm64 joins the suite.** `make backend-controls` had sections for arm32,
m68k and x86-64 only — "not yet written up" rather than exempt. Each new control is one of the
wrong lowerings above, and the failure signatures are distinct, which is how you know the rows
are independent: *sets instead of flips* → `0x0f` (only the double negation fails),
*wrong half of the pair* and *no pop* → `0x13` (the two sign rows fail), *no `RT_F64` width
row* → REFUSED. The pair-order control is what makes 0.1's distinct halves load-bearing: bit
63 is bit 31 of the **high** half, which is `r5` on arm32 and `d0` on m68k — opposite ends of
the pair, so a swap fails on exactly one arm.

**What is left of the FP group: 17 ICs.** Four arithmetic ops, six comparisons, two
conversions, `FMOD` and four `F*_EQU`. Those *do* need the units §3ad turned on, and
`IC_TO_F64` / `IC_TO_I64` convert an eval slot **in place**, addressed by index, and the
slot size is per arm: `cc->tgt->slot_size` is **16 on arm64** against 8 on rv64, arm32 and
m68k (`g_slot` in each backend), while rv64's converter hard-codes `slot * 8`. An index
scaled by the wrong stride reads the neighbouring slot, which is the next thing likely to be
wrong.

### 3af. A frame quantity is not an immediate question (2026-11-11)

Six sites across arm64 and arm32 refused a function whose frame did not fit one add/sub
immediate. The refusal text named the cause honestly, which is why it was worth replacing:
nothing about a frame size is an immediate, and the fix is local to two helpers.

**The boundaries, measured and not assumed.** arm64 compiled a 2048-byte frame and refused
4096: `add/sub #imm12` covers 0..4095, and its `LSL #12` sibling covers the multiples of 4096
above that, so the gap in between is real. arm32's was **not a boundary at all but a hole** --
1008 ok, 1016 refused, 1024 ok, 1032 refused, 1040 ok, 2400 ok, 4096 refused -- because an A32
immediate is an 8-bit value rotated by an even amount. Adding one `I64` to a function could
make it uncompilable and removing one could fix it, with no monotone threshold to report.

**arm64's narrowest access is a local, not the frame.** `stur`/`ldur` reach -256..255 and the
scaled form is unsigned, so a local at a negative offset from `fp` goes out of reach past a
256-byte frame -- sooner than the frame adjustment itself does. `A64FrameMem` computes the
address into a scratch and accesses at 0, the same answer this file reaches everywhere else.

**The register form cannot name SP, and it assembles anyway.** `A64AddSubImm`'s own closing
comment suggests the obvious fallback -- "caller materialises the constant and uses the
register form" -- and following it produced a blob that compiled, agreed on all 24 other
oracle cases, and jumped to address 0 on the one deep frame:

```
8a4:  cb0a03ff   neg  xzr, x10        <- meant to be  sub sp, sp, x10
8b4:  8b0a03fd   add  x29, xzr, x10   <- meant to be  add x29, sp, x10
```

In the shifted-**register** form of add/sub, register 31 is XZR; only the immediate and
extended-register forms can say SP. `regs.h` already refuses to put that aliasing in the role
map, and `A64MovReg`'s comment already says so -- the hint was in the file and went unapplied.
The frame was never allocated and `x29` was loaded with the frame size instead of the caller's
`sp`. **A wrong register number is not a wrong answer; it is a different instruction that
assembles.**

**Two immediates, no register, no scratch.** `#imm12` and its `LSL #12` sibling together cover
any 24-bit quantity in two instructions, which is what the replaced refusal already claimed
("frame larger than a 24-bit immediate"), with no SP problem and nothing to clobber -- so
`IC_ENTER` cannot disturb the incoming arguments in `x0`-`x7` that its own spill loop still
reads. A frame is 16-aligned and so is each half, which `SCTLR_EL1.SA` requires of every
intermediate `sp`. arm32 keeps the register fallback instead: there `r13` is an ordinary
data-processing register, so the register form is simply correct, and no hole needs covering.

**The intermediate `sp` is a real window, even though no test can see it.** Two steps straight
into `sp` would, for one instruction, leave it at `fp - hi` -- *above* the saved `lr`/`fp` at
`fp - fa` that `IC_LEAVE` is about to load. The oracle harnesses take no interrupts, so no
case here can ever fail on it; anything that pushes on this stack in that window would
overwrite the frame. The two halves therefore accumulate in `A_SCR1` (x11, distinct from
`A_ACC` at x9, so a return value survives) and land on `sp` in one `add sp, x11, #0`, which
disassembles as `mov sp, x11` -- confirmed in `Deep`'s prologue at `0x104c`: `sub x11, sp,
#0x1, lsl #12` / `sub x11, x11, #0x2f0` / `mov sp, x11`, and 4096 + 752 = 4848. Said here
because "no test can see it" is the reason to write it down, not to leave it out.

**m68k is left refusing, on purpose.** Its limit is `(d16,An)` at +-32767, an **addressing-mode**
limit rather than an immediate-encoding one, so the same trick does not apply and a 64 KB
frame still refuses. A refusal whose cause is the addressing mode is a different repair.

**The case had to RUN, and its arithmetic had to be visible.** `tests/x86/exec/x_frame.hc`
sizes its functions from the measurement above rather than picking a large round number -- 129
`I64`s is 1032 bytes, arm32's second hole, and 600 is 4800, past arm64's `#imm12` and not a
multiple of 4096. A test using 4096 or 8192 would have sailed through both bugs. Each function
takes arguments and returns a computed sum over both ends of its frame, so a wrong scratch
register shows up as a wrong answer and not only as a crash. Three of its first six expected
values were arithmetically wrong and rv64 named them; arm64 then compiled it and trapped,
which is how the XZR encoding surfaced.

**A TOO-SMALL FRAME IS INVISIBLE UNLESS SOMETHING SWEEPS WIDE, and which part of the fixture
catches it was measured rather than argued.** Dropping the `LSL #12` half truncates a
4848-byte frame to 752, and it truncates the allocation and the addressing *together*, so
everything stays self-consistent: `sp` too shallow, `fp` still correct, each access landing
where it was written. Five versions of `x_frame.hc` were run against that one mutation:

| fixture | `no-lsl12` on arm64 |
|---|---|
| two leaves, each checking the two **ends** of its pad | ok -- invisible |
| + `pad[512]`, exactly 4096 bytes from `pad[0]` | ok -- invisible |
| + a deep frame that **calls**, still checking only the ends | ok -- invisible |
| + a 600-element **sweep** and no call | **SILENT** -- caught |
| + the sweep *and* the call (what is committed) | **SILENT** -- caught |

So the witness is the **wide sweep** alone, and neither of the two things *predicted* to be
witnesses is one. Two slots 4096 bytes apart cannot alias because **an element index never
enters the frame offset**: `pad[512] = 0x88` compiles to `sub x9, x29, #0x1, lsl #12` /
`sub x9, x9, #0x2c8` -- the array base, frame offset -4808, the same for every element -- then
`mov x9, #0x1000` (512*8, an ordinary integer), `add x9, x9, x11`, `str x9, [x10]`. A truncated
frame offset therefore shifts the whole array uniformly, and three scattered writes landing
4 KiB above where they belong fall in stack nothing reads. Six hundred of them walk off the end
of the frame. Both dead witnesses are kept with that written down, because a witness measured
to be dead is worth more than one assumed to be alive -- and the call earns its place for a
different reason: it is the only thing in the corpus that reaches arm64's `IC_END_EXP` `sp`
re-aim (`be_arm64.c:750`) with a frame needing both immediate halves, six `mov sp, x11` inside
`Deep` alone, which no control covers. The first draft of this section, of the fixture header
and of the control comment all asserted the aliasing and a callee-lands-on-the-pad mechanism
before any of it had been run; neither is what happens.

Four controls in `run_backend_controls.sh` hold the result: the register-form bug restored
verbatim, the `LSL #12` half dropped, `A64FrameMem`'s address computation removed, and arm32's
fallback removed. The first of them reported `MUTATION DID NOT APPLY` on its first run, because
its anchor had drifted when the SP routing above was added -- which is the third of that
script's three stated reasons for existing, doing its job.

**What this did not unblock.** `make repl-arch-gap` is unchanged: every arm is still missing
**31** of the REPL image's 104 demanded ICs, 2829 occurrences, and the first refusal when that
image is compiled is `IC_TO_F64`, as it was before. The IC gap is the binding constraint and
the frame limits were not. **Not measured:** how many functions in the REPL image the six old
sites would actually have refused -- the gap probe counts `case` labels, not frame sizes, so
nothing here says whether that number was large or zero.

### 3ag. The conversion is where the ISAs actually differ (2026-11-11)

`IC_TO_F64` and `IC_TO_I64` are the two places a double is BUILT or TAKEN APART, and they are
the most common FP ICs in the REPL image by a distance -- 331 and 149 of the group's 1,241
occurrences. They are also the first place in this port where the four arms needed genuinely
different code rather than four spellings of the same instruction:

| arm | i64 -> f64 | f64 -> i64 |
|---|---|---|
| rv64 | `fcvt.d.l` | `fcvt.l.d` (rtz) |
| x86-64 | `cvtsi2sd` (needs REX.W) | `cvttsd2si` |
| arm64 | `scvtf` | `fcvtzs` |
| arm32 | **a sequence** -- VFP converts 32-bit integers only | **a sequence** |
| m68k | **a longer sequence** -- `fmove.l` is a LONG, and every integer format is SIGNED | **a longer sequence** |

That is not this compiler being awkward: `libgcc` ships `__floatdidf` and `__fixdfdi` for
exactly these two arms. The interesting part is that **two arms run hardware and two run
software over the same rows**, which is a far better differential than five hardware paths
agreeing with each other.

**One rounding, and the arithmetic chosen to guarantee it.** `(double)(s32)hi * 2^32 +
(double)(u32)lo`: both converts are exact (32 significant bits into a 53-bit significand),
multiplying by a power of two is exact, so only the final add rounds -- which is what the
single instruction does. Assembling the value from three smaller pieces instead rounds TWICE
and gets 2^53+1 wrong, so 2^53+1 and 2^53+3 are rows in the fixture. Backwards, from `|x|`:
`hi = trunc(|x| * 2^-32)`, `rem = |x| - hi*2^32`, `lo = trunc(rem)` -- every step exact, the
truncation is what the hardware convert already does, and the sign goes on last as a
branchless `(v ^ m) - m`.

**The axis m68k sits further along than arm32.** VFP has an UNSIGNED 32-bit convert; the 68881
family has none at all, so the low half is split into two 16-bit pieces, each trivially
non-negative, and reassembled. And its rounding MODE lives in FPCR rather than in the opcode,
so truncation is set for the three converts and restored afterwards -- deliberately instead of
`FINTRZ`. Two things that arm make the cheaper choice possible: `FSCALE` multiplies by a power
of two exactly, so no `2^32` constant is ever materialised, and `fmove.d` reads the eval slot
straight out of memory, so the double never passes through a data register.

**The row that forced a four-way peel.** The obvious split -- take the high 32 bits, subtract,
take the low 32 -- is right for every value whose magnitude is below 2^63 and loses exactly one
that is not. `-2^63` is in range for `I64`, and its high half is `2^31`, which does not fit a
SIGNED `fmove.l` any better than a low half with bit 31 set does. m68k answered
`0x8000000100000000` while the other four arms were right. So the final shape peels SIXTEEN
bits at a time, four times: each piece is below 2^16, the top one at most 2^15 -- exactly 2^15
at `-2^63`, the value that forced the rewrite -- and every scale and every subtraction is
exact. **That is the difference between code that is right across the range and code that is
right across the range a test happened to cover**, and the only reason the distinction came up
is that the row was added because the FORMAT says it is a boundary, not because anything had
failed. `k-hi-half-one-piece` pins it: reverting to one signed piece drops the `0x100000` row
and nothing else, which is checked by hand so that a control that fires for the wrong reason
cannot pass as this one.

**And one claim in that paragraph had to be walked back.** It first read "instead of `FINTRZ`,
which a real 68040 traps to software" -- true, but it implies `FSCALE` does not, and Motorola's
FPSP emulates BOTH (`sint.sa` for `FINT`/`FINTRZ`, `scale.sa` for `FSCALE`). What the FPCR
route actually buys is that `fmove.l fp0,<ea>` and FPCR are hardware; `FSCALE` is picked for
exactness and for needing no constant, and pays a trap for it on a bare 040. `FMUL` by a
power-of-two constant would be hardware and equally exact. **A rationale that names a cost on
one side and stays silent about the same cost on the other is not a rationale**, and this one
survived review until the 040's unimplemented list was actually looked up. Big-endian already puts the high half at +0, which is the
order a double wants.

**rv64 answered `0xFFFF` on the first run, and so did every arm after it.** All sixteen
predicted bit patterns -- `0x41EFFFFFFFE00000` for 4294967295, ties-to-even at 2^53+1, -2.7
truncating to -2 -- were right, which is worth saying because it means the rows were written
from the format rather than from what the compiler happened to print. Five rows were added
afterwards, taking the case to **`0x1FFFFF`**: the two `-2^63` rows below, the low half with
bit 31 set in the F64 -> I64 direction (the first sixteen had it set only going the other way,
so a SIGNED low-half convert passed all of them), and `g = -FId(2.7)`.

**And one of those five rows failed on rv64 itself, which is the tell for a FRONTEND defect.**
A literal cannot be trusted to be the number written: `9223372036854775808.0` is `-2^63`,
because the lexer accumulates the digits into one signed `I64` before deciding the token's
kind. Probing that then turned up a second defect, which no row had tripped:
`9.223372036854775808e18` is three ULP low, because the fraction loop re-rounds its scale at
every digit. Both are written up as limits #34 and #35, both are invisible to this
oracle -- the frontend is shared, so every arm gets the same wrong constant and they AGREE --
and the `-2^63` row is therefore built as `-2^62 + -2^62`, two literals the frontend can hold
exactly.

**What the case caught that `x_float.hc` could not: IC_FNEG does not push, except it does.**
`EmitF64Op`'s push is in the SHARED TAIL after its `if/else`, so `IC_FNEG` pops its operand and
pushes the flipped value back -- net zero, or +1 from a lone accumulator. All four arms'
`IC_FNEG`, committed earlier the same day, stopped at the flip. Every `x_float.hc` row agreed
anyway, and still do: removing the push again leaves `x_float.hc` green at `0x1F`. The IC trace
says why, and it is not about where the operand sits but about which FORM of `IC_ASSIGN`
consumes the result -- and how hard that form looks at the eval stack:

| form | the lowering | shapes measured |
|---|---|---|
| `ICF_FRAME_SLOT` (`flags=0x2`, destination in `ic_data`) | `if (*psd) Pop(ACC)` — pops **only if the stack is non-empty**, else uses ACC | `a = -a`, `a = -*p`, every `x_float.hc` row |
| the general form (`flags=0`, `data=0`) | `if (*psd < 2) refuse` — **requires** `[address, value]` | `a = Tenth()`, `a = -Tenth()` |

So the tolerant form does not merely happen to read ACC: it is written to cope with an empty
stack, which is exactly the condition a missing push creates. What selects the strict form is a
**CALL in the right-hand side** -- that makes the frontend evaluate the destination address
first -- and `a = Tenth()` taking it with no negation at all is the control that shows the call
rather than the negation is doing the selecting. The refusal lands at the `IC_ASSIGN`, nowhere
near `IC_FNEG`. An argument push also reads the stack, which is why `Bits(-FId(2.7))` crashes
rather than refusing; it passes unmutated, so that shape is a real A/B and not a latent bug. **Two earlier drafts of this paragraph named a mechanism that had not been
measured** -- first a conversion reading the slot, then the operand's LOCATION -- and both
survived because the fix was already in and the gate already green. A corrected lowering does
not correct the sentence that explains it. **A lowering can agree with the reference on an entire corpus and still
have the wrong stack contract** -- the contract is only tested where something downstream reads
the stack rather than the accumulator.

**AND ONE CONTROL WENT QUIET WHEN THE BUG WAS FIXED.** `k-fneg-no-pop` -- remove m68k's pop
from `IC_FNEG` and require `x_float.hc` to go red -- had been firing since it was written. With
the missing push restored it reported `WRONG WAY: wanted fire, got pass`, and correctly: once
`IC_FNEG` pushes, a missing pop leaves ACC holding the right value and only the DEPTH wrong,
which nothing in `x_float.hc` looks at. It now runs against `x_f64_conv.hc`, where a call's
result is negated in place and the depth is therefore load-bearing, and fires again. **A control's CASE is part of the
control**, and this one stopped measuring anything without a line of it being touched -- the
same shape as a gate whose predicate can no longer match, arriving from the other direction.

**Two gates earned their keep in the same hour.** The encoder catalog checked 30 new rows
against GNU `as` -- every AArch64 and 68k encoding was right first time, and all fourteen arm32
VFP rows were too, including the single-register number SPLIT across bit 7 and bits 19:16 in
the VMOV form and across bit 22 and bits 15:12 in the VCVT form. Then its COVERAGE rule failed
the build for a different reason: the m68k lowering was packing displacement words by hand
inside `KEmitOneIC`, with no row comparing them to anything. Three composite encoders later it
passes, which is the rule working as intended rather than a formality. The catalog's arm32
header also needed a `.fpu` line naming the same unit the harness declares -- without it `as`
rejects every VFP row for its TEXT, which reads as fourteen encoder bugs at once.

### 3ah. A width that was right by coincidence (2026-11-11)

`f += g` is not `IC_FADD` with an assignment wrapped round it. The four compound
assignments are ICs of their own with a different shape -- consume an ADDRESS and a
right-hand side, read the old value through the address, operate, store back, and push
the result as well -- and the natural way to implement that is to write a second emitter.

**None of the four arms wrote one.** Every arm already had this exact shape for `i += 1`,
so each routed the new ICs into it: arm64 and x86-64 added a branch to the switch inside
their compound-assign helper, arm32 and m68k added four lines to the map that re-enters
the plain binary IC. On the pair arms that makes `f op= g` and `f = f op g` the identical
instruction sequence **by construction** -- the property that map was built for, when the
thing that would otherwise exist twice was a software divide. Counted: **32 lines of
code** across the four backends, against 149 of fixture, 56 of controls and 32 of comment
beside the code -- before this section. That ratio is not an accident of this increment;
it is what it costs to add an IC to four arms at once and be able to say afterwards which
of them you actually tested.

**The one thing that did not carry itself was the width,** and it is the sort of finding
that only a question gets you -- no fixture would have failed. `host/parser.c` emits
these ICs with `RT_F64`, and then the very next line overwrites `arg1_type_pointed_to`
with `CompoundStoreType`'s answer, which is derived from the LVALUE: the destination's
`IC_DEREF`, falling back to the global's declared type, falling back to `RT_I64`. For
every F64 destination that chain lands on `RT_F64` or `RT_I64`, both eight bytes. So
nothing was wrong -- but nothing in the chain *states* that an F64 store is eight bytes,
and the arms do a **typed** access on that field. The reference emits an unconditional
8-byte `fld`/`fsd`; the arms now pin `RT_F64` and agree with it by declaration.

The shape worth naming: **a value that is always right is not the same as a value that is
guaranteed right, and a typed access on it is a standing bet that the derivation never
changes.** x86-64 would have hidden a narrow answer indefinitely, because its `LoadMem`
reaches 64 bits through a `default:` rather than a row -- the same silent fallback that
[§3ae](#3ae-the-first-floating-point-on-four-arms-with-no-floating-point-instruction)
recorded when m68k's explicit refusal was what found a missing `RT_F64` row.

**m68k needed the same question asked once more.** A parameter's slot is rewritten by the
prologue at the width the body reads it at, and that width comes from a walk over the ICs
that address the slot. The walk's list of "accesses that consume an address AND carry a
width" had the integer ten and not the F64 four, so `F64 x` with an `x -= c` in the body
would have answered UNKNOWN there. `KParamDeclaredWidth` answers first and has an
explicit `RT_F64` row, so it cost nothing -- but it made the two routes' cross-check
one-sided for the one shape that reaches it, which is the opposite of what a cross-check
is for. The fixture's last row is an `F64` **parameter** as the destination, and it is the
only row in the corpus that reaches that walk at all.

**The control that earned the fixture's structure.** `a64-fequ-store-dropped` deletes the
store and leaves everything else: the lowering then computes the right answer and hands
it back as the expression's value while never writing the variable. Predicted **0x4451**
before running, measured **0x4451** -- exactly the five rows that read the EXPRESSION
survive and every row that reads the VARIABLE afterwards drops. That is also the only
evidence that the push is real: those five rows can only be reading the pushed result,
because the variables they name are stale. Two events, one control, in opposite
directions.

All six masks were written down before any of them ran and all six matched
(0x8C0E3 / 0x4451 / 0x8EFE3 / 0x8C0E3 / 0x8EFE3 / 0x1BD0FF), which is worth recording
only because the last increment's `x86-divsd-is-mulsd` prediction was WRONG -- 0x18FF and
not 0x187F, because `4.0 / 1.0` survives div becoming mul. A prediction that misses names
a weak row; a prediction that hits says the model of what each row tests is right. Both
are results; only the unwritten prediction is not.

**And one claim was walked back before it was written.** The first draft of the arm64
comment said the depth question was "already answered" because "no path exists here that
the integer corpus has not already walked". It is the reverse. The reference emitter has
a second path for a right-hand side still in the accumulator; `HOLYC_IC_TRACE` finds no
source shape that reaches it, arm32 and m68k **refuse** below depth 2, and their corpus is
green -- which means that branch has apparently never executed for an **integer** either.
It is pre-existing and shared, not covered. The honest claim is the narrow one: this
change adds no new untested copy of it. Compare
[§3ag](#3ag-the-conversion-is-where-the-isas-actually-differ), where three successive
plausible explanations of `IC_FNEG` were wrong for the same reason -- a story that fits
every observation is not yet a mechanism.


### 3ai. Two instructions that do the job, and both are the wrong job (2026-11-11)

`a % b` on a double is the only F64 operation that no arm here has an instruction for --
meaning no instruction computing the function the REFERENCE computes, which is the
distinction this whole section turns on. The reference spells it `a - trunc(a/b)*b` in five steps, three of them
rounded. Two instructions look like they would shorten that -- m68k's `FMOD` opmode, which
is the whole computation, and an FP round-toward-zero, which is step two -- and **each of
them computes a different function than the reference does.** That is the whole content of
this increment, because neither difference is visible without a row written for it.

**m68k has an FMOD opmode.** It computes the EXACT remainder. `1e17 % 3.0` is exactly
`1.0`; three rounded steps give `0.0`, because `a/b` lands far above 2^53 and the quotient
it rounds to is not the true one. The oracle compares bit for bit with rv64, so **being
more correct than the reference is a failure.** `k-fmod-native` swaps the lowering for the
real opmode and drops **exactly three rows** -- predicted `0x3FC7F`, measured `0x3FC7F`:
that one, and the two whose result is a zero. Those two are the subtler half: when the
quotient is exact the subtraction is `x - x`, which IEEE says is `+0.0`, while a real
`fmod` returns a zero carrying the DIVIDEND's sign. Every positive row agrees either way.

**And m68k has an `FINTRZ`**, a round-toward-zero in the FP unit, which is the obvious
way to spell step two and is also wrong, in exactly one place. The
reference truncates by going THROUGH A SIGNED 64-BIT INTEGER, and that round trip
**destroys the sign of a zero**:

| | `-0.0 % 3.0` |
|---|---|
| reference | `q = -0.0` → integer `0`, sign gone → `+0.0` → `+0.0*3 = +0.0` → `-0.0 - +0.0` = **`-0.0`** |
| `FINTRZ` | `q = -0.0` → trunc keeps `-0.0` → `-0.0*3 = -0.0` → `-0.0 - -0.0` = **`+0.0`** |

`k-fmod-fintrz` drops **exactly one row** -- predicted `0x3FFEF`, measured `0x3FFEF`. That
number is the entire justification for `-0.0 % 3.0` existing in the fixture: nothing else
in it, and nothing that could be added to it, separates those two lowerings. Everywhere
else they agree, including above 2^53, where every double is already an integer. Note also
that a native `fmod` agrees with the reference on that row, so the two controls are
checking genuinely different things and both are needed.

The other three arms each already had an integer round trip to reuse -- arm64
`fcvtzs`/`scvtf`, x86 `cvttsd2si`/`cvtsi2sd`, arm32 its own helper -- so all three take the
reference's path. But **it is worth being exact about which of them could have gone wrong
here**, and the answer is not what a glance at the backends suggests. Asked of each arm's
OWN assembler, rather than inferred:

| | FP round-toward-zero | available? |
|---|---|---|
| m68k | `fintrz.x` | yes, and the control mutates to it |
| arm64 | `frintz d0,d1` → `1e65c020` | **yes, baseline, no flags** |
| arm32 | `vrintz.f64 d0,d1` | **no** -- rejected at default, needs `-march=armv8-a -mfpu=fp-armv8`, and the oracle runs `-cpu cortex-a15` (ARMv7) |
| x86 | `roundsd $3,%xmm1,%xmm0` → `66 0f 3a 0b c1 03` | assembles, but it is SSE4.1 |

So **arm64 could have made exactly m68k's mistake** and did not. There is no second control
for it, and it does not need one: the fixture row is shared, so if arm64's lowering were
changed to `frintz` that row would diverge from rv64 there too. What `k-fmod-fintrz` buys
is the proof that the ROW HAS THAT POWER, measured once; the row then protects every arm
that could reach the instruction.

x86's line is a warning about a different gate. `roundsd` assembles fine with
`x86_64-elf-as`, and the oracle launches x86 with **`-cpu max`** -- QEMU's "everything the
accelerator can do" model, rather than a baseline one. **What is measured here is the
absence of a gate, not the presence of the feature:** this backend is SSE2 throughout and
says so in a comment, and nothing in the harness enforces it, so an SSE4.1 instruction
would be caught by no gate we have. Whether `-cpu max` would actually EXECUTE `roundsd` was
not measured -- doing so needs a 3-byte-opcode-plus-imm8 encoder this arm has no catalog
for -- so the claim is only that the oracle's CPU model is chosen to be more capable than
the ISA the backend targets, and that the difference is unpoliced. (The same
shape as [§3ad](#3ad-present-is-not-enabled-the-fp-unit-on-four-harnesses-2026-11-11) and
the `SCTLR_EL1.SA` note at the top of `be_arm64.c`, where QEMU does not raise an alignment
check the hardware specifies: the emulator not objecting is not the hardware agreeing.) x86 gets the nearby mistake as its control instead -- `x86-fmod-cvt-rounds`
switches the convert's own rounding mode from truncate to nearest, dropping to `0x047F0`.

A second reason not to use either m68k instruction, which is in the backend comment and not
in any control: **on a real 68040 both `FMOD` and `FINTRZ` are unimplemented and trap to
the FPSP**, Motorola's software package (`smod` for `FMOD`, `sint.sa` for `FINTRZ`). So on
that hardware the one-instruction form is a trap into a software routine -- whether that is
faster or slower than the five-step sequence was not measured and the claim is not made.
Either way it is not the simple win it looks like, and it is not something a QEMU-backed
oracle can discover: it came from reading Motorola's source. It is recorded in the backend
because the next person to see `K_FOP_FMOD` in the opmode table will wonder why it is
defined and never used.

Both m68k opmodes are **named in the backend the arm does not use them in**, with encoder
catalog rows, so GNU `as` is what says `0x21` and `0x03` are right. Without that a wrong
opmode would make both controls fail for the wrong reason while still going RED -- the
shape [§3ah](#3ah-a-width-that-was-right-by-coincidence-2026-11-11) and the anchor
preflight below are both about.

**The refactor came first, and a pure move has a better gate than a control.** arm32 and
m68k truncate by a SEQUENCE, not an instruction, and those sequences clobber every
register an operand could live in -- m68k's four-way 16-bit peel even changes FPCR. So
FMOD needed them as helpers, and both operands had to stay in their eval-stack slots
across the call with a third slot carrying the quotient. That constraint shaped the
lowering; it was not a preference. The move itself was checked by **byte identity**: every
F64 case in the corpus compiled to the same bytes on all four arms before and after, same
combined hash. A control can only say a mutation is visible; byte identity says nothing
changed at all.

**The move broke a control, silently, and that is the more useful finding.** Hoisting
`A32ConvertSlot` above `A32EmitOneIC` put its `(v ^ m) - m` sign fixup ABOVE `case
IC_FNEG:` in the file. `a32-fneg-wrong-half`'s anchor was that one line, and `mut()`
replaces only the FIRST occurrence and is satisfied by a count of one OR MORE -- so the
control would have mutated the CONVERSION. **It would still have gone RED**, because the
case it checks also converts, so the suite would have stayed green with the control
measuring something else entirely. The suite now refuses to run unless all 64 anchors
match exactly once, and the preflight is proven to exit 1 on a duplicate. Its own first
victim was itself: scanning for `mut "$` it matched the literal in its own source, read
the next character as an arm letter and died with `KeyError: "'"`.

**Then the fixture's own operands turned out to be wrong.** Its first run returned
`0x3E7FF` instead of `0x3FFFF` **with all five arms agreeing** -- which is the shape of a
frontend defect, not a backend one, and it was: `0.75` and `0.375` are both exactly
representable and the lexer produces both **+1 ULP high**. That is
[#35](HOLYC_STRUCT_LIMITS.md), documented two commits earlier in the same session, and
avoided deliberately for the large values (`10^17` is built by multiplication) before
being walked into on two innocuous fractions. The rows are now built by exact division.
`0.25` and `0.5` are exact while `0.75` is not, so **there is no digit-count rule** -- each
literal has to be checked, and `make fixture-literals-check` now checks all 41 of them
before the oracle runs. Its failure message says not to record the lexer's value as
expected, because that pins the defect into the corpus.

**One more frontend defect fell out of reading the parser for this.** `%=` on a double
emits the INTEGER `IC_MOD_EQU` on the two bit patterns: it sits in the branch it shares
with `<<=` and `>>=`, which has no F64 test, and no `IC_FMOD_EQU` exists for it to emit.
Measured, not predicted: `F64 a = 7.5; a %= 2.0;` leaves `a` at `4.1720134847010026e-308`,
while `a = a % b` is correct on all five arms. Oracle-blind for the same reason as the
literal: shared frontend, every arm agrees. Recorded as
[#36](HOLYC_STRUCT_LIMITS.md), not worked around.

**What this increment is really about** is that three separate things went wrong in ways a
green suite reports as success -- a control mutating the wrong site, a fixture asserting
the wrong operand, and a frontend defect every arm reproduces identically -- and each one
needed a different kind of check to see it: byte identity, correct rounding, and reading
the parser. The oracle found none of them.


### 3aj. Unwinding, and the IC that cannot be tested at all (2026-11-12)

`try{} catch{} throw()` is three ICs and 217 occurrences, and it is now lowered on all four
arms. `x_try.hc` returns `0xFFFFF` -- twenty rows -- identically on rv64, rv32, x86-64,
arm64, arm32 and m68k. The REPL arch gap goes **14 to 11**, and the oracle floor 30 to **31**.

**The increment began by abandoning a different one -- for a reason that turned out to be
wrong; see the correction below.** `IC_CALL_INDIRECT2` is the largest single IC left (157
occurrences) and was the obvious next target. It was argued to be, with this harness,
**untestable**: the oracle turns each blob into an object with `objcopy -I binary`,
so the image has no symbols and nothing can resolve an import slot. A call through it would
jump through a zero. Four lowerings could have been written and the only gate able to say
anything would have been the gap number going down -- no oracle row, and **no control could
ever be RED**, because a control needs a running case to change the answer of. That is
recorded here rather than attempted: the gap cannot reach 0 until the harness resolves
imports, which is a harness increment, not a backend one.

So the question "which IC is biggest" was replaced by "which IC can be *measured*", and
try/throw wins it: kernel-free, executable, and three ICs instead of one.

**That abandonment rested on a false premise, and the premise was checked only after the
commit was written.** "`IC_CALL_INDIRECT2` cannot be tested at all" was reasoned from how the
harness links blobs, never measured -- the same shape as the `__task` claim retracted below,
which also sounded like a disclosure and was also false. **It is false.** `EmitCallDispatch`
(`host/parser.c:629`) emits the IC through `fn->import_var->data_addr`, and that import slot
is **an ordinary global named `__imp_<Fn>`, added to the hash table** by the same code that
creates it (`host/parser.c:1092-1104`). A kernel-free unit can therefore declare the extern,
**plant the slot itself**, and call through it:

```c
extern I64 Target();
I64 Real() { return 0x1234; }
I64 main() { __imp_Target = &Real; return Target() == 0x1234; }
```

Measured: rv64 runs it and the four arms refuse with `no lowering yet for -- IC_CALL_INDIRECT2
(0x5e)`. So there *is* an oracle row, a control *can* be RED, and the largest single IC left
is a normal increment rather than a harness blocker. The sentence that kept it off the list
for a whole increment was reasoning dressed as a measurement -- twice in one commit, which is
the finding, not the IC. The lowering it had been blocking landed straight afterwards:
[§3ak](#3ak-the-ic-that-was-supposed-to-be-untestable-2026-11-12).

**The mechanism is four fields and no new idea.** `IC_TRY_ENTER` writes `{prev, sp, fp,
catch_pc}` through the address `IC_LEA` left in ACC and publishes the record as `__try_top`;
`IC_TRY_LEAVE` pops `__try_top` back to `prev`; `IC_THROW` stores the code, loads the record,
restores `sp` and `fp` and jumps to `catch_pc`.

**Why restoring only `sp` and `fp` is enough -- and why that is incidental.** Nothing saves a
callee-saved register, which looks like a bug until you find the reason: register promotion
(`host/compiler.c`) **bails out of any function that takes the address of a frame slot**, and
a try always does, because the record is a local reached by `IC_LEA`. On top of that all four
arms answer `lowers_reg_local` 0, so promotion never runs for them at all. Neither fact is
stated anywhere near the throw, and neither is a decision about exceptions -- they are
consequences. An arm that starts promoting has to revisit this, so the fixture says so in its
header rather than leaving it to be rediscovered.

**What the four arms disagreed about**, which is the entire argument for doing them together:

| arm | the thing only this arm has to get right |
|---|---|
| arm64 | `A_SP` is **register 31**, which every register form reads as XZR. `mov scr, sp` stores **zero**; sp travels through a GPR via `add Xn, sp, #0` in both directions. |
| m68k | **big-endian**: a 32-bit pointer in an 8-byte field is at **+4**, the zero at +0 -- the *opposite* of arm32, where the address is at +0. |
| arm32 | the address at +0, and `except_ch` needs **both halves** stored because HolyC reads the code back as an I64. |
| x86 | **two scratch registers**, not three, so the record's address stays in ACC rather than being moved aside. |

The two pair arms are the useful half of that table: they read *the same record layout at
different byte offsets*, so a lowering that hardcoded either offset passes on one and fails on
the other. A single 32-bit arm would have made that choice invisible.

**Each arm also needed a non-linking indirect jump and a trap**, and on every one of them the
jump is a bit or a field away from a call the arm already had: `br`/`blr`, `bx`/`blx`,
`jmp (An)`/`jsr (An)`, and x86's `FF /4` against `FF /2`. That is the single-field slip the
encoder catalog exists for -- and the catalog **failed first**, correctly, because arm64's
rows were added and arm32's forgotten. 262 to **271 rows**, all byte-identical to each ISA's
own assembler. x86 has no catalog at all, so its `/2` vs `/4` is checked by nothing but a
control that swaps the field deliberately.

**The traps are unreachable by construction and that is stated, not glossed.** A throw with
`__try_top` empty is a program error, and the reference traps there too -- so there is no
agreed answer for the oracle to compare and no row can reach it. `brk`, `udf`, `illegal` and
`ud2` are therefore gated only by the catalog's bytes, which is what the catalog is for.

**Three of my own mistakes, since they are the part worth keeping.**

1. **A row that asserted the wrong thing.** The three-deep row originally read
   `try { throw('Mid'); } catch { r |= 0x40000; }` with a comment calling that catch "already
   left, must not run" -- but it is the innermost *active* handler for its own throw, so of
   course it runs. rv64 returned `0xC37FF`. **The lowering was right and the fixture was
   wrong**, which is the same shape as the literal contamination in
   [§3ai](#3ai-two-instructions-that-do-the-job-and-both-are-the-wrong-job-2026-11-11) one
   commit earlier, and the second time in two increments that a fixture asserted something
   other than what it claimed.
2. **A comment that described code I had not written.** On arm32 I wrote that the two
   `Fs->except_ch` stores were "predicated NE, so nothing has to know their length" -- and
   emitted them unconditionally. `A32MemImm` takes no condition code. With `Fs` null that
   stores through zero. It is a branch now, and the comment says why the ISA's own idiom was
   *not* available rather than claiming it was used.
3. **An unbounded throw.** The three-deep row's second `throw('Last')` sat after a catch that
   falls through to it. An arm whose `THROW` failed to pop the record it unwound past would
   re-enter that catch and reach the same throw again -- **an infinite loop, not a wrong
   answer**. A hang is the worse failure: it reads as a timeout, which is also what a broken
   emulator looks like. It is `if (mid == 1) throw('Last')` now, bounded the way the rethrow
   row above it already was.

**And one near-miss in the gate itself, which is the finding most worth carrying.** The
control filter matches a control's **name**. The eleven controls this group held at the time
(thirteen now) were named after the IC each breaks -- `-throw-`, `-leave-`, `-try-` -- so a
run filtered on `try` executed **one of the eleven** and finished with `OK -- every control
behaved as required`. Nothing was wrong;
the run simply had not done what I thought I had asked for. The only line that distinguished
it from a real pass was the `FILTERED ... 74 control(s) NOT run` warning, which is a number
you have to actually read. Every name in the group now contains `unw`, and the script says
why. Same family as the dead `grep -qi 'skip'` in
[§3v](#3v-cleaning-out-the-x86-isms-the-plan-2026-11-10), which had never been able to match
its own producer's output: a gate that reports success for work it never did.

**FIVE OF THE ELEVEN CONTROLS PASSED ON THEIR FIRST RUN**, and that is the most useful thing
in this section. Eleven mutations were written, one per mechanism, each with its prediction
recorded before the run. Six went RED. Five came back `WRONG WAY: wanted fire, got pass` --
meaning five of the eleven mechanisms I had just claimed to have tested were **not tested at
all**, and `x_try.hc` returning the right answer on five arms had said nothing about them.
Both causes were in the fixture, not in the lowerings. The lowerings were right the whole
time; the evidence was not.

**Cause one: IC_THROW's two stores are one cell.** `IC_THROW` stores the code to the planted
`__task` block *and* through `Fs->except_ch`. Kernel-free those are the **same address** --
`except_ch` is `__task`'s first field and the entry chunk emits `Fs = &__task` -- so each
store repaired whatever half the other dropped, in either direction, and the two half-drop
controls were invisible. The fix is in the fixture: its last row keeps a handle on `__task`
(`t0 = Fs`, taken **before** `Fs` moves), repoints `Fs` at a local `CTask`, and reads an
eight-character code's two 32-bit halves back through **each** pointer. With `Fs` at `ct`,
only the `Fs` store can write `ct` and only the `__task` store can write `*t0`.

**A claim published here and now retracted.** The first version of this section said the
`__task` store was **unobservable** kernel-free -- that nothing could name the planted block,
so no control aimed at it could ever fire -- and used that to justify retargeting both
half-drop controls at the `Fs` store. It is false, and false in the direction that costs
coverage: `Fs` already holds `&__task` at entry, and a fixture only has to keep the pointer
before repointing it. Measured `0xFFFFF` with both reads live. There are now **four** half-drop
controls, one per store per pair arm, where that claim had talked me down to two, and the two
it cost are `0x20000` and `0x40000`. The honest-sounding sentence -- "saying so is better than
implying the fixture covers it" -- was doing the opposite: it dressed an untested assumption
as a disclosure.

Predicted `0xFFFF` on both; **measured `0xFFFE`**, and the extra lost bit is worth the
paragraph. (Those figures are from the eleven-control run; with both reads live the same two
controls now predict and measure `0xEFFFE`, and the two new `__task` ones `0xBFFFF` -- the
asymmetry between the pairs being this same ordering seen from each side.)

Row `0x0001` reads `Fs->except_ch` while `Fs` still points at `__task`, where both
stores land -- and the `Fs` store runs **second**, so its mutated low-half value overwrites
the correct high half the `__task` store had just written. The prediction stands as written
and the measurement is recorded next to it: the two stores are ordered, which no row had been
designed to show.

**Cause two: a stack leak is harmless until something reads `sp`.** The other three controls
break the stack pointer -- one deletes the `sp` restore, two swap the non-linking jump for the
call form, which pushes a return address past the `sp` the throw has just restored. All three
passed, because a *constant* stack offset is harmless: the eval stack stays self-consistent,
every local is reached through `fp`, and so every expression after the catch still computes
the right answer. The fixture's deep arithmetic row, written precisely to catch this, cannot.

**The first fix for that was wrong, and it is the better finding.** I made the fixture throw
4096 times, meaning to exhaust the stack, picked the count from the harness stack sizes, and
ran it. All three still passed. **None of the four images has a guard page.** Each stack is a
16 KiB `.space` in `.bss` (all four of them -- the 4 KiB regions in those harness files are
page tables, IDTs and trap stacks, not the main stack, which an earlier note in this session
had wrong), and what lies below it is simply more RAM. m68k made the arithmetic exact: `jsr`
pushes a **4-byte** return address on a 32-bit arm, so 4096 throws drifted exactly 16 KiB --
landing precisely on the trap stack, where nothing ever read it. Raising the count does not
fix that; it only moves the scribble into the harness's own `.text`, corrupting the code that
does the printing, which can **hang** instead of answering. A hang is the worse failure, for
the reason already recorded two mistakes above.

So read `sp` instead of waiting for it to collide with something. A callee's frame begins at
whatever `sp` held at the call, so **the address of a local inside a callee is a reading of
`sp`**:

```c
I64 SpProbe() { I64 x; x = 0; return (I64)(&x); }
...
a = SpProbe();
try { Thrower(); } catch { }     /* the throw must come FROM A CALLEE */
b = SpProbe();
if (a == b)  r |= 0x8000;
```

One leaked unwind is enough -- no iteration count, no dependence on what happens to sit below
the stack -- and only the *equality* reaches the oracle line, so the per-arm addresses never
enter the comparison.

**The throw has to come from a callee, and the fixture now measures that rather than asserting
it.** Thrown in `main`'s own frame nothing is discarded: the code is pushed and `IC_THROW` pops
it, so `sp` at the throw already equals the `sp` the record saved and a missing restore leaks
nothing. That was reasoning when the fixture had only the callee row. It carries a row of its
own now, and the two controls separate the two faults exactly as predicted: deleting the `sp`
restore gives `0xF7FFF` -- the callee bit goes, **the in-frame bit survives** -- while the
linking jump gives `0x77FFF`, losing both, because a pushed return address does not care
whether a frame was discarded. Nine exact hex predictions written before the run, nine hit.
**13/13 RED.**

**A structural gap this turned up: x86 has no encoder catalog at all.** 0 `CatBegin` rows,
and `check_encoder_catalog.sh` scans only `be_arm64.c`, `be_arm32.c` and `be_m68k.c`. arm64,
arm32 and m68k each have ~90 rows that GNU `as` checks byte for byte; every x86 encoding in
this tree is gated by execution alone. That is why `x86-unw-jmp-is-call` is the only thing
standing between `FF /4` and `FF /2`. m68k's pair *does* have rows -- `jmp (%a0)` and
`jsr (%a0)` -- which gates the **encoder**; the control gates the **call site**, that
`IC_THROW` reaches for the non-linking one. Different claims, both wanted. Giving x86 a
catalog is its own increment and is not done here.

**What is still lowered but not exercised.** arm32 zeroes the high half of `__try_top` and
nothing reads it: that store is defensive and **ungated** -- and given the paragraph above,
read that as a thing to go and test, not a thing to be comfortable about. On the `__task`
store's history, which is worth not garbling:
`tests/exec/cases/e_throw_fs_except_ch.hc` records that storing to `__task` **alone** was the
bug -- once the kernel repoints `Fs` at its own `CTask`, `PutExcept` and the REPL's `ExePutS`
catch read 0, and on the HiFive Unmatched a missing `Print` argument came out as silence with
`ans=0`. The `Fs->except_ch` store is the fix that case pins, which is why it is the one
`x_try.hc` goes to the trouble of isolating.


### 3ak. The IC that was supposed to be untestable (2026-11-12)

`IC_CALL_INDIRECT2` -- a call to a **named** function whose body the unit does not have -- is
lowered on all four arms. 157 occurrences, the largest single IC left.
`tests/x86/exec/x_import_call.hc` returns **`0x3FFF`**, fourteen rows, identically on rv64,
rv32, x86-64, arm64, arm32 and m68k. The REPL arch gap goes **11 to 10** (94/104 demanded ICs
now have a `case`, and the occurrence count falls 1371 to 1214 -- exactly this IC's 157), and
the oracle floor 31 to **32**.

**The whole increment is one sentence of §3aj being wrong.** That section recorded this IC as
untestable with this harness and lowered try/throw instead, reasoning that the oracle links
blobs with `objcopy -I binary`, so the image has no symbols and nothing can fill an import
slot. Every clause of that is true. The conclusion does not follow, because **the slot is not
a linker artifact**. `host/parser.c:1092-1104` creates it as an ordinary global named
`__imp_<Fn>` and `HashAdd`s it beside the function -- so *source can name it*, and a
kernel-free fixture plants it itself:

```c
extern I64 Target();
I64 Real() { return 0x1234; }
I64 main() { __imp_Target = &Real; return Target() == 0x1234; }
```

One assignment is the entire difference between "needs a new harness" and "needs a normal
lowering". The cost of not checking was a whole increment's delay, and the check took one
compile.

**The lowering is `IC_CALL_INDIRECT` with one step changed.** That IC was already lowered
everywhere; it pops its target off the eval stack. This one loads its target from the global
instead, and **nothing was pushed for it**, so `*psd` is left alone. Everything after --
argument shuffle, linking indirect call, result into ACC -- is the same code.

**There are THREE producers, not two, and the third is the one that matters.** Besides
`EmitCallDispatch`'s import arm (`host/parser.c:634`), `host/compiler.c:3486-3491` *rewrites*
`IC_CALL` into `IC_CALL_INDIRECT2` during AOT for any function whose label is in this unit but
undefined -- and it sets `ic_class` just as the parser does. The third arm,
`EmitCallDispatch`'s `&fn->exe_addr` (`parser.c:645`), is a *host* pointer into an earlier
REPL unit's `CHashFun` and leaves `ic_class` NULL; it is not a blob global, an AOT cross
compile has nothing to resolve it against, and all four arms refuse rather than emit an
address meaningful only in this process -- the same direction as the `GlblAddr` helpers
(§3aj).

**So "all 157 are served" had to be measured, because no gate can see it.** `repl-arch-gap`
counts `case` labels, so a refusal *inside* the new case is invisible to "94/104" -- the gap
would read 10 whether this lowering served every occurrence or none. Counted directly, with a
temporary tally in the rv64 case: of the `IC_CALL_INDIRECT2`s in
`kernel_repl_exepubs_demo.hc`, **471 carry `ic_class` and 0 are NULL** (471 = 157 × the three
emission passes). The refusal arm never fires on the REPL image.

**The reach limit is pre-existing and shared.** The slot's address goes through `adr` (±1 MiB)
on arm64 and `lea d16(PC)` (±32 KiB) on m68k, and a REPL-sized image will exceed both. That is
not a restriction this increment adds: `IC_IMM_I64`'s `ICF_GLBL_ADDR` path
(`be_arm64.c:668`, `be_m68k.c:1211`) already uses exactly these forms and already refuses with
the same message, so *every* global address in the tree shares the ceiling. A far form for
both arms is its own increment; until then the failure is a refusal, which is the right
direction.

| arm | the thing only this arm has to get right |
|---|---|
| x86-64 | six arguments go in registers and the rest on the stack, and `X86CallArgs` carries each stack argument **through SCR0** -- which is where the target is. Above `X86_NARG` the target must move to SCR1 first, or the call goes through the last stack argument. |
| m68k | **big-endian**: the slot is 8 bytes and an address is 4, so the live half is at **+4**. arm32 reads the very same slot at **+0**. |
| arm32 | the live half at +0 -- and `blx` branches through the register it loaded, where m68k cannot. |
| m68k | `jsr` takes an effective address, so the loaded target moves from a data register into an **address** register before the call (M15, again). |
| arm64 | SCR0 is x10, clear of the x0-x7 argument registers, so the target can be loaded before the shuffle rather than dodged around it. |

That is the **third** time in two increments the two 32-bit arms have disagreed about which
half of an 8-byte cell holds a 32-bit value -- `IC_THROW`'s record, `KPushPair`'s order, and
now an import slot. It is the clearest standing argument for carrying both rather than letting
one stand in for the other.

**Six controls, all RED**, and two of them changed what the code says rather than what it does:

- **The fixture's argument counts are the assertion.** Rows at 6, 7 and 8 arguments straddle
  `X86_NARG`; every multi-argument row weights its parameters by distinct powers of two, so a
  permuted argument list is a wrong answer rather than a lucky sum. `x86-imp-target-clobbered`
  deletes the move and the case stops printing at all.
- **`*psd` is NOT a silent trap, and four of my own comments said it was.** All four lowerings
  were commented with "nothing was pushed for the target, so `*psd` is untouched -- the quiet
  way to get this wrong". The two depth controls decrement it anyway, and both **refuse**:
  `assignment without [address, value] on the eval stack -- IC_ASSIGN`, before a byte is
  emitted. The eval-stack depth guards already catch it. The controls stay; the four comments
  were corrected. **Third claim in two commits where prose ran ahead of a measurement**, and
  the cheapest of the three to have checked.

**And the control harness matches anchors as SUBSTRINGS.** Copying `IC_CALL_INDIRECT`'s
`CallReg(b, p, r, argc > X86_NARG ? X_SCR1 : X_SCR0);` verbatim into the new case made the
existing `x86-indirect-tgt-clobber` control's anchor match **twice**, and the preflight
refused to run the entire suite rather than mutate an unintended site. That is the preflight
doing exactly the job it was added for -- a duplicated line is not a style problem when a
gate addresses code by its text -- and the fix belongs on the new side,
which now spells the call out with a comment saying why.

### 3al. The guard four backends never had, and the two mutations nothing here can catch (2026-11-12)

The system-op group -- `PUSHFD POPFD CLI STI PAUSE HLT INT`, seven statements HolyC
accepts spelled as x86 opcodes -- now has a `case` on all five arms. 223 of the group's
230 occurrences in the REPL image were the first six; `INT` is lowered too, though the
image does not demand it. Gap **10 -> 4** on each of the four arms, floor **32 -> 33**,
encoder catalog **271 -> 291**.

The lowerings themselves are small. `mstatus.MIE` on the reference becomes DAIF on arm64,
CPSR on arm32, the status register's three-bit interrupt PRIORITY LEVEL on m68k, and the
native instructions on x86. Three of those disagree with the reference in a way worth
writing down:

- **DAIF is a MASK where `mstatus.MIE` is an ENABLE**, so `daifset` is CLI and `daifclr`
  is STI -- the two arms read opposite.
- **m68k has no interrupt bit at all.** It has a three-bit level in SR bits 10..8, so CLI
  and STI are `ori.w`/`andi.w` read-modify-writes of a FIELD, not a flag write.
- **m68k's `stop` is not `wfi`.** It LOADS the status register from its immediate and then
  halts, so `CLI; HLT` comes back with interrupts enabled here and masked on the other
  four. The immediate keeps `wfi`'s intent (sleep until an interrupt, so IPL 0) and pays
  that divergence; `#0x2700` would keep the mask and never wake. No gate can see either
  choice, which is why it is argued in `M68Stop`'s comment instead of left to the encoding.

#### The guard, which is the actual finding

`IC_END_EXP` unwinds the eval stack from the FRAME POINTER whenever one is live:
`sp = fp - frame`. That restore knows nothing about a parked flags slot. `PUSHFD` parks the
mask word on the machine stack and `POPFD` pops it, and NEITHER IS COUNTED in the
frontend's eval-stack depth -- so a `PUSHFD`, any ordinary statement, then `POPFD` pops the
wrong word and leaves `sp` one slot high.

The reference has guarded this since Spawn and TaskExe hit it: `FnParksFlags` withdraws the
frame size at `IC_ENTER`, and `IC_END_EXP` falls back to popping the counter. **That guard
sat inside the rv64 backend's own `IC_ENTER`, where no other arm could reach it** --
`FnParksFlags` is `static` in `compiler.c` and the four other backends are separate
translation units behind the `emit_one_ic` vtable hook.

Measured both ways, which is the only reason it is stated as a finding rather than as
reasoning:

| | x86-64 | arm64 | arm32 | m68k |
|---|---|---|---|---|
| seven ICs lowered, no guard | **SILENT** | **SILENT** | **SILENT** | **SILENT** |
| guard shared into the neutral walk | `0x1FFF` | `0x1FFF` | `0x1FFF` | `0x1FFF` |

(`0x1FFF` is what the fixture was worth when this was measured -- thirteen rows. It has since
grown twice, to nineteen; the current value is `0x7FFFF`.)

Not a wrong value on any of them -- silence, because the discarded park compounds until the
eval stack walks up into the frame. The guard now runs once in the neutral IC walk, after
the backend hook returns, in BOTH the sizing and the emit pass (they must agree instruction
for instruction, and x86's `lea` and `add imm` are different lengths). A sixth backend
inherits it without knowing it exists, which is the whole argument for the position.

**The shape generalises past this one guard.** It is a frontend invariant that no backend
can see, enforced in one backend's private code.

**What the guard COSTS, which the grep did not answer.** Withdrawing the frame size forces
`IC_END_EXP` down its eval-stack COUNTER path for the *whole* of every flag-parking function
-- and each backend's comment on that path warns it "diverges from the real depth whenever a
branch skips a push". Auditing `*pcf` only showed that a fallback EXISTS. The group's 223
occurrences sit in kernel functions full of `&&`, so the shape is not theoretical. Measured:
`x_sysops.hc` rows `0x2000`-`0x8000` run `&&`, `||`, `?:` and a chained relation -- each with
a skipped right-hand operand -- between two `SpProbe`s in `main`, which parks; `SkipRows()`
runs the same four on the frame path so a loss is attributable. `HOLYC_IC_TRACE` confirms the
attribution: `SkipRows` takes 22 `IC_END_EXP` at `cf=48`, `main` takes its at `cf=-1`, with
depth 1 occurring so the body is not skipped. **All five arms pass both halves.**

**And rv64's bytes did not move.** `codegen-bytediff` is 981 outputs byte-identical, but its
corpus is `e_*.hc` and **not one of them contains a PUSHFD** -- so it could not have seen this
change. Compiling with the pre-move compiler from a scratch worktree and with HEAD:
`kernel_bin_probe.hc` (2 PUSHFD, 594,984 bytes) and the 4,562,680-byte REPL image are both
byte-identical, checked on exit status and non-empty output rather than on `cmp` alone.

#### What a `PUSHFD` fixture cannot check, on any arm

`tests/x86/exec/x_sysops.hc` (`0xFFFF`) reads the pair's BALANCE with the `SpProbe()` idiom -- a
callee's frame begins at whatever `sp` held at the call, so two probes at the same eval
depth are equal exactly when the stack returned. Nineteen rows: a bare pair, a pair with one
statement in it, a wide window with CLI and STI around three statements, nested pairs, a
pair in a 64-iteration loop, a callee that parks flags itself, and three that read the
parked word's VALUE.

It was written here twice that the parked **value** is not checkable, on the grounds that
**HolyC has no sp-reading IC** -- `IC_RBP` reads the frame pointer, and nothing reads `sp`,
so no source on any arm can name the parked word's address. That rules out a DIRECT route
only, and the indirect one works. Of the mutations once listed as uncatchable:

1. ~~Swapping a backend's `CLI` and `STI` cases.~~ **CLOSED** -- see below.
2. ~~A `CLI` that does nothing.~~ **CLOSED**, but only on the second attempt: the first
   version of the reading rows passed it on all five arms.
3. **A `POPFD` that pops its slot and never writes the status register.** Still open, and now
   for a measured reason rather than an assumed one.

**What is known to pass, as a LIST and not a count.** The count in this paragraph has been
wrong five times -- "two mutations", then "one", each stated as though it were exhaustive --
so what follows is enumerated and explicitly open-ended:

- the `POPFD` above;
- **a dead `PAUSE`, or `HLT` and `INT` swapped for each other**: none of the three has a value
  row, because `wfi`/`stop` would hang the harness and a breakpoint trap has no agreed answer
  to print. Their bytes are pinned by the catalog on three arms and by nothing on x86;
- **a `CLI`/`STI` pair that consistently masks the WRONG bit** -- arm64 `daifset/daifclr #1`
  (FIQ) instead of `#2` (IRQ). The rows compare snapshots against each other, so any bit
  masked at entry and toggled consistently scores exactly as the right one does. **Not
  measured**, and stated as expected rather than as a finding.

The encoder catalog pins each encoder's BYTES on arm64, arm32 and m68k; it cannot pin which
case calls which. **x86 has no catalog at all**, so its seven one-byte opcodes are compared
against nothing -- the cheapest lowerings in the backend and the worst checked.

**The scanning probe WORKS, and the first write-up here was wrong.** "Does not work" came
from a probe confounded by its own source: the two snapshots used different buffers (`g_a`
vs `g_b`, so a differing parameter slot), were taken from two call sites (a differing return
address), and the read loop's temporaries held buffer-derived addresses. That predicts a
baseline near three slots -- which is what was measured, and then misread as noise.

Deconfounded (ONE call site, ONE buffer, no argument, the caller choosing the state, and the
differing slot INDICES reported instead of a count) the signal is isolated on every arm:

| | rv64 | x86-64 | arm64 | arm32 | m68k |
|---|---|---|---|---|---|
| slots differing, CLI vs STI | **2**, 10-12 | **3**, 12-14 | **3**, 13-15 | **2**, 10-12 | **3**, 11-13 |

One low slot, plus a contiguous run of three that is the loop's own `i`/`j`/`dst`. So the
fixture takes snapshots from one call site and counts the slots that move between them.
Counting rather than naming an index is what makes it portable: it needs no bit position and
no per-arm sense, so it works on an arm whose mask bit sits elsewhere and reads the opposite
way -- DAIF is a MASK where `mstatus.MIE` is an ENABLE, and m68k's is a three-bit LEVEL.

**Three snapshots were not enough, and the gap was in the direction the rows could not see.**
Entry, after `CLI`, after `STI`, counting `entry == afterCLI && entry != afterSTI`, gives one
on every arm and zero for the reverse (rows `0x10000`/`0x20000`) -- which catches the swap,
and doubles as proof every harness enters MASKED. But **the harness entering masked is
exactly what makes `CLI` idempotent there**: a `CLI` lowered to nothing leaves
`entry == afterCLI` true for the same reason a working one does, so the count stays 1 and a
dead `CLI` passes on all five arms. Only re-masking from the UNMASKED state demands the
instruction have an effect, so a FOURTH snapshot was added -- `CLI` again after the `STI` --
with its own row (`0x40000`) requiring that slot back at its entry value.

**And the snapshots had to be given the same condition flags.** The last compare before each
was `if (i == 2)`, whose outcome differs at exactly the `STI` snapshot -- and on arm32, x86
and m68k the condition flags ride in the parked word with the interrupt bit, so the rows
could have been reporting the loop's own compare rather than `STI`. x86 was already cleared
by its swap control (a flags-only reading would have scored the swap as a PASS, since the
compare's pattern is the same either way), and arm64 and rv64 keep their flags in a different
register entirely; arm32 and
m68k had nothing to clear them. Every iteration now ends with the same `g_zero == 0` compare,
and the two `-sti-noop` controls settle it by measurement.

Fixture value: **`0x7FFFF` on all five arms.**

**The third mutation stays open, and now for a measured reason.** Detecting a `POPFD` that
never writes the status register means comparing snapshots from DIFFERENT code paths, and on
three of the five arms the CONDITION FLAGS ride in the same word as the interrupt bit --
arm32's NZCV in CPSR, x86's ZF/CF in RFLAGS, m68k's CCR in SR. Unmasked, arm32 reports the
restore as broken although `msr CPSR_c` restores the I bit correctly; masked to `0xFF`, arm32
and arm64 pass while x86 (IF is bit 9) and m68k (IPL is bits 10..8) report it broken. The
mask that isolates the bit is per-arm, and a single-reference differential cannot state a
per-arm answer -- the limit 3u already names. That cost one false "arm32's POPFD is broken"
conclusion on the way.

**One lowering was simply wrong and is fixed.** arm32's `IC_INT` first used `udf`, with a
comment asserting ARM state has no resumable breakpoint reachable from user code. It does:
`bkpt #0` is `0xE1200070`. `udf` would have made a debugger entry and a
throw-with-no-handler the same instruction on that arm alone. `A32Bkpt` now encodes it, with
the split immediate (bits 19..8 high, 3..0 low) pinned by two catalog rows -- `bkpt #0` and
`bkpt #0x1234` -- so the catalog is 291, and INT stays distinct from the trap on four of the
five arms. Only m68k still conflates them, because `trap #n` needs a vector table this
compiler does not own.

#### Twelve controls

**All twelve went RED as required**, in the group `sys`, with predictions written before each
run. The fixture grew three times while these were written, so the hex moved with it; what is
recorded is what the final fixture (`0x7FFFF`) measures:

| control | predicted | measured |
|---|---|---|
| `c-sys-guard-dropped` | no ORACLE line | **the REFERENCE broke** -- rv64 printed none |
| `a64-sys-park-no-sp-adjust` | no ORACLE line | no ORACLE line |
| `a64-sys-unpark-eight-not-slot` | no ORACLE line (SCTLR.SA fault) | `0xFF34` -- **no fault** |
| `a32-sys-unpark-no-sp-adjust` | `0x7FF34` | `0x7FF34` |
| `k-sys-park-sp-wrong-direction` | no ORACLE line | no ORACLE line |
| `x86-sys-popfd-no-pop` | `0x7FF34` | `0x7FF34` |
| `a64-sys-cli-sti-swapped` | `0xFFFF` | **`0xFFFF`** |
| `x86-sys-cli-sti-swapped` | `0xFFFF` | **`0xFFFF`** |
| `a64-sys-cli-noop` | `0x3FFFF` | **`0x3FFFF`** |
| `x86-sys-cli-noop` | `0x3FFFF` | **`0x3FFFF`** |
| `a32-sys-sti-noop` | `0x2FFFF` | **`0x2FFFF`** |
| `k-sys-sti-noop` | `0x2FFFF` | **`0x2FFFF`** |

`0x7FF34` is `0x7FFFF` without the five balance rows; every value row still passes, because
locals are reached through `fp` and the epilogue restores `sp` from `fp` on the way out.
**arm64 loses more** (`0xFF34`): unparking 8 against a 16-byte slot is a HALF-slot drift,
which misaligns the snapshot window rather than translating it, so the flag-reading rows go
too. On arm32 and x86 the drift is a whole slot, shifts all four snapshots equally, and a
comparison between snapshots cancels it -- predicted wrong, and the reason is worth more than
the prediction was.

The last four are the ones that make the reading rows mean what they say. The `-cli-noop`
pair fails **only** row `0x40000`, which is the whole argument for the fourth snapshot: with
three, a `CLI` lowered to nothing scores exactly as a working one. The `-sti-noop` pair is
the discriminator for the condition-flag confound -- `0x2FFFF` says rows `0x10000`/`0x40000`
lost their signal because the interrupt bit stopped moving. `0x2FFFF` is also what
all-snapshots-equal scores -- row `0x20000` asks for a count of ZERO -- so the discriminator
is not a third value but whether row `0x10000` SURVIVES: if the loop's own compare were moving
the slot, removing `STI` would leave it moving and that row would live. Both arms came back
`0x2FFFF`, so arm32 and m68k read the interrupt bit, measured rather than argued.

**Two things the run corrected.** The guard control breaks **rv64**, not an arm: moving
`FnParksFlags` into the neutral walk means the reference now depends on the same code path
every other arm does, which is a stronger statement than the original rv64-only guard could
make. And the arm64 slot-size control did NOT fault: `exec_arm64.S:186` sets `SCTLR.SA`
("keep stack-pointer alignment CHECKED") and **QEMU did not enforce it**, so sp misalignment
joins the list of defects only real hardware can show (3ac). Both predictions are left in the
script beside what was measured rather than quietly rewritten.

`host/compiler.c` joined the control harness's snapshot set for the guard control -- the
first non-backend file there, taking the preflight from 83 anchors to 89. `parser.c` is still
excluded.


### 3am. One lock, three emitters, and a global that would have been per-UNIT (2026-11-12)

`lock stmt;` / `lock {…}` was the last pair in the system group and the only one
left in the REPL arch gap that was a *lowering* rather than a source migration or
a host pointer. It is also the one where the question "where does the lock live?"
had been written up as answered twice and was not.

**THE OBVIOUS FIX WAS WRONG, AND IT TOOK A MEASUREMENT TO SAY SO.** The plan said
to plant `__stmt_lock` beside `__try_top`/`__task`/`Fs`/`Gs` in `compiler.c`'s
`names[]`, whose entries are `HashAdd`ed so HolyC source can name them — which
would have made the fixture trivial. host/compiler.c's own big-endian refusal
hints otherwise (`data_total` is **2352 bytes for a unit with no file-scope
declarations at all**, "because the compiler lays out its own runtime globals
(Fs, `__try_top`, the exception channel) in EVERY UNIT"), but a comment is not a
measurement, and the `names[]` comment says the opposite-sounding thing —
`__task` "backs Fs for the whole image". So: two units were compiled separately
and their maps compared.

**Each unit carries its own copy.** `__try_top` is at `0x730` in one unit's data
section and `0x798` in the other's, `__task` at `0x98` and `0x100`, and **neither
unit emits an import for either name** — `EmitGlobalAddrOff` resolves a global as
`auipc`/`addi` relative to THIS unit's `data_base + g->data_addr_rip`, and
`host/aot_link.c` patches only HOFYIMP1 imports against map exports. Globals do
appear in the map, so the exporting half of a merge exists; nothing imports them,
so the merge never happens. Planted globals are therefore **per compilation
unit**: `__stmt_lock` would be one lock word per unit in a win-AOT image and one
per eval in the REPL's JIT, and `lock` would stop excluding anything across those
boundaries.

**And no test here could have seen it.** The exec oracle compiles ONE unit. The
new case below would have passed at full marks on a design that gives every unit
its own lock. That is the same shape as §3al's row disarmed by its own
precondition, and as the four-arm silence of §3aj: the harness cannot reach the
distinction, so the distinction has to be reasoned about before it is built.

So the address stays an address, and becomes a per-target field,
`stmt_lock_addr` (host/backend/target.h). rv64 and rv32 keep `0x87001F00`; the
other four take their exec harness's blob address plus 4 MiB, which is a HARNESS
fact and is labelled as one — when those arms get boards it becomes a board
property, exactly as `0x87001F00` is the transitional REPL's slot in
`templeos-riscv/PLATFORM.md`.

**THERE ARE THREE EMITTERS OF `lock` IN THIS TREE AND THEY DO NOT AGREE.** Two of
them were found only by grepping for the macro-pasted names:

1. the host compiler's `IC_LOCK_ENTER`/`IC_LOCK_LEAVE` — a global spinlock;
2. `bootstrap/holy_rt.h`'s `HolyLock()`/`HolyUnlock()`, `__atomic_exchange_n` on
   the same word. **Not dead code**: `bootstrap/holy_rt_names.h` lists
   `X(Lock, 0) X(Unlock, 0)`, so they are published to compiled code as the
   runtime imports `Lock` and `Unlock` and are reachable from the REPL. Nothing
   in the tree calls them — and a grep for `Lock(` would have missed it anyway,
   because HolyC calls a zero-argument function as `Lock;`;
3. the GUEST compiler: `Compiler/PrsLib.HC` sets `ICF_LOCK` from `cc->lock_cnt`,
   and only `BackA.HC`/`BackB.HC`/`BackC.HC` consume it — as an x86 **LOCK
   PREFIX**. That is TempleOS's own semantics, stated in `tos/Doc/HolyC.DD`:
   "`lock{}` can be used to apply asm `LOCK` prefixes… It's a little shoddy."
   `Compiler_RV_Body.PRJ` includes `BackA_RV`/`BackB_RV`/`BackC_RV`, not those
   three, and **no `*_RV` file reads `ICF_LOCK`** — the only `amoswap` in
   `Compiler/` is in `Asm_RV.HC`'s mnemonic table, which is the guest ASSEMBLER
   accepting the instruction when source writes it in `asm{}`, not the compiler
   emitting it for `lock`. So **guest-compiled `lock` on RISC-V is silently
   dropped**: it parses, sets the flag, and no backend acts on it. Open, not
   fixed here, and named because a reader who sees `lock` working under the host
   compiler has no reason to suspect it.

A prefix and a spinlock are different promises. The prefix makes each
read-modify-write atomic and excludes nothing; the spinlock excludes everything
and **self-deadlocks** on a nested `lock`, or on a `lock` in a handler that
interrupted a locked region — which `Demo/Lectures/PCIInterrupts.HC` does. The
host compiler has had the spinlock semantics since the pair was written; this
increment makes four more arms agree with it, and does not change it.

**ONE DEFINITION OF THE ADDRESS, WHERE THERE WERE TWO.** `HOLYC_STMT_LOCK_ADDR`
was defined in `host/holyc_compiler.h` *and* in `bootstrap/holy_rt.h`, in
different translation units, each `#ifndef`-guarded so neither could see the
other. They agreed because `0x87001F00` was typed twice. Two literals for one
lock is the worst shape a lock has: edit one and the halves stop excluding each
other with no gate able to see it. The literal now lives once, in
`bootstrap/holy_lock_addr.h`, which both halves include.

**FIVE GENUINELY DIFFERENT ATOMICS, which is why the pair was worth doing.**

| arm | acquire | release | width it touches |
|---|---|---|---|
| rv64/rv32 | `amoswap.d.aq` / `.w` | `amoswap.d.rl` of zero | 8 (4 on rv32) |
| x86-64 | `lock xchgq` + `test` + `jne` | plain store (TSO) | 8 |
| arm64 | `ldaxr` / `stlxr` loop | `stlr xzr` | 8 |
| arm32 | `ldrex` / `strex` loop + `dmb ish` | `dmb` + `str` | **4 — the only width it has** |
| m68k | `tas` + `bne` | `clr.b` | **1 BYTE, and big-endian** |

arm64 has no atomic swap before ARMv8.1's LSE and the harness is `cortex-a57`, so
the exclusive-monitor loop is not a stylistic choice. ARMv7 has no ordered
exclusive form, so on arm32 the `dmb` IS the acquire and the release. m68k's
`tas` is a single indivisible bus-locked read-modify-write that sets **bit 7 of
one byte** — so on the one big-endian arm a taken lock reads
`0x8000000000000000`.

**WHICH IS WHY THE FIXTURE ORs EIGHT BYTES ONE AT A TIME.** `tests/x86/exec/x_lock.hc`
asks whether the lock word is non-zero, never whether it equals 1, and reads it
as eight `U8` loads. An `== 1` row would be right on rv64, x86-64 and arm64 and
wrong on arm32 (which writes only the low four bytes) and m68k (which sets one
bit of the most significant byte) — a row that fails for a reason that has
nothing to do with the lock. A byte load has neither an endianness nor a width
question.

**AND EVERY ACQUIRE AFTER THE FIRST IS GUARDED.** Each later `lock` in the
fixture sits inside `if (LockWord() == 0)`. With `IC_LOCK_LEAVE` lowered to
nothing the word stays taken and an unguarded second acquire would spin forever:
the control would arrive as a harness **timeout**, which says "something hung"
and not which row. Guarded, a dead release fails as a value.

**NINE CONTROLS, EVERY VALUE PREDICTED BEFORE ITS RUN, EVERY ONE EXACT.** Each
half of the pair has its own control on each arm, and the two predictions are
different VALUES rather than "it fails" — which is the shape that would have
caught §3al's dead `CLI` an increment earlier.

| control | predicted | measured | what dies |
|---|---|---|---|
| `x86-/a64-/a32-/k-lock-enter-noop` | `0x0AD` | **`0x0AD`** | the four rows that read the word from INSIDE a locked region (0x002, 0x010, 0x040, 0x100) |
| `x86-/a64-/a32-/k-lock-leave-noop` | `0x00B` | **`0x00B`** | 0x004, plus every later row, which the fixture's own guard SKIPS rather than hanging on |
| `c-lock-enter-noop` (the reference) | arm mismatch, rv64 `0x0AD` | **x86-64 `0x1FF` != rv64 `0x0AD`** | the one direction a bug in the thing everything is compared against can show up in |

A single pair of "it goes red" controls would have been satisfied by a lowering
that takes the lock and never releases it — and "never releases it" is precisely
the half that has no row at all on the other system ops.

**MEASURED.** `tests/x86/exec/x_lock.hc` returns **`0x1FF`** on rv64 and on all
five arms, no refusal anywhere, first run. The encoder catalog went from 291 to
**300 rows**, the nine new ones (three per arm on arm64/arm32/m68k) byte-identical
to GNU `as`; the x86 `lock xchgq` was checked the same way by hand, since x86 has
no catalog. `make codegen-bytediff` is **981 rv64 outputs byte-identical** — the
address moving from a macro into `tgt->stmt_lock_addr` changed no RISC-V bytes,
as intended. The REPL arch gap is **4 → 2** on each of the four arms
(`IC_RAW_RV` 984 and `IC_REGS_SNAP` 5 are what is left — and §3an, the very next increment,
found that the second of those emitted no code at all).

### 3an. The IC that four arms were refusing to not emit (2026-11-13)

`IC_REGS_SNAP` was the smaller of the two remaining gap ICs — 5 occurrences against
`IC_RAW_RV`'s 984 — and the obvious next increment: write a register-file snapshot for
x86-64, arm64, arm32 and m68k, the way the `lock` pair got five atomics in §3am.

**It emits nothing, and in no build that exists today has it ever emitted anything.**

The rv64 lowering called `regs_snap_only_stub`, a `.globl` label whose body was RISC-V asm
storing `x1..x31` to `0x87000300`. That label lived in the **worry_dream C guest**, deleted in
`080f7292` (2026-09-05) — and that guest is also what the `#ifndef HOLYC_STANDALONE` around the
emitter was *for*: `bootstrap/Makefile.repl` compiled `host/compiler.c` with `-DBARE_METAL` and
**no** `-DHOLYC_STANDALONE`, so the body was live in that build and in no other. The definition
and the only build that compiled the call went in the same commit; what survived in
`host/compiler.c` was an `extern` and a call under a flag that every surviving build
(`Makefile:61`) sets.

MEASURED, because an `#ifdef` read is an argument and this needed to be a fact:

| question | how it was answered | answer |
|---|---|---|
| does the IC emit any byte on rv64? | compiled `tests/exec/cases/kernel_repl_exepubs_demo.hc` — the gap unit, holding all five occurrences — with and without the emission, and `cmp`'d | **no**: 4,562,680 bytes, byte-identical |
| would removing it let another arm compile more? | all five sites are statement-level `asm{}` blocks that open with real RISC-V words, and no empty `asm{}` exists in the tree, so each `IC_REGS_SNAP` sits behind `IC_RAW_RV`s the four arms already refuse | **no** |
| then what freezes the registers? | `Kernel/RVWinSerial.HC`'s `RVWinRegsSnapOnly` stores `x1..x31` to `MEM_REGS_SNAP` in **its own** `asm{}` | **the guest** |

So the increment is a **deletion**: `host/parser.c` stops appending the IC, and
`EmitRegsSnapStub` / `ICEmitRegsSnap` go with it. Opcode `0xBD` stays reserved so `0xBE`/`0xBF`
and every row of `host/ic_names.inc` keep their numbers.

**The gap is 2 → 1 on all four arms, and that is bookkeeping, not capability.** Nothing compiles
that did not compile before; four backends stopped refusing an IC that produced no code. The
honest statement of the remaining distance is `IC_RAW_RV` — 984 RISC-V instruction words in the
product's own HolyC, which is a source migration, not a lowering.

**What is still open, and is NOT what this IC was.** A real per-arm register snapshot for the
debugger — `Reg`/`Regs` on x86-64, arm64, arm32, m68k — does not exist and is not implied by
this change. It belongs with that arm's trap frame (§3v, and the narrow-frame gap in the UART
debugger notes), because a snapshot without a frame to put it in has nowhere to live.

**The shape worth remembering:** a gap table counts `case` labels, so an IC that lowers to
nothing still reads as missing capability on every arm that lacks the label. Before implementing
the Nth arm of anything, compile the reference arm with the thing removed and `cmp` the bytes.

### 3ao. X2a is not a rewrite: FIVE definers of one name, and three answers (2026-11-13)

§3v's X2a says "move the candidate 590 lines into HolyC, `Arch/riscv/ArchUtils.HC` first". Scoping that
before moving anything changed what the sentence means. **An earlier version of this section got
three of its numbers wrong; the corrections are inline below, because each was found the same
way — by searching where the answer actually lives rather than where it was convenient.**

**The candidate set, with a predicate that can match a dotted mnemonic.** The first pass wrote
`amo\w*`, which cannot match `amoswap.d`, so `LXchgI64` — a locked exchange, by name — sat in
the candidate list. With `amo[\w.]*`:

| | blocks | lines |
|---|---:|---:|
| privileged or **atomic** (`LBEqu`, `LBts`, `LBtr`, `LBtc`, **`LXchgI64`**, `CPUId`, `Call`, `GetRFlags`, `SetRFlags`, `InvlPg`, `SysHlt`, `_GET_MCAUSE`) | 12 | 105 |
| candidates (non-privileged, ends in `ret`/`jr`/`jalr`, reads no `sp`/`ra`/`gp`/`tp`/`s0`/`fp`) | **50** | **522** |

A HolyC version of the five atomic ones would need `lock`, which the guest RISC-V compiler
silently drops (§3am) — so they are not candidates at any price.

**How the 50 are declared decides what converting one even means**, and the first pass searched
only `*.HH` and therefore reported "7 undeclared, the safest pilots". Six of those seven are
declared in a `.HC`:

| declaration | blocks | lines | what conversion means |
|---|---:|---:|---|
| `_extern` (`Kernel/KernelB.HH` **and `Kernel/StrA.HC:308-320`**) | **22** | **338** | ~~binds to an asm label, so a wiring change~~ — **measured in §3ap: nothing. Write the body, leave the declaration alone.** |
| `_intern` | 27 | 171 | ~~a compiler intrinsic, so "convert to HolyC" is the wrong frame~~ — **measured in §3ap: `_intern` is IGNORED by this compiler, and a body shadows it.** |
| none at all | **1** | 13 | `StrCat`, and only `StrCat` |

**Both struck-through readings were inferred from header text and are wrong; §3ap measured them.
The declaration kind does not change what converting a block means.**

**`StrMatch` has FOUR source definers and THREE answers.** The portable HolyC was not missing,
and there is a C one as well. (An earlier count said five: `bootstrap/boot_runtime.hc:893` is
not a fifth definer but a GENERATED, gitignored concatenation of the seed files —
`gen_boot_blob.py` lists `str.hc` at line 25, and `.gitignore:111` ignores the output. It is
listed below as what it is, because a reader who greps for definitions will hit it.)

| # | definer | `StrMatch("", "")` | `StrMatch(NULL, …)` |
|---|---|---|---|
| 1 | `Kernel/StrA.HC:222` `_STRMATCH::` — **stock TempleOS x86** | **`hay`** (`JZ @@20` → `MOV RAX,RSI`) | `0` (`TEST RSI,RSI / JZ @@25`, both args) |
| 2 | `bootstrap/seed/str.hc:261` — HolyC | **`hay`** (`if (!*needle) return hay`) | `0` |
| — | `bootstrap/boot_runtime.hc:893` — **not a definer**: a generated, gitignored snapshot of row 2, byte-identical to it | (row 2's) | (row 2's) |
| 4 | `Kernel/Arch/riscv/ArchUtils.HC:596` `StrMatch::` — **the RV port's asm** | **`0`** — the outer NUL check fires first | **faults** — no NULL test before `lbu` |
| 3 | `bootstrap/holy_rt.h:338` `HolyStrMatch` — the **C runtime**, published as the import `StrMatch` via `holy_rt_names.h`'s `Holy##n` paste | ~~`0`~~ → **`hay`** (fixed; see below) | `0` |

The `boot_runtime.hc` row is the **same body byte for byte** as row 2, read in full rather than
inferred from a signature line — which is what led to its being miscounted as an independent
definer before its `// GENERATED by bootstrap/gen_boot_blob.py — do not edit` header was read.

`tests/scratch/x_strdiff_probe.hc` runs definers 2 and 4 over nine inputs, one bit set per input
where they AGREE. Predicted `0x17F` before the run; **measured `0x17F` on rv64** — a single zero
bit, at the empty needle with an empty haystack. Rows 1, 3 and 5 are read from source, not
executed; the NULL column is read for the same reason in every row, since the fault in row 4
would abort the harness rather than return a row.

The probe declares `U8 *h; U8 *a; U8 *b;` where definer 2 writes `U8 *h, *a, *b;` — a comma
declarator, which is open limit #32 in this compiler, so the probe could have measured the
function as *written* rather than as *compiled*. Re-run with the line restored verbatim (and the
mutation verified applied by `diff`, since an unapplied one re-runs the original and comes back
green): **still `0x17F`**. Definer 2 as compiled agrees with definer 2 as read, at least over
these nine inputs.

**The RV port's assembly and the C runtime were the two outliers against stock** — which matters
because a name the kernel fails to define is silently filled by that very runtime
(`Arch/riscv/ArchUtils.HC:70` records `MemCmp` having been exactly that), so leaving the fallback divergent
would make behaviour depend on whether the link succeeded.

**Definer 4 (the C runtime) is now fixed.** `HolyStrMatch`/`HolyStrIMatch` gained stock's `if (!*needle) return
hay;`, measured through the only path that reaches them —
`tests/scratch/rt_probes/x_rt_strmatch.hc` declares `StrMatch` without defining it, so the blob
keeps an unresolved import and `oracle_out.c` resolves it to the runtime (§3ap, unit E).
Predicted and measured **`0xD` before, `0xF` after**, the changed bit being exactly
`StrMatch("","")`. Three of the four source definers now agree with stock; **`Kernel/Arch/riscv/ArchUtils.HC`'s
assembly is the only outlier left**, and it is the one X2a deletes.

**Two things that block "just point the kernel at the existing HolyC":**

* `bootstrap/seed/str.hc` is **not in this unit's dependency closure**. The compiler's own
  `--deps` output for `kernel_repl_exepubs_demo.hc` names exactly one `bootstrap/` file and it is
  **`bootstrap/seed/csr_decode.hc`** — not `str.hc`, not `boot_runtime.hc`, and not
  `seed_embed.hc` (whose embedded copy of `str.hc` would have put the HolyC in this image and
  made this bullet wrong). These are two images, not one name with two bodies, and §3v already
  notes the `bootstrap/` tree belongs to another session. Reusing it is a cross-tree ownership
  question before it is a technical one.
* ~~The `_extern`/`_intern` split is read from header text and unmeasured.~~ **Measured — §3ap.**
  It turns out not to be a blocker at all: a HolyC body claims the name in every declaration
  kind, and the declaration needs no edit.

**Call sites**, excluding prototypes and comments: `StrMatch` **21**, `StrIMatch` **8**. (The
first pass quoted 33 and 17, which were raw grep-hit counts.)

**The shape worth remembering:** before converting the Nth implementation of a primitive, count
the implementations. Five is not a special number here — a kernel asm, a stock asm, two HolyC
copies in a sibling tree, and a C runtime behind a token paste is what "one name" looked like.

### 3ap. What `_extern` and `_intern` actually do, measured with seven units (2026-11-13)

§3ao split the 50 X2a candidates by declaration kind and drew a conclusion from each — `_extern`
means "bound to an asm label, so converting is a wiring change", `_intern` means "a compiler
intrinsic, so converting is the wrong frame". Both were read off header text. Seven tiny units
(`tests/scratch/decl_probes/`), each a declaration, an optional definition and one call, say
otherwise. Every one returns a value that names its own winner:

| unit | shape | rv64 | the other four arms | what it establishes |
|---|---|---:|---|---|
| A | no declaration + HolyC body | `42` | all ok | baseline |
| B | `_extern _LBL` + `_LBL::` asm | `42` | REFUSED | the stock x86 shape; `MakeImportSlot` binds straight to the label |
| C | `_extern _LBL`, `_LBL` never defined, + **HolyC body** | `42` | **all ok** | **converting an `_extern` candidate needs no change to its declaration** |
| D | `_extern _LBL` + `Name::` asm | `42` | REFUSED | today's `Arch/riscv/ArchUtils.HC` shape |
| E | `_intern IC_STRLEN`, **no definition at all** | `42` | **SILENT** | `_intern` is IGNORED — see below |
| F | `_intern IC_STRLEN` + **HolyC body returning 7** | **`38`** | **all ok** | a body SHADOWS the declaration |
| G | `_extern` + `Name::` asm + HolyC body | **`8`** | REFUSED | a half-done conversion silently prefers the HolyC body while the dead asm keeps refusing |

**`_intern IC_X` is not an intrinsic mechanism in this compiler.** `IC_STRLEN` appears in no
backend and nowhere in `host/compiler.c`; the symbol after `_intern` is skipped like `_extern`'s,
and the name becomes an ordinary undefined import. Unit E's map holds **only** `__imp_StrLen`,
its blob carries a **`HOFYIMP1` trailer**, and the `42` came from the C runtime's `HolyStrLen`
(`bootstrap/holy_rt_names.h:8`) — resolved by `tests/exec/harness/oracle_out.c:59`, which only
the rv64 harness has. The four SILENT columns are the documented missing-resolver harness fact
(`crt0_rv32.S` says "No resolve_imports" in as many words), not a codegen gap. In the kernel the
`_intern` names are not undefined — `Arch/riscv/ArchUtils.HC`'s asm blocks define them — which is why this
only shows up in a unit small enough to have nothing else in it.

**So the three-way split does not change the work.** All 50 candidates convert identically: write
the HolyC body for the name, delete the asm block, leave the declaration untouched. And unit C is
the one that matters for portability — the same source that REFUSES on four arms as assembly
(units B and D) compiles and runs on **all five** as a HolyC body, which is the entire point of
X2a stated as a measurement rather than a plan.

**Unit G is the failure mode to watch for.** Leaving the asm block behind does not conflict, warn,
or fail: rv64 quietly takes the HolyC body while the orphaned block still emits `IC_RAW_RV`, so
the four arms keep refusing. The symptom of a half-finished conversion is therefore "rv64
behaviour changed, gap unmoved" — which is why the `IC_RAW_RV` occurrence count, not the IC
count, has to be the ratchet.

### 3aq. The first block out of assembly (2026-11-13)

`StrCat` is the first of the 50 X2a candidates moved from RISC-V assembly into portable HolyC.
It was chosen because it is the **only** candidate with no declaration anywhere (§3ao), so it
exercises the mechanism with no `_extern` wiring in the way — and because this port has no stock
x86 `_STRCAT::`, so there was no third opinion to reconcile, unlike `StrMatch`.

New file `Kernel/KUtilsPortable.HC`, included by `Kernel_RV.PRJ` immediately after `ArchUtils`.

| check | result |
|---|---|
| `IC_RAW_RV` in the gap unit | **984 → 971** — exactly the 13 words `StrCat::` occupied |
| map | `StrCat` defined at `0x000ce950` |
| import trailer | **zero** unresolved entries — nothing fell through to the C runtime's `HolyStrCat`, which is the failure a working binary would otherwise have hidden |
| the portable file compiles for | **rv64, rv32, x86-64, arm64, arm32, m68k** — as assembly the same function refused on four of those six |

The asm block was **deleted**, not left beside the body — §3ap unit G measured what otherwise
happens: rv64 silently prefers the HolyC while the orphaned block still emits `IC_RAW_RV`, so the
four arms keep refusing and the gap does not move.

**The gate compiles the real file.** `tests/x86/exec/x_strcat.hc` does
`#include "/Kernel/KUtilsPortable"` rather than copying the function, so the cross-ISA oracle
exercises the kernel's own source on all five arms; a copy would have gated the fixture instead.
Oracle floor raised 34 → 35.

**And it took TWO gates, because the differential cannot fail on a wrong answer.** The negative
control for this conversion — delete `*dst = 0;` from `StrCat`, so the result is left
unterminated — was run expecting `x_strcat.hc` to go red under `cross-exec-oracle`. It did not:

```
  x_strcat.hc  rv64 0000000000000083 | x86-64 ok | rv32 ok | arm64 ok | arm32 ok | m68k ok
exec-oracle: OK — 1 case(s), every non-refused arm agrees hex for hex with rv64
```

Five arms, one wrong answer, green. That oracle compares the four arms **against rv64** and has
nothing to compare rv64 to, so a defect in the shared frontend — or, as here, in the single
portable body all five arms compile — gives every arm the same wrong answer and the gate reports
a pass. The `make` comment above `cross-exec-oracle` already says this of a mis-lexed literal
(`x_f64_mod.hc`, limit #35); what this measured is that it is equally true of the SOURCE a case
was written to exercise, which is a far larger target than a fixture's operands.

The value is therefore pinned in `tests/exec/oracle_manifest.tsv`, the rv64 behavioural oracle.
Under the same mutation:

```
FAIL tests/x86/exec/x_strcat.hc — expected ORACLE 00000000000001ff got 0000000000000083
```

**Getting to a control worth citing took four runs, and the first three were unsound.** Every
one of the failures is the same shape — the number came from somewhere other than the function
under test — and none of them announced itself:

| run | buffer | mutated result | why it is not evidence |
|---|---|---|---|
| 1 | uninitialised | `0x87`, five agree, OK | bit `0x004` — *the result stays NUL-terminated* — was still **set**. `buf[4]` was never written by anything, and read zero because the stack happened to be zero on all five harnesses |
| 2 | all 32 bytes `0xFF` | `0xb3` rv64/rv32, `0x83` the other four | no NUL anywhere in the buffer, so the unterminated `StrCat` walks off the end and **writes past the array**. The two answers differ by `0x030` — bits `0x010` and `0x020`, rows that cannot pass under this mutation — so on the RISC-V arms nothing passed: the control overwrote `res` itself. (`0x03` → `0x33` is exactly what a stray `'3'` landing on `res`'s low byte gives, then `+0x80`; that is consistent with the numbers, not instrumented) |
| 3 | `0xFF` × 31, `buf[31] = 0` | `0x83`, five agree, OK | still out of bounds, one scenario later: with the only NUL at 31, the `"22"` append *starts* at 31 and writes `buf[32]`, and `"333"` then walks past the array. Right answer, wrong run |
| 4 | `0xFF` × 16, `0` × 16 | `0x83`, five agree, OK | every one of the 32 bytes is written, every checked index (0–6) is in the sentinel half, and the mutated appends land at 16–20, inside the array. This is the quoted run |

Runs 2 and 3 are worth keeping in view because both *agreed on something*: run 3 even produced
the same `0x83` the sound run does. An out-of-bounds write can corrupt the result variable, at
which point the number has stopped being a verdict on `StrCat` at all — and it reports as a
clean hex value either way.

Run 1 is also why the case prefills at all. The rv64-only corpus writes that as
`MemSet(buf, 'Z', sizeof(buf))` (`osal_xlat_errors.hc:2237`), which a cross-ISA case cannot use:
`MemSet` would be an unresolved import, and only the rv64 harness resolves imports (§3ap). A
sweep of both corpora for the same shape — a constant-index zero-compare on an array no loop
fills — returns exactly those two files, and the other one is the `MemSet` that is already right.

The rule the next 49 conversions inherit: **a primitive moved out of assembly goes in both
gates** — `exec_oracle_floor.tsv` for the fact that four more arms can compile it at all, and
`oracle_manifest.tsv` for what it computes. The first is the portability claim, the second the
correctness claim, and neither implies the other. (`oracle_manifest.tsv` is not the only
value-pinning gate: `compiler-stress` reads `tests/compiler/stress_oracle.tsv` in the same
format, and `qemu-integration` runs both. It is simply the larger corpus and the one this
case was added to.)

**Semantics**: `Arch/riscv/ArchUtils.HC`'s (walk `dst` to its NUL, copy `src` THROUGH its NUL, return `dst`)
plus `bootstrap/seed/str.hc`'s NULL guards, which are a superset for every input the assembly
survived — the assembly had none and would fault.

**What this does NOT do:** it moves no arm closer to compiling the REPL image. 971 words of
RISC-V assembly remain in the same unit, so all four arms still refuse on it. **The number that
moved is the occurrence count, which is why that — not the IC count — is the thing to ratchet**;
the IC count cannot change until the very last block is gone, which would make 49 of the 50
conversions look like no progress at all.

### 3ar. The `_extern` string group, and a declaration that disagrees with its body (2026-11-13)

Six blocks out of `Kernel/Arch/riscv/ArchUtils.HC` in one increment: `StrCpy`, `StrCmp`, `StrNCmp`,
`StrICmp`, `StrMatch`, `StrIMatch`. **`IC_RAW_RV` 971 → 873**, 98 words. All six are
`_extern _NAME` in `Kernel/StrA.HC:308-320`, which §3ap had already measured to be irrelevant
to the conversion — but two of those declarations disagree with the bodies in a way §3ap did
not cover:

```
_extern _STRCPY   U0 StrCpy(U8 *dst, U8 *src);        // U0 — but the asm returns dst in a0
_extern _STRMATCH U8 *StrMatch(U8 *needle, U8 *hay);  // 2 params — every call site passes 3
```

**Unit H** (`tests/scratch/decl_probes/x_h_decl_mismatch.hc` → `0x7`) settles it: a HolyC body
overrides its declaration's **return type** and its **arity**, and both the 2- and 3-argument
call forms work. So `StrA.HC` is not edited, and the conversion stays inside two files. The
alternative — "fix" the declarations first — would have been a change to stock TempleOS source
made on an assumption.

**The bodies are `bootstrap/seed/str.hc`'s**, which already carry NULL guards the assembly does
not have; the asm faults on NULL, so a guard is a superset for every input it survives. Case
folding is written **inline** (`65..90` → `+32`), exactly as the asm does it and deliberately not
as a call to `ToUpper`: `KUtilsPortable.HC` must stay import-free, because the cross-ISA gate
`#include`s the whole file and four of the five harnesses resolve no imports (§3ap).

Copying those bodies needed one more thing checked. They declare `U8 *h, *a, *b;`, which is the
shape of open limit **#32** — the second declarator in a multi-declarator pointer statement comes
out `I64*`, silently. Re-measuring found the limit is **file-scope only**: every local form is
correct, and the recorded description claimed more than had ever been measured. Narrowed in
`docs/HOLYC_STRUCT_LIMITS.md` §32, with the file-scope arm kept as a control that must still
fire — without it, "locals are clean" would have been a statement about the probe.

#### One deliberate behaviour change, and it is a bug fix

`StrMatch`/`StrIMatch` with an **empty needle**. The RISC-V assembly tested the haystack first
and returned `0`; stock x86 `_STRMATCH` (`Kernel/StrA.HC:222`, `JZ @@20` → `MOV RAX,RSI`) returns
the haystack, even an empty one. §3ao established the assembly was the outlier among the port's
definers, and §3aq corrected the C runtime to stock; this retires the last divergent one.

The callers say the same thing. Of 27 `StrMatch`/`StrIMatch` sites in `Kernel/`, `Adam/` and
`Compiler/`, **four** pass a needle that is not a literal:

| site | whose code | what it is |
|---|---|---|
| `Kernel/StrA.HC:629-631` (`StrFind`) | upstream | the generic find, needle straight from its caller |
| `Adam/DolDoc/DocFind.HC:42` | upstream | document search; guards `needle` for NULL, not for empty |
| `Adam/Opt/Utils/DocUtils.HC:68` | upstream | `StrMatch(st, *_dst)`, `st` a built filename |
| `Kernel/KCmpStubsRV.HC:207` (`RVStrIMatch`) | **the port's** | a thunk, published to the guest compiler as `"StrIMatch"` (`RVCmpImports.HC:135`) |

Three are upstream TempleOS code written against upstream semantics. The fourth is the port's own
thunk whose entire purpose is to publish `StrIMatch` to the guest **under its stock name** — so
stock semantics is exactly what it should forward. None of the four guards an empty needle, which
is what code written against stock looks like, since there an empty needle matching at the start
is the defined behaviour. The generated bootstrap runtime has returned the haystack all along,
being built from `seed/str.hc`. So this aligns the port with its own REPL, its guest and the
distro; it does not invent a behaviour.

(An earlier draft of this paragraph said "every site but two, both upstream". That grep had
dropped every line containing `// `, which hid `DocUtils.HC` and the port's own thunk.)

#### Gated twice, as §3aq's rule requires

| gate | what it claims | where |
|---|---|---|
| `tests/exec_oracle_floor.tsv` 35 → 36 | four more arms can compile these at all | `cross-exec-oracle` |
| `tests/exec/oracle_manifest.tsv` → `0x3ffff` | what they compute | `exec-oracle`, in `qemu-integration` |

`tests/x86/exec/x_strgroup.hc` has 18 rows and includes the kernel's own file, not a copy. Its
buffers are poisoned with a non-NUL sentinel and given a zeroed tail, for the reason §3aq's
four-run table records.

**A third ratchet exists now**, because the other two cannot see this kind of progress at all.
`tests/repl_arch_gap_baseline.tsv` counts distinct ICs with no `case`, and that number cannot
move until the LAST `asm{}` block of a kind is gone — 49 of X2a's 50 steps would read as zero.
It now also carries an occurrence cap, `occ:IC_RAW_RV 873`, checked by `repl_arch_gap.py` under
the same direction rule: it may fall and must never rise. Verified by lowering it to 872, which
fails the target.

**And rv32's unexplained `0`** on the §3ao `StrMatch` differential — a probe against the RISC-V
*assembly* — does not reproduce against these HolyC bodies: `x_strgroup.hc` reads `rv32 ok`,
including the empty-needle row. The anomaly was the assembly's, and it leaves the tree with it.

**And four cases that already existed are the regression check**, because they pinned these
primitives when they were assembly and now exercise the HolyC unchanged: `e_native_str.hc`
(`0x5f`), `e_native_misc.hc` (`0x3ff`), `e_kernel_strmem.hc` (`0x1fff`) — and
`e_native_match.hc`, whose six original rows still answer `0x3f` before the two new ones below
take it to `0xff`.

`blob-imports-check` is the other half of that — but **it did not cover these six until this
increment added them**, and the first draft of this section credited it with a check it had never
made. Its `MUST_BE_IN_BLOB` is a fixed list of 15 names, none of them in this group; it printed
the same `15 ... OK` before and after the conversion. It now lists 21, and a control confirms it
can see the failure — renaming one body makes it report:

```
FAIL ... 'StrICmp' is an unresolved host-import; the blob does not provide it and the C runtime
is standing in
```

That gate matters more here than anywhere else in this increment, because **no behavioural row
can replace it**. Each of the six has a C-runtime definition in `bootstrap/holy_rt.h` published
through `holy_rt_names.h`, so a body that stops being compiled in is answered silently by the
runtime — and since §3aq corrected that runtime to stock semantics, not even the empty-needle row
tells the two apart any more. Only the trailer does.

**The empty-needle change needed a gate the cross-ISA case cannot give it.** `x_strgroup.hc`
includes `KUtilsPortable.HC` **alone**, so it never sees that `Kernel/StrA.HC` — also in
`Kernel_RV.PRJ` — carries stock's x86 `_STRMATCH::`, which is the label `_extern _STRMATCH`
names. Two definers of one label, and only a whole-project compile can say which one the kernel
binds. It binds the HolyC: `HOLYC_MAP` on `e_native_match.hc` lists `StrMatch` and `StrIMatch`
and no `_STRMATCH` at all, because an x86 `asm{}` block never becomes a symbol in a RISC-V
build. That absence is only evidence because the map DOES list labels that are **still**
RISC-V `asm{}` — `Call` at `0x000c7058`, `Bt` at `0x000c7088` — so a missing name
means missing, not unmapped. (This control first cited `StrLen` and `MemSet`; 3as moved both out
of assembly, and `0x000c7058` is now `Call`'s address, which is exactly how a control rots.)
So the two empty-needle rows went into **`e_native_match.hc`**, which includes the whole project
— `0x3f` → `0xff`. That is the case that would notice if the x86 block ever started winning.

### 3as. The memory group, and four definers that disagree about three answers (2026-11-13)

`MemSet`, `MemCpy`, `MemCmp`, `StrLen`, `MemSetI64` out of `Kernel/Arch/riscv/ArchUtils.HC`'s assembly and
into `Kernel/KUtilsPortable.HC`. **`occ:IC_RAW_RV` 873 → 833**, which is 6+8+12+7+7 — predicted
before measuring, so a survivor would have shown as a mismatch rather than as a smaller win.
Floor **36 → 37**; `x_memgroup.hc` pinned at `0x3fffffff` (30 rows).

These five are the hottest primitives in the image — every heap init, every DolDoc redraw, every
token the REPL lexes — so the increment was run as a **pure conversion**: each body returns
exactly what the asm it replaces returned. That is not a formality, because these names have
**four definers in the tree and they do not agree**:

| fn | stock x86 `Kernel/KUtils.HC` | RV asm (replaced) | `bootstrap/holy_rt.h` | `bootstrap/seed/str.hc` |
|---|---|---|---|---|
| `MemSet` | `dst+cnt` (`MOV RAX,RDI` after `REP_STOSB`) | `dst+cnt` | `dst` | `dst` |
| `MemCpy` | `dst+cnt` | `dst+cnt` | `dst` | `dst` |
| `MemSetI64` | `dst+8*cnt` | **`dst`** | `dst` | `dst` |
| `MemCmp` | **`-1`/`0`/`+1`** (`JZ`/`JA`) | unsigned byte difference | byte difference | byte difference |
| `StrLen` | — (`_intern IC_STRLEN`, an intrinsic) | length | length | length |

So `MemSet`/`MemCpy` are a **2-2 split**, and the two that return the start are the C runtime and
the seed. The bodies return `dst+cnt`, with the asm and stock, and **`bootstrap/holy_rt.h` was
corrected** — as 3ao corrected the matchers. `MemSetI64` and `MemCmp` keep the asm's answer (three
definers to one) and stock's two disagreements are **recorded here, not adopted**: no caller in the
tree reads either, and a behaviour change nobody can observe does not belong in a conversion. Both
are now pinned by `x_memgroup.hc`, so changing one's mind later has to be deliberate.

`StrLen`'s row is worth a sentence. It is declared `_intern IC_STRLEN` in `Kernel/KernelB.HH:61`,
which in stock TempleOS makes it an **intrinsic** — which is why `Kernel/KUtils.HC` has no
`_STRLEN::` to compare against. This port implements no such IC (`IC_STRLEN` appears nowhere in
`host/`), so the name has always been an ordinary call to whatever defined it: the asm block until
now, the HolyC body from here. 3ap's "the declaration kind does not matter" again, from the other
side.

**The retro-finding: the port's whole comparison family already diverged from stock, and two
comments in the tree said otherwise.** Reading `_STRCMP` to settle `MemCmp` showed that stock's
string comparisons also return only `±1` (`Kernel/StrA.HC:85`), and that stock `_STRICMP` folds
`a-z` **UP** to `A-Z` (`ADD AL,'A'-'a'`) where the RV asm folded `A-Z` **down** to `a-z` (`addi
t2,t2,32`). Fold direction changes the **sign** for a letter against punctuation — `'a'` vs `'_'`
is negative folded up and positive folded down — so this is not cosmetic. Both behaviours were the
asm's, both survived 3ar unchanged, and `Kernel/Cfs/CfsStr.HC`'s header asserted the opposite of
each: that `RVMemSet` "returns dst as C's does" (it returns `dst+size`, and did so under the asm
too) and that `StrCmp`'s magnitude "is only ever `+-1`, never a byte difference" (in this port it
is only ever the difference). Neither claim had a reader — no cFS call site uses either — which is
why nothing broke and nothing caught it. Corrected in place.

**The import trailer is again the only witness, and that is a choice.** Correcting
`HolyMemSet`/`HolyMemCpy` means the C runtime now agrees with the body about all five names, so no
behavioural row can tell whose code ran — the same position 3ao left the matchers in. The
alternative was to leave a function returning the wrong pointer so that a test could detect it,
which is backwards. `MUST_BE_IN_BLOB` therefore grows **21 → 25** (`MemSet MemCpy StrLen
MemSetI64`; `MemCmp` was already there), and the control is a renamed body:

```
$ # MemCpy -> MemCpyXX in Kernel/KUtilsPortable.HC
$ make blob-imports-check
Each name above is CALLED by the kernel and PROVIDED by no unit in the blob. Usually the
asm{} block that defines it was dropped  ...
make: *** [blob-imports-check] Error 1
$ # restored
blob-imports: 25 name(s) resolved inside the blob  OK
```

**The differential blind spot, measured a third time.** The negative control for this increment is
the C runtime's own pre-3as answer — `MemSet` returning `dst`:

```
--- gate A: the behavioural oracle, which compares to a NUMBER ---
FAIL tests/exec/cases/e_kernel_strmem.hc — expected ORACLE 000000000001ffff got 000000000001dfff
FAIL tests/x86/exec/x_memgroup.hc       — expected ORACLE 000000003fffffff got 000000003ffffffe
--- gate B: the cross-ISA differential ---
  x_memgroup.hc  rv64 000000003ffffffe | x86-64 ok | rv32 ok | arm64 ok | arm32 ok | m68k ok
exec-oracle: OK — 1 case(s), every non-refused arm agrees hex for hex with rv64
```

Five arms, one wrong answer, `OK`. Both gates are needed and neither implies the other (3aq §9).

**What the rows had to cover that the string group's did not.** Every fill and copy is followed by
a row asserting the bytes **past** the count are still the sentinel, because a narrow store that
came out eight bytes wide is otherwise invisible — this compiler has shipped two such bugs.
`MemSet(p,0x1AB,n)` pins that only the **low byte** is stored. `MemSetI64` is read back **as
I64s**, so no arm's byte order is being asserted. `MemCpy(&buf[32],&buf[33],4)` pins the forward
overlap `KernelB.HH` promises ("Only goes fwd"), and every function gets a zero-count row.

**Four rows for branches the assembly did not have.** Each asm block dereferenced its pointer
argument unconditionally; the HolyC bodies guard, so `MemSet(0,..)`/`MemCmp(0,..)`/`MemSetI64(0,..)`
return 0 and `MemCpy(dst,0,n)` returns `dst` without writing. That is a superset of the assembly's
behaviour for every input the assembly survives, which is the same argument `x_strcat.hc`'s
`0x080`/`0x100` rows make for `StrCat` -- but without rows of its own it would be four branches
this commit wrote and nothing ran. They are the last four rows of the case (`0x4000000` ..
`0x20000000`), and the `MemCpy(&buf[60],0,2)` row also asserts `buf[60]` is still the sentinel, so
"returned dst" cannot pass by a body that wrote first and returned early.

**And writing that case walked into limit #4's second surface.** The natural spelling of the
return-value row, `MemCpy(&buf[24],"abcd",4) == &buf[24] + 4`, FAILED — and failed for the
compiler's reason, not `MemCpy`'s: adding an integer to `&array[i]` **scales by eight**, not by the
element size, because the `&` site throws away `PtrElemInfo`. Measured at `+32` bytes for a `U8`
array and `+32` for a `U16` one, both where the answer is `+4` and `+8`. It is already pinned, in
`tests/exec/cases/e_amp_index_plus_int.hc` (`0x0708080808013801`), and the probe that rediscovered
it was deleted rather than committed. The row now reads `== &buf[28]`, with a comment saying why it
must not be simplified back.

**Kernel-level gate.** `x_memgroup.hc` includes `KUtilsPortable.HC` alone; `e_kernel_strmem.hc`
compiles the whole project, with stock's `Kernel/KUtils.HC` in the include closure and the C
runtime behind the seam, so it is where "what does the KERNEL's `MemSet` return" is pinned:
`0x1fff` → **`0x1ffff`**. Its header also claimed these primitives "are the port's own native
RISC-V asm" — true when written, false of all twelve of them now.

### 3at. The m68k blob that outgrew a 16-bit displacement (2026-11-14)

`x_memgroup.hc` had been green on all five arms since 3as. Converting eight more blocks to HolyC
(3au, the increment that lands next) made it **REFUSE on m68k alone**, with a message that names the real limit:

```
holyc: --target m68k: the data section is further than a 16-bit PC displacement
       from the reference -- IC_IMM_I64 (0x0a)
AOT emit failed
```

Nothing about that case, its rows or its lowering changed. `x_memgroup.hc` `#include`s
`Kernel/KUtilsPortable.HC` **whole**, so eight more function bodies went into its blob, the data
section moved further from the code that references it, and the backend ran out of reach.

**Why this one is worth a commit of its own rather than a floor that stays at 37.** The reach is
not a property of the program — it is the distance from an instruction to its unit's data section,
so it is crossed by the unit's SIZE, and when it is crossed **every data reference in that unit
refuses at once**. A port whose stated goal is a self-hosted REPL on each ISA cannot have a
backend that stops at a 32 KB blob; the kernel passed that size long ago. Lowering the floor back
to 37 would have recorded the arm as having lost a lowering it never lost.

`M68LeaPC` now always emits the **68020 full-extension-word form**, `lea (bd32,PC),An` — eight
bytes instead of four, with a 32-bit base displacement:

```
41fb 0170 0000 000e     lea (. + 16.l,%pc),%a0
43fb 0170 0000 9c3e     lea (. + 40000.l,%pc),%a1
45fb 0170 ffff 63be     lea (. - 40000.l,%pc),%a2
```

Three things about that shape are deliberate:

**It always emits the long form, even when the short one would reach.** The size of an instruction
must not depend on a distance, because during the sizing passes the target may still be a label
sentinel (§3q) — a form chosen then would be chosen from a number that is not yet true, and an
instruction that changed size between passes would move everything after it. The same argument is
already written on `A32AdrAdd`. Eight bytes where four would sometimes do is what that invariant
costs.

**The bytes come from `m68k-elf-as`, not from the manual.** The extension word `0x0170` — base
register PC, index suppressed, base-displacement size long — is derived in the comment but
**checked** by three new `encoder-catalog` rows, one near and two far in both directions, because
the sign extension of a negative base displacement is its own way to be wrong. The catalog
assembles with `.cpu 68040` and the exec harness runs `-cpu m68040`, so the form is in the ISA both
of them agree on. `as` picks the short form for a near target unless the displacement is written
`.l`, which is why the near row says `(. + 16.l,%pc)` — without that suffix the row would have gone
on checking a form the backend no longer produces, and passed.

**All eleven call sites were fixed, not the one that failed.** `IC_IMM_I64`'s global address is
what refused, but the import slot, `__try_top`, `__task`, `Fs`, a catch target, a string literal, a
function address and `$$` all reach their data the same way through the same encoder. They were one
unit's growth away from the identical failure. Their refusal texts now say **32-bit**, which is
honest about the new limit rather than silently unreachable.

**How much margin there was, measured with the short form at the sources on either side of the
line.** The left column is this commit's parent — the tree where everything still passed:

| case (m68k blob, short form) | at HEAD | with 3au's eight bodies |
|---|---|---|
| `x_memgroup.hc` | **30,160** — 2,608 under the reach | **refused** |
| `x_strgroup.hc` | 22,704 — 10,064 under | 26,008 |
| `x_scalargroup.hc` | does not exist yet | 32,280 — 488 under |

So the case that broke was carrying **2,608 bytes of margin**, and the scalar group added more
than that. How much more is not directly measurable — the short-form build of the grown case
refuses, so it has no size. Measured with the long form, `x_memgroup.hc` alone goes **30,328 →
33,696**, up **3,368 bytes**. Comparing that against the 2,608 would be subtracting a short-form
margin from a long-form delta, so take it only as the right order of magnitude: the increment
added something close to half again the slack that was left.

Those are **blob sizes, not displacements**. A blob smaller than the reach cannot contain a
reference that exceeds it, so each figure bounds the slack rather than measuring the worst `d`;
the refusal names the limit but never prints the distance, which is worth fixing the next time
this arm is touched. What the table does establish is the thing a mechanism alone could not: the
margin was ordinary-sized, one increment consumed it, and `x_scalargroup.hc` is sitting 488 bytes
from the same wall.

**The control**, verbatim, after reverting `M68LeaPC` to the short form and rebuilding:

```
$ HOLYC_INCLUDE_ROOT="$PWD" ./holyc-riscv --target m68k tests/x86/exec/x_memgroup.hc -o ctl.bin
holyc: --target m68k: the data section is further than a 32-bit PC displacement from the reference -- IC_IMM_I64 (0x0a)
$ # encoder restored, rebuilt
x_memgroup compiles again: 33696 bytes
```

It says **32-bit** because the control reverted the encoder only, not the eleven refusal texts —
the message is the one this commit installs, printed by the encoding it replaces. With the fix in
place the arm goes **37/38, 1 refused → 38/38, 0 refused**, the other four unchanged at 38/38.

**What is NOT established.** `m68k.err` was read again after the fix and named nothing new, but
that only says nothing refused at today's sizes. Calls and branches reach their targets through a
`.w` form (`be_m68k.c:372`) with its own ±32KB limit, and the longest caller-to-callee span in
these blobs has not been measured. The long `lea` just added four bytes per data reference, and
the bit group will add eight more bodies to the same whole-included file.

**The 68020 requirement costs nothing here**, and the first version of this paragraph got its
evidence wrong. It cited `divs.l`/`divu.l` — but the section it cited says those are *why* this
backend does NOT use them: 64/64 division is a restoring shift-and-subtract loop here precisely
because the 68020's divide reaches only 64/32. The instruction that actually settles it is the
**wide `mulu.l Dy,Dh:Dl`**, which the 68020 added and which `IC_MUL` emits (`M68MulL`, called
three times in the 64-bit multiply) — it is the only instruction in this backend that produces
more bits than a register holds, so the arm has been 68020-only since multiplication worked. Two
catalog rows hold both its forms. Beyond that: the exec harness passes `-cpu m68040` explicitly
and does an FPU check at boot, the trap lowering reads 68020+ exception frame formats, and the
unaligned-access section records that the 68040 performs the access. No doc or target in the tree
states a 68000 or ColdFire floor.

m68k encoder rows **97 → 99**.

### 3au. The scalar group, and the census I got wrong (2026-11-14)

`ToUpper`, `AbsI64`, `MaxI64`, `MinI64`, `ClampI64`, `SqrI64`, `SwapI64` and `ModU64` out of
`Kernel/Arch/riscv/ArchUtils.HC`'s assembly and into `Kernel/KUtilsPortable.HC`. **`occ:IC_RAW_RV` 833 → 793**
— 6+3+4+4+7+2+6+8 = 40, written down before the measurement, so a block that survived the delete
would have shown up as a mismatch rather than as a smaller win. `Arch/riscv/ArchUtils.HC` is down to **44 asm
labels**. Floor **37 → 38**; `x_scalargroup.hc` pinned at `0xfffffffff` (36 rows).

The eight bodies also made **`x_memgroup.hc` refuse on m68k** — not the new case, and not for any
reason in the new code: the file they went into is `#include`d whole by that case, and the bigger
blob put its data section out of the backend's PC-relative reach. That is 3at above, and it had to
land first, because an increment is not finished while one arm cannot compile what it used to.

**The census was wrong the first time, and the advisor caught it.** I grepped `ClampI64`, saw no
`_CLAMP_I64::` in the files I had open, and wrote that stock defines none of this group. Stock
defines **all eight**, in two different ways, and this port adds a third and a fourth:

| fn | `Kernel/KernelB.HH` | stock x86 guest lowering | this port's guest RV lowering | RV asm (replaced) |
|---|---|---|---|---|
| `ToUpper` | `_intern IC_TOUPPER I64 ToUpper(U8 ch)` | `OptPass789A.HC:826` → `ICToUpper` | `OptPass_RV.HC:1515` → `ICToUpperRV` | yes |
| `AbsI64` | `_intern IC_ABS_I64` | `OptPass789A.HC:859` | `OptPass_RV.HC:1127` → `ICAbs` | yes |
| `MinI64` `MaxI64` | `_intern IC_MIN_I64` / `IC_MAX_I64` | `OptPass789A.HC:866` / `:869` | `OptPass_RV.HC:1115` / `:1121` → `ICMinMaxRV` | yes |
| `SqrI64` | `_intern IC_SQR_I64` | `OptPass789A.HC:881` | `OptPass_RV.HC:1536` → `ICSqrIntRV` | yes |
| `SwapI64` | `_intern IC_SWAP_I64` | `OptPass789A.HC:890` | `OptPass_RV.HC:1161` → `ICSwapRV` | yes |
| `ModU64` | `_intern IC_MOD_U64` | `OptPass789A.HC:878` → `ICModU64` (`BackC.HC:463`) | `OptPass_RV.HC:1530` → `ICModU64RV` (`BackB_RV.HC:280`) | yes |
| `ClampI64` | `_extern _CLAMP_I64` | **not an IC at all** — real assembly, `Kernel/KUtils.HC:120` | none | yes |

Every cell above comes from the two `switch` statements that dispatch the ICs, which is the
correction: the first version of this table had dashes where I had grepped for invented function
names (`ICAbsI64`, `ICMaxI64`) and found nothing. Both guest compilers lower all seven.

An `_intern IC_*` name is not "undefined" — it is defined **inside the compiler**, as a lowering
that inlines and never calls. That is why grepping the `Kernel/` tree for a label finds nothing and
means nothing. 3ap measured that the **host** compiler ignores the `_intern`/`_extern` token
entirely and emits an ordinary call to the label, so the host-compiled path — the one every board
boots — called the asm block, and now calls the HolyC body. The guest compiler's lowerings are
untouched by this increment and keep their own answers, which is how a single name ends up with
more than one.

**`ClampI64(0, 10, 5)` is 10 here and 5 in stock, and that is now pinned.** Stock's `_CLAMP_I64`
clamps **sequentially** — `CMP RAX,RCX / CMOVL RAX,RCX` then `CMP RAX,RDX / CMOVG RAX,RDX` — so
with `lo > hi` the second move wins and the answer is `hi`. This port's assembly tested `lo` last,
so the answer is `lo`. Measured against the asm **before** deleting it, not inferred: `10`. The
body preserves it, and the row at `0x40000000` carries a comment saying that making it 5 is a
behaviour change that belongs in its own commit, not a cleanup.

**`ModU64(q, 0)` has three answers in this tree.** The RV asm returned 0 and left `*q` alone. Stock
x86 zeroes `RDX` and issues `DIV` (`Compiler/BackC.HC:463` → `ICSlashOp(... SLASH_OP_DIV ...)`),
which **faults** with `#DE`. The guest RV lowering emits `divu`/`remu` with no check
(`BackB_RV.HC:280`), so `*q` is written with all-ones and the dividend comes back. Those two are
read from the source, not run — neither guest compiler is on the path this increment changes, and
exercising them needs a guest-compiled case, which this increment does not add. The conversion keeps the assembly's answer, and the row
asserts **both halves** — the return value *and* that `*q` is unchanged — because a body that
divided before checking would have written `*q` on its way to returning 0.

**`ToUpper`'s declared `U8 ch` does not narrow anything.** Probed against the asm before replacing
it: `ToUpper(-1)` → `-1`, `ToUpper(0x161)` → `0x161`. The parameter type in the declaration is
ignored on this path, so writing the body with a `U8` parameter — the obvious reading of
`KernelB.HH:58` — would have silently changed both. The body takes an `I64` and both values are
rows.

**`ModU64` was the one block that could have failed to port, so it ran alone first.** The arms
include two 32-bit targets, and a 64-bit unsigned divide is where a 32-bit backend reaches for a
libgcc helper this freestanding link does not have. Measured: `build/execoracle/arm32.link` has no
`-lgcc`, the binaries contain no `__udivdi3` / `__umoddi3` / `__aeabi_uldiv` string, and `nm -u` on
the arm32, m68k and rv32 ELFs reports **no undefined symbols**. Five arms agreed on a ModU64-only
slice before the other seven bodies were written.

**A comment this increment had to repair before it became an invitation to a bug.**
`KUtilsPortable.HC` explained its open-coded case folds as "deliberately not a call to
`ToUpper`/`ToLower`: this file must stay import-free". `ToUpper` now lives in that same file, so
the stated reason is gone — but the substitution is still wrong, for a different reason: the
comparison family folds `A-Z` **down** (`+32`) and `ToUpper` folds `a-z` **up** (`-32`). As 3as
recorded, fold direction changes the **sign** `StrICmp` returns for a letter against punctuation.
The comment now says that, instead of a reason that no longer holds.

**A formatter quirk worth naming, because the workaround looks like noise.** `holyc-riscv --fmt`
renders `i * i` as `i *i` — it reads identifier-star-identifier as a pointer declaration. It is the
same quirk that makes `fmt-check` demand `x2 = x *x` of `Arch/riscv/ArchUtils.HC`'s `Sin`, one of that file's
long-standing complaints. `SqrI64`'s body is therefore written
`return (i) * (i);` — the parentheses are for the formatter, not for precedence — with the
explanation on its own line above the body, because a trailing `//` comment on the statement line
provokes a second reflow.

**Whose code ran.** `MUST_BE_IN_BLOB` grows **25 → 32** (`MinI64` was already in the list; it
arrived with `03d1518e`, long before X2a). A body that silently stopped being the definer
is a `blob-imports-check` failure rather than a quiet fallback to the C runtime.

**The three controls.** Each mutation was verified present in the file before its gate ran and
verified gone after, because a mutation that fails to apply runs the suite on clean code and comes
back green:

```
A  ClampI64 rewritten as stock's SEQUENTIAL clamp (CMOVL then CMOVG, in HolyC)
   FAIL tests/x86/exec/x_scalargroup.hc — expected 0000000fffffffff got 0000000fbfffffff
   Execution oracles: 151 pass, 1 fail
B  SqrI64 renamed in the body only
   Each name above is CALLED by the kernel and PROVIDED by no unit in the blob.
   make: *** [blob-imports-check] Error 1
C  cap one below the measurement
   repl-arch-gap: IC_RAW_RV occurs 793 time(s), cap 792 -- the occurrence count GREW  (exit 2)
```

Control A is worth reading digit by digit: the two answers differ by exactly `0x40000000`, which
is the `ClampI64(0, 10, 5)` row and nothing else. The other 35 rows are untouched, so the mutation
is as narrow as the claim it tests.
With eight more names in the import trailer, a body that silently stopped being the definer is a
`blob-imports-check` failure rather than a quiet fallback to the C runtime.

### 3av. The branch reach, and the margin that was not where I looked (2026-11-14)

3at widened `lea (d16,PC)` to the 68020 long form after a blob outgrew ±32KB. It left a note:
**branches on this arm always use the `.w` form, with its own ±32KB limit, and nobody had ever
measured one.** The long `lea` had just added four bytes to every data reference, and the bit
group adds eight more bodies to the same whole-included file. This is that measurement.

**How it was taken.** `M68Branch` was instrumented in a throwaway worktree at `bb42b6b3` to print
`pass / kind / offset / displacement` on every call, and all 38 oracle cases were compiled for
m68k. 1,862 branch instructions emitted in all, each of them reached three times — twice while
sizing, once while emitting; no case refused, and not one of those 5,586 calls was out of range
in either direction. The blobs the instrumented compiler produced are the blobs the shipped one
produces — the print is the only difference, and it is stderr.

**The real spans are comfortable.** The longest branch any case actually emits is a `bsr`, which
is this arm's CALL: a call reaches across the whole included blob, where a conditional branch only
reaches across one function. The five longest, out of 38 cases:

| case | longest emitted branch | blob | left before ±32,768 |
|------|------------------------|------|---------------------|
| `x_strcat.hc`      | `bsr` −20,438 | 25,488 | 12,329 |
| `x_memgroup.hc`    | `bsr` −18,128 | 33,696 | 14,639 |
| `x_strgroup.hc`    | `bsr` −17,274 | 26,312 | 15,493 |
| `x_sysops.hc`      | `bsr` −16,380 | 21,960 | 16,387 |
| `x_scalargroup.hc` | `bsr` +15,314 | 32,472 | 17,453 |

Note `x_memgroup`: the blob is **33,696 bytes, already past 32KB**, and every branch in it still
fits. A blob larger than the reach is not by itself a problem. That is the answer to the question
the note actually asked, and if it were the whole answer this section would say "comfortable" and
stop.

**The number that governs is not a span.** The limit is tested during the two SIZING passes, and
in a sizing pass a branch to a not-yet-placed label is not measuring a distance at all. The label
addresses the backend reads there are small sentinels — the largest distances in `x_memgroup`
resolve to targets 1, 2 and 3 — so the computed displacement is approximately **minus the
branch's own offset in the blob**. A forward branch at offset N "reaches" to about −N, and the
reach is crossed by the blob's SIZE, exactly as the `lea` was:

| case | worst SIZING-pass displacement | at offset | left before −32,768 |
|------|-------------------------------|-----------|---------------------|
| `x_memgroup.hc`    | `bra` −31,283 | 31,282 | **1,485** |
| `x_scalargroup.hc` | `bra` −30,093 | 30,092 | 2,675 |
| `x_strgroup.hc`    | `bra` −23,807 | 23,806 | 8,961 |
| `x_strcat.hc`      | `bra` −23,087 | 23,086 | 9,681 |

**1,485 bytes.** The scalar group — eight bodies, 40 asm lines — moved these blobs by thousands.
The bit group is eight more bodies and 87 lines. There was no version of "measure it and move on".

**What I expected to find there, and what is actually there.** I expected silent corruption: a
sizing pass that emits nothing where the final pass emits four bytes shifts everything after it,
and the call sites only raise a refusal when `b` is non-NULL, which is the final pass alone. It is
not silent. Forcing the sizing pass out of range at ±16,384 and compiling `x_memgroup.hc`:

```
$ HOLYC_M68K_SIZELIM=16384 HOLYC_INCLUDE_ROOT="$WT" ./holyc-riscv --target m68k \
      tests/x86/exec/x_memgroup.hc -o mg_ctl.bin
HOLYC AOT: emit size 31300 != sized 31276 (pass 3) — label/call mismatch
AOT emit failed                         (exit 1; mg_ctl.bin was not written)
```

The AOT driver compares the sized total against the emitted total and stops. So the failure that
was 1,485 bytes away is a hard stop with a message that names neither this arm nor a displacement
— 24 bytes of discrepancy, six dropped branches, and nothing to connect it to a branch reach. Bad
diagnostic, not bad code. Worth the correction: the control is what said so, not the reading.

**The fix is the one 3at made, one instruction class over.** `bra.l` / `bsr.l` / `bcc.l`, the
68020 long form: the 8-bit displacement FIELD is `0xFF`, meaning "a 32-bit displacement follows",
measured from the instruction + 2 exactly as the word form's is. Checked against `m68k-elf-as`,
not assumed —

```
0:  60ff 0000 000e   bral 0x10          6:  61ff ffff fff6   bsrl 0xfffffffe
c:  67ff 0000 9c3e   beql 0x9c4c       12:  66ff ffff 63be   bnel 0xffff63d2
```

— and four catalog rows now hold it, 99 → 103. Only branches to a LABEL use it. The other
callers are self-relative skips over instructions this backend has just sized (`*r + 4 + sz`,
`loop = *r`), where the distance is a small constant identical in every pass, and three of them
already assert the emitted size afterwards.

**The early return was itself the bug it warned about.** `M68Branch`'s comment said it always
uses the `.w` form, never the one-word `.b` form, "so the size does not depend on a distance pass
1 has not fixed" — and then opened with `if (d < -32768 || d > 32767) return 1;`, which emits
nothing and is a size chosen from a distance. The `.b` form had been removed and the same defect
left behind in the range check. It now emits first and reports after, like `M68LeaPC`.

**The invariant, stated exactly, because the loose version is false.** "No emitter picks a size
from a distance" is what I first wrote, and enumerating the emitters says otherwise: eight
`(d16,An)` emitters do — `M68LeaDisp`, `M68StoreDToDisp`, `M68LoadDFromDisp`,
`M68LoadSzFromDisp`, `M68StoreSzToDisp`, `M68FpMemD`, `M68StoreAToDisp`, `M68LoadAFromDisp` —
five of them dropping to the shorter `(An)` form when the displacement is zero, and all eight
refusing past ±32KB. What makes them safe is not that they do not choose but WHAT THEY CHOOSE
FROM: every displacement they are handed is a frame slot, a struct member offset or a small
constant (`g_slot`, `argc * g_slot`, `m->offset`, `off`, `4`, `8`), fixed by the frontend before
codegen and identical in every pass. The three emitters whose input can MOVE between passes are
the two PC-relative ones and the self-relative `M68Branch`, and after this commit none of the
three varies its size. That is the claim worth keeping: **no emitter here chooses its size from
a distance a sizing pass has not fixed.**

**And the refusals say how far.** Fifteen sites — the eleven PC-relative `lea`s from 3at and the
four branches — now print the displacement that did not fit. The measurement above had to be
taken by instrumenting the compiler precisely because no refusal had ever printed one; the next
person to cross one of these walls should not have to build a worktree to learn by how much.
Exercised by shrinking each reach to ±1024 in a scratch build, since neither can be crossed for
real; both classes print:

```
holyc: --target m68k: the data section is further than a 32-bit PC displacement from the
       reference (displacement 34058 bytes) -- IC_IMM_I64 (0x0a)
holyc: --target m68k: call beyond a 32-bit displacement (displacement 50786 bytes)
       -- IC_CALL (0x5c)
```

**And it is exercised, not just argued.** A scratch case built through `EXEC_CASES` — 45
chained functions, each calling the one defined immediately before it, so no real call or
branch is more than a few hundred bytes — compiles to a **53,856-byte** m68k blob. Instrumented,
it contains **80 sizing-pass displacements past the word form's reach** (33 `bra`, 47 `bcc`, the
first at offset 32,794) and one genuinely long forward call, `bsr +50,062` at offset 114, which
is the entry stub reaching `main` at the far end. The compiler as it stood at `bb42b6b3` refuses
it outright:

```
holyc: --target m68k: call beyond a 16-bit displacement -- IC_CALL (0x5c)
AOT emit failed
```

With the long form it compiles, and it RUNS: `x_cliff3.hc  rv64 0000000000000098 | m68k ok`,
1/1 agreeing under `qemu-system-m68k`. Note which refusal the old compiler printed — the real
call, because that one is checked with `b &&` and reaches the final pass. The eighty sizing-pass
crossings are silent at the point they happen and would have surfaced as the `label/call
mismatch` above had the call not refused first. Two different failures, one cause, one fix.

**Cost.** Two bytes per label branch: +0.8% across all 38 m68k blobs, +1.9% on the worst
(`x_scalargroup` 32,472 → 33,096; `x_memgroup` 33,696 → 34,168). The reach that remains on this
arm is `lea (d16,An)` for frame locals, which is bounded by FRAME size, not blob size — a
different axis, and one no amount of converting assembly to HolyC moves.

---

### 3aw. The bit group, and three declared widths that lie (2026-11-14, corrected 2026-11-15)

Eight more blocks out of `Kernel/Arch/riscv/ArchUtils.HC` into portable HolyC: `Bt`, `Bts`, `Btr`, `BEqu`,
`Bsf`, `Bsr`, `BFieldExtU32`, `BFieldOrU32`. 138 lines of assembly deleted, **36** asm blocks
left in that file (one label each, counted both ways), and `IC_RAW_RV` **793 → 706**. That is 87
occurrences, against 40 for each of the two previous increments (873 → 833 → 793), because a
bit-field primitive is ten or twelve instructions where a scalar one is three.

**Six of the eight port without an endian question, and the assembly is what says so.** Bit n of
a bit field is bit `n & 7` of byte `n >> 3`: `srai t0,a1,3` then `lbu`. A BYTE index means the
layout is the same on a big-endian machine as on a little-endian one, so the HolyC body is the
same body everywhere. Two details of that shift are load-bearing and both are now pinned: it is
ARITHMETIC, so a negative bit index reaches BACKWARDS from the pointer — a real call shape, a
pointer into the middle of a field — and it is a byte index rather than a word index, so bit 100
is byte 12 bit 4.

**The two bit-field bodies are the exception, and transliterating them would have split m68k.**
Their assembly loaded a 64-bit word with `ld` at `bf + bit/8` and shifted by `bit & 7`:

```
	BFieldExtU32::
	srai	t0,a1,3
	add	t0,a0,t0
	ld	t1,0(t0)        <-- eight bytes, LITTLE-ENDIAN bit numbering
	andi	t2,a1,7
	srl	t1,t1,t2
```

That is little-endian bit numbering, and it is not an accident of the host:
`tests/exec/cases/e_native_bfield.hc` has pinned the BYTES it produces since before this work —
`BFieldOrU32(buf,4,0xFF)` gives `buf[0]==0xF0`, `buf[1]==0x0F`. So the stock meaning is defined
in terms of the little-endian word, and a HolyC `*(U64 *)(bf + bit/8)` would give big-endian m68k
a DIFFERENT ANSWER for the same defined semantics. A single-reference differential would report
that as a disagreement rather than as a layout, and `tests/exec_oracle_differs.tsv` would be the
wrong place to put it (§3t): that file is for an answer that is CORRECTLY per-arm, and a bit
field whose byte layout the project has pinned does not have one. The bodies compose the eight
bytes explicitly instead, so every arm computes the word the meaning is stated in.

**And HolyC limit #28 would have put the unaligned load back even without a cast.** The obvious
spelling of "take byte k as 64 bits" is `(U64)bf[base + k]`, and a HolyC cast is a RELABEL: a
widening cast of a narrow lvalue widens the LOAD. `(U64)bf[base]` is `*(U64 *)(bf + base)` — the
very thing being avoided, reintroduced by the expression written to avoid it. The bodies assign
through a `U64` local instead, with no cast on the subscript.

**Three declared widths are too narrow for what the assembly did, and one of them I got wrong
first.** The assembly worked in whole registers: `BEqu` tested its third argument with
`beq a2,zero`, and both bit-field blocks shifted and masked a full 64-bit word. The declarations
do not say that — `Bool val`, `U32 pattern`, `U32` return — and **HolyC narrows a scalar
parameter AND a scalar return**, measured directly rather than assumed (`x_narrowparam`, four
one-line functions behind an opaque identity: `Bool` turns `0x100` into 0, `U8` turns `0x1AB`
into `0xAB`, `U32` turns `0x1FFFFFFFF` into `0xFFFFFFFF`, and the `U64` control keeps all 33
bits — `0x55`). So the declared widths are not decoration; each would change an answer.

`BEqu` was caught by the pre-deletion pin: `BEqu(bf,3,0x100)` **SETS** the bit on rv64, where a
faithful-to-the-declaration `Bool val` truncates to zero and CLEARS it. The two bit-field
widths were not, because **`0xFFFFFFFF` fits in 32 bits**: the five byte-by-byte rows prove
the byte order and say nothing at all about the width. Probing the assembly itself with a
**33-bit** pattern, in a worktree at `5a0c06ec` where the blocks were still the definition, is
what separated them — the asm answers `0x37`: `BFieldOrU32(b,0,0x1FFFFFFFF)` keeps bit 32
(`b[4] == 0x01`), and `BFieldExtU32(b,0,33)` returns the whole `0x1FFFFFFFF`.

**The first version of this increment failed that second half.** Its body was `U32
BFieldExtU32`, faithful to `KernelB.HH`, and it answered `0xFFFFFFFF` where the assembly
answered `0x1FFFFFFFF` — `0x57` against the asm's `0x37`. The return type is `U64` here now, so
the conversion is exact at every size rather than exact only inside the declared domain. Nothing
real moves: every caller is `Compress.HC`'s LZW code width, far under 32. It also extends §3ar's
unit H from the declaration's return TYPE and arity to its WIDTH — a body overrides all three.
All three are widened here — two parameters and the return — the same way `ToUpper`'s `U8 ch`
became `I64 c` in 3au.

**Who else defines these, measured rather than grepped.**

| name | KernelB.HH | host compiler | guest x86 | guest RV | C runtime |
|------|-----------|---------------|-----------|----------|-----------|
| `Bt` `Bts` `Btr` | `_intern IC_BT`/`IC_BTS`/`IC_BTR` | ignores the token, CALLS the label | lowers (`OptPass789A.HC`) | lowers (`ICBitOpsCore`) | `HolyBt`/`Bts`/`Btr`, byte-addressed, agree |
| `Bsf` `Bsr` | `_intern IC_BSF`/`IC_BSR` | CALLS the label | lowers | lowers (`ICBitScan*`) | agree |
| `BEqu` | `_extern _BEQU` | CALLS | — | — | **returns `val`, not the OLD bit** |
| `BFieldExtU32` `BFieldOrU32` | `_extern _BIT_FIELD_*` | CALLS | — | — | **third arg read as a HIGH BIT INDEX** |

Two things in that table matter more than the rest. **The C runtime disagrees twice** — and the
TempleOS ABI for `BEqu` is the old bit (`old = BEqu(..., new)` is how `Silent`, `Raw` and the
progress bars restore), while the `(lo..hi)` reading of the bit-field pair is the exact mistake
`Arch/riscv/ArchUtils.HC`'s own comment records breaking `e_native_bfield.hc` once already. So a block
deleted with no body is a SILENT WRONG ANSWER, not a link error.

**That is why all eight went into `MUST_BE_IN_BLOB`, and why it is not a vacuous entry.**
`--absent` passes for a name nothing calls, so the list was measured rather than assumed: all
eight blocks were deleted in a worktree with no bodies, and every one of them then appears in
`e_kernel_fabs.hc`'s `HOFYIMP1` trailer — spelled **`BEqu`**, not `_BEQU`. The `_extern _BEQU`
alias does not reach the import slot, and `BEqu` is exactly the name `bootstrap/holy_rt_names.h`
provides, so the fallback is reachable and the gate can see it. 32 → 40 names.

**The guest RV lowering uses 64-BIT-WORD bit-string addressing**, not bytes: `ICBitOpsCore`
(`Compiler/BackB_RV.HC`) does `srai t2,t1,6` then `slli t2,t2,3` and an `ld`, with its own comment
saying "like x86 `bt [mem],reg`". On a little-endian machine that agrees with byte addressing bit
for bit, so nothing has ever had to notice; it is a different ANSWER only where the two orders
differ, and a different FOOTPRINT always — 8 bytes touched where the assembly touched 1, and for
`Bts`/`Btr` an `ld`/`sd` pair, so those 8 bytes are WRITTEN BACK. At the end of a 1-byte field
that is 7 bytes of someone else's memory, re-stored. This increment does not change
that path, and the host and guest have therefore disagreed about the footprint all along.

**The pin, taken before the assembly was deleted.** A 24-row probe through the kernel closure
answers `0x00ffffff` on rv64 with the blocks in place, and `0x00ffffff` again with the blocks
deleted and the HolyC bodies in — same number, which is what "pure conversion" means here.
`tests/x86/exec/x_bitgroup.hc` then runs the same claims on all five arms:
**0x3FFFFFFF** across 30 rows, pinned in `tests/exec/oracle_manifest.tsv`. Rows `0x0200000`
upward spell out all five bytes of the `0xFFFFFFFF`-at-bit-7 span one at a time; `0x10000000` and
`0x20000000` are the two width rows above. Shift counts of 64 and above are deliberately outside
the pinned domain; `size == 0` is inside it, and gives zero.

**Seven controls, each verified APPLIED before its gate and GONE after, with the file restored
from a pre-mutation copy and diffed.** The two transliterations go through the differential; the
three width mutations cannot, and that is the part worth keeping.

| control | mutation | gate | result | rows killed |
|---|---|---|---|---|
| A | `BFieldExtU32` reads `*(U64 *)` | cross-exec-oracle | `m68k 17f3ffff != rv64 3fffffff` | **4** |
| D | `BFieldOrU32` writes `*(U64 *)` | cross-exec-oracle | `m68k 0010ffff != rv64 3fffffff` | **13** |
| E | `BFieldExtU32` returns `U32` | **manifest** | `expected 3fffffff got 1fffffff` | **1** |
| F | `BFieldOrU32` takes `U32 pattern` | **manifest** | `expected 3fffffff got 0fffffff` | **2** |
| G | `BEqu` takes `Bool val` | **manifest** | `expected 3fffffff got 3fffbfff` | **1** |
| B | `BEqu` renamed in the BODY only | blob-imports | `'BEqu' is an unresolved host-import` | — |
| C | `occ:IC_RAW_RV` capped at 705 | repl-arch-gap | `occurs 706, cap 705 -- GREW` | — |

**E, F and G PASSED the differential.** Narrowing a width changes the answer on every arm at
once, so `cross-exec-oracle` printed `OK` while rv64 returned `1fffffff`, `0fffffff` and
`3fffbfff` against a pin of `3fffffff`. This is §3aq's rule arriving with a concrete instance
rather than as a caution: a differential cannot fail on a wrong answer, and a width is exactly
the kind of defect that is wrong identically everywhere. The behavioural manifest caught all
three. Each is precisely targeted — E kills only the 33-bit extract row, F kills that one and the
bit-32-survival row it depends on, G kills only `BEqu(bf,3,0x100)`.

**A and D do not localise to one row, which is what I had claimed.** I wrote that a reverted
body would turn m68k red on the byte-order rows "and nowhere else", about a row set I had never
enumerated — a mechanism written up as a measurement ([[reasoning-stated-as-measurement]]). A
kills **4** rows: the three `BFieldExtU32` reads of a non-empty field plus the 33-bit extract;
the `size == 0` read stays green because it reads nothing. D kills **13**, because a poisoned
buffer fails every later read of it as well. The useful property is not that one row moves but
that the SIGNATURES DIFFER — `0x280c0000` against `0x3fef0000` — so the row set names which body
reverted.

**And E, F and G failed to apply at all on the first attempt, silently.** Matching
`U64 BFieldExtU32(...)` hits TWO occurrences: the definition and the comment line above it that
names the signature. The patch asserted, the script ran the gate anyway, and it printed `OK` on
CLEAN code. That is the trap §3w already records ([[mutation-must-be-verified-applied]]),
re-entered from a new direction — the anchor was unique when the comment was written and stopped
being unique when the comment grew. The runner now anchors at line start and REFUSES to invoke
any gate unless the marker count is exactly 1: a control that cannot apply must fail, not pass.

B's message is worth quoting in full, because it is the claim this group most needs a gate for:
`'BEqu' is an unresolved host-import; the blob does not provide it and the C runtime is standing
in` — and `BEqu` is the only name it lists.

Without A and D the byte-order claim would be argument; without E, F and G the three widths would
be; without B the forty-name list would be decoration; without C the progress number would be a
comment.

**The pure-conversion pin re-measured on the final body**, since the first measurement was taken
with the `U32` return: `tests/scratch/bitpin_probe.hc` still answers **`0x00ffffff`**, the same
number the assembly gave before any of it was deleted.

---

### 3ax. The Que group, and a premise worth a row (2026-11-15)

Four more blocks out of `Kernel/Arch/riscv/ArchUtils.HC` into portable HolyC: `QueInit`, `QueIns`,
`QueInsRev`, `QueRem`. 46 lines of assembly deleted, **32** asm blocks left in that file, and
`IC_RAW_RV` **706 → 680** — 26 words, which is what the four blocks held (4 + 7 + 7 + 8), stated
before it was measured.

**These are pure pointer work, so 3aw's question does not arise.** The layout is
`CQue {next@0, last@8}` and the four operations only move pointers between those two slots;
nothing about them encodes a word order, so there is no little-endian meaning to preserve and no
arm that could legitimately differ. The interesting constraint is a different one.

**`KUtilsPortable.HC` CANNOT NAME `CQue`, so the bodies are spelled `I64 *` with slots [0] and
[1].** The file must stay import-free and compile standalone — the cross-ISA gate `#include`s it
alone (3ar point 2) — and defining a second class of that name here would collide with
`KernelA.HH` inside the kernel. An I64 slot pair *is* that layout, but only while a pointer is 8
bytes and the members sit at 0 and 8, **and two of the five arms are 32-bit targets**. That is a
premise, not a detail, so it was measured rather than assumed. The differential is not vacuous
here, because rv64's own answer is all-bits-true: an arm can only "agree" by also finding every
claim true.

**And the premise lives in the committed case, not in a scratchpad probe.** `x_quegroup.hc`'s
first six rows — `0x01` through `0x20` of its `0x0fffffff` — are exactly those claims:
`sizeof(U8 *) == 8`, `sizeof(CQ *) == 8`, `offset(CQ.next) == 0`, `offset(CQ.last) == 8`,
`offset(CQ.v) == 16`, `sizeof(CQ) == 24`. All five arms find all six true, so HolyC keeps 8-byte
pointers on rv32 and arm32 as well. If that ever stops holding on one arm those rows say so,
instead of the queue quietly describing a different structure than the one the kernel allocates.
The case declares its class the way `KernelA.HH` declares `CQue` — `CQ *next, *last;`, comma
declarator included.

**The `I64 *` spelling is forced by the include rule, and nothing more — the call sites did not
ask for it.** `KernelB.HH:65-72` declares all six parameters across the four functions as
`CQue *`, and that one type already covers both shapes the kernel passes: a real `CQue *`
(`QueInit(res)` in `QueCopy`) and the ADDRESS of a `next`/`last` pair embedded in a larger class —
`QueInit(&ctrl->next_waiting)` from `JobCtrlInit(CJobCtrl *ctrl)`, where `CJobCtrl` declares
`CJob *next_waiting,*last_waiting`, a pair whose element type is not even the containing class.
HolyC casts relabel, so neither spelling
constrains the other, and the test case passing `CQ *` into an `I64 *` parameter is the same
relabelling in the other direction. I claimed in a first draft that `I64 *` was the only spelling
that covered the call sites, with a count attached; the header contradicts it, and the count was
a grep artefact. The honest statement is the narrow one: this file cannot name `CQue`, so it
names the layout instead, and `x_quegroup.hc`'s six premise rows are what keep the two
descriptions in step.

**THE SEMANTIC DECISION: `QueRem`'s zero guard, where the assembly is the OUTLIER 1-OF-4.** Its
block tested both pointers and did nothing if either was null:

```
	QueRem::
	ld	t0,8(a0)
	beq	t0,zero,qr_done   <-- last == 0: do nothing
	ld	t1,0(a0)
	beq	t1,zero,qr_done   <-- next == 0: do nothing
```

The C runtime's `HolyQueRem` (`bootstrap/holy_rt.h`) is `e->last->next = e->next; e->next->last =
e->last;` with no test, and **both** guest lowerings — `ICQueRemRV` in `Compiler/OptPass_RV.HC`
and `ICQueRem` in `Compiler/OptPass789A.HC` — omit it too. So one definer of four has the guard,
and it is the one the kernel runs today. This increment is a PURE CONVERSION: the guard comes
across and is pinned as a number (`e_native_que.hc` **0x3F → 0xFFFF**, measured against the
assembly before a line of it was deleted). Adopting the other three answers is a semantic change
and belongs in its own commit, the way `StrMatch`'s empty-needle answer did in 3ar.

Two things about that guard I did **not** establish and will not imply. Its provenance is only
that it arrived in `080f7292`, a large WIP landing with no note about it —
`git log -S qr_done -- Kernel/Arch/riscv/ArchUtils.HC` returns exactly two commits, that one adding the
label and this one removing it, so the guard has no history before it and none after. Why it
was added is unrecorded, and whether any caller depends on it is unmeasured. And the
consequence for self-hosting is a standing disagreement: **guest-compiled code inlines the
unguarded form**, so host and guest differ here exactly as they differ about the bit group's
footprint (3aw). Unchanged by this commit, recorded rather than fixed.

**THE GUARD CARRIED ACROSS IS `QueRem`'s; THE PARAMETER CHECKS ARE MINE.** The assembly faulted
on a null `entry`, `pred` or `succ` — it stored straight through the register — and all four
bodies return instead. That is the one place this group is not a pure conversion, and it is the
same additive choice 3aw's bit bodies made: for every input the assembly handled these bodies
answer what it answered, and an input the assembly faulted on is not one any row can pin.
`QueRem`'s tests on `entry[0]`/`entry[1]` are a different thing — those are the assembly's own,
and those are pinned.

**Each guard is observed on a NEIGHBOUR, never on not having trapped.** A store to address 0 need
not fault on m68k or arm32, so "it did not crash" asserts nothing. Unguarded, `last == 0` with a
valid `next` writes `n.last = 0` through the entry, and `next == 0` with a valid `last` writes
`n.next = 0`; both fixtures keep a live neighbour `n` and check its field, plus that `QueRem`
leaves the entry's own two pointers alone.

**ON rv64 THE REMOVAL CONTROLS TRAP BEFORE THAT OBSERVATION — AND ON FOUR OF THE FIVE ARMS THEY
DO NOT.** The two rv64 addresses say exactly where it dies. Control A (drop the `last` test)
faults at `mcause=0x7 store-fault, mtval=0x0`: `pv[0] = nx` with `pv == NULL` writes address
**0**, the body's FIRST store, before `n` is touched at all. Control B (drop the `next` test)
faults at `mtval=0x8`: there `pv` is valid, so `pv[0] = nx` SUCCEEDS and sets `n.next = 0` — the
corruption a row should catch — and then `nx[1] = pv` writes address **8**. Neither emits an
`ORACLE` line, so on rv64 these controls show only that the guards are load-bearing.

**But `x86-64`, `arm64`, `arm32` and `m68k` ABSORB the null store and report a wrong ANSWER, one
row each.** Measured, not predicted from the mechanism: under A all four print `0x0effffff` and
under B all four print `0x0bffffff`, against the case's `0x0fffffff`. The missing bits are
`0x01000000` and `0x04000000` — `n.last` after guard 1 and `n.next` after guard 2, which is
exactly the neighbour row written for the guard each control removes, and nothing else. So the
"observed on a neighbour, never on not having trapped" design is not insurance against a
hypothetical arm; **four of the five arms are that arm**, and each control's signature is a
single, named row rather than a dead case. rv32 prints no `ORACLE` line either, as rv64 does
not; why the two RISC-V arms stay silent where the other four answer was not investigated, and
the rv64 fault addresses (`0x0` for A, `0x8` for B) are the only mechanism measured here.

**That took a patched driver, and the limitation is worth recording.** `run_exec_oracle.sh`
`continue`s with "the REFERENCE is broken, not an arm" the moment rv64 prints no `ORACLE` line,
so a control whose mutation kills the REFERENCE arm cannot be measured by a single-reference
differential at all — the four arms that have the answer are never run. The `0x0effffff` and
`0x0bffffff` above come from temporarily letting a silent reference fall through. This is the
converse of 3aw's E/F/G lesson: there a shared-frontend defect was invisible to the differential
and only the manifest caught it; here the manifest can only crash, and only the differential
holds the wrong answer. Neither gate dominates, which is why both are wired
([[differential-one-reference-limit]]).

**A third thing the controls show, by staying green: `e_kernel_queue.hc` does not cover the
guard at all.** It answers `0x7` under both removals, unchanged, because nothing in it ever
calls `QueRem` with a null slot. Only the two fixtures written for this increment reach the
guard, so the older case's green is not evidence about it in either direction.

**THE CONTROL THAT MATTERS HERE IS THE SWAP, AND THIS PORT HAS ALREADY SHIPPED THAT BUG.**
`e_kernel_queue.hc`'s header records it: `QueIns` and `QueInsRev` were once swapped in the
runtime, "masked whenever only one item is queued, e.g. a lone keydev sink". In a ring of head
plus one node `next == last` everywhere, so insert-after and insert-before are
indistinguishable — the same shape as `0xFFFFFFFF` fitting in 32 bits in 3aw. Exchanging the two
bodies kills **12 of `x_quegroup.hc`'s 28 rows, 7 of 16 in `e_native_que.hc`, and all 3 in
`e_kernel_queue.hc`** — and the rows it does NOT kill are the demonstration: `QueInit` and the
whole FIRST insert (`0x40` through `0x800`) stay green, because with one node the two operations
agree. Every fixture here therefore uses two or three non-head nodes and checks WALK ORDER.

**Five controls, each with its observed signature.** A and B remove one guard each and trap at
`mtval=0x0` / `mtval=0x8` (above); C swaps the two inserts and turns `0x0fffffff` into
`0x0f000fff`, `0xffff` into `0x0ff4` and `0x7` into `0x0`; D renames `QueRem` in the body only
(`'QueRem' is an unresolved host-import`); E caps the count one low
(`occurs 680, cap 679`). C changes every arm identically, so it is pointed at the MANIFEST —
3aq's rule, and the instance 3aw's E/F/G proved. A and B are the opposite case: the manifest's
single arm can only crash on them, and the four arms that answer are reachable only past the
driver's broken-reference guard.

**A and B were REFUSED on the first attempt, and that was the guard working.** They *remove* a
line, so the marker the runner checks for is absent after a successful mutation; my check demanded
it be present, read 0, and declined to run the gate. That is the inverted polarity of an insertion
control, and the refusal is exactly what 3aw's fix was for: the runner printed
`marker count 0 != 1 -- gate NOT run` instead of running the oracle on restored code and calling
it a pass. A removal control checks the marker is present BEFORE, absent AFTER, and present again
once restored.

**Measured, not assumed, for `MUST_BE_IN_BLOB` (40 → 44).** `--absent` passes for a name nothing
calls, so all four bodies were renamed at once and the trailer read: `QueInit`, `QueIns`,
`QueInsRev` and `QueRem` all appear in `e_kernel_fabs.hc`'s `HOFYIMP1` import list, 44 names in
all. `QueInsRev` was the one worth checking — it is the least-called of the four — and it is
there, so no entry is vacuous.

**TWO DEAD CITATIONS, ONE OF THEM ALREADY LANDED.** A first draft of this section and of
`KUtilsPortable.HC`'s header attributed the pointer-width premise to a probe called
`x_ptrwidth`, which exists nowhere — not in the tree, not in a scratchpad. It was replaced by
`x_quegroup.hc`'s six rows, which are the committed measurement and also drop a claim the probe
was supposed to carry and the case does not make (`sizeof` of a bare two-pointer class).
Checking for the same shape elsewhere found it in **`353842a3`**, which cites
`tests/scratch/x_narrowparam.hc` five times — in that file's header, in 3aw, and in its own
commit message — while leaving the file untracked; this commit stages it. The rule that keeps
catching this: a citation is a claim about the tree, so it is checked with `git ls-files`, not
by remembering having written the file.

### 3ay. The port-I/O route, settled by the call sites (2026-11-15)

§3v has carried "**Route open, not settled**" since 2026-11-12: x86's console is `out dx, al` on
`0x3F8`, not a `MEM_UART` store, so unlike RISC-V it cannot be written `*(U8 *)ADDR = c`, and this
host compiler does not implement the `_intern IC_OUT_U8` name→IC mapping that upstream TempleOS
uses. Two routes were listed — intrinsify by callee name at `IC_CALL`, or the `_extern SYMBOL`
alias path. **The call sites decide it, and they rule out the obvious one.**

**THE OBVIOUS ROUTE IS WRONG HERE, AND IT IS WRONG ON 326 CALL SITES.** Upstream makes `InU8`
*itself* the instruction. But `in` and `out` take a **16-bit port**, and in this tree these names
are the MMIO accessor too. Classifying every argument in `Kernel/`, `Compiler/`, `Adam/` and
`Demo/` outside `Arch/riscv/ArchUtils.HC`:

| first argument | occurrences | files | what they are |
|---|---:|---:|---|
| `base + VMR_*` / `VPCI_*` / `->base0` | **326** | 14 | every virtio driver — `VirtioPciBlk`, `VirtioPciNet`, `NinePVirtioPci`, `VirtioScsi`, `DskVirtioRV`, … |
| a low literal or port constant | **126** | 15 | `KDate.HC`'s CMOS `0x70`/`0x71`, `KInts.HC`'s PIC, `Keyboard.HC`, `Mouse.HC`, `VGAP_IDX` |
| computed or indirect | 97 | — | not classified from the argument text |

An `in` instruction reached from `InU32(r + VMR_STATUS)` would truncate `0x10001000` to `0x1000`
and read an unrelated port. So the name cannot be the instruction while it is also the MMIO
accessor — not on 326 sites, and the four non-x86 arms have no port space to truncate *to*.

**THE ASSEMBLY ALREADY HAS THE RIGHT SHAPE; IT JUST ANSWERS "NOTHING" ON ONE BRANCH.** Every one
of the nine blocks opens `li t0,1; slli t0,t0,16; bltu a0,t0,<skip>` — a dispatch on whether the
address is below **`1<<16`**, which is *exactly* the size of the x86 port space. Below it, the
argument is a legacy port number and the block does nothing (`In*` return 0, `Out*` store
nothing, `RepIn*` **zero-fill** the destination while `RepOutU32` merely returns — a 1-of-3
asymmetry). Above it, an ordinary MMIO load or store. That is not a workaround; it is the
portable structure, with the per-ISA part isolated to one branch.

**SETTLED: the threshold stays in HolyC source, and only the low branch becomes an intrinsic.**

1. `InU8`/`InU16`/`InU32`/`OutU8`/`OutU16`/`OutU32`/`RepInU16`/`RepInU32`/`RepOutU32` convert to
   portable HolyC in `KUtilsPortable.HC`, keeping the `1<<16` dispatch **visible in source** —
   which is the point of this exercise: a student reads what the machine actually does.
2. Six new lower-level names — `PortInU8/U16/U32`, `PortOutU8/U16/U32` — carry the per-ISA half,
   declared `_intern IC_PORT_IN_U8` …, and they are only ever called below the threshold.
   **CORRECTION to this section as first written:** it said these reuse "the IC numbers that
   already exist (`host/holyc_compiler.h`)". They do not exist there. `IC_IN_U8` and its
   siblings are in the GUEST compiler (`Compiler/OptPass012.HC`, `Compiler/OptPass_RV.HC`) and
   in upstream's numbering; the host's `#define IC_*` list stopped at `0xBF`, and a grep of
   `host/` for them had already returned nothing earlier in the same session. Six new codes were
   added at **`0xC0`–`0xC5`**, and they are deliberately named `IC_PORT_*` rather than
   upstream's `IC_IN_*`: upstream's name maps the ACCESSOR, which is the thing this section
   rules out, so reusing the spelling would claim a correspondence that is not there. X-L0
   renames ICs that pretend to be neutral and are not — an x86-only name for an x86-only
   concept is the opposite problem.
3. Each backend lowers those six. **x86-64** emits a real `in`/`out`; the other four emit the
   "this ISA has no port space" answer, which is bit-for-bit what they do today.
4. Only then do the nine blocks leave `Arch/riscv/ArchUtils.HC`.

**Order of work, and the control that comes first.** The `_intern` mapping is a `parser.c` change
(M5), and it must be **opt-in per name**: `KernelB.HH` tags the Que and bit groups `_intern` too,
and those are reached by an ordinary call to a HolyC body — turning the mapping on for every
tagged name would silently re-route them. So the plumbing lands with **no lowering at all**
first, and the control is that nothing moves: `codegen-bytediff` 981/981 byte-identical and
`blob-imports` 44. A route that changes an rv64 byte before any backend has opted in is the wrong
route, whatever it enables later.

**A DELIBERATE DIVERGENCE FROM STOCK, STATED.** Upstream TempleOS's `InU8` *is* the instruction.
Here it is a function over an intrinsic, because this tree gave the name a second job. Recorded
so the next reader does not "fix" it back.

**What is NOT established here.** The guest RV lowering for `IC_IN_*`/`IC_OUT_*` appears to emit
no code at all — just `PrintWarn("Port I/O not supported on RISC-V (use MMIO)")` in
`Compiler/OptPass_RV.HC` — which would mean guest-compiled code cannot do port I/O *or* MMIO
through these names. That is **read from one `case`, never run**, and it is its own commit either
way. (Settled 2026-12-19: it did emit nothing. Now the arguments are dropped and a read answers 0, as the
host does: limit #60 in `docs/HOLYC_STRUCT_LIMITS.md`.) Separately, `RepInU8`, `RepOutU8` and `RepOutU16` are declared in `KernelB.HH` with **no
definition anywhere** — no asm label, no body, absent from `bootstrap/holy_rt_names.h` — and
zero callers today; the first caller would `jalr` through an import slot left at 0. Recorded, not
fixed. And whether any x86 board target exists to execute a real `in`/`out` on is unmeasured:
the byte-level check does not need one, the round-trip row does.

### 3az. The `_intern IC_*` plumbing, and two gates that measured the wrong thing (2026-11-15)

§3ay settled that only the LOW branch of the `1<<16` dispatch becomes an instruction. This is
that mechanism, landed with **no backend lowering at all** — which is the point: the control for
a route is that nothing moves before any backend opts in.

**FIVE PIECES, AND ONE SEAM.** `CHashFun.ic_intrinsic` (`host/hash_table.h`) holds the IC a call
to that function becomes, 0 for every ordinary name. `Compiler.pending_ic_intrinsic` carries it
from the leading symbol — which precedes the type AND the name — to just after `ParseFunction`,
where the name is finally known. A name→IC table and a FUNCTION-name opt-in list sit next to
`EmitCallDispatch` (`host/parser.c`), and the seam is three lines at the top of that function:
an `ic_intrinsic` emits the IC and returns, ahead of the extern/import and PC-relative paths.
Six new codes, **`0xC0`–`0xC5`**, named `IC_PORT_*`.

**WHY THE OPT-IN LIST IS BY FUNCTION NAME AND NOT BY TAG.** `KernelB.HH` tags the Que group, the
bit group and more as `_intern IC_*`, and the X2a ladder reaches every one of them by an ordinary
call to a HolyC body in `KUtilsPortable.HC`. Honouring the tag wherever it appears would
silently re-route those calls to an IC no backend lowers — the conversions of §3ar through §3ax
would stop running their own code. So a tag is honoured only for a name on the list, and a name
with a BODY is never intrinsified regardless, so converting one out of assembly later needs no
change here.

**`host/ic_names.inc` IS GENERATED AND TRACKED, AND THE REPO ALREADY GATED IT.** Adding six
`#define IC_*` without regenerating made `make ic-names-check` fail — exactly as its own header
promises ("a new IC without a name is a build failure, not a wrong diagnostic"). 131 → **137**
codes, max `0xBF` → `0xC5`. Until the regenerated table was BUILT IN, the IC survey printed
`IC_<unknown>` for all six and the new gate failed against a stale binary, which is the
[[generated-but-tracked-files]] shape and also the stale-binary one.

**THE FIRST GATE ASSERTED A PROPERTY THAT CANNOT DISTINGUISH THE TWO CASES.** It checked that no
`__imp_PortInU8` slot appears in the map. But an `__imp_` slot is created by the DECLARATION,
not by a call, so it is present whether or not the call was intrinsified — the gate was red on
correct code, and would have been green on a compiler that emitted nothing at all. The right
instrument is the IC stream itself: `HOLYC_IC_SURVEY=1` prints a per-IC histogram by name, which
is the same thing `tests/scripts/repl_arch_gap.py` reads for a unit's demand.

**THE SECOND GATE WAS VACUOUS IN THE DIRECTION THAT MATTERED.** Its other half claimed to catch
"honour every tag instead of the list", using `QueInit` as the name that must stay a call. It
passed — and would have passed with the opt-in check deleted, because `IC_QUE_INIT` is not in the
NAMES table either, so `pending_ic` was already 0 and the list was never consulted. The gate was
aimed at a filter that the case could not reach: [[gate-blindspot-unpaired-types]]'s "passes on
what it cannot see". The fix is a fixture name tagged with an IC that IS on the names table under
a name that is NOT on the function list — `NotOptedInPortRead` — which makes the per-IC `== 1`
count the thing that catches it.

**Both controls then fire, distinctly.** Taking the U8 pair off the opt-in list sends
`IC_PORT_IN_U8` and `IC_PORT_OUT_U8` to **0** and leaves U16/U32 at 1. Deleting the opt-in check
sends `IC_PORT_IN_U8` to **2**. Different signatures, which is the property §3aw's controls
established as the one worth having.

**The route's own control, and it is the reason to believe the route.** `codegen-bytediff`
**981/981 byte-identical** and `blob-imports` **44** with the mechanism in and six names declared:
no shipped byte moves, no import appears in the `HOFYIMP1` trailer, and `occ:IC_RAW_RV` stays at
680 because nothing calls the new names from a shipped unit. The gap counts a unit's demand minus
each backend's handled set, so the commit that first CALLS these from kernel source must lower
all six on all five arms at once, or four arms' gaps grow. That ordering is forced, not chosen.

### 3ba. Port I/O lowered on all five arms, and one source with two right answers (2026-11-15)

3ay settled the route and 3az landed the mechanism with no lowering. This is the lowering:
`IC_PORT_IN_U8`/`U16`/`U32` and `IC_PORT_OUT_U8`/`U16`/`U32` on **x86-64, rv64, rv32, arm64,
arm32 and m68k**, in one commit, because the gap counter forces it — `repl-arch-gap` is
`demand(unit) − handled(backend)`, so an IC that enters a unit's demand while a backend lacks
its `case` grows that backend's gap.

**x86-64 EMITS A REAL `in`/`out`; THE OTHER FOUR ANSWER "NO PORT SPACE".** The bytes came from
`x86_64-elf-as`, not from memory: `ec` / `66 ed` / `ed` for the three reads, `ee` / `66 ef` /
`ef` for the writes, `0f b6 c0` and `0f b7 c0` for the two zero-extends. The four arms with no
second address space give the answer the assembly in `Kernel/Arch/riscv/ArchUtils.HC` already gives below
its `1 << 16` threshold: a read of **zero**, a write **dropped**, and the arguments discarded
without being read at all — there is nothing on those arms that could use a port number, and
loading it would only make it look as though it were going somewhere.

**THE CONTRACT IS `IC_CALL`'S, AND IT IS NOT IN `ic_flags`.** The seam in `EmitCallDispatch`
puts the IC where a call stood, so the arguments are already on the eval stack with **arg0
deepest** (x86's `X86CallArgs` reads arg *j* at `sp + (argc-1-j)*8`, so the top of the stack is
the *value* of a write and the port is under it). `SetCallArgCnt` stamps only `IC_CALL*`, so the
arity is the IC code itself: one for a read, two for a write. And **each of the six must PUSH**,
`U0` or not, because `IC_CALL` pushes unconditionally; omitting it would make the depth differ
from a call's in any expression context.

**THE PUSHED VALUE IS ZEROED ON x86 TOO -- AND THAT IS NOT AN INVENTION, IT IS THE REFERENCE'S
OWN ANSWER.** Every one of the nine blocks in `Kernel/Arch/riscv/ArchUtils.HC` ends `li a0,0; ret`, the three
writes and the two `RepIn*` and `RepOutU32` included, so zero is what this tree's port accessors
have always returned. On x86 the written byte is sitting in `al` right there and pushing it would
be a silent cross-arm difference in a slot nobody should read. Rows `0x1`/`0x2`/`0x4` of the new
case assert the write's expression value is 0 on **all five** arms, so it is checked rather than
merely stated.

**THE NEUTRAL DEPTH MODEL NEEDED THE SAME ARITY, AND NO GATE COVERS IT.** `IcNetStack` in
`host/compiler.c` — "conservative eval-stack net for FRAME_SLOT matching" — has an entry per IC
and `default: return 0`. A write is net **−1** (pops two, pushes one), so the default read it as
depth-neutral: one slot off for any `FRAME_SLOT` pattern spanning one. The entries are added.

**AND THE EVIDENCE I FIRST WROTE FOR THEM WAS CONFOUNDED.** This section said the `[ic/size]`
trace (`HOLYC_IC_TRACE=1`) shows `sd` dropping across `IC_PORT_OUT_U8` "after the entries" — but
that trace prints the BACKEND's own `*psd`, and the rv64 lowering (which pops two and pushes one
itself) landed in the same step. Withdrawing the `IcNetStack` hunk alone and rebuilding gives a
**byte-identical trace**, and the case answers `0x2ABFF`/`0x555FF` either way. So the entries are
right by inspection and **unexercised**: nothing in the corpus reaches the matcher with a write
inside the window, not even the assignment-form row written to try. Stated rather than claimed —
this is the gate-blind-spot shape, a correct change with no test that can fail without it.

**THE REFERENCE ARM CANNOT REFUSE — AND NOT ONLY BY OVERSIGHT.** Compiling a caller of these six
before this commit, the four backends each printed `no lowering yet for -- IC_PORT_OUT_U8 (0xc3)`
and failed. **rv64 and rv32 compiled silently**, because the RISC-V emit switch ends
`default: // Skip unimplemented ICs; break;` — and because `EmitOneIC` on that path is declared
`static void`. It has no way to report a malformed IC stream at all, so the three no-port
backends now refuse when the eval stack holds fewer operands than the arity while the reference
can only guard and carry on, with a comment saying why. For the reference, silence is the worst
place for it: every arm is compared against rv64's answer, and `a0` is simultaneously ACC, ARG0
and RET0 there, so an IC that emits nothing does not return a neutral value — it returns
whatever last touched `a0`, which on this path is the **port number**.

**MEASURED: A DIFFERS ROW BLINDS ITS OWN ARM TO THE REFERENCE.** Withdrawing rv64's `li a0,0`
makes the reference answer `0x1A0` instead of `0x2ABFF`. Run with `ARMS=x86-64` that mutation
prints **`x86-64 ok*`** — x86-64 has a stated per-arm answer, so it keeps printing `0x555FF` and
matches its own row whatever the reference does, and the driver's stale-row check cannot help
because it fires only when the row equals rv64's answer. Run with `ARMS=arm64` the same mutation
**FAILS**. So an arm compared *to* rv64 is the only one that reports it here, and
`tests/exec/oracle_manifest.tsv` — which pins rv64's own `0x2ABFF` — is the only gate that
catches it with no second arm at all. That is a third entry for §3u's list: a differs row buys a
correct per-arm answer and pays for it with that arm's blindness to the reference. The control
`c-port-in-nonzero` is therefore declared **on arm64**, not on x86-64.

**ONE SOURCE, TWO CORRECT ANSWERS.** `tests/x86/exec/x_portio.hc` answers `0x2ABFF` on the four
no-port arms and `0x555FF` on x86-64, stated in `tests/exec_oracle_differs.tsv` — the second row
that file has ever held, after m68k's byte order. **Every per-arm row is a PAIR**, one bit for
each expectation, never a single bit set on four arms and clear on the fifth: a bit that merely
asked "did the read come back 0" would also be set by an x86 backend that emitted nothing, so
x86 needs a positive claim of its own. Row `0x200` says the read is 0 and `0x400` says it is
`0x5A`; an arm that returns garbage sets **neither**, and the differs row is compared exactly in
both directions, so any other deviation on x86 still fails.

**THE PORTS WERE MEASURED, NOT REMEMBERED**, through the QEMU monitor on the harness's own
`-M q35` machine before a single one went into the fixture. `0x3FF` is COM1's **scratch**
register, a real read/write byte no part of the console path reads, so writing it cannot disturb
the `ORACLE` line the case has to print. `0x3FE` is the read-only modem status register directly
below it, so a 16-bit access spans the two: the write's high byte lands in the scratch and the
read's high byte comes back out of it, which pins the 16-bit **width and its little-endian
operand placement** without depending on a modem-status value the MCR can change. `0xCF8` is the
PCI configuration address register and round-trips a full 32 bits exactly. Deliberately
untouched: `0x3F8` (transmit), `0x3FD` (line status) and `0x3FC` — whose bit 4 is **loopback**,
which would have silenced the console mid-case.

**AND THE ZERO-EXTENSION IS NOT DECORATION.** `in al,dx` and `in ax,dx` leave the rest of `RAX`
**unchanged** while an eval slot is 8 bytes, so without the `movzx` the caller reads whatever
ACC held above the byte — and on this very path that is the **port number**, because the eval
stack's copy was popped into `dx` from a value `IC_IMM_I64` also left in ACC. The disassembly
shows it plainly: `movabs $0x3ff,%rax; push; pop %rdx; in (%dx),%al`. Rows `0x40`/`0x80`/`0x100`
fill each port with all ones first, so a sign-extending read gives `0xFFFF…FF` and an
upper-bits-untouched read gives the port back; both are arm-independent claims, trivially true
where the read is 0.

**THE TWO ROWS THAT MEASURE THE ARITY, AND THE TWO THAT COULD NOT.** The arity has to be checked
inside **one expression**, with an operand pushed *underneath* the port op: `w = g_keep +
PortOutU8(P_SCR, 0x11)` is `0x33` only if the write leaves exactly one slot where its two
arguments were — pop one instead and the add finds the **port** where `g_keep` should be. Rows
`0x1`/`0x2`/`0x4` pass an under-popping write straight through, because they compare the pushed 0
against an immediate 0 and both are on top; measured, `a64-port-write-arity` answers **`0x2ABE7`**
— exactly `0x2ABFF` minus rows `0x8` and `0x10`, and nothing else.

The first version of those two rows took an `SpProbe()` either side of a read and of a loop of 64
writes, on the model of `x_sysops.hc`. **Neither could have failed.** `IC_END_EXP` restores `sp`
from the FRAME POINTER (`lea sp,[bp-cf]`) rather than popping the counter, so a slot leaked inside
a statement is healed before the next statement runs — which is also why `x_sysops.hc`'s probes
work only for `PUSHFD`, whose park is on the MACHINE stack where no frame restore reaches it.
Two rows that read as the strongest in the fixture asked nothing at all.

**AND SOURCE REALLY REACHES ALL SIX.** Disassembling the case's own x86 blob: `ec` x7,
`66 ed` x2, `ed` x2, `ee` x5, `66 ef` x2, `ef` x3, with exactly one `0f b6 c0` per byte read and
one `0f b7 c0` per word read. Those are the assembler's bytes, instruction for instruction, in
the compiler's output -- not a backend grep, which answers what a `case` contains and never what
an argument reached (3as).

**THE NARROW PATH IS NOT SKIPPED, AND THE WIDE DECLARATION EARNED ITSELF.** The fixture's
declarations return `I64` where `Kernel/KernelB.HH` returns `U8`/`U16`/`U32`/`U0` — deliberately,
so the upper-bit rows measure the *instruction* rather than a frontend conversion layered on top.
The `x86-port-in-no-zeroext` control shows that was not fussiness: it answers `0x511BF`, losing
`0x40`, `0x400` and `0x4000` — the three rows that read a byte through an `I64` — while **`0x1000`
survives**, because that row stores into a `U8` local whose truncation throws the stale upper bits
away before the compare. A fixture written only in the narrow spelling would have passed a missing
zero-extend. Rows `0x800`, `0x8000` and
`0x20000` then funnel the result through a `U8`, `U16` and `U32` **local**, which is exactly what
the accessors in `KUtilsPortable.HC` will do with it.

**A LATENT BLOCKER FOR THE SELF-HOST PATH, MEASURED AND NOT FIXED.** `Kernel/KernelB.HH` now
carries six `_intern IC_PORT_*` declarations, and **the guest compiler has no such constant** —
`Compiler/CompilerA.HH` defines `IC_IN_U8` as `0x66` and its siblings, but nothing named
`IC_PORT_*`. That would be an undefined identifier the day anything guest-side parses this header.

Today nothing does, and that was checked rather than assumed:

- the only guest-side file that `#include`s `KernelB.HH` is **`tos/StartOS.HC`**, and no target
  compiles it — it is not in `build/exec/tos_disk.img` (which seeds `tos/Doc/*.DD` and three
  `Demo/*.HC`), not in any `.PRJ` the build reaches, and `tos/` is a reference tree;
- **none** of the ~200 guest-compiled sources in `tests/exec/seeds/` includes it either, which is
  why `make kernel-phase3-smoke` passes with the declarations in place and why that pass is
  **not** evidence about this question — the guest there compiles seed sources and loads
  pre-built `Compiler.BIN`/`Kernel.BIN`, and never reads the header as text;
- the guest's `_intern` functions are **planted**, not parsed: `RVExePubInternNew` in
  `Compiler/RVExePubs.HC` adds them by name from a curated list whose comment already says the
  "x86-only ones (In/Out, Carry, RFlags, InvlPg) stay out".

So the declarations are invisible to the guest rather than accepted by it. The fix, when a
self-host step first compiles the kernel from source in-image, is six guest constants plus the
decision about what the guest's own backend does with them — which is the same question §3ay
leaves open about `Compiler/OptPass_RV.HC`'s existing `IC_IN_*` cases emitting only a
`PrintWarn`. Recorded here so that step does not discover it as a mystery.

**WHAT THIS COMMIT DELIBERATELY DOES NOT DO.** No kernel caller: `IC_RAW_RV` stays at **680**,
`codegen-bytediff` stays byte-identical, and the nine accessor blocks are still in
`Arch/riscv/ArchUtils.HC`. Moving them is the next commit, and it is the one that has to keep the `1 << 16`
dispatch visible in HolyC source.

### 3bb. The nine port/MMIO accessors leave assembly: 82 words, and a dispatch no value row can check (2026-11-15)

§3ba built the mechanism; this is what it was for. `InU8`/`InU16`/`InU32`,
`OutU8`/`OutU16`/`OutU32` and the three repeaters `RepInU16`/`RepInU32`/`RepOutU32` are now
portable HolyC in `Kernel/KUtilsPortable.HC` and their nine `asm{}` blocks are **deleted** from
`Kernel/Arch/riscv/ArchUtils.HC`. `IC_RAW_RV` **680 → 598**, the largest single step in the ladder so far
(the bit group was 87 words across 12 blocks; this is 82 across nine).

**THE MEMORY HALF IS A PURE CONVERSION AND THAT IS MEASURED, NOT ASSERTED.**
`tests/exec/cases/e_native_port.hc` was written and pinned at **0x3FFFF** with every block still
in place, against the assembly, through the real kernel closure — so against the real
declarations in `KernelB.HH`, where `RepInU16`'s `buf` is a `U8 *` even for 16-bit elements. With
the assembly deleted and the HolyC bodies in its place, rv64 answers **0x3FFFF** again: all 18
rows. It covers both branches of `RepInU16` and `RepOutU32` but only the MEMORY branch of
`RepInU32` — that one's low branch is exercised by `x_portgroup.hc`'s fourth pair, at port
`0xCF8`, and by nothing in the native case.

**THE PORT HALF IS DELIBERATELY NOT A PURE CONVERSION.** Below the threshold the bodies call the
six `_intern IC_PORT_*` intrinsics from §3ba. On the four arms with no port space those answer
zero — bit for bit what the assembly answered — and on x86-64 they emit a real `in`/`out`, which
is the capability this whole route exists to add. `tests/x86/exec/x_portgroup.hc` holds both
answers: the memory half identical on five arms, the port half as **four pairs**, a bit for the
zero and a bit for the round trip, exactly one of which can be set on any arm. A lone "did the
read come back zero" bit is also set by a backend that emits nothing at all, which is why §3ba's
fixture learned to pair and this one is paired by construction. Two of its rows could not fail as first
written — an equality test over a uniform `0xFF` pre-fill, and a zero test over a BSS window —
and both now compare against the pre-fill. Measured: deleting the store in `RepInU16`'s low loop
answers `0x116FFF` (exactly rows `0x1000` and `0x40000` lost), and in `RepInU32`'s `0x057FFF`
(exactly pair 4's `0x100000`).

**THE ONE THING NO EXEC ROW CAN HOLD, AND HOW IT IS HELD INSTEAD.** The dispatch has to be
`if ((U64)addr < 1 << 16)`. There is no unsigned fused compare-and-branch IC in this compiler —
the whole `IC_BR_*` family is signed — so dropping the cast emits `IC_BR_GREATER_EQU`, which
lowers to `bge`, and an address with bit 63 set then compares **negative** and takes the PORT
branch: a high MMIO address silently reads zero. No value row can catch that, because the
correct behaviour for such an address is a real load at it, which faults, and a silent reference
arm makes `run_exec_oracle.sh` `continue` rather than fail. **Measured, not reasoned:** with one
`(U64)` removed, `e_native_port.hc` still answers 0x3FFFF — green — while the new
`tests/scripts/check_port_dispatch.sh` goes red on two predicates at once (`IC_ULESS` 9 → 8, and
`IC_BR_GREATER_EQU` 10 → 11, above its cap). That gate also pins each `IC_PORT_*` at its exact
multiplicity — 1, 2, 2, 1, 1, 2, summing to the nine accessors — which is what says a low branch
still reaches its instruction instead of returning a literal. And the gate carries its own **self-check**: on
every run it re-surveys the real file with one `(U64)` removed, in a temp include root so the
worktree is never touched, and fails unless both counts move. A broken self-check anchor fails
loudly instead of quietly skipping the proof.

And `addr < 1 << 16` means `addr < (1 << 16)` here, because `<<` is the **tightest** binary
operator in HolyC and nearly the loosest in C. The source keeps the unparenthesised spelling
upstream TempleOS uses, with the trap written down beside it rather than parenthesised out of
sight.

**A GATE THIS PORT ALREADY OWNS CAUGHT MY OWN LAST COMMIT.** `make unwired-gates-check` failed
on `port-intrinsic-check`: §3ba added it as a `.PHONY` target that **no recipe invokes**, so it
asserted nothing until someone typed it — green by never running — and it was red in-tree at
`ddd5f997` because that commit's gate run never included this check. Both port gates are now in
the `ci` bundle beside `blob-imports-check`. The lesson is not about ports: a new gate is not
wired until an aggregate target names it, and this tree has a gate that says so.

**AND ONE PINNED COUNT IS WEAKER THAN IT READS.** `MUST_BE_IN_BLOB` grew 44 → 53, but its
predicate is "this name is **not** an unresolved import", which is also true of a name nothing
references — the not-found-passes shape again. So each of the nine was renamed in turn and the
gate re-run: every one goes red, so every one of the nine rows is load-bearing and the blob
really does resolve all nine.

## 4. Per-ISA phases (P0–P4)

Same phase shape for every new ISA. RV32’s concrete criteria live in
[RV32.md](../templeos-riscv/RV32.md); other ISAs copy the philosophy, not the
RISC-V MMIO addresses.

| Phase | Name | Intent |
|-------|------|--------|
| **P0** | UART hello | Tiny AOT HolyC prints a fixed string over the board UART on the **first** harness map for that ISA. |
| **P1** | Host Cmp subset | Host emit covers the trusted exec-oracle / REPL integer subset (calls, pointers, loops; soft wide types as needed). |
| **P2** | Thin kernel | Reduced Kernel boots, traps, and returns from a timer/UART path — enough RAM; not full Adam. |
| **P3** | Guest Cmp | Guest compiler produces native code for `ExePutS` / `Cmp` (mirror RV64 phase3 — [COMPILER_RV.md](../templeos-riscv/COMPILER_RV.md)). |
| **P4** | Optional Adam / Win | Text-base WinMgr / FB only if P2–P3 are boring; never a P0 goal. |

**Gates (all non-RV64):**

1. RV64 `make ci` (or compliance + fmt + plat + phase3 slice) green on the
   branch you branch from.
2. No half-wired `ARCH_*` in the default `virt` / `qemu-integration` path.
3. P0 harness map frozen in this doc (or the ISA-specific doc) before emit PRs.
4. Guest dual-emit (P3) waits until that ISA’s P2 smoke is green **and** RV64
   phase3 stays green.
5. Implementation starts only when **explicitly requested** — this file is the
   plan, not a license to open megadiffs.

**The explicit, measured version of this plan is [SELF_HOST_PER_ISA.md](SELF_HOST_PER_ISA.md)**:
which of the five axes each arm has finished and by which gate, the sibling mechanism that gates
three of them, the rv64 input-path cluster that gates all of them, and the per-ISA order with
costs taken from the RISC-V originals. The phases above keep their meaning; that file says where
each arm actually is.

---

## 5. Shared work (cross-ISA)

Land these once, then specialize per ISA — prefer **one host binary, multiple
backends**, not forked parser trees.

| Area | Direction |
|------|-----------|
| **ARCH Kconfig** | Top-level `choice ARCH` (`ARCH_RISCV64` default; later `ARCH_RISCV32`, `ARCH_AARCH64`, …). Board/platform symbols depend on ARCH. Emit into `Kernel/*AutoConf.HH` (name may stay `RVAutoConf` until a rename is worth the churn). |
| **Codegen backend trait** | Small target object / `holyc_target.h`: pointer width, endian, ABI name, insn emitters. Gate call sites in `host/compiler*.c` — do not fork `parser.c`. |
| **ABI tables** | Calling convention, stack align, soft `I64`/`F64` on 32-bit, struct layout rules — freeze per ISA in P0. |
| **HolyC drivers** | UART / IRQ / timer under `Kernel/Drv/` with ARCH/board selects — same pattern as today’s `RVUart*` / `RVTimer` / PLIC. Prefer HolyC stubs over new C drivers. **No** new C guest runtime (§2). |
| **Trap / context** | Parameterized trap frames and boot entry; do not half-port “UART only” with an RV64-shaped frame. |
| **Harness `qemu-args`** | Extend `make -C templeos-riscv qemu-args` (or arch sibling) so smokes print suggested argv; keep emulator strings out of Man topics. |
| **Arch-named BIN artifacts** | `*.rv64.bin` / `Compiler_RV.BIN` today; new arches get explicit names — never `Load` a foreign ISA blob. |

---

## 6. Forgotten pitfalls

Recurring traps when leaving RV64. Call these out in ISA-specific P0 notes
rather than rediscovering them mid-PR.

| Pitfall | Why it hurts |
|---------|----------------|
| **Endianness** | TempleOS/x86 and current RV are LE; PPC defaults and some ARM board firmware stories mix BE/LE — pick LE first where QEMU allows, document BE as separate. |
| **Firmware** | `-bios none` vs OpenSBI / U-Boot / EDK2 / SLOF (pseries). Harness must document the boot story; bare ELF load is not universal. |
| **Exception models** | RISC-V `mtvec`/`mret` ≠ AArch64 EL1/EL2 ≠ ARM32 modes ≠ PPC interrupts / SIGs. Trap frames are ISA-specific. |
| **Atomics** | RV A-ext AMOs vs ARM LSE / LDREX vs PPC `lwarx`/`stwcx.`. HolyC `lock` / `LXchg*` need per-ISA lowers. |
| **Soft `I64` / `F64` on 32-bit** | HolyC stays `I64`-centric; ILP32/AAPCS32 need pairs or libcalls (same lesson as RV32). |
| **`asm{}` dialect** | Host and guest assemblers today speak RISC-V. New ISAs need dialect gates or reject foreign mnemonics early. |
| **Linker / load address** | Today’s `0x80000000` virt map is RV-shaped; ARM/PPC virt maps differ — new `link_*.ld` per first harness. |
| **Toolchains** | Optional `objdump` / gcc wrappers for verify (`aarch64-linux-gnu-*`, `powerpc64le-*`, …) — document apt/brew names; do not require them for P0 if raw blob + QEMU suffices. |
| **CI cost** | Extra `qemu-system-*` packages and jobs blow runner time — optional jobs only; never block RV64. |
| **Naming `holyc-riscv`** | Historical; multi-arch does not require an immediate rename. Default target stays RV64; `--target` (or env) selects others. |
| **TempleOS x86 reimplements** | Upstream x86 TempleOS remains reference under `tos/` — not a peer ARCH track in this plan. |
| **C guest runtime / `RuntimeRegister`** | Bootstrap only on RV64; do not port or enlarge — §2 kill list. |
| **Big-endian** | **No longer hypothetical (2026-11-10):** m68k is registered and runs. M12 stays unbuilt, but the BE axis has already found FOUR little-endian assumptions in neutral code — the import trailer's word order, the raw byte copy of initialised globals, `little_endian`'s zero readers, and the parameter slot the prologue writes 8 bytes wide and the body reads one byte from (§3t). Byte order in the stream *and* struct layout, exactly as this row warned. |
| **Delay slots** | MIPS/SPARC need the relaxation engine to fill or `nop` a branch's successor — M13, unbuilt. |
| **Port-I/O console** | x86's UART is `in`/`out` on `0x3F8`, not a `MEM_UART` address. `Kernel/Drv/` has no port-I/O-shaped driver today. |
| **Other ISAs** | Admitted by the §3a axis rule. An unlisted ISA is not forbidden — it is unpriced. |

---

## 7. QEMU: primary targets vs inventory

Emulators are the **CI harness**. Primary rows are the intended first smoke map
per ISA. Inventory rows are typical `-M help` names — **tentative**, no equal
CI.

Refresh machine strings against the QEMU version you actually ship in CI when
implementation starts.

**Measured 2026-11-10 on QEMU 10.1.3 (the one installed here):** 33 `qemu-system-*` binaries,
and every ISA §3aa names has at least one machine — so "no QEMU story" is not a reason to
leave any of them unpriced. The per-target counts are in §3aa.

### RISC-V

| Role | Machine / note |
|------|----------------|
| **Primary (RV64)** | `virt` — CI default; 16550 / CLINT / PLIC map — [PLATFORM.md](../templeos-riscv/PLATFORM.md) |
| **Primary (RV32)** | `virt` under `qemu-system-riscv32` — [RV32.md](../templeos-riscv/RV32.md) |
| Board smokes | `sifive_u` (HolyC); others tentative |
| Inventory (tentative) | `sifive_e`, `spike`, `opentitan`, `shakti_c`, `microchip-icicle-kit`, `xiangshan-*`, `amd-microblaze-v-generic`, … — see PLATFORM table |

### ARM / AArch64

| Role | Machine / note |
|------|----------------|
| **Primary (AArch64)** | `qemu-system-aarch64 -M virt` (GICv2/v3 + pl011 UART — freeze details in P0) |
| **Primary (ARM32)** | `qemu-system-arm -M virt` when available; else a documented versatile / virt-like map |
| **Primary (Thumb-2)** | Same `-M` as ARM32 (M10 is an encoding mode, not a new board); a Cortex-M `-M` only if a no-literal-pool floor needs one |
| Inventory (tentative) | `virt`, `raspi*`, `vexpress-*`, `virt` variants, board-specific models — **not** equal CI |

### x86

Added 2026-11-08: x86 became an admitted **target** on 2026-10-08 (M7/M11) and
this section did not list it. Boot story is multiboot plus a long-mode trampoline
for x86-64; the console is **port I/O**, not MMIO — the first non-RV UART that is
not a memory map, so `Kernel/Drv/` gains a port-I/O shaped driver rather than a
`MEM_UART` one.

| Role | Machine / note |
|------|----------------|
| **Primary (x86-64)** | `qemu-system-x86_64 -M q35` (or `pc`) — **freeze one in P0**; `-nographic` serial on COM1 `0x3F8` |
| **Primary (x86-32)** | `qemu-system-i386` on the same `-M` shape, after M11 |
| Encoder | **generated** from the in-tree TempleOS table (`Compiler/OpCodes.DD`, 325 `OPCODE` entries) with `Asm.HC`'s form-selection logic ported; row shape is `CInst` + `IEF_*` (`Kernel/KernelA.HH:1739,1758`). Integer and x87 exist — **SSE2 does not** (2026-11-08 status block), so F64 is new work either way. |
| Byte oracle | `clang -c` on `.intel_syntax noprefix` + `otool -s __TEXT __text`. **`llvm-mc` is not installed** on the dev host; use `DEVELOPER_DIR=/Library/Developer/CommandLineTools` (see the Xcode-license workaround). |
| Inventory (tentative) | `q35`, `pc`, `microvm` — **tentative only** |

### PowerPC

**Unscheduled** (§3): PPC was dropped in the 2026-10-08 rewrite. Kept here
because PPC64 LE is a Tier A re-admit and this map is the research already done.

| Role | Machine / note |
|------|----------------|
| **Primary (PPC64 LE)** | Prefer one of: `pseries` (SLOF / firmware story) **or** `ppce500` — **choose in P0 and freeze**; do not dual-track both in CI |
| **Primary (PPC32)** | Documented `-M` under `qemu-system-ppc` after PPC64 LE P0 shape exists |
| Inventory (tentative) | `pseries`, `ppce500`, `mac99`, `g3beige`, bamboo / e500 variants — **tentative only** |

Harness rule: `make … qemu-args` (or arch sibling) prints suggested argv; Man /
Help speak board + `MEM_*`, not “we are QEMU.”

---

## 8. Naming, x86, and other non-goals

| Topic | Stance |
|-------|--------|
| **`holyc-riscv` binary name** | Keep for now; multi-arch via `--target` / `HOLYC_ARCH`. Rename is cosmetic debt, not a port gate. |
| **Artifact names** | Arch-qualified BINs and smoke targets (`kernel-*-aarch64-smoke`, …). |
| **TempleOS x86 (the PRODUCT)** | Reference tree in `tos/`; [TOS_X86_PARITY.md](../templeos-riscv/TOS_X86_PARITY.md) maps subsystems for the **RV** port. No `ARCH_X86` *product* track here — we do not ship TempleOS-on-x86. |
| **x86 (the TARGET)** | **In scope** since 2026-10-08: M7 emits x86-64, M11 x86-32, bare-metal, GNU-verifiable. Encoder is the in-tree TempleOS assembler (`Compiler/OpCodes.DD` + `Asm.HC`), ported rather than reinvented. Read the row above as "no x86 OS", not "no x86 emit". |
| **x86-isms in the compiler** | Four layers, measured in §3u and planned in §3v — and §3u's own first counts were grep artefacts, corrected there. **Names**: 9 x86-only IC names (a regex found 7; reading all 132 found `IC_RBP` and `IC_INT`) plus `rip`/`prip` in 526 sites, 94% of them in `host/compiler.c`, get renamed (X-L0); the 6 mnemonics all five ISAs share do not. **Statements**: the x86 barewords stay as source aliases over a neutral system-op group (M13) — rv64 already lowers them, four arms do not, and the real wart is `PUSHFD` parking a slot the frame does not track. **Drops**: recorded since the registry landed, but the one gate wired to the record could never print a row — X0 fixes and pins it (15 in the hc-repl unit). **`asm{}`**: `IC_RAW_RV` is this port's OWN ISA-ism; 72 of its 984 words are privileged, and per BLOCK (which is what convertibility is a property of) 63 of 100 blocks / 590 of 899 lines could be HolyC — 91% of that in `Kernel/Arch/riscv/ArchUtils.HC` (X2a). The residue is M5. |
| **Guest runtime** | HolyC only (§2); host `holyc-riscv` stays as bootstrap AOT, not a C OS API layer |
| **ISAs not in §3** | Admitted by the §3a axis rule, not by being named. An ISA adding no new axis is a floor-cost port; one adding an axis waits for that axis's milestone. |

---

## 9. Decision summary

| Decision | Choice |
|----------|--------|
| Product language | Boards / Kconfig / HolyC drivers; QEMU = harness |
| Guest runtime | HolyC Cmp + HolyC drivers only — kill C hooks (§2); no per-ISA C libc |
| CI default | **RV64 virt** until an ISA’s P0 is trusted |
| First non-RV64 ISA | **RV32** — already at P0/P1 via `host/rv32_lift.c`, retired into the real backend at M9 |
| Order | **Milestone-driven, not an ISA queue** (§3): M4c-core/M4d → M4e → M5 → AArch64 → x86-64 → ARM32 → Thumb-2 → x86-32. PPC was dropped in the 2026-10-08 rewrite; it is a Tier A re-admit, unscheduled. |
| Admitting a new ISA | By the §3a **axis rule**: floor cost always, plus one shared milestone per axis it adds that no admitted ISA has |
| Big-endian | ~~No planned target is BE~~ — **stale since 2026-11-10**: m68k is registered, runs, and agrees on **16 of 21** exec-oracle cases (§3n, §3q–§3w). A **probe** rather than a scheduled product arm, but the axis is live and has already paid for itself four times over (§6's row). M12 remains unbuilt for s390x, SPARC, PPC BE, MIPS BE |
| Blocking gate | ~~**M4c-core + M4d**~~ — **superseded 2026-11-09** (§3h). The claim "no second backend can start before it, because reentrancy is a precondition" conflated two consumers: reentrancy (M4d) gates two LIVE backends in one process, i.e. the heterogeneous JIT. A `--target <isa>` cross-compiler needs one backend per invocation, which the landed vtable provides. Booting a REPL on a new ISA is therefore NOT blocked on M4d |
| The expensive part | **Not the encoder** — the 20-row C platform seam (§3c), which every ISA otherwise re-pays |
| Exhaustive `-M` lists | Tentative inventory only |
| Host compiler | One binary, a real `TargetBackend` vtable (not the old `holyc_target` descriptor, which does not generalize); no parser fork |
| Target selection | A **runtime value** (`TargetBackend *` per compile), never `#ifdef ARCH` — required for the heterogeneous JIT |
| Guest Cmp | Per-ISA after that ISA’s P2; keep RV64 phase3 green |
| Adam / Win on new ISA | Optional P4 only |
| Implementation | **On request** — plan first, small PRs later |

---

## 10. Next concrete steps

The 2026-09 version of this section suggested a `choice ARCH` Kconfig stub and
`holyc_target` stub fields. Both are **superseded**: Kconfig already carries
`ARCH_RISCV32`/`ARCH_RISCV64`, and `holyc_target` is the descriptor the
2026-10-08 rewrite found does not generalize (§3). What is actually next:

0. **M4c-core's boundary is landed** (2026-11-09, §3h) — the vtable exists and
   `--target x86-64` reaches a real backend. What remains below is the FILE MOVE
   (debt, no capability attached) and M4d (reentrancy, needed only for two live
   backends). Neither blocks the next ISA's boot+UART REPL.

1. **Finish M4c-core + M4d** — move RVU32, the push/pop peephole, the ~40
   `Emit*` and the 93-case `EmitOneIC` into `be_riscv.c` *and* migrate
   `g_xlen`/`g_wd3`/`g_pp_*`/the O1 slots into an `Em` context. Do it as one
   focused unit, not micro-slices: they are tightly coupled, and splitting them
   means externing state now and re-migrating it immediately. Gate every step
   with `make codegen-bytediff` (RV64 must stay byte-identical).
2. **Decide the §3c seam question before M6.** Either the 20 `platform` rows
   move into the kernel as HolyC + per-ISA `asm{}` once, or §2's "no new
   per-arch C runtime" is revisited in writing. Deciding it after the third
   backend has copied the seam twice is the expensive order.
3. ~~**M4e**, then **M5**~~ — **DONE.** Floating point landed across all four
   arms (19 ICs), as did try/throw, `IC_CALL_INDIRECT2` and six of the nine
   system-group ICs.
4. ~~**M6 AArch64** as the first real second backend~~ — **DONE**, and it was
   not the only one: AArch64, x86-64, ARM32 and m68k were brought up
   *together*, which is the method the user asked for ("do all the different
   isas at once as a way of ensure that weird hacks aren't done in the name of
   portability"). It paid for itself repeatedly — §3af (register 31 is XZR),
   §3ah (MMU off means Device memory), §3ai (an IC's push living in a shared
   tail), §3al (a guard four backends never had).
5. ~~Only then x86-64 (M7)~~ — **DONE**, though `relax.c` is still not wired in
   and **x86 still has no encoder catalog**: `check_encoder_catalog.sh` scans
   arm64/arm32/m68k only, so every x86 byte is gated by execution alone. That
   is the largest standing hole in this tree's checking and it is named in
   `be_x86.c` as well as here.

**What is actually next, as of 2026-11-12.** All five arms agree on the whole
41-case cross-ISA corpus (`tests/exec_oracle_floor.tsv`) — x86-64 on `x_portio.hc`
by the per-arm answer `tests/exec_oracle_differs.tsv` states for it — and the REPL arch gap
is **1 IC on each of the four arms**, which is not a missing instruction
selection (counts refreshed 2026-11-15):

| left | occurrences | what it is |
|---|---:|---|
| `IC_RAW_RV` | 680 | RISC-V instruction words in the PRODUCT's own HolyC |
| ~~`IC_REGS_SNAP`~~ | ~~5~~ | **REMOVED** — it embedded a host function pointer to a label deleted with the C guest, and emitted zero bytes on rv64 (§3an) |
| ~~`IC_LOCK_ENTER` / `IC_LOCK_LEAVE`~~ | ~~1 + 1~~ | **DONE** — see §3am |

6. ~~**The lock pair — a design question to settle BEFORE writing any
   lowering.**~~ — **SETTLED AND DONE (§3am).** The question was whether to
   plant `__stmt_lock` beside `__try_top`/`__task`/`Fs`/`Gs` or keep an
   address. The answer is an address, and the reason is in the tree rather than
   in taste: **host/compiler.c lays its planted globals out IN EVERY UNIT** —
   `data_total` is 2352 bytes for a unit with no file-scope declarations at all,
   which is why the big-endian refusal had to be narrowed to globals with
   non-zero content. A planted `__stmt_lock` would therefore be **one lock word
   per compilation unit**: one per unit in a win-AOT image, one per eval in the
   REPL's JIT, and `lock` would stop excluding anything across those boundaries
   while every single-unit test — including the new oracle case, which compiles
   one unit — still passed. A fixed address is one word per MACHINE by
   construction, which is the one property a lock cannot do without.
   So the address became a per-target field, `stmt_lock_addr`. Gap 4 → 2.
7. **The 680 is not a backend's debt.** It is the mirror image of the x86-isms
   this plan started from, concentrated in `Arch/riscv/ArchUtils.HC` — **32** `asm{}`
   blocks today, down from **64** when this item was written (`d94f5b6a`,
   2026-11-12), which is X2a's thirty-two. The other three files this item used to
   name have NOT moved: `RVExplore.HC`, `StrA_RV.HC` and `RVDisasm.HC` hold
   **1, 6 and 1** blocks and held exactly those at `d94f5b6a` too. The 13/10/10
   printed here before came from a grep that counted every line MENTIONING
   `asm{}` — prose and `Print` strings included — so the drop is a correction
   of method, not conversion progress. The count that means something is lines
   matching `^[[:space:]]*asm[[:space:]]*\{`; nothing in the tree uses the
   embedded form. Most of these files are already `*_RV` by name, so the shape
   of the fix is per-arch siblings.
8. **The dominant remaining cost is not ICs at all.** A second arch's
   self-hosted REPL needs ~4,500 lines of per-ISA guest assembler and
   disassembler (`Asm_RV.HC` 2,666, `RVDisasm.HC` 1,801, `RVAsmRepl.HC` 371),
   and the guest side has no `TargetBackend` equivalent to share them the way
   the host does. Boot/console per board (P0/P2) is the other half.

9. **Per-ISA host assemblers for `asm{}` — the third outcome, and the one
   the plan keeps assuming it has.** Today an `asm{}` block has exactly two
   futures: X2a converts it to portable HolyC, or it stays RISC-V forever.
   There is no way to WRITE a block for another arm, because the host
   compiler has one assembler — `TryAssembleRiscV` (`host/parser.c`, ~960
   lines, entry at the `asm {` / `_LABEL` paths) — and it assembles RISC-V
   mnemonics into `IC_RAW_RV`, one 32-bit word per IC. Two items above
   already presuppose the missing third outcome: item 2 offers to move the
   20 `platform` rows "into the kernel as HolyC + per-ISA `asm{}` once", and
   item 7 says "the shape of the fix is per-arch siblings". Neither has an
   implementation behind it. This is that implementation, and it is a
   `TargetBackend` hook.

   **Where it stands (measured 2026-11-15).** `occ:IC_RAW_RV` is **680**.
   There are **96** `asm{}` blocks in
   `Kernel/`, `Compiler/`, `Adam/` and `Demo/` (lines matching
   `^[[:space:]]*asm[[:space:]]*\{`; the embedded form is unused) — 32 in
   `Kernel/Arch/riscv/ArchUtils.HC`, 6 in `StrA_RV.HC`, 4 in `RVWinSerial.HC`, 3 each in
   `Drv/RVSmp.HC` and `Drv/RVPlicAplic.HC`, and a long tail of ones and twos
   that includes roughly thirty STOCK x86 blocks — `Adam/Opt/Boot/*`,
   `Adam/Gr/GrAsm.HC`, `Kernel/KStart16/32/64.HC`, `Kernel/PCIBIOS.HC`,
   `Demo/Asm/*` — which the lexer drops today.

   The privileged and atomic instructions across those blocks count **76**:
   53 `csrr`, 5 `csrw`, 2 `csrs`, 1 `csrrw` (61 CSR accesses), 4 `lr.w`, 4
   `sc.w`, 1 `amoswap.d`, 1 `amoadd.d`, 3 `fence.i`, 1 `wfi`, and one bare
   `csr` that is a macro parameter. The CSRs are not only the machine-mode
   set: **18 of the 53 `csrr`s are the PMP range** (`0x3a0`, `0x3a2`,
   `0x3b0`–`0x3bf`), alongside `0x300`–`0x306`, `0x340`–`0x344`, `0x35c`,
   the read-only IDs `0xf11`–`0xf14`, the counters `0xb00`/`0xb02` and
   `0xc00`–`0xc02`, the supervisor set `0x100`–`0x105`/`0x140`–`0x144`/
   `0x180`, and `fcsr`. (An earlier count here said "the machine-mode set
   plus `0x350`/`0x351`" — it came from a lowercase-only pattern that
   truncated every CSR number containing A–F, which is why the PMP block
   was invisible.)

   **An `asm{}` block is not checked against the target it is compiled
   for.** This was measured, not inferred. `host/compiler.c` sets
   `g_rv32_raw` around `IC_RAW_RV` — "already target code, emit untouched" —
   which turns off the rv32 lifter that otherwise expands a virtual rv64
   word:

   ```
   $ cat probe.hc
   U0 Probe()
   {
     asm {
       ld      a0, 0(a1)
       sd      a0, 8(a1)
       addiw   a0, a0, 1
     }
   }
   $ ./holyc-riscv --target rv32 probe.hc -o out.bin
   $ echo $?                                   # 0, and stderr is empty: 0 bytes
   ```

   `0005b503`, `00a5b423` and `0015051b` — all three RV64-only — appear
   verbatim at offsets 24, 28 and 32 of the rv32 blob. On an RV32 machine
   they are illegal instructions. There are 25 such mnemonics
   (`ld`/`sd`/`addiw`/…) in `Arch/riscv/ArchUtils.HC` and 12 in `StrA_RV.HC`. Whether
   any rv32 build includes those files is **not yet established** and is the
   first thing to check — but the compiler will not be the thing that tells
   you. Any per-ISA scheme has to make "which target is this block for"
   explicit and CHECKED, because the one ISA family that already has two
   targets does not check it.

   **The decisions, and which are already settled:**

   - **Where it lives — SETTLED, by a gate rather than by taste.** It is a
     vtable hook, not a second assembler in `parser.c`.
     `check_arch_neutral.sh` scans every host C/H file outside
     `host/backend/<isa>/` — 20 files, `host/parser.c` among them — and its
     negative controls reject all three spellings of a target test:
     `tgt->arch ==` (A), `strcmp(tgt->name,…)` (B) and `be ==
     &x86_64_backend` (D). A second assembler in `parser.c` cannot be
     selected without one of them. **Step zero is a pure move**:
     `TryAssembleRiscV` behind a `try_assemble` hook with rv64/rv32 as its
     first implementation, gated by `make codegen-bytediff` staying
     byte-identical, no behaviour change in the same commit.
   - **The raw payload — OPEN, and it does not generalise as it stands.**
     `IC_RAW_RV` carries ONE FIXED 32-BIT WORD in `ic_data`. AArch64 and
     ARM32 (A32, not Thumb) are fixed 32-bit and fit unchanged. m68k is 2–22
     bytes in 16-bit units and x86 is 1–15 bytes, so neither does.
     Length-tagged in the existing `I64` does NOT rescue it: `movabs rax,
     imm64` is ten bytes on its own, and a length field has to come out of
     the same eight. So it is one IC per 16-bit unit with the backend
     reassembling, or a pointer to a byte string. Decide this before the
     rename below, because it decides what is being counted.
   - **The ratchet — OPEN, and it must be defined BEFORE any rename.**
     `occ:IC_RAW_RV 680` in `tests/repl_arch_gap_baseline.tsv` is the X2a
     ladder's only progress gate. Renaming the IC to something
     target-neutral sets the count to zero and the ladder silently loses its
     measurement. Once siblings exist the number that means anything is per
     arm: how many `asm{}` labels have no sibling for that arm. Land that
     metric in the same commit as the rename or the gate goes away without
     failing.
   - **Sibling selection — OPEN, and `tgt->arch ==` is not available for it
     either.** Nothing today picks one source file over another per target.
     Whatever chooses a `_M68K` sibling over `Arch/riscv/ArchUtils.HC` is a build or
     include decision, or a vtable field; it is not a branch in neutral
     code, and `arch-neutral-check` will say so.
   - **Syntax and corpus — OPEN, and it decides how much of stock TempleOS
     compiles.** The lexer already DROPS stock x86 `asm` blocks and counts
     them (`asm_blocks_skipped`, reported by `HOLYC_ASM_SKIPS`). An x86 host
     assembler could read that syntax — which would make a large body of
     stock TempleOS assemble for the first time — or only new siblings in
     GNU syntax. The differential below depends on the answer: stock
     TempleOS syntax has no `as` to compare against, so choosing it means
     choosing a weaker oracle.
   - **Reject policy — OPEN, and today's default is the wrong one for a
     sibling.** Read at the call site (`host/parser.c`, the `asm {` arm): when
     `TryAssembleRiscV` returns false the ICs it already appended are rolled
     back, the block's text is consumed by brace counting, `HolyAsmSkipNote`
     records it with the label the block WOULD have exported, and compilation
     continues. The comment above it says why — "Labeled x86-only blocks still
     skip (runtime override by name)" — so the symbol is then supplied by the C
     runtime. Only `BARE_METAL` + an unlabeled inline block hard-errors. That
     is a sane policy for stock x86 blocks nobody intends to assemble; it is
     the wrong one for a per-arch sibling, where a block that fails to
     assemble would VANISH and be silently replaced. A sibling must be a hard
     error, or the scheme inherits the quiet-fallback failure mode that
     `blob-imports-check` and the `HOFYIMP1` trailer exist to catch.
   - **Label sizing — OPEN, and `relax.c` may be its first consumer.** The
     note under this section says to wire `relax.c` into `COMPILER_SOURCES`
     only with its first consumer. An assembler with local labels on a
     variable-length ISA is a candidate. Otherwise every assembler
     re-decides the rule this backend has now had to repair twice on m68k
     (§3at, §3av): an instruction's SIZE must never be chosen from a
     distance a sizing pass has not fixed. Write the rule down once; do not
     let five assemblers each discover it.

   **Gates, in this order.** (a) **x86's encoder catalog first** — item 5
   already calls its absence the largest standing hole in this tree's
   checking, and an x86 assembler built on ungated encoders would be gated
   by execution alone. (b) A GNU-`as` differential per ISA using the
   four-verdict taxonomy `tests/asm/` already runs for RISC-V — `match`,
   `both_reject`, `holyc_reject`, `host_only` — because the valuable part is
   that "the host refuses what gas accepts" is a RECORDED DECISION rather
   than a failure. (c) All arms together, for the reason §3af/§3ah/§3ai each
   paid for separately.

   **One claim this item deliberately does NOT make.** "The backends already
   own the encoders, so an assembler is just a parser in front of them" is
   attractive and only partly true. The encoder catalog proves the encoders
   the LOWERING emits — 103 of them on m68k. No lowering emits a CSR access,
   so no catalog row covers one, and 61 of the 75 privileged instructions
   above are CSR accesses. The harder half is not which bytes encode `csrr
   a0,mcause` but **what `mcause` IS on an arm with no CSR file at all**:
   there the sibling is a different mechanism, not a transliteration. That
   is item 2's seam question arriving from the other side, which is the
   argument for settling item 2 first.

   **What this does not buy.** Item 8 stands unchanged. A host assembler
   lets the PRODUCT be written with per-ISA blocks; it does not let the
   product assemble them on itself, which is what a self-hosted REPL needs
   and what the ~4,500 lines of `Asm_RV.HC` + `RVDisasm.HC` + `RVAsmRepl.HC`
   are. Nor does it reduce X2a's value: a block that CAN be portable HolyC
   should be, because a sibling is per-arch code that has to be written and
   maintained once per arm, and this is the plan that chose to do all the
   ISAs at once precisely so that nothing hides in a per-arch corner.

Implementation still starts **on request** (§4 gate 5) — this file is the plan.

### Two things worth writing down before they are needed

- **Wire `relax.c` into `COMPILER_SOURCES` only with its first consumer.** It is
  unit-tested standalone today (`make relax-test`) and deliberately not in the
  compiler build, because RV is fixed-width and converting its inline-offset
  branches would be risk without benefit.
- **A second backend needs a byte-identity gate of its own.** `codegen-bytediff`
  pins RV64 against a recorded golden; AArch64 will want the same shape, and a
  GNU-toolchain cross-check (`aarch64-linux-gnu-objdump`) is the natural oracle
  — the same role `tests/asm/` plays for the RISC-V assembler.
