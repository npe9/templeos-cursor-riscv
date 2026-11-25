---
name: templeos
description: Work on this TempleOS/HolyC port as a live system. Covers code navigation (definitions, references, signatures, enclosing function: what an LSP would answer, for HolyC), driving a BOOTED guest REPL one command at a time over its UART (QEMU or a real board's serial port), debugging it (faults, Disasm, breakpoints, the asm stepper, gdb on the same machine, the QEMU monitor), and naming code addresses. Use when you need to run HolyC on the guest, reproduce or localize a guest crash/hang, look up where a HolyC/Kernel symbol is defined, or check what a booted image actually does rather than what a smoke transcript says.
---

# TempleOS / HolyC: navigate the code, drive the guest, debug it

Two tools, both in `tools/guest/`, both plain Python 3 with no dependencies:

| Tool | Does |
|------|------|
| `hcnav.py` | **Host-side code navigation** for HolyC: `def`, `refs`, `sig`, `file PATH:LINE` |
| `hc.py` | **A live guest session**: boot or attach, `send` lines, read the log, `gdb`, `monitor`, `sym` |

The same operations are MCP tools (`templeos` server in `.mcp.json`: `guest_start`, `guest_send`,
`guest_sym`, `holyc_def`, `holyc_check`, ...) and an LSP server (`.lsp.json` for omp; the
`templeos` plugin for Claude Code). Use whichever your harness exposes; they share one session
directory, `build/hc-session`. Overview: docs/AGENT_INTEGRATION.md.

For per-ISA assembly on arm64, arm32, m68k and x86-64 (`ISA <isa>;` asm blocks in Kernel/Arch,
`holyc-riscv --asm`, the tethered asm REPL), see the **`templeos-asm`** skill.

Run them as `python3 -I tools/guest/<tool> ...` from the repo root. In zsh, don't put the command
in a variable (`$H send ...` does not word-split); use a shell function or write it out.

## 1. Navigation ("LSP" for HolyC)

```sh
python3 -I tools/guest/hcnav.py def  AsmStep          # function / asm label Name:: / #define / class / global
python3 -I tools/guest/hcnav.py sig  AsmClr           # signature + the doc block above it
python3 -I tools/guest/hcnav.py refs AsmCtxReg        # every use; definition lines marked DEF
python3 -I tools/guest/hcnav.py file Compiler/RVAsmRepl.HC:120   # which function a line is in
python3 -I tools/guest/hcnav.py def Sqrt --tos        # include the stock ISO tree tos/
```

* **Why not grep.** The sources are ISO-8859-1. zsh's `grep` wrapper counts **0** in them, so
  `hcnav` uses `LC_ALL=C git grep -a -P`. It includes untracked files, so new work is found.
* **Several definitions are normal.** A primitive often has one body per ISA (`Kernel/Arch/<isa>/`)
  plus a C runtime twin plus a seed version. `def` lists them all. Which one an image gets is
  decided by its `.PRJ` and `#include "Arch/Target/..."`, which resolves to `Kernel/Arch/<arch_dir>/`.
* **Compile check one file:** `HOLYC_INCLUDE_ROOT=$PWD ./holyc-riscv FILE --target rv64 -o /tmp/x.bin`
  (`HOLYC_ALL_ERRORS=1` for every error). Format: `./holyc-riscv --fmt FILE`, **never `make fmt`**.
* **On the guest itself** (`build/repl-cmp.elf`, checked 2026-11-23): `FnAddr("Name");` and
  `MemMap;` work. `Man` is a stub in this image ("symbol docs live on repl-holyc Man/seed"), and
  `Funs`, `StkRep`, `U` and `Bt` are **undefined** here. The REPL.md tables describe other images
  too, so check a call exists (`FnAddr("X");` is 0 if not) before building on it.

## 2. A live guest session

```sh
python3 -I tools/guest/hc.py start                 # boots build/repl-cmp.elf on qemu virt; waits for "> "
python3 -I tools/guest/hc.py send '1+2;' 'I64 Sq(I64 x){return x*x;}' 'Sq(12);'
python3 -I tools/guest/hc.py log --tail 40         # full serial log, boot banner included
python3 -I tools/guest/hc.py stop
```

* Boot to the first prompt takes **under a second** on QEMU (measured 0.6 s). `start` waits for
  the prompt. `status` says whether the session is alive.
* `send` types each line paced, because the REPL line editor drops unpaced characters. It returns
  what the guest printed, up to the next prompt. Exit status 3 means no prompt came back within
  `--timeout`: the guest is hung, still running, or in the `crash>` monitor. Read `log` before
  guessing.
* `start --elf IMG --arch riscv64 --machine sifive_u --extra "-smp 2"` boots other images and
  machines. Each `--dir D` (or `$HC_SESSION`) is an independent session.
* **A real board:** `hc.py attach --uart /dev/cu.usbserial-XXXX1 [--baud 115200]`, then the same
  `send`/`log`. Loading an image onto the HiFive Unmatched is `tools/unmatched/load_and_takeover.sh`
  (reset, U-Boot, tftp, JTAG takeover), see docs/UNMATCHED_JTAG.md. When a board is SILENT,
  read its state over JTAG/DMI rather than the UART (memory: unmatched-jtag-bringup / board-debug-lessons).

### HolyC at the prompt (measured on the live REPL)

* **Casts are postfix.** `*(I64*)8;` is a compile error ("Use TempleOS postfix typecasting");
  dereference inside a function: `I64 Bad(){I64 *p=0x10; return *p;}` then `Bad;` gives a load
  access fault with mtval = 0x10. A compile error prints `ERROR: ...` and returns to the prompt.
* **Fixed 2026-11-24:** a top-level pointer global with an initialiser (`I64 *g=0x10;`) used to
  fault inside the guest compiler (`PrsVarInit+0x4B4`). The cause was the host compiler, which
  loaded through `(tmpc-1)` once more in `(tmpc-1)->raw_type`. An image built before the fix
  still has the bug; rebuild with `make kernel-repl-exepubs-smoke`.
* Each line answers `ans=<value>`, in DECIMAL (`FnAddr` gives `ans=2159863940`, which is
  0x80BCE884). A definition answers `ans=0`. A print statement is `"x=%d\n", 7;`, and `%X` prints hex.
* `#if SOME_MACRO` is **always true** unless the literal is `0`/`FALSE`; use `#ifdef`.
* Integer literals with the high bit set are positive I64; `<<` binds tighter than `+`.
  More gotchas: memory `holyc-semantics-gotchas`, docs/HOLYC_IMPLEMENTATION_STATUS.md.

## 3. Debugging

| Want | Do |
|------|----|
| Disassemble | `send 'Disasm("Name");'`, `'Uf("Name");'`, `'DisasmAt(addr, 8);'` (count of instructions) |
| Where is a function | `send 'FnAddr("Name");'` (guest), or `hc.py sym Name` (image map) |
| Name an address | `hc.py sym 0x808EC030` gives `RVUartRxDrain+0x0` (blob map plus link base). Anything you defined at the prompt is JIT code on the heap (0x82xxxxxx here), outside the map; `sym` says so, and the guest's `FnAddr` knows it |
| A fault | Just run it. The trap debugger prints `mcause/mepc/mtval/ra`, the register file, disasm at `_PC` and memory at `sp`. It then polls the UART **2 s** for `g`/`p`/`r` (`DBGV_WAIT_SEC`). With no key it says `[dbg] nobody there`, and the REPL prints `*** fault in that line` and returns to the prompt, all within the same `send`. `_PC;`, `_A0;` and `Dr;` read the frozen state afterwards. The guest's hint line says `U(_PC-16)`, but `U` is undefined in this image; use `DisasmAt(_PC-16, 8);` |
| Breakpoint | `Bp(FnAddr("Name"));` answers `Bp set at ... <Name+0x0>`. Calling the function runs the trap debugger (mcause 3) and returns to the prompt as for a fault. `send --dbg g` continues past it instead, but the `ebreak` *replaced* the first instruction, so that instruction is skipped. `--dbg q` returns to the prompt at once. `BpClr;` clears all. There is no single-step |
| Step asm | `AsmClr; AsmStep("addi a0,a0,7");` prints the registers that changed |
| Compiler ICs | `PassTrace(bits);` before a line dumps its ICs (`PassTrace(0)` stops) |
| Machine level | `hc.py gdb 'info registers pc sp' 'x/8i $pc' 'bt'` (QEMU gdb stub, same machine; it DETACHES, so the guest keeps running) |
| Hung guest | `hc.py monitor 'info registers'` (pc), then `hc.py sym <pc>`; or `hc.py gdb 'x/4i $pc'`. An idle guest sits in `RVUartRxDrain`, waiting for input: that is NOT a hang |
| Guest-side GDB stub | `tools/uart_gdb_proxy.py` (RSP over the UART itself, for boards without JTAG) |
| Files off the guest | `DumpFile("x.hc");` plus `tools/uart_recv_dump.py`, ZMODEM/trzsz (docs/FILE_EXPORT.md), 9P (docs/NINEP.md) |

Fault reading: `mcause` 5/7 = load/store access fault, 2 = illegal instruction (often a wrong
encoding or jumping into data), 3 = breakpoint. `mtval` is the bad address. A small `mtval`
like `0x8`/`0x18` is a **field offset from a null pointer**. `ra` is usually the caller.

## 4. Rules that keep the evidence honest

* **Stale binaries look like universal crashes.** After touching `host/holyc_compiler.h` or
  `bootstrap/holy_rt*.h`, rebuild before believing a guest failure. The image `hc.py` boots is
  `build/repl-cmp.elf`, installed by `make kernel-repl-exepubs-smoke`, which also installs
  `build/repl-cmp.map`. `sym` warns when the map is older than the image.
* **Read the whole log before concluding.** A missing line is often still in the boot output, or
  it never flushed. `hc.py log` has everything the UART said, including before you connected.
* **One QEMU-heavy job at a time** when the exec-oracle / backend-controls / cross-exec batteries
  are running; and never edit `host/` or `Kernel/` while one runs.
* **A green smoke asserts only what it prints.** When a question is "does the image do X", ask the
  live guest instead of rereading a transcript.
