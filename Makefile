# Makefile for Cicl→RISC-V Compiler

CC = gcc
# glibc: strdup and other POSIX.1-2008 APIs need a feature macro under -std=c11 (fixes Linux CI).
CFLAGS = -std=c11 -Wall -Wextra -O2 -g -D_DEFAULT_SOURCE
RISCV_CC = riscv64-unknown-elf-gcc
RISCV_OBJDUMP = riscv64-unknown-elf-objdump
QEMU = qemu-riscv64

# Host compiler sources (see host/README.md, docs/LAYOUT.md)
HOST_DIR = host
# -I. so host/compiler.c can #include "bootstrap/holy_rt_names.h"
# -I$(HOST_DIR) for headers when sources are compiled from other dirs
CFLAGS += -I$(HOST_DIR) -I.
# compiler_helper.c provides StrPrintF for lexer/preprocessor
COMPILER_SOURCES = \
	$(HOST_DIR)/lexer.c \
	$(HOST_DIR)/parser.c \
	$(HOST_DIR)/compiler.c \
	$(HOST_DIR)/backend/riscv/be_riscv.c \
	$(HOST_DIR)/backend/x86/be_x86.c \
	$(HOST_DIR)/backend/arm64/be_arm64.c \
	$(HOST_DIR)/backend/arm32/be_arm32.c \
	$(HOST_DIR)/backend/m68k/be_m68k.c \
	$(HOST_DIR)/backend/emit.c \
	$(HOST_DIR)/asm_text.c \
	$(HOST_DIR)/rv32_lift.c \
	$(HOST_DIR)/hash_table.c \
	$(HOST_DIR)/compiler_helper.c \
	$(HOST_DIR)/holyc_fmt.c \
	$(HOST_DIR)/aot_link.c \
	$(HOST_DIR)/main_stub.c
COMPILER_HEADERS = \
	$(HOST_DIR)/holyc_compiler.h \
	$(HOST_DIR)/backend/target.h \
	$(HOST_DIR)/backend/target_backend.h \
	$(HOST_DIR)/backend/emit.h \
	$(HOST_DIR)/asm_text.h \
	$(HOST_DIR)/backend/riscv/regs.h \
	$(HOST_DIR)/backend/riscv/be_riscv.h \
	$(HOST_DIR)/holy_api.h \
	$(HOST_DIR)/holyc_fmt.h \
	$(HOST_DIR)/rv32_lift.h \
	$(HOST_DIR)/rv32_stubs.inc \
	$(HOST_DIR)/ic_names.inc \
	$(HOST_DIR)/hash_table.h \
	bootstrap/holy_lock_addr.h
COMPILER_BIN = holyc-riscv

# Test programs
TEST_SOURCES = $(wildcard tests/*.hc)

.PHONY: all clean test fmt fmt-check fmt-test asm-stress asm-prop asm-gnu-diff compiler-stress compiler-prop stress validator help cicl-riscv ci compliance compliance-exec exec-oracle lint-sh syntax-sh qemu-integration a3-flip-check repl-smoke dbg-smoke hwdbg-smoke gdb-uart-smoke trap-smoke trap-frame-smoke kernel-trapframe-smoke dbg-regs-smoke asm-repl-smoke asm-repl-ui-smoke kernel-doctext-smoke repl-blob repl-regression repl-holyc repl-holyc-smoke repl-holyc-regression hc-repl hc-repl-full hc-repl-smoke path-namespace-smoke term-probe-pty repl-uart-echo-pty repl-uart-xon-pty zmodem-smoke trzsz-smoke dump-changes-smoke baremetal baremetal-plat baremetal-smoke repl-payload bootloader bootloader-repl bootloader-smoke firmware bios firmware-smoke bios-smoke kernel-print-smoke kernel-puts-smoke kernel-boot-smoke kernel-calc-smoke kernel-sched-smoke kernel-timer-smoke kernel-preempt-smoke kernel-crit-smoke kernel-sleep-smoke kernel-uartirq-smoke kernel-monitor-smoke kernel-blk-smoke kernel-fs-smoke kernel-shell-smoke kernel-ctask-smoke kernel-heap-smoke kernel-spawn-smoke kernel-ctask-preempt-smoke kernel-ctask-sleep-smoke rv32-uart-smoke kernel-selfboot-smoke kernel-home-smoke kernel-redsea-smoke kernel-strprint-smoke kernel-dir-smoke kernel-fsshell-smoke kernel-load-smoke kernel-virtio-smoke kernel-virtiofs-smoke kernel-virtioirq-smoke kernel-virtio-pci-irq-smoke kernel-virtioasync-smoke kernel-virtiopersist-smoke kernel-virtioexec-smoke kernel-virtioshell-smoke kernel-virtio-net-smoke kernel-virtio-input-smoke kernel-fb-smoke kernel-gr-smoke kernel-vt-smoke kernel-vt-demo kernel-vt-repl kernel-vt-holyc mux-smoke kernel-cdc-smoke kernel-demo-netofdots-smoke kernel-demo-blot-smoke kernel-span-smoke newline-semi-smoke asm-catalog-check blob-imports-check port-intrinsic-check port-dispatch-check struct-refusals-check global-reload-check no-global-string-array-check portability-seam-check kernel-psalmody-smoke kernel-ode-smoke kernel-win-smoke kernel-win-zorder-smoke kernel-game-input-smoke kernel-game-mouse-smoke kernel-game-scanchar-smoke kernel-game-lines-smoke kernel-win-interactive kernel-win-serial-smoke kernel-win-run kernel-win-rebuild kernel-tos tos kernel-plat-smoke kernel-plat-sifive-u-smoke kernel-plat-hifive-unmatched-smoke kernel-plat-hifive-unmatched-controls kernel-plat-qb50-smoke kernel-plat-qb50-controls hello-unmatched hello-unmatched-smoke unmatched-takeover-smoke unmatched-takeover-preloaded unmatched-takeover-controls repl-unmatched-smoke repl-unmatched-cpr-smoke kernel-sifive-gem-smoke kernel-plat-spike-smoke kernel-plat-matrix fu740-siblings-check unwired-gates-check kernel-psp-smoke kernel-psp-qb50-smoke psp-reserve-check kernel-osal-smoke kernel-osal-qb50-smoke cfs-backend-wired-check kernel-cfs-qb50-smoke kernel-cfs-unmatched-smoke cfs-plat-agree kernel-sifive-e-full kernel-sifive-e-full-smoke kernel-smp-smoke kernel-exepubs-smoke kernel-repl-exepubs-smoke repl-cmp repl-cmp-smoke kernel-phase3-smoke kernel-thin-loader-smoke coverage templeos-riscv templeos-smoke menuconfig-rv kernels list-kernels

all: $(COMPILER_BIN) cicl-riscv

# Backward-compatible name for scripts that still invoke cicl-riscv
cicl-riscv: $(COMPILER_BIN)
	@ln -sf $(COMPILER_BIN) cicl-riscv

# Build the compiler
$(COMPILER_BIN): $(COMPILER_SOURCES) $(COMPILER_HEADERS)
	$(CC) $(CFLAGS) -DHOLYC_STANDALONE $(COMPILER_SOURCES) -o $(COMPILER_BIN)
	@echo "✓ Built HolyC→RISC-V compiler ($(COMPILER_BIN))"

compliance: $(COMPILER_BIN)
	@tests/scripts/run_holyc_compliance.sh --suite all

# Golden + idempotency for holyc-riscv --fmt (tests/fmt/).
fmt-test: $(COMPILER_BIN)
	@chmod +x tests/scripts/run_fmt_test.sh
	@tests/scripts/run_fmt_test.sh

# Rewrite HolyC under enforced roots (tests/scripts/holyc_fmt_paths.sh). Like gofmt.
fmt: $(COMPILER_BIN)
	@chmod +x tests/scripts/holyc_fmt_paths.sh tests/scripts/run_fmt.sh
	@tests/scripts/run_fmt.sh

# Fail if any enforced HolyC file differs from holyc-riscv --fmt (like gofmt -l).
probe-lint:
	@chmod +x tests/scripts/check_no_debug_probes.sh
	@tests/scripts/check_no_debug_probes.sh

fmt-check: $(COMPILER_BIN)
	@chmod +x tests/scripts/holyc_fmt_paths.sh tests/scripts/run_fmt.sh
	@tests/scripts/run_fmt.sh --check

# Host assembler semantics (TryAssembleRiscV encodings vs goldens; optional gas cross-check).
asm-stress: $(COMPILER_BIN)
	@chmod +x tests/scripts/run_asm_stress.sh
	@tests/scripts/run_asm_stress.sh

# Property-based assembler semantics (random RV64I vs Python oracle; tests/asm/).
asm-prop: $(COMPILER_BIN)
	@chmod +x tests/scripts/run_asm_prop.sh
	@tests/scripts/run_asm_prop.sh

# Optional P0 verification: RvI / OP-IMM I-type model ≡ riscv_oracle (NOT in make ci).
.PHONY: verify-p0
verify-p0:
	@mkdir -p build/verify/p0_rv_i
	@python3 verify/p0_rv_i/run_p0.py --build-dir build/verify/p0_rv_i
	@python3 verify/p0_rv_i/run_p0.py --build-dir build/verify/p0_rv_i --seed-bug
	@echo "✓ verify-p0 (OK-PATH + SEED-BUG demo)"

# Differential assembler tests: holyc-riscv --asm-dump vs GNU gas (immediates/pseudos).
asm-gnu-diff: $(COMPILER_BIN)
	@chmod +x tests/scripts/run_asm_gnu_diff.sh
	@tests/scripts/run_asm_gnu_diff.sh

# RV64 codegen byte-identity gate for the portable-backend refactor (docs/MULTIARCH.md
# milestones M1-M5): recompiles the pure-codegen exec-oracle corpus across the opt-env
# matrix and diffs sha256 vs tests/asm/codegen_rv64_golden.txt. `make codegen-bytediff-record`
# rewrites the golden (only when an rv64 change is intended).
codegen-bytediff: $(COMPILER_BIN)
	@chmod +x tests/scripts/run_codegen_bytediff.sh
	@tests/scripts/run_codegen_bytediff.sh check

codegen-bytediff-record: $(COMPILER_BIN)
	@chmod +x tests/scripts/run_codegen_bytediff.sh
	@tests/scripts/run_codegen_bytediff.sh record

.PHONY: xchg-atomic-check codegen-bytediff codegen-bytediff-record ic-names ic-names-check x86-exec-oracle cross-exec-oracle arch-neutral-check asm-placement-check arm-harness-check encoder-check raw-bytes-check isa-table-check m68k-ea-check m68k-ea-guest asm-repl-tether-smoke arm64-kernel-smoke x86-kernel-smoke m68k-kernel-smoke m68k-guest-boot x86-repl arm64-repl m68k-repl k6-parity arch-imports-check backend-controls repl-arch-gap fixture-literals-check

# Host HolyC→RISC-V codegen semantics (curated exec oracles + negatives + soft patterns).
# Host unit test for the M-mode misaligned load/store emulator (bootstrap/holy_misaligned.h).
# QEMU never traps a plain misaligned access, so the decoder is proven here and the hook on the board.
misaligned-emu-test:
	@mkdir -p build && $(CC) -Wall -Wextra -Werror -o build/misaligned_emu_test tests/host/misaligned_emu_test.c && build/misaligned_emu_test

# Host unit test for the portable branch-relaxation engine (host/backend/relax.c) — the
# monotone-growth fixed point that variable-length backends (x86, Thumb, AArch64 long branches)
# will use. Arch-neutral, so it proves out on the host with plain cc, no ISA toolchain.
relax-test:
	@mkdir -p build && $(CC) $(CFLAGS) -Wall -Wextra -Werror -o build/relax_test tests/host/relax_test.c host/backend/relax.c && build/relax_test

.PHONY: misaligned-emu-test relax-test

# --- x86 encoder (M7) ----------------------------------------------------------------
# The x86 table is GENERATED from Compiler/OpCodes.DD -- TempleOS' own opcode table, which
# is the normative encoder spec already in this tree. See docs/MULTIARCH.md section 3.
#
# Standalone, exactly like relax-test above: the x86 ENCODER (x86_enc.c/x86_asm.c) is not in
# COMPILER_SOURCES. be_x86.c is -- it is the TargetBackend -- but it does not use the encoder
# yet, so the encoder stays out of the compiler link until the first IC is lowered.
# Wiring it behind the TargetBackend vtable needs M4c-core. NOT in `make ci`: the oracle
# needs clang + objdump, and the CI honesty rule keeps non-RV64 jobs optional until that
# ISA's P0 is green.
# host/ic_names.inc is GENERATED from the `#define IC_*` list in host/holyc_compiler.h and
# committed. `ic-names` regenerates it; `ic-names-check` fails if the committed copy differs
# from a fresh generation, which is what stops a hand edit and what catches a new IC that
# has no name. Backend refusals print through it, and a refusal naming the wrong IC is worse
# than one naming none: it sends the reader to the wrong lowering.
# HolyC exec oracle: a CROSS-ISA DIFFERENTIAL over EVERY arm at once. The same source is
# compiled --target rv64 and then once per arm (x86-64, arm64, arm32), run under each arm's
# emulator with its own bare-metal harness, and every "ORACLE <hex>" line must match rv64's.
# rv64 is the trusted side (codegen-bytediff + exec-oracle), so no expected value is written
# down by hand -- the only way to pass is to agree with a backend that is already gated.
# Scoped to the BACKEND: a defect in the shared parser/IC/optimizer produces the same wrong
# answer on every arm and agrees (that is how HolyC limit #33 got through).
#
# Running the arms TOGETHER is the point: a lowering written against one ISA can be that
# ISA's shape, and the arms' register files disagree on purpose (ACC vs RET0, 8- vs 16-byte
# eval slots, an I64 that needs a register pair). ARMS=arm64 picks one; CASE=call picks one
# case. Refusals are reported, not failed -- tests/exec_oracle_floor.tsv is the ratchet that
# makes a lowering which STOPS working a failure.
# NAME: `cross-exec-oracle`, not `exec-oracle`. There is already an `exec-oracle` in this
# file -- the rv64 behavioural oracle (tests/scripts/run_exec_oracles.sh, plural) -- and the
# first version of this target reused that name. make took the LAST recipe, printed
# `warning: overriding commands for target` into a log nobody reads, and ran the rv64 oracle
# instead of this one; the new gate reported nothing and looked like it had passed.
# `unwired-gates-check` does not catch a duplicate target name, so the collision was only
# visible in the warning.
cross-exec-oracle:
	@chmod +x tests/scripts/run_exec_oracle.sh
	# The harness selftest FIRST, and the order is the argument: on the arms that still refuse
	# every IC, this gate's own output is "0/14 agree, 14 refused", which is equally consistent
	# with a harness that cannot print. Proving the harness carries a known blob end to end
	# before the cases run makes every later refusal attributable to the compiler.
	@$(MAKE) arm-harness-check
	# And the encoders before the lowerings, for the same reason one step further down: a
	# wrong opcode bit and a wrong lowering are indistinguishable in a blob that prints
	# nothing.
	@$(MAKE) encoder-check
	# And the per-ISA bodies (`ISA <t>;` text, any leftover `BYTES;`): the host assembles them,
	# and that ISA's own assembler must give the same bytes for the same text.
	@$(MAKE) raw-bytes-check
	# And each arm's instruction TABLE (tests/isa/<isa>.tsv): every row against GNU as, the
	# encoder catalog covered by it verbatim, docs both ways, the rendered ArchAsmDoc.HC fresh.
	@$(MAKE) isa-table-check
	# And m68k's effective-address families over EVERY size and mode, not the table's rows: the host
	# against GNU as, then the guest assembler on the 68040 against the host.
	@$(MAKE) m68k-ea-check
	@$(MAKE) m68k-ea-guest
	# And the tethered asm REPL on each arm (T3): the host assembles a line with the T2 encoder,
	# a stub in that arm's exec harness runs it, and every step's changed registers are exact.
	@$(MAKE) asm-repl-tether-smoke
	# And the per-arm kernels themselves (K2..K4): Kernel_<arm>.PRJ boots in that arm's harness,
	# HolyC prints through its own UART driver, and a console-moved control goes red for the banner.
	@$(MAKE) arm64-kernel-smoke
	@$(MAKE) x86-kernel-smoke
	@$(MAKE) m68k-kernel-smoke
	# And the m68k kernel compiled BY THE GUEST (~5 min): Kernel_m68k's BIN, written on the
	# guest's RedSea disk, boots in a fresh QEMU to the host twin's KernelEntry line; a red
	# control with the divide helper unbound must stop before it.
	@$(MAKE) m68k-guest-boot
	# And what each arm's REPL image still IMPORTS, name by name (tests/arch_imports/): the
	# measured per-ISA gap, which must only shrink unless a name is added with its reason.
	@$(MAKE) arch-imports-check
	# AND THE FIXTURES' OWN OPERANDS BEFORE THE LOWERINGS, which is the same argument a third
	# time. A decimal F64 literal that the lexer rounds wrong (limit #35) makes a case assert
	# something other than what it reads as, and because the defect is in the SHARED frontend
	# every arm gets the same wrong constant and AGREES -- so the oracle reports a pass. This
	# caught x_f64_mod.hc returning 0x3E7FF with all five arms in agreement: `0.75` and
	# `0.375` each lexed +1 ULP high.
	@$(MAKE) fixture-literals-check
	# Atomicity, which no value row can see: on one hart a plain load-then-store passes them all.
	@$(MAKE) xchg-atomic-check
	@$(MAKE) exec-oracle-corpus

# The last two steps of cross-exec-oracle: the corpus on every arm, then K6 on the answers it records.
# One target because K6 reads those answers. Everything above it in cross-exec-oracle stands alone, so
# `make ci-parallel` runs those gates side by side.
.PHONY: exec-oracle-corpus
exec-oracle-corpus:
	@chmod +x tests/scripts/run_exec_oracle.sh
	@tests/scripts/run_exec_oracle.sh $(CASE)
	# K6: the GUEST compiler on each stack arm, held to the answers the run above just recorded
	# (build/execoracle/.answer.<arm>). Unfiltered corpus runs only: a CASE= run records a subset,
	# and an EXEC_CASES= probe directory is not the corpus K6 compiles.
	@if [ -z "$(CASE)" ] && [ -z "$$EXEC_CASES" ]; then $(MAKE) k6-parity; fi

# K6 of docs/SELF_HOST_PER_ISA.md: each stack arm's prompt image compiles every exec-oracle case
# and must answer what the host `--target <arm>` answered (tests/scripts/run_k6_parity.sh).
# Needs build/execoracle/.answer.<arm> from a cross-exec-oracle run; ARMS= narrows it.
k6-parity: holyc-riscv
	@chmod +x tests/scripts/run_k6_parity.sh
	@tests/scripts/run_k6_parity.sh $(CASE)

# Alias kept because docs/MULTIARCH.md sections 3i-3l and this tree's negative-control notes
# refer to it by name. It runs the x86 arm alone, which is also the fast form for an x86
# control: one arm, no arm64/arm32 boots.
x86-exec-oracle:
	@chmod +x tests/scripts/run_exec_oracle.sh
	@ARMS=x86-64 tests/scripts/run_exec_oracle.sh $(CASE)

# The arm64/arm32/m68k harnesses carry a HAND-ASSEMBLED blob of known value end to end, through the
# same link-and-run recipe cross-exec-oracle uses for a compiled blob. Those arms refuse every
# IC today, so without this their link map, UART writes and hex printer are never executed by
# any gate -- and the first lowering to land would have two suspect halves at once.
# IC_XCHG_I64 is atomic on every arm, checked on the disassembly once per call site, with a
# plain-HolyC control the predicate must answer ZERO for (tests/scripts/check_xchg_atomic.sh).
xchg-atomic-check: holyc-riscv
	@chmod +x tests/scripts/check_xchg_atomic.sh
	@tests/scripts/check_xchg_atomic.sh

arm-harness-check:
	@chmod +x tests/scripts/run_exec_oracle.sh
	@HARNESS_SELFTEST=1 ARMS="arm64 arm32 m68k" tests/scripts/run_exec_oracle.sh

# Every arm's ENCODERS, byte for byte against that ISA's own assembler (GNU as). Three encoder
# sets were written at once from memory of the architecture manuals; this is what makes that
# acceptable rather than reckless, and it earned its place immediately -- it caught a wrong
# MOVZ shift field on arm64, an address-register class leaking into an m68k encoding field, and
# a two-word displacement form where the assembler uses one. Without it each of those would
# have surfaced as "the arm does not boot".
encoder-check:
	@chmod +x tests/scripts/check_encoder_catalog.sh
	@tests/scripts/check_encoder_catalog.sh

# The tethered asm REPL (docs/SELF_HOST_PER_ISA.md section 9, T3) on arm64, arm32, m68k and
# x86-64, plus each arm's drop-one-register control. ARMS="arm64" narrows it. Interactive:
# python3 tools/asm_tether.py <arm>. Needs the four cross toolchains and QEMUs (no skips).
asm-repl-tether-smoke: holyc-riscv
	@/bin/bash tests/scripts/run_asm_tether_smoke.sh

# K2 of the per-arm self-hosted REPL ladder (docs/SELF_HOST_PER_ISA.md 5.3): Kernel/Kernel_arm64.PRJ
# (neutral core + PL011 + generic timer + KBootRV) boots on qemu-system-aarch64 -M virt and
# tests/arm64/kernel_boot.hc checks console, timer, heap, StrPrint and hashes from HolyC. Control:
# tests/arm64/kernel_boot_control.hc moves the console off DR and must go red for the banner alone.
arm64-kernel-smoke: holyc-riscv
	@/bin/bash tests/scripts/run_kernel_smoke.sh --arch arm64

# The same smoke for x86-64 (K1+K2 so far): Kernel_x86_64.PRJ boots on -M q35, HolyC prints through
# its own COM1 driver (Drv/Uart16550Pio.HC), the TSC is calibrated against the PIT, and the control
# (tests/x86/kernel/kernel_boot_control.hc, THR moved to the scratch register) goes red for the banner.
x86-kernel-smoke: holyc-riscv
	@/bin/bash tests/scripts/run_kernel_smoke.sh --arch x86-64

# The same smoke for m68k (K1-K3 so far, TOP_RUNG=3): Kernel_m68k.PRJ boots on -M virt -cpu m68040,
# HolyC prints through its own Goldfish TTY driver, GetTSC reads the Goldfish RTC, and the control
# (tests/m68k/kernel/kernel_boot_control.hc, PUT_CHAR moved to BYTES_READY) goes red for the banner.
# K3: the image's own vector table at VBR (Kernel/Arch/m68k/ArchTrap.HC) recovers an illegal
# instruction and an access fault, and the context switches (ArchTask.HC) run tasks.
m68k-kernel-smoke: holyc-riscv
	@/bin/bash tests/scripts/run_kernel_smoke.sh --arch m68k

# The m68k guest compiles Kernel_m68k (errs=0) and a fresh QEMU boots the BIN it wrote, linked on the
# host at the harness's address (tools/m68k_link_bin.py); its KernelEntry lines must equal the
# host-built twin's, and the BIN with M68BsDivMod unbound must trap. About 5 minutes.
m68k-guest-boot: holyc-riscv
	@/bin/bash tests/scripts/m68k_guest_boot.sh

# The HolyC prompt on x86-64 / arm64 / m68k (K5): the guest compiler behind a UART line loop
# (Compiler/StkRepl.HC), booted on this terminal. Ctrl-A x quits QEMU. Gated by the repl, T4 and
# keep checks in x86-kernel-smoke / arm64-kernel-smoke / m68k-kernel-smoke. The native asm stepper
# is at the same prompt: AsmStkBoot; AsmStkStep("<line>"); (docs/SELF_HOST_PER_ISA.md section 9).
x86-repl: holyc-riscv
	@/bin/bash tests/scripts/run_kernel_smoke.sh --arch x86-64 --repl

arm64-repl: holyc-riscv
	@/bin/bash tests/scripts/run_kernel_smoke.sh --arch arm64 --repl

m68k-repl: holyc-riscv
	@/bin/bash tests/scripts/run_kernel_smoke.sh --arch m68k --repl

# One instruction table per arm (docs/SELF_HOST_PER_ISA.md section 9, T1): tests/isa/<isa>.tsv.
# Every enc row assembles to its bytes under that ISA's GNU as; every --encoder-catalog row is
# in the table verbatim; every mnemonic used is documented and every doc is assembled; and
# Kernel/Arch/<isa>/ArchAsmDoc.HC (generated by tools/isa_render.py, tracked) matches a fresh
# render, compiles for its target and passes check_asm_catalog.py. Then the self-test: a flipped
# bit, a deleted doc row, a deleted catalog row, a | in a summary and a stale render each go red.
isa-table-check: holyc-riscv
	@python3 -I tests/scripts/check_isa_tables.py
	@python3 -I tests/scripts/check_isa_tables.py --self-test

# 40,000 generated m68k forms (mnemonic x size x source mode x destination mode): the host's
# assembler gives m68k-elf-as's bytes or refuses, and refuses what GNU takes only for a declared
# reason. Seconds. m68k-ea-guest: the guest's assembler, on the emulated 68040, gives the host's
# answer for each of them (about a minute).
m68k-ea-check: holyc-riscv
	@python3 -I tests/scripts/check_m68k_ea.py
	@python3 -I tests/scripts/check_m68k_ea.py --self-test

m68k-ea-guest: holyc-riscv
	@/bin/bash tests/scripts/run_m68k_ea_guest.sh

# Every asm{} ISA block under Kernel/Arch/<isa>/ (host bytes vs that ISA's GNU as), any BYTES;
# DU8 line likewise, the refusal rows, then the self-test. Needs the four cross assemblers.
raw-bytes-check:
	@python3 -I tests/scripts/check_raw_bytes.py
	@python3 -I tests/scripts/check_raw_bytes.py --self-test

# What each non-rv64 arm's REPL image still imports, pinned NAME BY NAME in tests/arch_imports/:
# a per-ISA body is done when its name leaves the list. Compiles from a temporary overlay root
# (nothing written into the worktree). Slow -- it builds four whole images -- so not in `ci`.
arch-imports-check:
	@python3 -I tests/scripts/check_arch_imports.py

# Every decimal F64 literal in a gated exec fixture must be one the lexer reproduces exactly.
# See the script's header: an operand that is off by an ULP is invisible to the oracle, because
# the frontend is shared and every arm agrees on the same wrong value.
fixture-literals-check:
	@chmod +x tests/scripts/check_fixture_literals.sh
	@tests/scripts/check_fixture_literals.sh

# X0 of docs/MULTIARCH.md 3v: every x86 construct the compiler DROPS, pinned by name in
# tests/asm_skips.tsv. The report has existed since the registry landed (HOLYC_ASM_SKIPS=1);
# what did not exist was anything that FAILS -- the one consumer greps its output for "skip",
# a word the output has not contained since the note was reworded twelve hours before that
# predicate was written. A dropped construct is code that is NOT in the image.
.PHONY: asm-skip-manifest asm-skip-controls
asm-skip-manifest: $(COMPILER_BIN)
	@chmod +x tests/scripts/check_asm_skips.sh
	@tests/scripts/check_asm_skips.sh

# The negative controls, run by hand: each BREAKS something on purpose and the gate must fail.
# Not in an aggregate target, because a control that fails on purpose inside a suite reports as
# the suite's own failure. See tests/scripts/check_asm_skips_controls.sh.
asm-skip-controls: $(COMPILER_BIN)
	@chmod +x tests/scripts/check_asm_skips_controls.sh
	@tests/scripts/check_asm_skips_controls.sh

# NEGATIVE CONTROLS FOR THE TWO PAIR ARMS' INTEGER LOWERINGS. Hand-run, like every other
# *-controls target: it breaks the backends on purpose, so running it inside an aggregate
# would report its own failures as the suite's. It restores the tree and rebuilds on exit.
# Slow -- each control is a build plus a QEMU boot. Control 0 must PASS; see the script.
backend-controls:
	@chmod +x tests/scripts/run_backend_controls.sh
	@tests/scripts/run_backend_controls.sh

repl-arch-gap:
	@chmod +x tests/scripts/run_repl_arch_gap.sh
	@tests/scripts/run_repl_arch_gap.sh

# Neutral code must not branch on WHICH ISA it is compiling for: per-target behaviour is a
# holyc_target FIELD or a TargetBackend hook, never a test of the target's identity. One such
# test had already grown in the O1 promotion pass. See tests/scripts/check_arch_neutral.sh.
arch-neutral-check:
	@chmod +x tests/scripts/check_arch_neutral.sh
	@tests/scripts/check_arch_neutral.sh

# asm{} is per-ISA by definition, so in Kernel/ it belongs under Kernel/Arch/<isa>/ (the ASP that
# `#include "Arch/Target/..."` selects by --target). Every other file that still has a block is a
# row in tests/asm_placement_allow.tsv; a ratchet both ways. See tests/scripts/check_asm_placement.sh.
asm-placement-check:
	@chmod +x tests/scripts/check_asm_placement.sh
	@tests/scripts/check_asm_placement.sh

ic-names:
	@python3 tools/ic/gen_ic_names.py host/holyc_compiler.h host/ic_names.inc

ic-names-check:
	@python3 tools/ic/gen_ic_names.py host/holyc_compiler.h build/ic_names.inc.new >/dev/null
	@diff -u host/ic_names.inc build/ic_names.inc.new \
	  && echo "ic-names-check: OK — host/ic_names.inc matches host/holyc_compiler.h" \
	  || { echo "ic-names-check: FAIL — host/ic_names.inc is stale or hand-edited; run 'make ic-names'" >&2; exit 1; }

x86-tab:
	@python3 tools/x86/gen_x86_tab.py Compiler/OpCodes.DD host/backend/x86/x86_tab.inc

# Byte oracle + the regen diff. Both legs; see the script header for why the oracle compares
# DECODED TEXT rather than raw bytes.
x86-asm-stress:
	@chmod +x tests/scripts/run_x86_asm_stress.sh
	@tests/scripts/run_x86_asm_stress.sh

# P0 (docs/MULTIARCH.md section 4): boot far enough to put a marker on the console. The
# 64-BIT PAYLOAD IS EMITTED BY OUR ENCODER (tests/x86/p0_emit.c); x86_64-elf-gcc assembles
# only the multiboot + long-mode shim, because mode=32 has no oracle coverage (section 3e).
# Machine frozen at q35 per section 7. Needs x86_64-elf-gcc and qemu-system-x86_64.
x86-p0-smoke:
	@chmod +x tests/scripts/run_x86_p0_smoke.sh
	@tests/scripts/run_x86_p0_smoke.sh

.PHONY: x86-tab x86-asm-stress x86-p0-smoke

compiler-stress: $(COMPILER_BIN)
	@chmod +x tests/scripts/run_compiler_stress.sh
	@tests/scripts/run_compiler_stress.sh

# Property-based compiler semantics: random HolyC vs opt-tier equivalence (QEMU).
compiler-prop: $(COMPILER_BIN)
	@chmod +x tests/scripts/run_compiler_prop.sh
	@tests/scripts/run_compiler_prop.sh

# Assembler + compiler stress suites (see tests/asm/, tests/compiler/).
stress: $(COMPILER_BIN)
	@$(MAKE) asm-stress
	@$(MAKE) asm-prop
	@$(MAKE) asm-gnu-diff
	@$(MAKE) compiler-stress
	@$(MAKE) compiler-prop

# Same stages as GitHub Actions: compile compliance, then QEMU (exec oracles + TempleOS smoke).
ci: $(COMPILER_BIN)
	# First, because it is seconds and it answers "is every other gate in this file
	# actually reachable". Three gates added in one session were defined, .PHONY and
	# described in `make help` while being invoked by nothing.
	@$(MAKE) unwired-gates-check
	@$(MAKE) ci-parallel-check
	@$(MAKE) psp-reserve-check
	@$(MAKE) cfs-backend-wired-check
	@$(MAKE) probe-lint
	@$(MAKE) newline-semi-smoke
	@$(MAKE) asm-catalog-check
	@$(MAKE) asm-skip-manifest
	@$(MAKE) blob-imports-check
	@$(MAKE) dropped-labels-check
	@$(MAKE) port-intrinsic-check
	@$(MAKE) port-dispatch-check
	@$(MAKE) struct-refusals-check
	@$(MAKE) global-reload-check
	@$(MAKE) no-global-string-array-check
	@$(MAKE) cfs-xlat-smoke
	@$(MAKE) osal-xlat-smoke
	@$(MAKE) osal-printf-smoke
	@$(MAKE) portability-seam-check
	# What each arm still lacks to compile the REPL IMAGE, not the 23-case corpus. A ratchet:
	# it fails when an arm's missing-IC count grows. Host compiler only, so it belongs here.
	@$(MAKE) repl-arch-gap
	# Neutral code must not branch on WHICH ISA it compiles for. Pure grep, no toolchain, so
	# it belongs in the aggregate: host/backend/target.h SAYS this gate fails the build, and a
	# gate that runs nowhere is a claim, not a check (the lesson unwired-gates-check above
	# exists for). It caught nothing new when added -- the one instance was already fixed.
	@$(MAKE) arch-neutral-check
	# Assembly lives in the ASP (Kernel/Arch/<isa>/) or on a ratcheted allowlist. Pure grep.
	@$(MAKE) asm-placement-check
	# The N-way differential: ONE HolyC source, every registered arm, ORACLE lines must match
	# rv64 hex for hex. It also runs arm-harness-check (see that recipe).
	#
	# PLACED HERE, BEFORE `compliance`, ON PURPOSE. It was first added at the end of this
	# recipe, next to qemu-integration -- where it could not run: every line here aborts on
	# failure and `compliance`/`fmt-check` are red in-tree for reasons that predate this work,
	# so anything after them is wired in name only. `unwired-gates-check` is satisfied by the
	# mention alone and would not have noticed. THE SAME IS TRUE TODAY OF `codegen-bytediff`
	# AND `relax-test` further down -- including the one whose own comment says a gate that
	# guards a refactor has to run before the refactor. Moving those is a separate change;
	# this comment is here so the next reader does not conclude from `make ci`'s line order
	# that they ran.
	#
	# IN `ci` AND NOT IN `qemu-integration`, DELIBERATELY, AND THAT IS A GAP, NOT A SKIP.
	# qemu-integration is what .github/workflows/ci.yml runs, and that job installs exactly
	# one cross toolchain (gcc-riscv64-unknown-elf) and one emulator (qemu-system-riscv64).
	# This gate needs five of each and FAILS when one is missing -- it does not skip, by
	# design. Putting it in the Actions job today would turn every push red on a missing
	# package rather than on a codegen regression. Closing it is a workflow change, listed
	# with its package names and prefix variables in docs/CI.md; until then this gate's
	# guarantee is "green on a developer machine that has the toolchains", which is what
	# tests/exec_oracle_floor.tsv ratchets.
	@$(MAKE) cross-exec-oracle
	@$(MAKE) compliance
	@$(MAKE) fmt-test
	@$(MAKE) fmt-check
	@$(MAKE) asm-stress
	@$(MAKE) asm-prop
	# RV64 byte-identity, 981 outputs across the opt matrix in ~10s. The gate the whole
	# portable-backend refactor leans on, and it was in NO aggregate target: its golden had
	# been recorded from the PRE-fix compiler and committed in the same commit as the codegen
	# fix that moved those bytes (limit #29), so it sat red in-tree from 2026-10-09 with
	# nobody told. A gate that guards a refactor has to run before the refactor, not after.
	@$(MAKE) ic-names-check
	@$(MAKE) codegen-bytediff
	# M3's branch-relaxation unit test. docs/MULTIARCH.md called M3 "unit-tested via
	# `make relax-test`" while nothing ran it; x86's branches now consume that engine.
	@$(MAKE) relax-test
	@$(MAKE) qemu-integration

compliance-exec: $(COMPILER_BIN)
	@tests/scripts/run_holyc_compliance.sh --suite all --exec

exec-oracle: $(COMPILER_BIN)
	@chmod +x tests/scripts/run_exec_oracles.sh
	@tests/scripts/run_exec_oracles.sh

# TempleOS/RISC-V OS tree (separate from compiler sources; see templeos-riscv/README.md)
templeos-riscv: $(COMPILER_BIN)
	@$(MAKE) -C templeos-riscv image

# Platform Kconfig — Linux mconf + lxdialog (scripts/kconfig). See templeos-riscv/KCONFIG.md
.PHONY: menuconfig menuconfig-rv
menuconfig menuconfig-rv:
	@$(MAKE) -C templeos-riscv menuconfig

templeos-smoke: $(COMPILER_BIN)
	@# PR2 scaffolding (docs/SELF_HOST.md A4): default CI still builds C tos-rv.elf.
	@# Future: skip templeos-riscv/kernel/*.c when HOLYC_PLAT_ONLY=1 or after HolyC
	@# plat/phase3 ORACLE replaces this smoke — do not remove while qemu-integration needs it.
	@chmod +x tests/scripts/run_templeos_smoke.sh
	@tests/scripts/run_templeos_smoke.sh

# How much of the TempleOS tree compiles (project builds with all errors, then per file)
coverage: $(COMPILER_BIN)
	@chmod +x tests/scripts/coverage_templeos.sh
	@tests/scripts/coverage_templeos.sh

# Firmware / BIOS image: flash head @ 0x20000000 copies REPL (or plat) payload to RAM;
# also emits templeos-bios.elf for qemu -bios (RAM-loaded payload).
# See bootstrap/Makefile.firmware and templeos-riscv/PLATFORM.md § Firmware.
# When templeos-riscv/.config selects OUTPUT_FORMAT_FIRMWARE, pass FLASH_BASE/RAM_BASE.
firmware bios:
	@kcfg="$(CURDIR)/templeos-riscv/include/generated/kconfig.mk"; \
	extra=; \
	if [ -f "$$kcfg" ]; then . "$$kcfg"; \
	  ram="$${RAM_BASE:-$${ENTRY_POINT:-0x80000000}}"; \
	  extra="FLASH_BASE=$${FLASH_BASE:-0x20000000} RAM_BASE=$$ram PFLASH_SIZE=$${PFLASH_SIZE:-0x02000000}"; \
	fi; \
	$(MAKE) -C bootstrap -f Makefile.firmware firmware $$extra

firmware-smoke:
	@chmod +x tests/scripts/run_firmware_smoke.sh
	@tests/scripts/run_firmware_smoke.sh

bios-smoke:
	@chmod +x tests/scripts/run_bios_smoke.sh
	@tests/scripts/run_bios_smoke.sh

# RAM-linked bare-metal install dir (FPGA OpenOCD / qemu -bios none -kernel). See docs/BAREMETAL.md.
# Legacy C guest (worry_dream) removed — product HolyC payload is `make repl-payload`.
# `make baremetal` without PAYLOAD builds plat; for REPL use `make repl-payload`.
baremetal:
	$(MAKE) -C bootstrap -f Makefile.baremetal baremetal PAYLOAD=plat

baremetal-plat:
	$(MAKE) -C bootstrap -f Makefile.baremetal baremetal PAYLOAD=plat

baremetal-smoke:
	@chmod +x tests/scripts/run_baremetal_smoke.sh
	@tests/scripts/run_baremetal_smoke.sh

# Split bootloader (HolyC AOT) + HolyC REPL blob. See docs/BAREMETAL.md § Split.
# Overrides: BOOT_MODE=jump|copy BOOTLOADER_BASE=… ENTRY_POINT=… (or Kconfig BOOT_SPLIT).
# Guest images: holyc-riscv only — no riscv64-*-gcc/ld/objcopy for boot.bin / payload blob.
bootloader:
	$(MAKE) -C bootstrap -f Makefile.bootloader bootloader

# HolyC REPL flat blob as split-boot payload (build/hc_repl.blob.bin).
repl-payload:
	@$(MAKE) -C . holyc-riscv
	$(MAKE) -C bootstrap/hc_repl blob
	@mkdir -p build/baremetal
	@cp -f build/hc_repl.blob.bin build/baremetal/repl.bin
	@echo "✓ repl-payload (HolyC): build/baremetal/repl.bin ← hc_repl.blob.bin"

bootloader-repl: repl-payload bootloader
	@echo "✓ bootloader-repl: build/bootloader/boot.bin + build/hc_repl.blob.bin (HolyC)"

bootloader-smoke:
	@chmod +x tests/scripts/run_bootloader_smoke.sh
	@tests/scripts/run_bootloader_smoke.sh

# Legacy C guest (worry_dream) deleted — use repl-holyc-smoke / trap-smoke / dbg on HolyC path.
repl-smoke:
	@echo "error: repl-smoke retired (worry_dream deleted); use: make repl-holyc-smoke" >&2
	@exit 2

dbg-smoke:
	@echo "error: dbg-smoke retired with worry_dream C guest; use HolyC REPL / docs/DEBUGGER.md" >&2
	@exit 2

hwdbg-smoke:
	@echo "error: hwdbg-smoke retired with worry_dream C guest; use HolyC REPL / docs/DEBUGGER.md" >&2
	@exit 2

# Guest GDB RSP over UART (GdbStub) — raw UART until mux ch2; not qemu -gdb.
gdb-uart-smoke:
	@chmod +x tests/scripts/run_gdb_uart_smoke.sh
	@tests/scripts/run_gdb_uart_smoke.sh

# DolDoc-to-text renderer: entry stream straight to ANSI, WinMgr left with only the tiling.
kernel-doctext-smoke:
	@chmod +x tests/scripts/run_kernel_doctext_smoke.sh
	@tests/scripts/run_kernel_doctext_smoke.sh

# asm REPL loop: history, Tab completion, register + memory panes (Kernel/RVAsmReplUi.HC).
asm-repl-ui-smoke:
	@chmod +x tests/scripts/run_asm_repl_ui_smoke.sh
	@tests/scripts/run_asm_repl_ui_smoke.sh

# asm REPL: AsmStep runs one line with the debugger's register file and prints what changed.
asm-repl-smoke:
	@chmod +x tests/scripts/run_asm_repl_smoke.sh
	@tests/scripts/run_asm_repl_smoke.sh

# tools/guest/hc.py (the `templeos` skill / templeos-guest agent driver) against build/repl-cmp.elf:
# answer, define+call, fault -> debugger -> prompt, sym == guest FnAddr, and a dead session refused.
# The MCP server (.mcp.json) and HolyC LSP (.lsp.json, plugin .lsp.json) answer as their configs launch them.
agent-integration-check:
	@python3 -I tests/scripts/check_agent_integration.py
	@python3 -I tests/scripts/check_agent_integration.py --self-test

.PHONY: agent-integration-check

guest-session-smoke:
	@chmod +x tests/scripts/run_guest_session_smoke.sh
	@tests/scripts/run_guest_session_smoke.sh

.PHONY: guest-session-smoke

# Debugger register labels: _X0.._X31 / _A0 / _PC as assignable globals on the fault freeze.
dbg-regs-smoke:
	@chmod +x tests/scripts/run_dbg_regs_smoke.sh
	@tests/scripts/run_dbg_regs_smoke.sh

# Same freeze, kernel image: the C trap vector (holy_rt.h) publishes both views too.
kernel-trapframe-smoke:
	@chmod +x tests/scripts/run_kernel_trapframe_smoke.sh
	@tests/scripts/run_kernel_trapframe_smoke.sh

# The fault freeze must carry every GPR (s1-s11/gp/tp have no legacy slot): plant, fault, read back.
trap-frame-smoke:
	@chmod +x tests/scripts/run_trap_frame_smoke.sh
	@tests/scripts/run_trap_frame_smoke.sh

trap-smoke:
	@chmod +x tests/scripts/run_trap_smoke.sh
	@tests/scripts/run_trap_smoke.sh

# Rebuild REPL boot runtime snapshot (concat seeds → boot_blob_embed.h + AOT validate).
# After editing bootstrap/seed/*.hc, run this (boot_blob_embed.h via Makefile.repl).
repl-blob: $(COMPILER_BIN)
	@$(MAKE) -C bootstrap -f Makefile.repl boot_blob_embed.h HOLYC_HOST=../holyc-riscv
	@echo "✓ repl boot blob ready (bootstrap/boot_blob_embed.h)"

# Product HolyC REPL: use the full guest Compiler_RV image.  The former thin
# JIT image is no longer a product target.
hc-repl: hc-repl-full
	@cp -f build/repl-cmp.elf build/hc_repl.elf
	@cp -f build/repl-cmp.elf build/repl-holyc.elf
	@echo "✓ hc_repl now aliases full guest Compiler_RV (thin JIT retired)"

hc-repl-full: repl-cmp

# Same image as hc-repl; name mirrors legacy bootstrap/repl.elf for the HolyC-only path.
repl-holyc: hc-repl

repl-holyc-smoke: hc-repl-smoke

hc-repl-smoke: repl-cmp-smoke

# SiFive test finisher only (Quit/Exit/Fail @ MEM_TEST on -M virt).
hc-repl-quit-smoke:
	@chmod +x tests/scripts/run_hc_repl_quit_smoke.sh
	@tests/scripts/run_hc_repl_quit_smoke.sh

.PHONY: hc-repl-quit-smoke

# G28: host A:/ + ::/ include + __DIR__ → / (tos-stripped)
path-namespace-smoke: $(COMPILER_BIN)
	@chmod +x tests/scripts/run_path_namespace_smoke.sh
	@tests/scripts/run_path_namespace_smoke.sh

.PHONY: path-namespace-smoke

# HolyC honesty subset (expand toward full repl-regression; see SELF_HOST.md flip criteria).
repl-holyc-regression:
	@$(MAKE) hc-repl-smoke

# G7 readiness: HolyC smoke+regression+repl-cmp → READY/NOT READY (A3 flip applied).
# See docs/A3_FLIP_DRAFT.md / docs/SELF_HOST.md.
a3-flip-check:
	@chmod +x tests/scripts/run_a3_flip_check.sh
	@tests/scripts/run_a3_flip_check.sh

# Legacy C guest honesty gate retired with worry_dream. Primary: repl-holyc-regression.
repl-regression:
	@echo "error: repl-regression retired (worry_dream deleted); use: make repl-holyc-regression" >&2
	@exit 2

# PTY + mock CPR: TermProbe must leave 80x24 (piped smoke cannot; host TTY answers DSR).
term-probe-pty:
	@chmod +x tests/scripts/run_term_probe_pty.sh
	@tests/scripts/run_term_probe_pty.sh

# Paced PTY typing: one keystroke → one echo (16550 LSR/RBR × nested-IRQ race in uart_hw_drain).
repl-uart-echo-pty:
	@chmod +x tests/scripts/run_repl_uart_echo_pty.sh
	@tests/scripts/run_repl_uart_echo_pty.sh

# Software XON/XOFF: host Ctrl-S pauses bulk TX until Ctrl-Q (virt 16550).
repl-uart-xon-pty:
	@chmod +x tests/scripts/run_repl_uart_xon_pty.sh
	@tests/scripts/run_repl_uart_xon_pty.sh

.PHONY: repl-uart-xon-pty

# Guest ZMODEM send + host Python rz (PTY). Encoder selftest first (no QEMU).
zmodem-smoke:
	@chmod +x tests/scripts/run_zmodem_export_smoke.sh
	@tests/scripts/run_zmodem_export_smoke.sh

.PHONY: zmodem-smoke

# Guest native trzsz (tsz) send + host Python client (QEMU stdio).
trzsz-smoke:
	@chmod +x tests/scripts/run_trzsz_export_smoke.sh
	@tests/scripts/run_trzsz_export_smoke.sh

.PHONY: trzsz-smoke

# DumpChanges UART manifest + DumpFile bodies; P4 rename; P5 wrap (legacy full REPL).
dump-changes-smoke:
	@chmod +x tests/scripts/run_dump_changes_smoke.sh
	@tests/scripts/run_dump_changes_smoke.sh

.PHONY: dump-changes-smoke

# Last-good ELF hash pins (local; see build/known-good/README.md + docs/OPS.md).
known-good-pin:
	@chmod +x tests/scripts/pin_known_good.sh
	@tests/scripts/pin_known_good.sh

known-good-check:
	@chmod +x tests/scripts/pin_known_good.sh
	@tests/scripts/pin_known_good.sh --check

.PHONY: known-good-pin known-good-check

# UART oracles (tests/exec), TempleOS/RISC-V QEMU smoke, REPL smoke — same as CI after compile-compliance
# Every gate of `ci`, in four clean worktrees at once instead of one after another, and a red gate does
# not hide the ones after it. Tests HEAD, not uncommitted changes. ARGS="-j 2 --only fmt-check".
.PHONY: ci-parallel ci-parallel-check
ci-parallel:
	@python3 tools/ci_parallel.py $(ARGS)

# The runner's groups still cover the recipes exactly. Runs no gate.
ci-parallel-check:
	@python3 tools/ci_parallel.py --check

qemu-integration: $(COMPILER_BIN)
	@$(MAKE) asm-stress
	@$(MAKE) compiler-stress
	@$(MAKE) compiler-prop
	@$(MAKE) exec-oracle
	@$(MAKE) templeos-smoke
	@$(MAKE) kernel-print-smoke
	@$(MAKE) kernel-puts-smoke
	@$(MAKE) kernel-boot-smoke
	@$(MAKE) kernel-calc-smoke
	@$(MAKE) kernel-sched-smoke
	@$(MAKE) kernel-timer-smoke
	@$(MAKE) kernel-preempt-smoke
	@$(MAKE) kernel-crit-smoke
	@$(MAKE) kernel-sleep-smoke
	@$(MAKE) kernel-uartirq-smoke
	@$(MAKE) kernel-monitor-smoke
	@$(MAKE) kernel-blk-smoke
	@$(MAKE) kernel-fs-smoke
	@$(MAKE) kernel-shell-smoke
	@$(MAKE) kernel-ctask-smoke
	@$(MAKE) kernel-heap-smoke
	@$(MAKE) kernel-spawn-smoke
	@$(MAKE) kernel-ctask-preempt-smoke
	@$(MAKE) kernel-ctask-sleep-smoke
	@$(MAKE) rv32-uart-smoke
	@$(MAKE) kernel-selfboot-smoke
	@$(MAKE) kernel-home-smoke
	@$(MAKE) kernel-redsea-smoke
	@$(MAKE) kernel-strprint-smoke
	@$(MAKE) kernel-dir-smoke
	@$(MAKE) kernel-fsshell-smoke
	@$(MAKE) kernel-load-smoke
	@$(MAKE) kernel-virtio-smoke
	@$(MAKE) kernel-virtio-pci-smoke
	@$(MAKE) kernel-virtiofs-smoke
	@$(MAKE) kernel-virtioirq-smoke
	@$(MAKE) kernel-virtio-pci-irq-smoke
	@$(MAKE) kernel-virtioasync-smoke
	@$(MAKE) kernel-virtiopersist-smoke
	@$(MAKE) kernel-virtioexec-smoke
	@$(MAKE) kernel-virtioshell-smoke
	@$(MAKE) kernel-virtio-net-smoke
	@$(MAKE) kernel-virtio-net-pci-smoke
	@$(MAKE) kernel-virtio-input-smoke
	@$(MAKE) kernel-virtio-9p-smoke
	@$(MAKE) kernel-virtio-9p-pci-smoke
	@$(MAKE) kernel-virtio-console-smoke
	@$(MAKE) kernel-virtio-balloon-smoke
	@$(MAKE) kernel-virtio-scsi-smoke
	@$(MAKE) kernel-virtio-snd-smoke
	@$(MAKE) kernel-fb-smoke
	@$(MAKE) kernel-gr-smoke
	@$(MAKE) kernel-cdc-smoke
	@$(MAKE) kernel-demo-netofdots-smoke
	@$(MAKE) kernel-demo-blot-smoke
	@$(MAKE) kernel-span-smoke
	@$(MAKE) kernel-psalmody-smoke
	@$(MAKE) kernel-ode-smoke
	@$(MAKE) kernel-win-smoke
	@$(MAKE) kernel-win-interactive
	@$(MAKE) kernel-win-serial-smoke
	@$(MAKE) kernel-plat-smoke
	@$(MAKE) kernel-sifive-gem-smoke
	@$(MAKE) repl-unmatched-cpr-smoke
	@$(MAKE) kernel-rtc-smoke
	@$(MAKE) kernel-fwcfg-smoke
	@$(MAKE) kernel-exepubs-smoke
	@$(MAKE) kernel-exepubs-fundef-smoke
	@$(MAKE) kernel-repl-exepubs-smoke
	# The agent integration, right after the image it drives is built: tools/guest/hc.py against
	# build/repl-cmp.elf (answers, a fault through the debugger, sym == FnAddr), then the MCP and
	# both LSP configs launched as an agent launches them (docs/AGENT_INTEGRATION.md).
	@$(MAKE) guest-session-smoke
	@$(MAKE) agent-integration-check
	@$(MAKE) kernel-phase3-smoke
	@$(MAKE) kernel-thin-loader-smoke
	# Track A (docs/SELF_HOST.md A3 Done): HolyC-only honesty gates.
	# repl-cmp-smoke already ran above as kernel-repl-exepubs-smoke → build/repl-cmp.elf.
	# Legacy repl-smoke/repl-regression and zmodem-smoke are local-only (not required).
	@$(MAKE) repl-holyc-smoke
	@$(MAKE) repl-holyc-regression
	@$(MAKE) bootloader-smoke
	@$(MAKE) repl-9p-smoke
	@$(MAKE) gdb-uart-smoke
	@$(MAKE) trap-frame-smoke
	@$(MAKE) kernel-trapframe-smoke
	@$(MAKE) dbg-regs-smoke
	@$(MAKE) asm-repl-smoke
	@$(MAKE) asm-repl-ui-smoke
	@$(MAKE) kernel-doctext-smoke
	@$(MAKE) term-probe-pty
	@$(MAKE) repl-uart-echo-pty
	@$(MAKE) repl-uart-xon-pty
	@$(MAKE) dump-changes-smoke
	# Three gates that existed for weeks in no aggregate target at all, so their properties held
	# only when someone typed them. Found by grepping every *-smoke rule for a second mention.
	# The two platform ones that grep also flagged (milkv-mars, visionfive2) are genuinely covered
	# by kernel-plat-matrix, and repl-unmatched-ctrlc-smoke needs the board.
	@$(MAKE) kernel-cfs-smoke
	# The same spacecraft on a real board profile, and the assertion that the two agree.
	# Runs both smokes, so it covers kernel-cfs-qb50-smoke as well.
	@$(MAKE) cfs-plat-agree
	@$(MAKE) kernel-psp-smoke
	@$(MAKE) kernel-psp-qb50-smoke
	@$(MAKE) kernel-osal-smoke
	@$(MAKE) kernel-osal-qb50-smoke
	@$(MAKE) kernel-ninep-eth-smoke
	@$(MAKE) kernel-gr-scenes-smoke

# Compile a program that #includes the real kernel, formats with its StrPrintJoin, and prints
# over the UART under QEMU — proves compiled kernel code runs and outputs on RISC-V.
kernel-print-smoke:
	@chmod +x tests/scripts/run_kernel_print_smoke.sh
	@tests/scripts/run_kernel_print_smoke.sh

# Drive the kernel's OWN PutS (device-dispatch chain) to the UART — proves keydev dispatch runs.
kernel-puts-smoke:
	@chmod +x tests/scripts/run_kernel_puts_smoke.sh
	@tests/scripts/run_kernel_puts_smoke.sh

# Full portable boot init (RVKernelInit): float tables + bit tables + native console over UART.
kernel-boot-smoke:
	@chmod +x tests/scripts/run_kernel_boot_smoke.sh
	@tests/scripts/run_kernel_boot_smoke.sh

# Interactive kernel console: feed numbers over the UART, parse with Str2I64, print results.
kernel-calc-smoke:
	@chmod +x tests/scripts/run_kernel_calc_smoke.sh
	@tests/scripts/run_kernel_calc_smoke.sh

# Cooperative multitasking: RVSpawn/RVYield round-robin two tasks via the RVTaskSwitch context switch.
kernel-sched-smoke:
	@chmod +x tests/scripts/run_kernel_sched_smoke.sh
	@tests/scripts/run_kernel_sched_smoke.sh

# Machine-timer interrupts via a trap vector + CLINT: prove interrupt-driven execution on RISC-V.
kernel-timer-smoke:
	@chmod +x tests/scripts/run_kernel_timer_smoke.sh
	@tests/scripts/run_kernel_timer_smoke.sh

# Preemptive multitasking: two non-yielding tasks forced to interleave by the timer interrupt.
kernel-preempt-smoke:
	@chmod +x tests/scripts/run_kernel_preempt_smoke.sh
	@tests/scripts/run_kernel_preempt_smoke.sh

# Critical sections: a shared counter under preemption loses updates unless locked.
kernel-crit-smoke:
	@chmod +x tests/scripts/run_kernel_crit_smoke.sh
	@tests/scripts/run_kernel_crit_smoke.sh

# RVSleep: tasks wait N timer ticks without busy-spinning; three sleep concurrently and all wake.
kernel-sleep-smoke:
	@chmod +x tests/scripts/run_kernel_sleep_smoke.sh
	@tests/scripts/run_kernel_sleep_smoke.sh

# Interrupt-driven UART input: a fed line arrives via the PLIC external interrupt into a ring buffer.
kernel-uartirq-smoke:
	@chmod +x tests/scripts/run_kernel_uartirq_smoke.sh
	@tests/scripts/run_kernel_uartirq_smoke.sh

# Capstone: interactive monitor — a preemptive background counter + interrupt-driven commands + locks.
kernel-monitor-smoke:
	@chmod +x tests/scripts/run_kernel_monitor_smoke.sh
	@tests/scripts/run_kernel_monitor_smoke.sh

# virtio-blk persistent storage: write a marker sector, read it back, confirm it hit the disk image.
kernel-blk-smoke:
	@chmod +x tests/scripts/run_kernel_blk_smoke.sh
	@tests/scripts/run_kernel_blk_smoke.sh

# Filesystem persistence: format+create on one boot, read the files back on the next (same image).
kernel-fs-smoke:
	@chmod +x tests/scripts/run_kernel_fs_smoke.sh
	@tests/scripts/run_kernel_fs_smoke.sh

# Interactive shell: filesystem + preemptive scheduler + interrupt-driven input composed together.
kernel-shell-smoke:
	@chmod +x tests/scripts/run_kernel_shell_smoke.sh
	@tests/scripts/run_kernel_shell_smoke.sh

# Authentic task switching on the REAL kernel CTask (Fs, next_task, task_flags) — TempleOS's own model.
kernel-ctask-smoke:
	@chmod +x tests/scripts/run_kernel_ctask_smoke.sh
	@tests/scripts/run_kernel_ctask_smoke.sh

# The kernel's own CAlloc/MSize on a real CHeapCtrl via a HolyC MAlloc/Free (overriding the runtime).
kernel-heap-smoke:
	@chmod +x tests/scripts/run_kernel_heap_smoke.sh
	@tests/scripts/run_kernel_heap_smoke.sh

# TempleOS's OWN Spawn() creates a real CTask (real TaskInit) and the kernel's Yield() runs it.
kernel-spawn-smoke:
	@chmod +x tests/scripts/run_kernel_spawn_smoke.sh
	@tests/scripts/run_kernel_spawn_smoke.sh

# Timer-driven preemption of real CTasks via the kernel's own Yield() (TempleOS's IntSwapTask model).
kernel-ctask-preempt-smoke:
	@chmod +x tests/scripts/run_kernel_ctask_preempt_smoke.sh
	@tests/scripts/run_kernel_ctask_preempt_smoke.sh

# Cooperative sleep on real CTasks: tasks set CTask.wake_jiffy and the kernel's own Yield() skips
# them until the (mtime-derived) jiffy clock reaches their wake time; all-asleep -> scheduler idles.
kernel-ctask-sleep-smoke:
	@chmod +x tests/scripts/run_kernel_ctask_sleep_smoke.sh
	@tests/scripts/run_kernel_ctask_sleep_smoke.sh

# RV32 P0: the host compiler's --target rv32 output (import-free UART hello) booted on
# qemu-system-riscv32 -M virt behind a minimal rv32 crt0 (tests/exec/harness/crt0_rv32.S).
rv32-uart-smoke: holyc-riscv
	@chmod +x tests/scripts/run_rv32_uart_smoke.sh
	@tests/scripts/run_rv32_uart_smoke.sh

# The kernel booting itself: RVKMain() (Kernel/KBootRV.HC) sets up the heap, creates Adam, and
# Spawns + schedules the first task with the kernel's own code. The demo's main() is only RVKMain().
kernel-selfboot-smoke:
	@chmod +x tests/scripts/run_kernel_selfboot_smoke.sh
	@tests/scripts/run_kernel_selfboot_smoke.sh

# TempleOS HomeSet / Cd("~") — RAM drv slot without RedSeaFmt (Fmt ClusAlloc hang separate).
kernel-home-smoke:
	@chmod +x tests/scripts/run_kernel_home_smoke.sh
	@tests/scripts/run_kernel_home_smoke.sh

# The kernel's OWN RedSea filesystem on a BDT_RAM disk: BlkDevAdd auto-formats (RedSeaFmt), then
# FileWrite + RedSeaFileRead round-trip two files — all real Kernel/BlkDev/*.HC, no device driver.
kernel-redsea-smoke:
	@chmod +x tests/scripts/run_kernel_redsea_smoke.sh
	@tests/scripts/run_kernel_redsea_smoke.sh

# HolyC implicit-print idiom `"fmt",args;` against the kernel's varargs Print (the string-statement
# lowering must set up the HolyC varargs ABI the same way an explicit Print() call does).
kernel-strprint-smoke:
	@chmod +x tests/scripts/run_kernel_strprint_smoke.sh
	@tests/scripts/run_kernel_strprint_smoke.sh

# Directory operations (DirMk / FilesFind / Cd) on the kernel's own RedSea FS over a RAM disk.
kernel-dir-smoke:
	@chmod +x tests/scripts/run_kernel_dir_smoke.sh
	@tests/scripts/run_kernel_dir_smoke.sh

# Interactive shell over the UART on the kernel's own RedSea FS (dir/mkdir/cd/write/cat), as a real
# CTask the kernel scheduled. A scripted session is piped in; exit terminates it.
kernel-fsshell-smoke:
	@chmod +x tests/scripts/run_kernel_fsshell_smoke.sh
	@tests/scripts/run_kernel_fsshell_smoke.sh

# Load and run a program off the RedSea disk: a precompiled position-independent blob is written to
# the FS, read back, and executed with RVRunBlob (import trailer resolved in place). The first step
# of the Load/ExeFile path. The smoke compiles the guest program (prog_hello.hc) at test time.
kernel-load-smoke:
	@chmod +x tests/scripts/run_kernel_load_smoke.sh
	@tests/scripts/run_kernel_load_smoke.sh

kernel-virtio-smoke:
	@chmod +x tests/scripts/run_kernel_virtio_smoke.sh
	@tests/scripts/run_kernel_virtio_smoke.sh

kernel-virtio-pci-smoke:
	@chmod +x tests/scripts/run_kernel_virtio_pci_smoke.sh
	@tests/scripts/run_kernel_virtio_pci_smoke.sh

kernel-virtiofs-smoke:
	@chmod +x tests/scripts/run_kernel_virtiofs_smoke.sh
	@tests/scripts/run_kernel_virtiofs_smoke.sh

kernel-virtioirq-smoke:
	@chmod +x tests/scripts/run_kernel_virtioirq_smoke.sh
	@tests/scripts/run_kernel_virtioirq_smoke.sh

kernel-virtio-pci-irq-smoke:
	@chmod +x tests/scripts/run_kernel_virtio_pci_irq_smoke.sh
	@tests/scripts/run_kernel_virtio_pci_irq_smoke.sh

kernel-virtioasync-smoke:
	@chmod +x tests/scripts/run_kernel_virtioasync_smoke.sh
	@tests/scripts/run_kernel_virtioasync_smoke.sh

kernel-virtiopersist-smoke:
	@chmod +x tests/scripts/run_kernel_virtiopersist_smoke.sh
	@tests/scripts/run_kernel_virtiopersist_smoke.sh

kernel-virtioexec-smoke:
	@chmod +x tests/scripts/run_kernel_virtioexec_smoke.sh
	@tests/scripts/run_kernel_virtioexec_smoke.sh

kernel-virtioshell-smoke:
	@chmod +x tests/scripts/run_kernel_virtioshell_smoke.sh
	@tests/scripts/run_kernel_virtioshell_smoke.sh

kernel-virtio-net-smoke:
	@chmod +x tests/scripts/run_kernel_virtio_net_smoke.sh
	@tests/scripts/run_kernel_virtio_net_smoke.sh

kernel-virtio-net-pci-smoke:
	@chmod +x tests/scripts/run_kernel_virtio_net_pci_smoke.sh
	@tests/scripts/run_kernel_virtio_net_pci_smoke.sh

kernel-virtio-input-smoke:
	@chmod +x tests/scripts/run_kernel_virtio_input_smoke.sh
	@tests/scripts/run_kernel_virtio_input_smoke.sh

kernel-virtio-9p-smoke:
	@chmod +x tests/scripts/run_kernel_virtio_9p_smoke.sh
	@tests/scripts/run_kernel_virtio_9p_smoke.sh

kernel-virtio-9p-pci-smoke:
	@chmod +x tests/scripts/run_kernel_virtio_9p_pci_smoke.sh
	@tests/scripts/run_kernel_virtio_9p_pci_smoke.sh

kernel-virtio-console-smoke:
	@chmod +x tests/scripts/run_kernel_virtio_console_smoke.sh
	@tests/scripts/run_kernel_virtio_console_smoke.sh

kernel-virtio-balloon-smoke:
	@chmod +x tests/scripts/run_kernel_virtio_balloon_smoke.sh
	@tests/scripts/run_kernel_virtio_balloon_smoke.sh

kernel-virtio-scsi-smoke:
	@chmod +x tests/scripts/run_kernel_virtio_scsi_smoke.sh
	@tests/scripts/run_kernel_virtio_scsi_smoke.sh

kernel-virtio-snd-smoke:
	@chmod +x tests/scripts/run_kernel_virtio_snd_smoke.sh
	@tests/scripts/run_kernel_virtio_snd_smoke.sh

repl-9p-smoke:
	@chmod +x tests/scripts/run_repl_9p_smoke.sh
	@tests/scripts/run_repl_9p_smoke.sh

# Native 32-bpp FB + QEMU ramfb (UART hash oracle; does not require a display window).
kernel-fb-smoke:
	@chmod +x tests/scripts/run_kernel_fb_smoke.sh
	@tests/scripts/run_kernel_fb_smoke.sh

# Thin Gr*/CDC + soft term on RVFb (UART hash; WinMgr-lite refresh via RVGrRefresh).
kernel-gr-smoke:
	@chmod +x tests/scripts/run_kernel_gr_smoke.sh
	@tests/scripts/run_kernel_gr_smoke.sh

kernel-vt-smoke:
	@chmod +x tests/scripts/run_kernel_vt_smoke.sh
	@tests/scripts/run_kernel_vt_smoke.sh

# Human-eyeball VT demo on a REAL terminal (not a gate — it holds until Ctrl-A X).
# RV_VT_ROWS=25 to see what RVWinMgrLiteInit hardcodes; default 24 is a real terminal.
kernel-vt-demo:
	@chmod +x tests/scripts/run_kernel_vt_demo.sh
	@tests/scripts/run_kernel_vt_demo.sh

# Console/VT multiplexing: guest soft VTs + framed channels + host uart_mux.py demux.
# Asserts byte parity with a plain cat — nothing exercised the demuxer before this.
mux-smoke:
	@chmod +x tests/scripts/run_mux_smoke.sh
	@tests/scripts/run_mux_smoke.sh

# Interactive DolDoc/WinMgr REPL on YOUR terminal via the VT presenter (not a gate).
kernel-vt-repl:
	@chmod +x tests/scripts/run_kernel_vt_repl.sh
	@tests/scripts/run_kernel_vt_repl.sh

# DCNew/GrBlot + Sprite3 subset on CRVDC (P4 widen; Demo blot/SpriteRaw).
kernel-cdc-smoke:
	@chmod +x tests/scripts/run_kernel_cdc_smoke.sh
	@tests/scripts/run_kernel_cdc_smoke.sh

# Stock Demo/Graphics/NetOfDots.HC on RV Gr (CDC/GrLine step/PressAKey soft).
kernel-demo-netofdots-smoke:
	@chmod +x tests/scripts/run_kernel_demo_netofdots_smoke.sh
	@tests/scripts/run_kernel_demo_netofdots_smoke.sh

# Stock Demo/Graphics/Blot.HC (FloodFill3/brush + SettingsPush/WinMax/PopUpColor/Refresh).
kernel-demo-blot-smoke:
	@chmod +x tests/scripts/run_kernel_demo_blot_smoke.sh
	@tests/scripts/run_kernel_demo_blot_smoke.sh

# The framebuffer-parity oracle: one fixed scene per Gr primitive drawn into an OFFSCREEN 8-bit DC,
# hashed, diffed against tests/gr_scene_hashes.tsv. See docs/FB_PARITY_PLAN.md.
# GR_SCENE_PIN=1 rewrites the table.
kernel-gr-scenes-smoke:
	@chmod +x tests/scripts/run_kernel_gr_scenes_smoke.sh
	@tests/scripts/run_kernel_gr_scenes_smoke.sh

# Stock Apps/Span Load (Cd(__DIR__) + Bridge/FloodFill + GetMsg/PopUpFileName).
newline-semi-smoke:
	@chmod +x tests/scripts/run_newline_semi_smoke.sh
	@tests/scripts/run_newline_semi_smoke.sh

asm-catalog-check:
	@python3 tests/scripts/check_asm_catalog.py

# A dropped asm{} block does not fail a build — the symbol becomes an unresolved host-import and
# the C runtime in oracle_out.c answers for it. Only the blob's import trailer shows that.
blob-imports-check:
	@chmod +x tests/scripts/check_blob_imports.sh
	@tests/scripts/check_blob_imports.sh

# S0.0: the CALLED names a dropped asm{} block left to the loader, ratcheted (today: the four x86
# routines the C runtime provides on purpose). A new one is an asm routine the image silently
# lacks. Its self-check also proves a RISC-V block with an unknown mnemonic is a compile ERROR.
.PHONY: dropped-labels-check
dropped-labels-check: holyc-riscv
	@chmod +x tests/scripts/check_dropped_labels.sh
	@tests/scripts/check_dropped_labels.sh

# `_intern IC_*` intrinsic plumbing: a call to an opt-in name becomes its IC, and a name tagged
# the same way but NOT opted in stays an ordinary call (docs/MULTIARCH.md 3ay).
.PHONY: port-intrinsic-check
port-intrinsic-check: holyc-riscv
	@chmod +x tests/scripts/check_port_intrinsic.sh
	@tests/scripts/check_port_intrinsic.sh

# The nine port/MMIO accessors dispatch on `1 << 16` with an UNSIGNED compare and route their low
# branch through the six intrinsics. An IC-stream gate because no value row can hold it: the
# correct answer for a high-bit address is a real load there, which faults and kills the reference
# arm (docs/MULTIARCH.md 3bb).
.PHONY: port-dispatch-check
port-dispatch-check: holyc-riscv
	@chmod +x tests/scripts/check_port_dispatch.sh
	@tests/scripts/check_port_dispatch.sh

# The same trailer read on the REAL multi-module image: its unresolved set is the port's seam, and
# it is pinned so neither a new hole nor a filled one passes silently. SKIPs if the blob is absent.
# The prerequisite is the point: without it the script's missing-blob SKIP makes the gate inert on
# a fresh checkout, which is exactly what CI is — and it must be the LITERAL path, not
# $(WIN_AOT_BLOB_TOS). That variable is assigned further down this file, so at this line it expands
# to nothing and the rule silently has no prerequisite at all: the gate then reads whatever stale
# blob happens to be on disk. It did exactly that once, reporting RVJiffies as resolved from an
# artifact built three hours and one revert earlier. `make -n portability-seam-check` must show the
# blob rule, not just the script.
portability-seam-check: build/aot/win/win_tos.blob.bin
	@chmod +x tests/scripts/check_portability_seam.sh
	@tests/scripts/check_portability_seam.sh

kernel-span-smoke:
	@chmod +x tests/scripts/run_kernel_span_smoke.sh
	@tests/scripts/run_kernel_span_smoke.sh

# Psalmody API + host $IB staff embed (Note2Ona/Menu/Tempo; fixture bins).
kernel-psalmody-smoke:
	@chmod +x tests/scripts/run_kernel_psalmody_smoke.sh
	@tests/scripts/run_kernel_psalmody_smoke.sh

# Lite RVODE mass-spring tick + pause (P5 stretch; UART oracle).
kernel-ode-smoke:
	@chmod +x tests/scripts/run_kernel_ode_smoke.sh
	@tests/scripts/run_kernel_ode_smoke.sh

# TempleOS-style text_base WinMgr on RVFb (bordered windows → ramfb; UART hash).
kernel-win-smoke:
	@chmod +x tests/scripts/run_kernel_win_smoke.sh
	@tests/scripts/run_kernel_win_smoke.sh

kernel-win-zorder-smoke:
	@chmod +x tests/scripts/run_kernel_win_zorder_smoke.sh
	@tests/scripts/run_kernel_win_zorder_smoke.sh

kernel-game-input-smoke:
	@chmod +x tests/scripts/run_kernel_game_input_smoke.sh
	@tests/scripts/run_kernel_game_input_smoke.sh

kernel-game-mouse-smoke:
	@chmod +x tests/scripts/run_kernel_game_mouse_smoke.sh
	@tests/scripts/run_kernel_game_mouse_smoke.sh

kernel-game-scanchar-smoke:
	@chmod +x tests/scripts/run_kernel_game_scanchar_smoke.sh
	@tests/scripts/run_kernel_game_scanchar_smoke.sh

kernel-game-lines-smoke:
	@chmod +x tests/scripts/run_kernel_game_lines_smoke.sh
	@tests/scripts/run_kernel_game_lines_smoke.sh

# --- win_i.elf / win_hold.elf: incremental AOT compile + link ---
# Units: build/aot/win/{kernel,compiler,flag_i|flag_hold}.bin → link → blob → ELF.
# Unchanged units skip parse/optimize/emit; only relink when an input .bin is newer.
#
# win_i and win_hold differ by one runtime bool (headless stress + bounded pump
# vs RVWinMgrRun(0) hold), so they share ONE compiled Kernel unit. The bool is a
# HOFYIMP1 cross-unit call to RVWinHoldFlag() in a ~1KB per-variant flag unit,
# selected at --link time. A Kernel leaf edit is therefore one ~30s compile, not
# two. Layout is identical in both blobs (kernel, compiler, then the flag unit).
# Force full rebuild: make kernel-win-rebuild  (rm ELFs + aot units)
WIN_I_ELF := build/exec/win_i.elf
WIN_HOLD_ELF := build/exec/win_hold.elf
WIN_VT_ELF := build/exec/win_vt.elf
WIN_TOS_ELF := build/exec/win_tos.elf
WIN_AOT_DIR := build/aot/win
WIN_AOT_COMPILER_BIN := $(WIN_AOT_DIR)/compiler.bin
WIN_AOT_KERNEL_BIN := $(WIN_AOT_DIR)/kernel.bin
WIN_AOT_FLAG_I_BIN := $(WIN_AOT_DIR)/flag_i.bin
WIN_AOT_FLAG_HOLD_BIN := $(WIN_AOT_DIR)/flag_hold.bin
WIN_AOT_FLAG_VT_BIN := $(WIN_AOT_DIR)/flag_vt.bin
WIN_AOT_FLAG_TOS_BIN := $(WIN_AOT_DIR)/flag_tos.bin
WIN_AOT_BLOB_I := $(WIN_AOT_DIR)/win_i.blob.bin
WIN_AOT_BLOB_HOLD := $(WIN_AOT_DIR)/win_hold.blob.bin
WIN_AOT_BLOB_VT := $(WIN_AOT_DIR)/win_vt.blob.bin
WIN_AOT_BLOB_TOS := $(WIN_AOT_DIR)/win_tos.blob.bin
WIN_AOT_CASE_KERNEL := tests/exec/aot/win_kernel.hc
WIN_AOT_FLAG_I_SRC := tests/exec/aot/win_flag_i.hc
WIN_AOT_FLAG_HOLD_SRC := tests/exec/aot/win_flag_hold.hc
WIN_AOT_FLAG_VT_SRC := tests/exec/aot/win_flag_vt.hc
WIN_AOT_FLAG_TOS_SRC := tests/exec/aot/win_flag_tos.hc
WIN_AOT_COMPILER_SRC := tests/exec/aot/win_compiler.PRJ
WIN_AOT_SCRIPT := tests/scripts/run_kernel_win_interactive.sh
WIN_AOT_HARNESS := \
	tests/exec/harness/crt0.S \
	tests/exec/harness/oracle_out.c \
	tests/exec/harness/link_exepubs.ld \
	bootstrap/holy_rt.h \
	bootstrap/holy_lock_addr.h

# First build writes .d; subsequent builds use precise include graphs.
-include $(WIN_AOT_DIR)/compiler.d
-include $(WIN_AOT_DIR)/kernel.d

# AOT units depend on *what holyc-riscv is*, not on when it was last linked.
# `-g` links embed a fresh LC_UUID/debug stamp, so a rebuilt-but-identical
# compiler (touch, branch switch, `make ci`) has a new mtime and used to
# invalidate every unit — a full ~25s remake for no semantic change.
# The stamp's mtime moves only when the hash of compiler inputs changes.
AOT_STAMP := build/aot/.compiler-stamp
AOT_STAMP_INPUTS := $(COMPILER_SOURCES) $(COMPILER_HEADERS) bootstrap/holy_rt_names.h bootstrap/holy_rt.h

$(AOT_STAMP): $(COMPILER_BIN) $(AOT_STAMP_INPUTS)
	@mkdir -p $(@D)
	@h=`{ cat $(AOT_STAMP_INPUTS); echo '$(CFLAGS)'; } | \
	   { command -v sha256sum >/dev/null 2>&1 && sha256sum || shasum -a 256; } | \
	   cut -d' ' -f1`; \
	 if [ "$$h" != "`cat $@ 2>/dev/null`" ]; then \
	   printf '%s\n' "$$h" >$@; \
	   echo "holyc: compiler changed - AOT units will rebuild"; \
	 fi

$(WIN_AOT_DIR):
	@mkdir -p $(WIN_AOT_DIR)

$(WIN_AOT_COMPILER_BIN): $(WIN_AOT_COMPILER_SRC) $(AOT_STAMP) | $(WIN_AOT_DIR)
	@echo "holyc: compile unit compiler ← $(WIN_AOT_COMPILER_SRC)"
	@HOLYC_INCLUDE_ROOT="$(CURDIR)" ./$(COMPILER_BIN) $(WIN_AOT_COMPILER_SRC) \
		-o $@ --deps $(WIN_AOT_DIR)/compiler.d --map $(WIN_AOT_DIR)/compiler.map

$(WIN_AOT_KERNEL_BIN): $(WIN_AOT_CASE_KERNEL) tests/exec/cases/kernel_win_interactive.hc $(AOT_STAMP) | $(WIN_AOT_DIR)
	@echo "holyc: compile unit kernel ← $(WIN_AOT_CASE_KERNEL)"
	@HOLYC_INCLUDE_ROOT="$(CURDIR)" ./$(COMPILER_BIN) $(WIN_AOT_CASE_KERNEL) \
		-o $@ --deps $(WIN_AOT_DIR)/kernel.d --map $(WIN_AOT_DIR)/kernel.map

$(WIN_AOT_FLAG_I_BIN): $(WIN_AOT_FLAG_I_SRC) $(AOT_STAMP) | $(WIN_AOT_DIR)
	@echo "holyc: compile unit flag_i ← $(WIN_AOT_FLAG_I_SRC)"
	@HOLYC_INCLUDE_ROOT="$(CURDIR)" ./$(COMPILER_BIN) $(WIN_AOT_FLAG_I_SRC) \
		-o $@ --map $(WIN_AOT_DIR)/flag_i.map

$(WIN_AOT_FLAG_HOLD_BIN): $(WIN_AOT_FLAG_HOLD_SRC) $(AOT_STAMP) | $(WIN_AOT_DIR)
	@echo "holyc: compile unit flag_hold ← $(WIN_AOT_FLAG_HOLD_SRC)"
	@HOLYC_INCLUDE_ROOT="$(CURDIR)" ./$(COMPILER_BIN) $(WIN_AOT_FLAG_HOLD_SRC) \
		-o $@ --map $(WIN_AOT_DIR)/flag_hold.map

$(WIN_AOT_FLAG_TOS_BIN): $(WIN_AOT_FLAG_TOS_SRC) $(AOT_STAMP) | $(WIN_AOT_DIR)
	@echo "holyc: compile unit flag_tos"
	@HOLYC_INCLUDE_ROOT="$(CURDIR)" ./$(COMPILER_BIN) $(WIN_AOT_FLAG_TOS_SRC) \
		-o $@ --map $(WIN_AOT_DIR)/flag_tos.map

$(WIN_AOT_FLAG_VT_BIN): $(WIN_AOT_FLAG_VT_SRC) $(AOT_STAMP) | $(WIN_AOT_DIR)
	@echo "holyc: compile unit flag_vt ← $(WIN_AOT_FLAG_VT_SRC)"
	@HOLYC_INCLUDE_ROOT="$(CURDIR)" ./$(COMPILER_BIN) $(WIN_AOT_FLAG_VT_SRC) \
		-o $@ --map $(WIN_AOT_DIR)/flag_vt.map

$(WIN_AOT_BLOB_TOS): $(WIN_AOT_KERNEL_BIN) $(WIN_AOT_COMPILER_BIN) $(WIN_AOT_FLAG_TOS_BIN) $(AOT_STAMP)
	@echo "holyc: link $(WIN_AOT_BLOB_TOS)"
	@./$(COMPILER_BIN) --link -o $@ --base 0x80800000 \
		$(WIN_AOT_KERNEL_BIN) $(WIN_AOT_COMPILER_BIN) $(WIN_AOT_FLAG_TOS_BIN)

$(WIN_AOT_BLOB_VT): $(WIN_AOT_KERNEL_BIN) $(WIN_AOT_COMPILER_BIN) $(WIN_AOT_FLAG_VT_BIN) $(AOT_STAMP)
	@echo "holyc: link $(WIN_AOT_BLOB_VT)"
	@./$(COMPILER_BIN) --link -o $@ --base 0x80800000 \
		$(WIN_AOT_KERNEL_BIN) $(WIN_AOT_COMPILER_BIN) $(WIN_AOT_FLAG_VT_BIN)

# Flag unit goes last so kernel/compiler sit at the same VMA in both blobs.
$(WIN_AOT_BLOB_I): $(WIN_AOT_KERNEL_BIN) $(WIN_AOT_COMPILER_BIN) $(WIN_AOT_FLAG_I_BIN) $(AOT_STAMP)
	@echo "holyc: link $(WIN_AOT_BLOB_I)"
	@./$(COMPILER_BIN) --link -o $@ --base 0x80800000 \
		$(WIN_AOT_KERNEL_BIN) $(WIN_AOT_COMPILER_BIN) $(WIN_AOT_FLAG_I_BIN)

$(WIN_AOT_BLOB_HOLD): $(WIN_AOT_KERNEL_BIN) $(WIN_AOT_COMPILER_BIN) $(WIN_AOT_FLAG_HOLD_BIN) $(AOT_STAMP)
	@echo "holyc: link $(WIN_AOT_BLOB_HOLD)"
	@./$(COMPILER_BIN) --link -o $@ --base 0x80800000 \
		$(WIN_AOT_KERNEL_BIN) $(WIN_AOT_COMPILER_BIN) $(WIN_AOT_FLAG_HOLD_BIN)

$(WIN_I_ELF): $(WIN_AOT_BLOB_I) $(WIN_AOT_SCRIPT) $(WIN_AOT_HARNESS)
	@mkdir -p build/exec
	@chmod +x $(WIN_AOT_SCRIPT)
	@RVWIN_HOLD=0 RVWIN_BUILD_ONLY=1 RVWIN_SKIP_AOT=1 RVWIN_BLOB=$(WIN_AOT_BLOB_I) \
		RVWIN_OUT=$(WIN_I_ELF) $(WIN_AOT_SCRIPT)

$(WIN_HOLD_ELF): $(WIN_AOT_BLOB_HOLD) $(WIN_AOT_SCRIPT) $(WIN_AOT_HARNESS)
	@mkdir -p build/exec
	@chmod +x $(WIN_AOT_SCRIPT)
	@RVWIN_HOLD=1 RVWIN_BUILD_ONLY=1 RVWIN_SKIP_AOT=1 RVWIN_BLOB=$(WIN_AOT_BLOB_HOLD) \
		RVWIN_OUT=$(WIN_HOLD_ELF) $(WIN_AOT_SCRIPT)

$(WIN_TOS_ELF): $(WIN_AOT_BLOB_TOS) $(WIN_AOT_SCRIPT) $(WIN_AOT_HARNESS)
	@mkdir -p build/exec
	@chmod +x $(WIN_AOT_SCRIPT)
	@RVWIN_HOLD=1 RVWIN_BUILD_ONLY=1 RVWIN_SKIP_AOT=1 RVWIN_BLOB=$(WIN_AOT_BLOB_TOS) \
		RVWIN_OUT=$(WIN_TOS_ELF) $(WIN_AOT_SCRIPT)

$(WIN_VT_ELF): $(WIN_AOT_BLOB_VT) $(WIN_AOT_SCRIPT) $(WIN_AOT_HARNESS)
	@mkdir -p build/exec
	@chmod +x $(WIN_AOT_SCRIPT)
	@RVWIN_HOLD=1 RVWIN_BUILD_ONLY=1 RVWIN_SKIP_AOT=1 RVWIN_BLOB=$(WIN_AOT_BLOB_VT) \
		RVWIN_OUT=$(WIN_VT_ELF) $(WIN_AOT_SCRIPT)

# Real HolyC ExePutS REPL + real DolDoc, presented to YOUR terminal as ANSI.
# Same desktop/compiler/DolDoc as kernel-win-interactive — only the scanout differs.
# RedSea disk image: the full stock tos/Doc tree + a few runnable Demo programs, so
# `make tos` boots with real TempleOS content on B: (Cat any B:/Doc/*.DD).
build/exec/tos_disk.img: tools/mk_redsea_seed_img.py $(wildcard tos/Doc/*.DD)
	@mkdir -p build/exec
	@python3 tools/mk_redsea_seed_img.py $@ \
		$$(for f in tos/Doc/*.DD; do echo "Doc/$$(basename $$f)=$$f"; done) \
		Demo/ForLoop.HC=Demo/ForLoop.HC Demo/NullCase.HC=Demo/NullCase.HC \
		Demo/SubSwitch.HC=Demo/SubSwitch.HC >/dev/null

kernel-tos: $(WIN_TOS_ELF) build/exec/tos_disk.img
	@chmod +x tests/scripts/run_kernel_tos.sh
	@tests/scripts/run_kernel_tos.sh

# Alias: `make tos` boots the clean interactive TempleOS/RISC-V DolDoc REPL.
tos: kernel-tos

kernel-vt-holyc:
	@chmod +x tests/scripts/run_kernel_vt_holyc.sh
	@tests/scripts/run_kernel_vt_holyc.sh

# Force AOT even if mtimes look current (e.g. after tool-chain swap without touch).
kernel-win-rebuild:
	@rm -f $(WIN_I_ELF) $(WIN_HOLD_ELF) $(WIN_VT_ELF) build/exec/win_serial.elf
	@rm -rf $(WIN_AOT_DIR)
	@$(MAKE) $(WIN_I_ELF) $(WIN_HOLD_ELF)

# Interactive WinMgr ELF + headless UART proof (paint + virtio-input).
# Human cocoa: make kernel-win-run
kernel-win-interactive: $(WIN_I_ELF) $(WIN_HOLD_ELF)
	@chmod +x tests/scripts/run_kernel_win_interactive.sh
	@RVWIN_HOLD=0 RVWIN_SKIP_BUILD=1 RVWIN_OUT=$(WIN_I_ELF) \
		tests/scripts/run_kernel_win_interactive.sh

# UART dig-down while WinMgr hold: help/regs/q needles on -serial
kernel-win-serial-smoke: $(WIN_HOLD_ELF)
	@chmod +x tests/scripts/run_kernel_win_serial_smoke.sh
	@tests/scripts/run_kernel_win_serial_smoke.sh

# One-command interactive desktop (cocoa on macOS / sdl elsewhere; ESC quits).
# Reuses $(WIN_HOLD_ELF) when Kernel/Compiler/holyc-riscv/harness unchanged.
kernel-win-run: $(WIN_HOLD_ELF)
	@chmod +x tests/scripts/run_kernel_win_interactive.sh
	@RVWIN_HOLD=1 RVWIN_DISPLAY=auto RVWIN_SKIP_BUILD=1 RVWIN_OUT=$(WIN_HOLD_ELF) \
		tests/scripts/run_kernel_win_interactive.sh

# Multi-kernel: one plat-demo ELF (+ config snapshot) per Kconfig machine.
# Artifacts: build/kernels/<machine>/plat.elf and build/exec/<machine>_plat.elf
# Global .config / RVAutoConf.HH is restored after each build (see build_kernel_plat.sh).
KERNEL_BUILD_MACHINES := virt sifive_u spike shakti_c sifive_e \
	microchip_icicle xiangshan amd_microblaze_v opentitan visionfive2 milkv_mars \
	hifive_unmatched qb50
# none / host: not matrix boards (empty / not a QEMU -M) — excluded, not skip=OK.
# visionfive2 / milkv_mars: board plat.bin + plat-qemu.elf (virt JH7110-map harness).

define KERNEL_MACHINE_template
.PHONY: kernel-$(1)
kernel-$(1):
	@chmod +x tests/scripts/build_kernel_plat.sh
	@tests/scripts/build_kernel_plat.sh $(1)
endef
$(foreach m,$(KERNEL_BUILD_MACHINES),$(eval $(call KERNEL_MACHINE_template,$(m))))

.PHONY: kernels list-kernels
kernels:
	@chmod +x tests/scripts/build_kernel_plat.sh
	@set -e; for m in $(KERNEL_BUILD_MACHINES); do \
	  echo "=== building kernel-$$m ==="; \
	  tests/scripts/build_kernel_plat.sh $$m; \
	done
	@$(MAKE) list-kernels

list-kernels:
	@echo "Kconfig machines → multi-kernel layout (build/kernels/<machine>/)"
	@echo "Build:  make kernel-<machine> | make kernels"
	@echo "Smoke:  make kernel-plat-smoke | kernel-plat-sifive-u-smoke | kernel-plat-matrix"
	@echo ""
	@printf '%-22s %-10s %s\n' "machine" "artifact" "notes"
	@printf '%-22s %-10s %s\n' "-------" "--------" "-----"
	@for m in $(KERNEL_BUILD_MACHINES); do \
	  if [ -f build/kernels/$$m/plat.elf ]; then st=OK; else st=missing; fi; \
	  case $$m in \
	    virt) note="CI smoke (-M virt -bios none -kernel)" ;; \
	    sifive_u) note="board smoke (-M sifive_u -bios none -kernel)" ;; \
	    hifive_unmatched) note="board @ 0x80200000 (JTAG) + the SAME image on -M sifive_u" ;; \
	    qb50) note="custom: Unmatched rev B; board @ 0x80200000 + -M sifive_u (make kernel-plat-qb50-smoke)" ;; \
	    spike) note="HTIF smoke (-M spike -bios none -kernel)" ;; \
	    sifive_e) note="matrix: slim XIP plat.elf; full: make kernel-sifive-e-full-smoke" ;; \
	    shakti_c) note="smoke: -bios plat.elf (RVUartShakti)" ;; \
	    microchip_icicle) note="smoke: -bios none -kernel (no HSS)" ;; \
	    xiangshan) note="smoke: -bios plat.elf" ;; \
	    amd_microblaze_v) note="smoke: -device loader,file=ELF|bin,cpu-num=0" ;; \
	    opentitan) note="smoke: RV32 asm + RVUartIbex map (-kernel)" ;; \
	    visionfive2) note="board @ 0x40200000 + plat-qemu.elf smoke on -M virt" ;; \
	    milkv_mars) note="board @ 0x40200000 + plat-qemu.elf smoke on -M virt (JH7110)" ;; \
	    *) note="" ;; \
	  esac; \
	  printf '%-22s %-10s %s\n' "$$m" "$$st" "$$note"; \
	done
	@printf '%-22s %-10s %s\n' "none / host" "excl." "not matrix boards (no CPU/RAM / not a -M)"
	@echo ""
	@echo "Also: make -C templeos-riscv qemu-args-<machine>  # no .config write"
	@echo "Board: make kernel-visionfive2-help | kernel-milkv-mars-help | kernel-hifive-unmatched-help"

.PHONY: kernel-visionfive2-help kernel-milkv-mars-help kernel-milkv-mars kernel-hifive-unmatched-help
kernel-hifive-unmatched-help:
	@chmod +x tests/scripts/hifive_unmatched_board_help.sh
	@tests/scripts/hifive_unmatched_board_help.sh

kernel-visionfive2-help:
	@chmod +x tests/scripts/visionfive2_board_help.sh
	@tests/scripts/visionfive2_board_help.sh

kernel-milkv-mars-help:
	@chmod +x tests/scripts/milkv_mars_board_help.sh
	@tests/scripts/milkv_mars_board_help.sh

# Hyphen alias for docs / muscle memory (artifact dir stays milkv_mars).
kernel-milkv-mars: kernel-milkv_mars
	@true

# Kconfig platform UART/CLINT smoke (default virt; sifive_u / spike extras).
kernel-plat-smoke:
	@chmod +x tests/scripts/run_kernel_plat_smoke.sh
	@tests/scripts/run_kernel_plat_smoke.sh virt

kernel-plat-sifive-u-smoke:
	@chmod +x tests/scripts/run_kernel_plat_smoke.sh
	@tests/scripts/run_kernel_plat_smoke.sh sifive_u

kernel-sifive-gem-smoke:
	@chmod +x tests/scripts/run_kernel_sifive_gem_smoke.sh
	@tests/scripts/run_kernel_sifive_gem_smoke.sh

# 9P over raw Ethernet: the third NinePTransport, against tools/ninep/eth9p.py through QEMU's
# socket netdev. No tap device and no privileges, so it runs as an ordinary gate.
kernel-ninep-eth-smoke:
	@chmod +x tests/scripts/run_kernel_ninep_eth_smoke.sh
	@tests/scripts/run_kernel_ninep_eth_smoke.sh

# The simulated spacecraft (Kernel/Cfs): software bus, simulated sensors, and the FDIR chain
# sensing -> navigation -> limit check -> stored sequence -> safe mode, with fault injection.
kernel-cfs-smoke:
	@chmod +x tests/scripts/run_kernel_cfs_smoke.sh
	@tests/scripts/run_kernel_cfs_smoke.sh

# Differential oracle for the NASA cFS -> HolyC translation: run the unmodified C and the
# translation, require identical transcripts. Needs tools/cfs/fetch.sh first.
# The compiler must refuse a class return it cannot compile correctly, and must not over-refuse.
# docs/HOLYC_STRUCT_LIMITS.md says what is broken and why the boundary is 8 bytes.
struct-refusals-check:
	@chmod +x tests/scripts/check_struct_refusals.sh
	@tests/scripts/check_struct_refusals.sh

# A GLOBAL READ IN A LOOP IS RE-LOADED EVERY ITERATION, which is what makes the absence of a
# `volatile` qualifier harmless -- cFE spins on CFE_ES_Global.SystemState and NASA declares it
# volatile. Asserted against the generated code, because no other gate can see how a field is
# READ: check_padding compares its width. docs/HOLYC_STRUCT_LIMITS.md #18.
global-reload-check:
	@chmod +x tests/scripts/check_global_reload.sh
	@tests/scripts/check_global_reload.sh

# A file-scope char array initialised from a string literal is silently miscompiled -- the
# compiler accepts four spellings of it and gets three of them wrong. Only the local unbraced
# form works. docs/HOLYC_STRUCT_LIMITS.md #19.
no-global-string-array-check:
	@chmod +x tests/scripts/check_no_global_string_array.sh
	@tests/scripts/check_no_global_string_array.sh

# The OSAL PORTABLE layer against NASA's C. Runs with no backend: that layer makes zero direct
# OS calls and only dispatches, so a recording stub is enough to assert its decisions.
osal-xlat-smoke:
	@chmod +x tests/scripts/run_osal_xlat_smoke.sh
	@tests/scripts/run_osal_xlat_smoke.sh

osal-printf-smoke:
	@chmod +x tests/scripts/run_osal_printf_smoke.sh
	@tests/scripts/run_osal_printf_smoke.sh

cfs-xlat-smoke:
	@chmod +x tests/scripts/run_cfs_xlat_smoke.sh
	@tests/scripts/run_cfs_xlat_smoke.sh

kernel-plat-spike-smoke:
	@chmod +x tests/scripts/run_kernel_plat_smoke.sh
	@tests/scripts/run_kernel_plat_smoke.sh spike

kernel-plat-visionfive2-smoke:
	@chmod +x tests/scripts/run_kernel_plat_smoke.sh
	@tests/scripts/run_kernel_plat_smoke.sh visionfive2

kernel-plat-milkv-mars-smoke:
	@chmod +x tests/scripts/run_kernel_plat_smoke.sh
	@tests/scripts/run_kernel_plat_smoke.sh milkv_mars

# HiFive Unmatched: the REAL board plat.bin at its real 0x80200000 on -M sifive_u
# (FU540 shares the FU740 UART/CLINT/PLIC map). Requires both needles — HolyC's
# plat-smoke: PASS and the C harness's ORACLE line through the SiFive UART.
kernel-plat-hifive-unmatched-smoke:
	@chmod +x tests/scripts/run_kernel_plat_smoke.sh
	@tests/scripts/run_kernel_plat_smoke.sh hifive_unmatched

# QB50 — the custom CubeSat platform on the Unmatched rev B. Same FU740 map, its own defconfig,
# link script and artifacts; the gate loads the REAL 0x80200000 image at its real address on
# -M sifive_u, hart 1.
kernel-plat-qb50-smoke:
	@chmod +x tests/scripts/run_kernel_plat_smoke.sh
	@tests/scripts/run_kernel_plat_smoke.sh qb50

# The same five breaks the Unmatched gate is checked against, run for qb50. The script takes the
# machine as $1 rather than being cloned, because the breaks are identical on identical silicon.
kernel-plat-qb50-controls:
	@chmod +x tests/scripts/hifive_unmatched_negative_controls.sh
	@tests/scripts/hifive_unmatched_negative_controls.sh qb50

# The same gate, broken four ways on purpose. Fails if any control PASSES.
kernel-plat-hifive-unmatched-controls:
	@chmod +x tests/scripts/hifive_unmatched_negative_controls.sh
	@tests/scripts/hifive_unmatched_negative_controls.sh

# 745 bytes of RV64 asm: the smallest thing that answers "is our code running on the
# Unmatched at all". Gated on BOTH harts, because they must answer differently: a U74
# prints OK, the FPU-less S7 names itself as the wrong hart.
hello-unmatched hello-unmatched-smoke:
	@chmod +x tests/scripts/run_hello_unmatched_smoke.sh
	@tests/scripts/run_hello_unmatched_smoke.sh

# The apples-to-apples bring-up rehearsal: the SAME gdb takeover script that will be run
# on the hardware, run first under QEMU with OpenSBI actually in the chain and the hart
# genuinely halted in S-mode. TAKEOVER=hello|plat|repl.
# The FU740 REPL image, built and run on sifive_u by its own script (config swap, dirty-DDR gate,
# import assertions). Never overlap it with another kernel compile: it rewrites the shared board
# config under a restoring trap.
repl-unmatched-smoke:
	tests/scripts/run_repl_unmatched_smoke.sh
# The board's first-keystroke failure, replayed: a terminal cursor-position reply inside the
# startup size probe's window with keystrokes right behind it. Fails with a DataReady that reads
# rxdata to test empty (it dequeues on the FU740 and on QEMU's sifive_u alike).
repl-unmatched-cpr-smoke:
	TOS_REPL_CPR=1 tests/scripts/run_repl_unmatched_smoke.sh
# Ctrl-C out of a wedged evaluation, which nothing could test until now: the board image puts
# UART0 on PLIC source 39 and QEMU's sifive_u raises source 4, so the RX interrupt the break
# depends on was never delivered here. This builds a QEMU twin on 4 and asserts both halves --
# the break reaching the recovery trampoline, and the prompt still answering afterwards.
repl-unmatched-ctrlc-smoke:
	TOS_REPL_CTRLC=1 tests/scripts/run_repl_unmatched_smoke.sh

unmatched-takeover-smoke:
	@chmod +x tests/scripts/run_unmatched_takeover_smoke.sh
	@tests/scripts/run_unmatched_takeover_smoke.sh $(or $(TAKEOVER),hello)

# The mode the Unmatched will ACTUALLY use: the image is already in DDR (U-Boot tftp or SD)
# and JTAG does only the dozen ops it alone can do -- halt, force M-mode, set pc, resume.
# A gdb `load` of megabytes over that board's 1-5%-per-scan debug link does not complete,
# so this is the path the privilege switch has to work on.
unmatched-takeover-preloaded:
	@chmod +x tests/scripts/run_unmatched_takeover_smoke.sh
	@TOS_TAKEOVER_LOAD=pre tests/scripts/run_unmatched_takeover_smoke.sh $(or $(TAKEOVER),hello)

# The takeover gate broken four ways: wrong pc, no privilege raise, wrong hart, and
# -bios none (no firmware at all). Every one must fail.
unmatched-takeover-controls:
	@chmod +x tests/scripts/run_unmatched_takeover_smoke.sh
	@set -e; rc=0; for c in badpc nopriv wronghart nofirmware; do \
	  if TOS_TAKEOVER_LOAD=$(or $(TAKEOVER_LOAD),gdb) TOS_TAKEOVER_BREAK=$$c tests/scripts/run_unmatched_takeover_smoke.sh hello >/dev/null 2>&1; then \
	    echo "FAIL control $$c - it PASSED; the takeover gate does not test it" >&2; rc=1; \
	  else \
	    echo "control $$c: correctly fails"; \
	  fi; \
	done; \
	if [ $$rc -eq 0 ]; then echo "unmatched-takeover controls: OK (all four failed as required)"; \
	else echo "unmatched-takeover controls: FAIL" >&2; exit 1; fi

# FE310 dual artifact: slim plat.elf stays matrix path; fuller Kernel_FE310.PRJ
# is XIP Kernel + DTIM bootloader (16 KiB RAM — no external DRAM). Not in qemu-integration.
kernel-sifive-e-full:
	@chmod +x tests/scripts/build_kernel_sifive_e_full.sh
	@tests/scripts/build_kernel_sifive_e_full.sh

kernel-sifive-e-full-smoke:
	@chmod +x tests/scripts/run_kernel_sifive_e_full_smoke.sh
	@tests/scripts/run_kernel_sifive_e_full_smoke.sh

# Honesty matrix: every known -M board must OK (skips not allowed).
kernel-plat-matrix:
	@$(MAKE) --no-print-directory fu740-siblings-check
	@chmod +x tests/scripts/run_kernel_plat_matrix.sh
	@tests/scripts/run_kernel_plat_matrix.sh

# The cFS PSP (Kernel/Cfs/psp/RVCfsPsp.HC) on a board profile: retained reset area / CDS /
# RAM disk, the memory-range validator, and the 100 ns time scaling -- which is per-platform,
# 10 MHz on virt against 1 MHz on the FU740, and is the assertion a monotonicity check cannot
# make.
.PHONY: kernel-psp-smoke kernel-psp-qb50-smoke psp-reserve-check
kernel-psp-smoke:
	@chmod +x tests/scripts/run_kernel_psp_smoke.sh
	@tests/scripts/run_kernel_psp_smoke.sh virt

kernel-psp-qb50-smoke:
	@chmod +x tests/scripts/run_kernel_psp_smoke.sh
	@tests/scripts/run_kernel_psp_smoke.sh qb50

# CONFIG_CFS_PSP_RESERVE_BASE is a raw DRAM address the PSP writes retained state into; a
# wrong value silently corrupts whichever arena it lands in.
# The OSAL backend: 125 OS_*_Impl entry points on a board profile.
.PHONY: kernel-osal-smoke kernel-osal-qb50-smoke cfs-backend-wired-check
kernel-osal-smoke:
	@chmod +x tests/scripts/run_kernel_osal_smoke.sh
	@tests/scripts/run_kernel_osal_smoke.sh virt

kernel-osal-qb50-smoke:
	@chmod +x tests/scripts/run_kernel_osal_smoke.sh
	@tests/scripts/run_kernel_osal_smoke.sh qb50

# Every CFE_PSP_* and OS_*_Impl the portable layers call must be DEFINED. The compiler will
# not tell you: an undefined one becomes `jalr` through an import slot left at zero, absent
# from the blob's import trailer, and surfaces only as a trap with mepc=0. This is the only
# warning there is, and it is a gate now that both counts are at zero missing.
cfs-backend-wired-check:
	@python3 tools/cfs/psp_osal_todo.py --gate

# EVERY platform, not just whichever defconfig is on disk: the placement being wrong on one
# board is the whole failure mode, and a single run checks exactly one.
psp-reserve-check:
	@chmod +x tests/scripts/check_psp_reserve_all.sh
	@tests/scripts/check_psp_reserve_all.sh

# Every gate target must be reachable from an aggregate target. A gate nobody runs is green
# by never running; new ones fail here, and the 22 pre-existing ones are recorded as debt in
# tests/scripts/unwired_gates_baseline.txt rather than silently accepted.
.PHONY: unwired-gates-check
unwired-gates-check:
	@chmod +x tests/scripts/check_unwired_gates.sh
	@tests/scripts/check_unwired_gates.sh

# The simulated spacecraft (Kernel/Cfs) built for a real board profile instead of the virt
# harness: its own UART, CLINT/PLIC offsets, link address and boot hart. For qb50 and the
# Unmatched that is the real 0x80200000 image entered on hart 1.
.PHONY: kernel-cfs-qb50-smoke kernel-cfs-unmatched-smoke cfs-plat-agree
kernel-cfs-qb50-smoke:
	@chmod +x tests/scripts/run_kernel_cfs_plat_smoke.sh
	@tests/scripts/run_kernel_cfs_plat_smoke.sh qb50

kernel-cfs-unmatched-smoke:
	@chmod +x tests/scripts/run_kernel_cfs_plat_smoke.sh
	@tests/scripts/run_kernel_cfs_plat_smoke.sh hifive_unmatched

# Mission output must be byte-identical across board profiles: the demo runs on simulated
# time, so nothing may change because the image was linked for another board. Stronger than
# two passing needle sets -- it catches a counter nobody pinned.
# Three machines, not two: fu740-siblings-check proves qb50 and hifive_unmatched agree about
# their .config, and nothing proved their BEHAVIOUR agrees. One invocation of three smokes
# costs less than two pairwise targets of two.
cfs-plat-agree:
	@chmod +x tests/scripts/run_cfs_plat_agree.sh
	@tests/scripts/run_cfs_plat_agree.sh virt qb50 hifive_unmatched

# hifive_unmatched and qb50 are the same FU740 die: assert every per-chip symbol is
# present and correct in BOTH .configs, and that the two differ only in the lines that
# name the platform. Catches the nineteen-defaults re-key regressing on a sibling --
# which the plat smoke cannot, since the console needs none of those symbols.
.PHONY: fu740-siblings-check
fu740-siblings-check:
	@chmod +x tests/scripts/check_fu740_siblings.sh
	@tests/scripts/check_fu740_siblings.sh

# Optional Phase G multi-hart smoke (virt -smp 2). Not in default qemu-integration.
kernel-smp-smoke:
	@chmod +x tests/scripts/run_kernel_smp_smoke.sh
	@tests/scripts/run_kernel_smp_smoke.sh

# Goldfish RTC wall-clock read (virt).
kernel-rtc-smoke:
	@chmod +x tests/scripts/run_kernel_rtc_smoke.sh
	@tests/scripts/run_kernel_rtc_smoke.sh

# QEMU fw_cfg signature + file dir (virt; no ramfb).
kernel-fwcfg-smoke:
	@chmod +x tests/scripts/run_kernel_fwcfg_smoke.sh
	@tests/scripts/run_kernel_fwcfg_smoke.sh

# Guest ExePutS: Kernel_RV + Compiler_RV_Body → Add(40,2) under QEMU (COMPILER_RV.md).
kernel-exepubs-smoke:
	@chmod +x tests/scripts/run_kernel_exepubs_smoke.sh
	@tests/scripts/run_kernel_exepubs_smoke.sh

# P0: ExePutS of a function def (MakeOSProbe) → 42.
kernel-exepubs-fundef-smoke:
	@chmod +x tests/scripts/run_kernel_exepubs_fundef_smoke.sh
	@tests/scripts/run_kernel_exepubs_fundef_smoke.sh

# A2 product compile path: Kernel_RV + Compiler_RV ExePutS UART REPL → build/repl-cmp.elf.
# Embedding full Cmp into thin repl-holyc (~288K) blows size (~1.9M); this is the converge image.
kernel-repl-exepubs-smoke:
	@chmod +x tests/scripts/run_kernel_repl_exepubs_smoke.sh
	@tests/scripts/run_kernel_repl_exepubs_smoke.sh

repl-cmp-smoke: kernel-repl-exepubs-smoke

# Guest asm{} assembler emits correct RVC (compressed) instructions — see
# tests/scripts/run_rvc_asm_smoke.sh (GNU-verified c.* readback in repl-cmp.elf).
rvc-asm-smoke:
	@chmod +x tests/scripts/run_rvc_asm_smoke.sh
	@tests/scripts/run_rvc_asm_smoke.sh

.PHONY: rvc-asm-smoke

# Guest asm{} assembler emits a correct `call` (auipc+jalr pcrel pair) — see
# tests/scripts/run_call_asm_smoke.sh (GNU-verified readback in repl-cmp.elf).
call-asm-smoke:
	@chmod +x tests/scripts/run_call_asm_smoke.sh
	@tests/scripts/run_call_asm_smoke.sh

.PHONY: call-asm-smoke

# Build-only alias of the smoke’s install step (same ELF).
repl-cmp: kernel-repl-exepubs-smoke
	@test -f build/repl-cmp.elf && ls -lh build/repl-cmp.elf

# RVKMain phase 3: Load Compiler_RV (in-image) → StartOS subset on WinMgr/FB (COMPILER_RV.md).

# Host AOT blob → TempleOS CBinFile (TOSB + IET_IMM_I64 imports).
tools/pack_tosb: tools/pack_tosb.c
	$(CC) -O2 -Wall -o $@ $<

build/Compiler.BIN: tools/pack_tosb build/compiler_rv.blob.bin
	@chmod +x tools/compiler_bin_pack_exports.sh tools/pack_compiler_bin.sh
	@tools/pack_compiler_bin.sh build/compiler_rv.map build/compiler_rv.blob.bin $@
	python3 tools/gen_cmp_imports.py

kernel-phase3-smoke:
	@chmod +x tests/scripts/run_kernel_phase3_smoke.sh
	@tests/scripts/run_kernel_phase3_smoke.sh

kernel-thin-loader-smoke:
	@chmod +x tests/scripts/run_kernel_thin_loader_smoke.sh
	@tests/scripts/run_kernel_thin_loader_smoke.sh

# ShellCheck on the same primary scripts as the CI shellcheck job (requires shellcheck on PATH).
lint-sh:
	@command -v shellcheck >/dev/null 2>&1 || { echo 'error: install shellcheck (e.g. brew install shellcheck)' >&2; exit 1; }
	@set -e; for f in \
	  tests/scripts/run_holyc_compliance.sh \
	  tests/scripts/run_exec_oracles.sh \
	  tests/scripts/run_templeos_smoke.sh \
	  tests/scripts/run_repl_smoke.sh \
	  tests/scripts/run_repl_regression.sh \
	  tests/scripts/run_fmt_test.sh \
	  tests/scripts/run_fmt.sh \
	  tests/scripts/holyc_fmt_paths.sh \
	  tests/scripts/gen_compliance_candidates.sh \
	  tests/scripts/run_asm_stress.sh \
	  tests/scripts/run_compiler_stress.sh \
	  tests/scripts/run_compiler_prop.sh \
	  tests/scripts/run_exec_oracle.sh \
	  tests/scripts/check_arch_neutral.sh \
	  tests/scripts/check_encoder_catalog.sh \
	  tests/scripts/check_fixture_literals.sh; do \
	  shellcheck -S error -x "$$f"; \
	done
	@echo '✓ shellcheck (CI scripts)'

# Parse-check every script under tests/scripts (no extra tools; weaker than ShellCheck).
syntax-sh:
	@set -e; for f in tests/scripts/*.sh; do bash -n "$$f"; done
	@echo '✓ bash -n (tests/scripts/*.sh)'

# Build the validator
validator: validator.c
	$(CC) $(CFLAGS) validator.c -o validator
	@echo "✓ Built validator"

# Run validator
validate: validator
	./validator
	@echo ""
	@if command -v $(RISCV_OBJDUMP) >/dev/null 2>&1; then \
		echo "Disassembly:"; \
		$(RISCV_OBJDUMP) -D -b binary -m riscv:rv64 test_arithmetic.bin; \
	else \
		echo "Install riscv-gnu-toolchain to see disassembly"; \
	fi

# Test the compiler
test: $(COMPILER_BIN)
	@echo "Testing HolyC→RISC-V compiler..."
	@mkdir -p build
	@echo 'I64 main() { return 42; }' > build/smoke.hc
	./$(COMPILER_BIN) build/smoke.hc -o build/simple.bin
	@if [ -f build/simple.bin ]; then \
		echo "✓ Compiled build/smoke.hc → build/simple.bin"; \
		$(RISCV_OBJDUMP) -D -b binary -m riscv:rv64 build/simple.bin 2>/dev/null || echo "  (install riscv-objdump to see disassembly)"; \
	fi
	@$(MAKE) fmt-test
	@$(MAKE) path-namespace-smoke

# Clean build artifacts (binaries, dSYMs, build/, bootstrap objs)
clean:
	rm -f $(COMPILER_BIN) cicl-riscv validator validator.c
	rm -f holyc-riscv-dbg
	rm -f *.bin *.o *.out
	rm -rf *.dSYM
	rm -f tools/pack_tosb
	@$(MAKE) -C bootstrap -f Makefile.repl clean
	@$(MAKE) -C bootstrap -f Makefile.firmware clean
	@$(MAKE) -C bootstrap -f Makefile.baremetal clean
	@$(MAKE) -C bootstrap -f Makefile.bootloader clean
	rm -f $(HOST_DIR)/*.o
	rm -rf build/
	@echo "✓ Cleaned"

# Help
help:
	@echo "HolyC→RISC-V Compiler - Build System"
	@echo ""
	@echo "Targets:"
	@echo "  all         - Build holyc-riscv host compiler"
	@echo "  cicl-riscv  - Symlink to holyc-riscv (legacy name)"
	@echo "  fmt             - Rewrite HolyC under enforced roots (holyc-riscv --fmt; like gofmt)"
	@echo "  fmt-check       - Fail if enforced HolyC differs from --fmt (like gofmt -l; CI)"
	@echo "  fmt-test        - Golden + idempotency for holyc-riscv --fmt (tests/fmt/)"
	@echo "  asm-stress      - Assembler semantics (TryAssembleRiscV encodings; tests/asm/)"
	@echo "  asm-prop        - Property-based assembler (random RV64I vs oracle; tests/asm/)"
	@echo "  verify-p0       - Optional: RvI/OP-IMM model ≡ riscv_oracle (+ seeded-bug demo; NOT in ci)"
	@echo "  asm-gnu-diff    - HolyC vs GNU gas differential (immediates/pseudos; tests/asm/)"
	@echo "  compiler-stress - HolyC codegen semantics (curated oracles; tests/compiler/)"
	@echo "  compiler-prop   - Property-based compiler (opt-tier equivalence; tests/compiler/)"
	@echo "  stress          - asm-stress + asm-prop + asm-gnu-diff + compiler-stress + compiler-prop"
	@echo "  compliance      - Compile-only compliance (manifests)"
	@echo "  ci              - compliance, fmt-test, fmt-check, asm-stress, asm-prop, then qemu-integration"
	@echo "  compliance-exec - run_holyc_compliance.sh --exec (suites + exec oracles; no templeos-smoke)"
	@echo "  exec-oracle     - UART oracle tests only (tests/exec; needs RISC-V + qemu-system)"
	@echo "  cross-exec-oracle - ONE source, EVERY arm (rv64 vs x86-64/rv32/arm64/arm32/m68k), ORACLE lines must match; ARMS=/CASE= to narrow"
	@echo "  backend-controls  - break arm32/m68k/x86-64 lowerings on purpose; each must turn its case RED (hand-run, slow)
	@echo "  repl-arch-gap     - what each arm still lacks to compile the REPL image, by IC group (ratchet)""
	@echo "  arm-harness-check - the arm64/arm32/m68k harnesses carry a hand-assembled blob end to end (run by cross-exec-oracle)"
	@echo "  encoder-check   - every arm's encoders byte-for-byte against that ISA's own GNU as (run by cross-exec-oracle)"
	@echo "  asm-repl-tether-smoke - tethered asm REPL per arm (T3): exact register diffs + a drop-one-register control"
	@echo "  arm64-kernel-smoke - the AArch64 HolyC kernel boots on -M virt (K2): own PL011 console + a console-moved control"
	@echo "  x86-kernel-smoke   - the x86-64 HolyC kernel boots on -M q35 (K2): own COM1 console + a console-moved control"
	@echo "  m68k-kernel-smoke  - the m68k HolyC kernel on -M virt -cpu m68040 (K2+K3): own Goldfish TTY console, own vector table, task switches"
	@echo "  m68k-guest-boot    - the m68k guest compiles Kernel_m68k and a fresh QEMU boots the BIN it wrote (twin + red control)"
	@echo "  x86-repl / arm64-repl - boot the HolyC prompt (guest compiler emits the arm's code) on this terminal"
	@echo "  isa-table-check - tests/isa/<isa>.tsv: every row vs GNU as, encoder catalog covered, docs both ways, ArchAsmDoc.HC fresh"
	@echo "  m68k-ea-check / m68k-ea-guest - 40,000 generated m68k forms: host asm vs GNU as / guest asm (on the 68040) vs the host"
	@echo "  raw-bytes-check - every ISA/BYTES; body in Kernel/Arch/<isa>/ against that ISA's GNU as (run by cross-exec-oracle)"
	@echo "  arch-imports-check - each arm's REPL-image imports, pinned name by name (tests/arch_imports/)"
	@echo "  k6-parity       - K6: the guest compiler on x86-64/arm64/m68k answers every exec case as the host --target does (after cross-exec-oracle)"
	@echo "  x86-exec-oracle - the x86 arm of cross-exec-oracle, alone (the fast form for an x86 control)"
	@echo "  arch-neutral-check - neutral code must not branch on WHICH ISA it compiles for (a field or a hook, never tgt->arch ==)"
	@echo "  asm-placement-check - Kernel asm{} lives under Kernel/Arch/<isa>/ or on tests/asm_placement_allow.tsv (a ratchet)"
	@echo "  qemu-integration - asm/compiler-stress + oracles + templeos + kernel smokes + plat/phase3 + HolyC REPL honesty (A3 Done)"
	@echo "  repl-holyc / repl-holyc-smoke - HolyC memfs/Dir REPL (ExePutS→Jit bridge; no C guest)"
	@echo "  repl-cmp / repl-cmp-smoke - A2/A3 required: Kernel+Compiler_RV ExePutS (build/repl-cmp.elf; =kernel-repl-exepubs-smoke)"
	@echo "  repl-holyc-regression - primary HolyC honesty gate (memfs/Dir/Src-dump/JIT language)"
	@echo "  a3-flip-check     - G7 readiness: holyc-smoke+regression+repl-cmp → READY/NOT READY"
	@echo "  bootloader-smoke  - HolyC pflash boot → HolyC REPL blob (product split-boot)"
	@echo "  repl-smoke        - RETIRED (worry_dream deleted); use repl-holyc-smoke"
	@echo "  hc-repl / hc-repl-smoke - alias of repl-holyc* (do not grow jit.hc)"
	@echo "  hc-repl-quit-smoke - Quit/Exit/Fail via SiFive test @ MEM_TEST (virt)"
	@echo "  path-namespace-smoke - G28 host A:/ + ::/ include + __DIR__ ::/ (tos→ISO)"
	@echo "  repl-regression   - RETIRED (worry_dream deleted); use repl-holyc-regression"
	@echo "  term-probe-pty    - PTY + mock CPR: TermProbe updates TermRows/TermCols"
	@echo "  repl-uart-echo-pty - paced PTY: single-echo keys + Ctrl-C (uart_hw_drain race)"
	@echo "  repl-uart-xon-pty  - PTY: host Ctrl-S/Ctrl-Q pauses/resumes bulk UART TX"
	@echo "  zmodem-smoke     - guest ZMODEM send + host Python rz (PTY; local only, G11 waived)"
	@echo "  trzsz-smoke      - guest native trzsz (tsz) send + host Python client (local)"
	@echo "  dump-changes-smoke - DumpChanges UART + rename journal + wrap"
	@echo "  gdb-uart-smoke   - guest GdbStub RSP over UART (regs/mem/Z0/soft-step; not qemu -gdb)"
	@echo "  known-good-pin / known-good-check - hash last-good repl/plat ELFs (docs/OPS.md)"
	@echo "  kernel-fb-smoke   - 32-bpp FB + QEMU ramfb (UART hash; optional display via -device ramfb)"
	@echo "  kernel-gr-smoke   - Gr*/CDC + soft term on FB (UART hash; RVGrRefresh/present)"
	@echo "  kernel-vt-smoke   - WinMgr/DolDoc grid -> ANSI on a VT100 (headless; idle present must cost 0 B)"
	@echo "  kernel-vt-demo    - same presenter on YOUR terminal, holds until Ctrl-A X (RV_VT_ROWS=24/25)"
	@echo "  mux-smoke         - soft VT split + framed channels through tools/uart_mux.py"
	@echo "  kernel-vt-repl    - INTERACTIVE DolDoc REPL on your terminal (help/regs/bt/md; q to quit)"
	@echo "  kernel-vt-holyc   - REAL HolyC ExePutS + real DolDoc on your terminal (2+3; works)"
	@echo "  kernel-cdc-smoke  - DCNew/GrBlot/FloodFill/brush + Sprite3/mesh + ScrnCast libs (UART hash)"
	@echo "  kernel-demo-netofdots-smoke - stock Demo/Graphics/NetOfDots.HC on RV Gr (UART hash)"
	@echo "  kernel-demo-blot-smoke - stock Demo/Graphics/Blot.HC FloodFill3/brush + Win shims"
	@echo "  kernel-span-smoke - stock Apps/Span Load + GetMsg live (Yield pump) / PopUpFileName"
	@echo "  kernel-psalmody-smoke - Psalmody Load + Note2Ona/Menu/Tempo/\$IB + GetMsg live"
	@echo "  kernel-ode-smoke  - stock Demo/Games/MassSpring.HC on AMathODE_RV (RK5+ODEsUpdate)"
	@echo "  kernel-win-smoke  - TempleOS-style WinMgr windows on FB (UART hash; bordered desktop)"
	@echo "  kernel-win-interactive - win_i.elf + headless UART proof (ramfb + virtio-kbd/tablet)"
	@echo "  kernel-win-serial-smoke - WinMgr hold + serial HolyC ExePutS (1+1→ans) + crash/q"
	@echo "  kernel-win-run    - one-command cocoa/sdl DocTerm until ESC (reuses win_hold.elf if current)"
	@echo "  kernel-win-rebuild - force full AOT (rm build/aot/win + win_*.elf; recompile all units)"
	@echo "  kernel-plat-smoke - HolyC Kconfig UART/CLINT smoke on -M virt"
	@echo "  kernel-rtc-smoke  - Goldfish RTC wall-clock on virt"
	@echo "  kernel-fwcfg-smoke - QEMU fw_cfg signature + file dir on virt"
	@echo "  kernel-smp-smoke  - optional multi-hart (-smp 2) Seth-style wake smoke (Phase G)"
	@echo "  kernel-virtio-net-smoke - HolyC VirtioNet TX+RX smoke (virtio-mmio)"
	@echo "  kernel-virtio-pci-smoke - HolyC VirtioBlk MMIO→PCI fallback (virtio-blk-pci)"
	@echo "  kernel-virtio-pci-irq-smoke - PCI INTx + trap MEIE ISR ACK"
	@echo "  kernel-virtio-net-pci-smoke - HolyC VirtioNet TX+RX over virtio-net-pci"
	@echo "  kernel-virtio-input-smoke - HolyC VirtioInput init smoke (virtio-mmio)"
	@echo "  kernel-virtio-9p-smoke - HolyC Virtio9p host virtfs read+export smoke"
	@echo "  kernel-virtio-9p-pci-smoke - HolyC Virtio9p over virtio-9p-pci queues"
	@echo "  kernel-virtio-console-smoke - HolyC VirtioConsole TX smoke (virtio-mmio)"
	@echo "  kernel-virtio-balloon-smoke - HolyC VirtioBalloon inflate/deflate smoke"
	@echo "  kernel-virtio-scsi-smoke - HolyC VirtioScsi INQUIRY+READ smoke"
	@echo "  kernel-virtio-snd-smoke - HolyC VirtioSnd PCM TX smoke (virtio-sound + audiodev none)"
	@echo "  kernel-plat-sifive-u-smoke - HolyC plat smoke on -M sifive_u (PLATFORM.md)"
	@echo "  kernel-plat-hifive-unmatched-smoke - FU740 board image @ 0x80200000 on -M sifive_u"
	@echo "  kernel-plat-hifive-unmatched-controls - the same gate broken 5 ways (must fail)"
	@echo "  hello-unmatched-smoke - 745-byte FU740 asm probe: OK on a U74, refuses on the S7"
	@echo "  unmatched-takeover-smoke - the real JTAG gdb takeover, rehearsed on QEMU+OpenSBI"
	@echo "  unmatched-takeover-preloaded - same, but image already in DDR (the viable board path)"
	@echo "  unmatched-takeover-controls - that takeover broken 4 ways (must fail)"
	@echo "  kernel-sifive-gem-smoke - HolyC Cadence GEM TX+RX loopback on -M sifive_u"
	@echo "  kernel-plat-spike-smoke - HolyC plat smoke on -M spike"
	@echo "  kernel-plat-matrix - every known -M board: must OK (skips not allowed)"
	@echo "  kernel-sifive-e-full-smoke - FE310 DTIM bootloader → XIP Kernel (dual vs slim plat.elf)"
	@echo "  kernels / list-kernels - multi-kernel: build/kernels/<machine>/plat.elf per defconfig"
	@echo "  kernel-<machine>  - one plat kernel (virt|sifive_u|spike|…); see list-kernels"
	@echo "  kernel-exepubs-smoke - Guest ExePutS Add(40,2) (Compiler_RV; see COMPILER_RV.md)"
	@echo "  kernel-repl-exepubs-smoke - alias of repl-cmp-smoke (SELF_HOST.md A2)"
	@echo "  kernel-phase3-smoke  - RVKMain phase 3: Compiler_RV + StartOS subset (UART)"
	@echo "  kernel-thin-loader-smoke - embed Kernel.BIN + SoftCall virtio remount (G9)"
	@echo "  menuconfig      - Linux mconf (ncurses) → .config + RVAutoConf.HH (templeos-riscv/KCONFIG.md)"
	@echo "  lint-sh       - ShellCheck CI shell scripts (needs shellcheck on PATH)"
	@echo "  syntax-sh     - bash -n on all tests/scripts/*.sh (no dependencies)"
	@echo "  templeos-riscv  - Build TempleOS/RISC-V kernel + default HolyC guest"
	@echo "  templeos-smoke  - QEMU smoke (ORACLE) for default + selfhost images"
	@echo "  validator   - Build instruction encoder validator (optional; not in tree by default)"
	@echo "  validate    - Run validator (optional; needs validator.c)"
	@echo "  test        - Quick compile smoke test"
	@echo "  clean       - Clean build artifacts"
	@echo ""
	@echo "Usage:"
	@echo "  make                         # Build holyc-riscv"
	@echo "  make ci                      # Full compliance + QEMU (like GitHub Actions)"
	@echo "  make ci-parallel             # The same gates in 4 clean worktrees at once; tests HEAD"
	@echo "  make compliance              # Full compliance tests"
	@echo "  make validate                # Validate RISC-V encoding (if validator.c present)"
	@echo "  make test                    # Test compiler"
	@echo "  ./holyc-riscv program.hc    # Compile program"
	@echo ""
	@echo "Requirements:"
	@echo "  - GCC or Clang"
	@echo "  - riscv64-unknown-elf-gcc (optional, for verification)"
	@echo "  - qemu-system-riscv64 (optional, for exec-oracle / templeos-smoke)"
	@echo "  - python3 (optional, for templeos-riscv image build in templeos-smoke / make ci)"
	@echo "  - shellcheck (optional, for make lint-sh)"
