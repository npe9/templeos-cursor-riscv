---
name: templeos-asm
description: Write, check and run per-ISA assembly in this TempleOS/HolyC port on arm64, arm32, m68k and x86-64. Covers `asm { Name:: ISA <isa>; ... }` blocks (the Kernel/Arch/<isa>/ bodies), trying an encoding with `holyc-riscv --asm <isa>`, stepping lines on a real core with the tethered asm REPL (`tools/asm_tether.py`, which prints which registers each line changed), the per-arm calling contract a body must honour, and adding a new instruction form with the gates that hold it. Use when editing Kernel/Arch, porting a per-ISA function, asking "what does this instruction do to the registers on <arm>", or when an asm{} block fails to compile. RISC-V asm uses the parser's own assembler and the `templeos` skill's guest stepper instead.
---

# Per-ISA assembly: write it, encode it, step it

Plan and status: [docs/SELF_HOST_PER_ISA.md](../../../docs/SELF_HOST_PER_ISA.md) section 9 (T0-T6).
Per-ISA functions (Sqrt, GetRSP, ...) are ordinary HolyC-callable functions written in
`Kernel/Arch/<isa>/`, not new ICs. Do not add an IC for one.

## 1. An ISA block

```
asm {
	Sqrt::
	ISA arm64;
	fmov d0, x0
	fsqrt d0, d0
	fmov x0, d0
	ret
}
```

* The body after `ISA <isa>;` is **raw text in GNU `as` syntax**. The HolyC lexer never sees it.
  `<isa>` is `arm64`, `arm32`, `m68k` or `x86-64`. Comments are `//`, `;` separates statements,
  and `name:` is a label local to the block. A branch reaches **only its own block's labels**,
  plus `.` and `label + N`.
* rv64 and rv32 have **no** text assembler. They fail with "has no text assembler", and RISC-V
  blocks keep using the parser's asm.
* The host assembles the block: `host/asm_text.c` is the driver, and the backend hooks are
  A64AsmStmt, A32AsmStmt, M68AsmStmt and X86AsmStmt. Any form the backend has no encoder for is
  a compile **error**, never a silent drop.
* Quirks: x86 takes GNU's encoding choice (imm8 > short rax form > imm32, rel8 > rel32;
  `{disp32}` forces rel32), and `mov r64, imm` is not a form yet, so use `movabs`. m68k branches
  must say `.s`, `.w` or `.l`, and so must every m68k mnemonic with more than one size (GNU reads
  a bare `add` as `add.w`). m68k takes every size and addressing mode for the integer families.

### The contract a body must honour (measured from `--target <arm>` output)

| Arm | Args at entry | Result | F64 |
|-----|---------------|--------|-----|
| x86-64 | rdi, rsi | rax | bits in rdi / rax |
| arm64 | x0, x1 | x0 | bits in x0 |
| arm32 | stack; [sp] = last arg, each I64 as (lo, hi) | r0:r1 | (lo, hi) pair |
| m68k | stack above the return address, (hi, lo) big-endian | d0:d1 (hi:lo) | (hi, lo) pair |

The caller pops in every case. A body that CALLS HolyC keeps, across that call: x86-64 rbx and
r12-r15, arm64 x19-x28, m68k only a3-a5 (compiled m68k HolyC uses d2-d7 and a2 as unsaved
scratch; the keep check in run_kernel_smoke.sh pins it). The full table is in SELF_HOST_PER_ISA.md. Re-read it there
before relying on a row; it is updated when a backend changes.

## 2. Try an encoding: `holyc-riscv --asm <isa>`

One block per stdin line. It prints `hex<TAB>line`, or `ERR ...<TAB>line`:

```
$ printf 'mov x0, sp\nmovz x1, #5; add x1, x1, #3\nfoo x9\n' | ./holyc-riscv --asm arm64
e0030091	mov x0, sp
a10080d2210c0091	movz x1, #5; add x1, x1, #3
ERR line 1: 'foo x9': no arm64 encoder for this form (foo with 1 operand(s))	foo x9
```

This is the fastest way to find out whether a form exists, and it is the same encoder the
compiler uses. To check the bytes are right, compare with the cross `as`, using the flags
raw-bytes-check uses (`tests/scripts/check_raw_bytes.py`):

* `aarch64-elf-as`
* `arm-none-eabi-as -march=armv7-a -mfpu=vfpv3-d16`
* `m68k-elf-as -m68040 --register-prefix-optional`
* `x86_64-elf-as`, with `.intel_syntax noprefix` first. x86 text is **Intel** syntax.

## 3. Step lines on a real core: the tether

```
$ printf 'movz x3, #7\nadd x3, x3, #1\nbrk #0\n' | python3 tools/asm_tether.py arm64
asm-tether arm64: 33 registers (x0 ... x30 sp nzcv). Empty line or EOF quits.
  x3=7
  x3=8
  FAULT f2000000 at +0
```

* `tools/asm_tether.py <arm64|arm32|m68k|x86-64>` boots a small stub
  (`tests/tether/tether_<isa>.S`) in QEMU, inside that arm's exec harness. Each line is
  assembled with `--asm` and run with the whole register context loaded. The tool prints
  **only the registers that changed** and their new values. State carries from line to line.
  Run it interactively, or pipe lines in.
* The REGS banner line is the register list; slots are named from it and nowhere else. Carried
  state: every GPR, sp and the flags. arm32 masks APSR to NZCVQ. **No FP registers on any arm.**
* A fault prints `FAULT <cause> at +<offset>`, and the registers shown are those from **before**
  the line. Causes: arm64 ESR (BRK = f2000000), arm32 vector (udf = 1), m68k vector
  (illegal = 4), x86-64 vector (ud2 = 6).
* Scratch memory for loads and stores: arm64 `[x19]`, arm32 `[r8]`, m68k `(%a2)`,
  x86-64 `[rbx]`. Don't clobber that register unless you mean to.
* A host timeout is reported as HANG, which is distinct from FAULT. A line that never returns
  (for example `b .`) is a HANG.
* `--script FILE` checks a session. The format is `<asm> => <exact changed regs | none | FAULT>`,
  and **exact** means any extra changed register fails. See `tests/tether/<isa>.script`.
* QEMU only, for now. Boards are T5.

### The same session natively (T4: x86-64, arm64, m68k)

`tools/asm_tether.py <arm> --native build/kernel-smoke/<arm>-repl/repl/kernel.elf [--script F]`
drives the arm's HolyC prompt instead of the stub. The image is built by `make <arm>-kernel-smoke`
into `build/kernel-smoke/<arm>/repl/`, or alone by
`bash tests/scripts/run_kernel_smoke.sh --arch <arm> --repl </dev/null` into
`build/kernel-smoke/<arm>-repl/repl/`. That command then execs QEMU; stdin from /dev/null ends it. Each line is typed as
`AsmStkStep("<line>")`. The GUEST assembler assembles it, and `Compiler/StkAsmStep.HC` runs it
with the context and prints the stub's `S`/`F` lines. The per-arm wrapper and register list are
in `Kernel/Arch/<isa>/ArchAsmStk.HC`. Each step takes several seconds, because it compiles a
~100-line block on an emulated core. A script value can be `@sp-10`, meaning relative to sp at boot.

For a person rather than a script: `AsmRepl;` at that prompt (`make m68k-repl`, `x86-repl`,
`arm64-repl`). Registers and memory stay on screen above an `asm> ` prompt with history and Tab;
`p shift` works through a family of instructions, `p` shows the next one;
`AsmRepl(0);` is the plain, escape-free version, which a pipe gets by itself. Checked by
`tests/scripts/check_stk_asm_ui.py` (`--show` prints the screen after every line).

## 4. Add an instruction form

1. Encode it only through a **named helper** in the backend that calls the writer (A64W, A32W,
   M68W or Eb), and give that helper an `--encoder-catalog` row. encoder-check's writer scan
   fails on an uncatalogued write.
2. Add the row to `tests/isa/<isa>.tsv` with its doc spelling, then re-render with
   `python3 tools/isa_render.py <isa>`.
   If the render says the spelling "needs a try row", its enc rows are not safe for a learner to type:
   add `try <spelling> <line> ok|fault`, or `try <spelling> - <reason>` for one that must not run at the prompt.
3. Gates, cheapest first:
   * `make encoder-check`
   * `make isa-table-check`: every enc row through `--asm` and GNU `as`
   * m68k: `make m68k-ea-check` (seconds) and `make m68k-ea-guest` (a minute): every mnemonic x
     size x mode, host against GNU `as`, then the guest assembler against the host. Port a change
     in `M68AsmEaForms` (host) to `M68AsEaForms` (Compiler/AsmStk_m68k.HC) in the same commit.
   * `make raw-bytes-check`: every ISA block in the tree, host bytes vs GNU `as`, plus refusal rows
   * `make asm-repl-tether-smoke`: the four tether scripts plus the store-drop control
4. If a Kernel/Arch body changed, also run `make cross-exec-oracle` (once; it is a battery).

## 5. Rules that keep the evidence honest

* **A form that assembles is not a form that is right.** Bytes are checked only against GNU
  `as`; behaviour only by the tether or the exec oracle. A new body needs one of those.
* **The tether smoke's control must go red naming its register** (`-DCONTROL_SKIP_STORE` drops
  x1 / r1 / d1 / rcx). Red for another reason, such as a build error, is a gate failure.
* **Don't edit `host/` or `Kernel/` while a battery runs** (cross-exec-oracle, backend-controls).
  Never wrap backend-controls in `timeout`: it mutates host/ in place.
* Editor diagnostics compile a Kernel/Arch/<dir> file for its own ISA (`hcnav.file_target`). A
  clean check of an arm64 file does not mean it compiles for rv64, and it shouldn't.
