# Agent integration: Claude Code and omp

TempleOS/HolyC as a live system for coding agents. One set of files in this repo serves both
**Claude Code** and **omp** (oh-my-pi). There is one implementation of each operation, and two
gates keep it honest.

## What you get

| Piece | File | Claude Code | omp |
|---|---|---|---|
| **MCP server** `templeos`: 16 tools. `guest_*` boots or attaches a guest, sends HolyC lines, keys, log, gdb, monitor, sym. `holyc_*` is def / refs / sig / where / check | `.mcp.json` → `tools/guest/templeos_mcp.py` | project `.mcp.json` (approve once) | project `.mcp.json` |
| **HolyC language server**: definition, references, hover (signature + doc comment), document/workspace symbols, compile diagnostics | `tools/guest/holyc_lsp.py` | plugin `templeos` (`tools/claude-plugin/templeos/.lsp.json`) | project `.lsp.json` |
| **Skill** `templeos`: procedure, HolyC prompt gotchas, debugger recipes | `.claude/skills/templeos/SKILL.md` | project skill | read from `.claude/skills/` |
| **Skill** `templeos-asm`: per-ISA asm blocks, `holyc-riscv --asm`, the tethered asm REPL (arm64/arm32/m68k/x86-64) | `.claude/skills/templeos-asm/SKILL.md` | project skill | read from `.claude/skills/` |
| **Agent** `templeos-guest`: answers questions by experiment on a booted guest | `.claude/agents/templeos-guest.md`, `.omp/agents/templeos-guest.md` | project agent | project agent (skill autoloaded) |
| CLI underneath, for people | `tools/guest/hc.py`, `tools/guest/hcnav.py` | — | — |

Every launcher is `sh -c 'exec python3 -I "$(git rev-parse --show-toplevel)/tools/guest/..."'`,
so it works from any subdirectory and from a plugin cache copy. No Python packages are needed.

## Enabling it

**omp:** nothing to do. In this repo, omp discovers `.mcp.json`, `.lsp.json`, `.claude/skills/`
and `.omp/agents/` by itself.

**Claude Code:** the skill and agent load by themselves. Approve the `templeos` MCP server when
asked (or `/mcp`). For the language server, install the in-repo plugin once:

```sh
claude plugin marketplace add ./ --scope project
claude plugin install templeos@templeos-riscv --scope project
```

## Transports to the guest

* **QEMU** (default): `guest_start` / `hc.py start` boots `build/repl-cmp.elf` on `-M virt`. The
  serial is a unix socket whose chardev logfile keeps everything, including boot output. A gdb
  stub listens on :1234 (`guest_gdb`), and the HMP monitor on a socket (`guest_monitor`).
  Boot to the prompt takes about a second.
* **Board**: `guest_attach` / `hc.py attach --uart /dev/cu.usbserial-XXXX1`, then the same
  `send`/`log`. Loading the HiFive Unmatched is `tools/unmatched/load_and_takeover.sh`
  (docs/UNMATCHED_JTAG.md). A silent board is read over JTAG/DMI, not the UART.
* **Other channels** already in the tree: `tools/uart_gdb_proxy.py` (GDB RSP over the UART, from
  the guest's GdbStub), `tools/uart_mux.py` (framed multi-channel UART), and file export
  (docs/FILE_EXPORT.md, docs/NINEP.md).

## Gates

| Gate | Checks | Cost |
|---|---|---|
| `make agent-integration-check` | each config's launcher, from a subdirectory. MCP initialize/tools/list, `holyc_def` and `holyc_check` against the source itself. Both LSP configs: definition, references, hover, symbols, diagnostics. `--self-test` must go red | ~3 s, no emulator |
| `make guest-session-smoke` | live guest: an answer, define + call, a fault through the trap debugger back to the prompt, `sym` equal to the guest's own `FnAddr`. A dead session must be refused | one QEMU boot |

## Known limits (measured 2026-11-23)

* Diagnostics run the host compiler on the file **as a unit**. By default only lower-case `.hc`
  files and `.PRJ` files are checked (`HOLYC_LSP_DIAGNOSTICS=units`): a kernel `.HC` member compiled
  alone reports its project's types as missing. `all` or `off` change that. A call to an undefined
  function is not an error in HolyC (it becomes an import), so it is never reported.
* References are word matches across the tree, not resolved scopes. Definitions list every
  definer (per-ISA bodies, seeds, prototypes); which one an image gets is decided by its `.PRJ`.
* In `build/repl-cmp.elf`, `U`, `Bt`, `StkRep` and `Funs` are undefined, and `Man` is a stub.
* Guest bugs found with these tools:
  * the trap debugger's `q` reached the REPL as typed text (Kernel/RVDbgView.HC). **FIXED**;
    guest-session-smoke has a row for it, red on the pre-fix image;
  * a top-level pointer global with an initialiser faulted in the guest compiler
    (`PrsVarInit+0x4B4`). **FIXED** in the host compiler (`(p - 1)->m` loaded through `p - 1`);
    guest-session-smoke has a row for it, and tests/x86/exec/x_arrowparen.hc pins the codegen.
* omp's DAP slot (`dapAdapters`) is not used yet. A debug adapter over the trap debugger and
  GdbStub is the next step for a debugger UI; until then, debugging goes through `guest_*`.
