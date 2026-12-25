#!/bin/bash
# The per-arm kernel smoke: the K rungs of the self-hosted REPL ladder (docs/SELF_HOST_PER_ISA.md 5.3)
# for one ISA. `make arm64-kernel-smoke` runs `--arch arm64`, `make x86-kernel-smoke` runs
# `--arch x86-64`. Each arm compiles Kernel/Kernel_<arm>.PRJ with its own --target and boots it in
# that arm's exec harness (the boot stub: MMU / long mode, then main()) under QEMU.
#
# K2 (every arm): <tests>/kernel_boot.hc brings the kernel up and runs the ISA-NEUTRAL checks in
# tests/kernel/k2_body.hc (timer, heap, StrPrint, a hash table). PASS needs ALL of:
#   * the banner line, which only HolyC's own console path (Print -> KeyDev -> the board UART
#     driver) can print;
#   * HolyC's "K2: fails=0";
#   * the harness's "ORACLE 0000000000004b32" (main returned K2_PASS);
#   * no TRAP.
# CONTROL: kernel_boot_control.hc is the same unit with the UART's data register moved to one that
# transmits nothing. The harness still prints ORACLE 4b32 from assembly, so the control must go
# red, and red ONLY for a missing banner. A control that goes red for another reason (a compile
# error, a trap, no ORACLE) fails this gate.
# K1's ratchet: the image's import trailer equals <tests>/kernel_<rung>_imports.txt -- x86-64 pins
# its K2-K5 and prompt images, arm64 its K3-K5 and prompt images, m68k its K2-K5 and prompt images.
#
# K3 (every arm): <tests>/kernel_k3.hc runs the ISA-NEUTRAL tests/kernel/k3_body.hc on the image's
# OWN runtime -- the trap vector and fault recovery (Kernel/Arch/<isa>/ArchTrap.HC), the context
# switches (ArchTask.HC), Yield and the jiffy clock (Kernel/KRtPort.HC). PASS needs
# "K3: fails=0", ORACLE 4b33, no TRAP and no KTRAP. Its CONTROL (kernel_k3_control.hc) leaves the
# first fault unarmed, and must go red with exactly the arm's KTRAP line (arm64 "KTRAP vec=4", a
# synchronous exception; x86-64 "KTRAP vec=6", the ud2's #UD): the kernel's vector caught the
# fault and did not recover it. The harness's own vector prints "TRAP", so that verdict also
# proves the vector is the image's.
#
# K4 (every arm): <tests>/kernel_k4.hc runs the ISA-NEUTRAL tests/kernel/k4_body.hc, which links
# the guest compiler's front end (Compiler/CompilerFront.PRJ), runs CInit, parses `1+2*3<<2;` and
# runs OptPass012-6 on a 1 MiB stack of its own (the arm's KCallOnStack hook). PASS needs
# "K4: fails=0" (the passes folded it to HolyC's 25, the compiler ran ON the big stack, whose
# guard 4 KiB is untouched), ORACLE 4b34, and its `parsed:` / `passes:` lines EQUAL to
# tests/arm64/kernel_k4_ic.txt, the lines the rv64 twin (kernel_k4_rv64.hc, the product REPL's
# compiler) prints. Its CONTROL skips the passes and must go red for the missing ORACLE alone.
# `--record-k4` rebuilds the golden from the rv64 twin; that needs the riscv64 toolchain and
# build/exec's harness objects.
#
# K5 (every arm): <tests>/kernel_k5.hc runs the ISA-NEUTRAL tests/kernel/k5_body.hc: the guest
# compiler (front end + Compiler/BackStk.HC over Compiler/BackStk_<isa>.HC) compiles 46 lines
# through ExePutS and runs what it emitted. PASS needs "K5: fails=0" (every answer equals its
# HOST-compiled twin in the same image), ORACLE 4b35, the guest's own Print line
# "K5 says 42", and every function it planted from prototype text (Compiler/StkPubs.HC) printing
# the signature the host compiler wrote for that function's definition (HOLYC_PROTOS), and
# "K5 asm rows: equal=<every enc row of tests/isa/<arm>.tsv> refused=0 differ=0" (the GUEST
# assembler, Compiler/AsmText.HC + AsmStk_<isa>.HC, on the arm, against GNU as's bytes). Its CONTROL overwrites every emitted buffer with the arm's trap instruction and
# must go red with exactly the arm's K3 KTRAP line.
#
# THE PROMPT (every arm): <tests>/kernel_repl.hc is the guest compiler behind a UART line loop
# (Compiler/StkRepl.HC). REPL_LINES are typed into it; repl_verdict requires every answer in
# order, one fault recovered to the prompt, and all three compile errors. `--repl` boots it on this
# terminal instead (make x86-repl / arm64-repl).
#
# A missing toolchain or QEMU is a FAILURE, never a skip.
set -u
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
ARCH=arm64
[ "${1:-}" = "--arch" ] && { ARCH="${2:-}"; shift 2; }
RUN_UNIT=""
[ "${1:-}" = "--run" ] && { RUN_UNIT="$(cd "$(dirname "$2")" && pwd)/$(basename "$2")"; shift 2; }
REPL=""
[ "${1:-}" = "--repl" ] && { REPL=1; shift; }
# --build-repl: build the prompt image only, print its path and exit (tests/scripts/run_k6_parity.sh).
[ "${1:-}" = "--build-repl" ] && { REPL=build; shift; }
case "$ARCH" in
  arm64)
    NAME=arm64-kernel-smoke; TDIR="$ROOT/tests/arm64"; PFX="${A64PREFIX:-aarch64-elf-}"
    QEMU="${QEMU_SYSTEM_ARM64:-qemu-system-aarch64}"
    HARNESS_S="$ROOT/tests/arm64/harness/exec_arm64.S"; GCCFLAGS=""
    LDS="$ROOT/tests/arm64/harness/link_exec_arm64.ld"; LDFLAGS="--no-warn-mismatch"
    OBJFMT=elf64-littleaarch64
    QARGS=(-M virt -cpu cortex-a57 -m 512M -nographic)
    BANNER='TempleOS/AArch64: HolyC kernel up on arm64-virt, console is the PL011'
    ISA_TSV=arm64
    # asm{} at the prompt (Compiler/AsmText.HC + AsmStk_arm64.HC): a constant, a BACKWARD loop,
    # a FORWARD branch, a body under an extern prototype reading its arguments, all called from
    # one guest function; then an unknown form, RISC-V text, and another ISA's block, refused.
    ASM_LINES=('asm { Fa:: ISA arm64; movz x0, #5; ret }' \
      'asm { Fb:: ISA arm64; movz x0, #0; movz x1, #10; L: add x0, x0, x1; sub x1, x1, #1; cbnz x1, L; ret }' \
      'asm { Fc:: ISA arm64; movz x0, #1; b Sk; movz x0, #2; Sk: ret }' 'extern I64 Ad(I64 a,I64 b);' \
      'asm { Ad:: ISA arm64; add x0, x0, x1; ret }' 'I64 Ga(){return Fa*Fb+Fc+Ad(30,12);} Ga;' \
      'asm { Fd:: ISA arm64; frob x0 }' 'asm { addi a0,a0,1 }' 'asm { Fe:: ISA x86-64; ret }')
    ASM_OTHER=x86-64
    # The keep check's probe (below): AAPCS64's callee-saved x19..x28 get 0x51..0x5A, then f(), then
    # each is stored to o[]. f in x0, o in x1.
    KEEP_NAMES='x19 x20 x21 x22 x23 x24 x25 x26 x27 x28'; KEEP_WANT=10
    KEEP_ASM='asm { Kk:: ISA arm64; stp x29, x30, [sp, #-16]!; stp x19, x20, [sp, #-16]!; stp x21, x22, [sp, #-16]!; stp x23, x24, [sp, #-16]!; stp x25, x26, [sp, #-16]!; stp x27, x28, [sp, #-16]!; stp x1, x0, [sp, #-16]!; movz x19, #0x51; movz x20, #0x52; movz x21, #0x53; movz x22, #0x54; movz x23, #0x55; movz x24, #0x56; movz x25, #0x57; movz x26, #0x58; movz x27, #0x59; movz x28, #0x5A; blr x0; ldp x1, x0, [sp], #16; str x19, [x1]; str x20, [x1, #8]; str x21, [x1, #16]; str x22, [x1, #24]; str x23, [x1, #32]; str x24, [x1, #40]; str x25, [x1, #48]; str x26, [x1, #56]; str x27, [x1, #64]; str x28, [x1, #72]; ldp x27, x28, [sp], #16; ldp x25, x26, [sp], #16; ldp x23, x24, [sp], #16; ldp x21, x22, [sp], #16; ldp x19, x20, [sp], #16; ldp x29, x30, [sp], #16; ret }'
    KEEP_A='movz x0, #5'; KEEP_B='movz x2, #6'; KEEP_FAULT='brk #0'
    ASM_REPL_REG=x0; ASM_REPL_FAULT='brk'
    K3CTRL='KTRAP vec=4' ;;
  x86-64)
    NAME=x86-kernel-smoke; TDIR="$ROOT/tests/x86/kernel"; PFX="${X86_PREFIX:-x86_64-elf-}"
    QEMU="${QEMU_SYSTEM_X86:-qemu-system-x86_64}"
    # -m32 / elf_i386: the x86 boot shim is 32-bit/mode-transition code (exec_x86_64.S).
    HARNESS_S="$ROOT/tests/x86/harness/exec_x86_64.S"; GCCFLAGS="-m32"
    LDS="$ROOT/tests/x86/harness/link_exec_x86_64.ld"; LDFLAGS="-m elf_i386"
    OBJFMT=elf32-i386
    QARGS=(-M q35 -cpu max -m 512 -nographic -serial mon:stdio -display none)
    BANNER='TempleOS/x86-64: HolyC kernel up on x86-64-q35, console is COM1'
    ISA_TSV=x86-64
    ASM_LINES=('asm { Fa:: ISA x86-64; movabs rax, 5; ret }' \
      'asm { Fb:: ISA x86-64; xor eax, eax; movabs rcx, 10; L: add rax, rcx; sub rcx, 1; jne L; ret }' \
      'asm { Fc:: ISA x86-64; movabs rax, 1; jmp Sk; movabs rax, 2; Sk: ret }' 'extern I64 Ad(I64 a,I64 b);' \
      'asm { Ad:: ISA x86-64; mov rax, rdi; add rax, rsi; ret }' 'I64 Ga(){return Fa*Fb+Fc+Ad(30,12);} Ga;' \
      'asm { Fd:: ISA x86-64; frob rax }' 'asm { addi a0,a0,1 }' 'asm { Fe:: ISA arm64; ret }')
    ASM_OTHER=arm64
    # The keep check's probe: SysV's callee-saved rbx, r12..r15 (rbp is the frame pointer, which
    # recovery restores). f in rdi, o in rsi; rsi pushed twice keeps the call 16-aligned.
    KEEP_NAMES='rbx r12 r13 r14 r15'; KEEP_WANT=5
    KEEP_ASM='asm { Kk:: ISA x86-64; push rbx; push r12; push r13; push r14; push r15; push rsi; push rsi; movabs rbx, 0x51; movabs r12, 0x52; movabs r13, 0x53; movabs r14, 0x54; movabs r15, 0x55; call rdi; pop rsi; pop rsi; mov [rsi], rbx; mov [rsi+8], r12; mov [rsi+16], r13; mov [rsi+24], r14; mov [rsi+32], r15; pop r15; pop r14; pop r13; pop r12; pop rbx; ret }'
    KEEP_A='movabs rax, 5'; KEEP_B='movabs rdx, 6'; KEEP_FAULT='ud2'
    ASM_REPL_REG=rax; ASM_REPL_FAULT='invalid opcode'
    K3CTRL='KTRAP vec=6' ;;
  m68k)
    # The ladder's third arm (docs/SELF_HOST_PER_ISA.md 5.5), through K5 and the prompt. No MMU
    # in the harness, so K3's fault (and the prompt's) is an access fault on unassigned memory.
    NAME=m68k-kernel-smoke; TDIR="$ROOT/tests/m68k/kernel"; PFX="${M68K_PREFIX:-m68k-elf-}"
    QEMU="${QEMU_SYSTEM_M68K:-qemu-system-m68k}"
    HARNESS_S="$ROOT/tests/m68k/harness/exec_m68k.S"; GCCFLAGS=""
    LDS="$ROOT/tests/m68k/harness/link_exec_m68k.ld"; LDFLAGS=""
    OBJFMT=elf32-m68k
    QARGS=(-M virt -cpu m68040 -m 512M -nographic)
    BANNER='TempleOS/m68k: HolyC kernel up on m68k-virt, console is the Goldfish TTY'
    ISA_TSV=m68k
    # The same seven asm{} lines as the other arms, in GNU (MIT) 68040 text: a value comes back
    # in d0:d1 (high:low), and Ad finds its arguments on the stack, the FIRST one deepest.
    ASM_LINES=('asm { Fa:: ISA m68k; moveq #0,%d0; moveq #5,%d1; rts }' \
      'asm { Fb:: ISA m68k; moveq #0,%d0; moveq #0,%d1; moveq #10,%d2; L: add.l %d2,%d1; subq.l #1,%d2; bne.s L; rts }' \
      'asm { Fc:: ISA m68k; moveq #0,%d0; moveq #1,%d1; bra.s Sk; moveq #2,%d1; Sk: rts }' 'extern I64 Ad(I64 a,I64 b);' \
      'asm { Ad:: ISA m68k; move.l 12(%sp),%d0; move.l 16(%sp),%d1; move.l 4(%sp),%d2; move.l 8(%sp),%d3; add.l %d3,%d1; addx.l %d2,%d0; rts }' \
      'I64 Ga(){return Fa*Fb+Fc+Ad(30,12);} Ga;' \
      'asm { Fd:: ISA m68k; frob %d0 }' 'asm { addi a0,a0,1 }' 'asm { Fe:: ISA x86-64; ret }')
    # 32-bit addresses: 0x4000000000 would be address 0, which is RAM here. K3's unmapped address.
    REPL_UNMAPPED=0x60000000
    ASM_OTHER=x86-64; K3CTRL='KTRAP vec=4'
    # The keep check's probe: SysV m68k's callee-saved d2..d7, a2..a5 (a6 is the frame pointer).
    # Arguments are on the stack, the FIRST deepest: after the ten pushes f's low word is at
    # 56(sp), o's at 48(sp). A HolyC call keeps only a3..a5 (the back end uses d2..d7 and a2 as
    # scratch without saving them), so only those three are kept by a step without a fault.
    KEEP_NAMES='d2 d3 d4 d5 d6 d7 a2 a3 a4 a5'; KEEP_WANT=3
    KEEP_ASM='asm { Kk:: ISA m68k; move.l %d2,-(%sp); move.l %d3,-(%sp); move.l %d4,-(%sp); move.l %d5,-(%sp); move.l %d6,-(%sp); move.l %d7,-(%sp); move.l %a2,-(%sp); move.l %a3,-(%sp); move.l %a4,-(%sp); move.l %a5,-(%sp); move.l #0x51,%d2; move.l #0x52,%d3; move.l #0x53,%d4; move.l #0x54,%d5; move.l #0x55,%d6; move.l #0x56,%d7; movea.l #0x57,%a2; movea.l #0x58,%a3; movea.l #0x59,%a4; movea.l #0x5A,%a5; movea.l 56(%sp),%a0; jsr (%a0); movea.l 48(%sp),%a0; move.l %d2,4(%a0); move.l %d3,12(%a0); move.l %d4,20(%a0); move.l %d5,28(%a0); move.l %d6,36(%a0); move.l %d7,44(%a0); move.l %a2,52(%a0); move.l %a3,60(%a0); move.l %a4,68(%a0); move.l %a5,76(%a0); movea.l (%sp)+,%a5; movea.l (%sp)+,%a4; movea.l (%sp)+,%a3; movea.l (%sp)+,%a2; move.l (%sp)+,%d7; move.l (%sp)+,%d6; move.l (%sp)+,%d5; move.l (%sp)+,%d4; move.l (%sp)+,%d3; move.l (%sp)+,%d2; rts }'
    KEEP_A='moveq #5, %d0'; KEEP_B='moveq #6, %d2'; KEEP_FAULT='illegal'
    ASM_REPL_REG=d0; ASM_REPL_FAULT='illegal instruction' ;;
  *) echo "run_kernel_smoke: --arch arm64 | x86-64 | m68k (got '$ARCH')" >&2; exit 2 ;;
esac
OUT="$ROOT/build/kernel-smoke/$ARCH${RUN_UNIT:+-run}${REPL:+-repl}"
make -C "$ROOT" -s holyc-riscv >/dev/null || { echo "$NAME: compiler build FAILED" >&2; exit 1; }
K4IC="$ROOT/tests/arm64/kernel_k4_ic.txt"
k4lines() { LC_ALL=C tr -d '\r' <"$1" | LC_ALL=C grep -a '^parsed:\|^passes:'; }
if [ "${1:-}" = "--record-k4" ]; then
  # The golden comes from the rv64 image, never from the arm64 run it judges.
  R="$ROOT/build/kernel-smoke/k4rv"; RV="${RISCV_PREFIX:-riscv64-unknown-elf-}"
  rm -rf "$R" && mkdir -p "$R" || exit 1
  [ -f "$ROOT/build/exec/crt0.o" ] && [ -f "$ROOT/build/exec/oracle_out.o" ] \
    || { echo "record-k4: build/exec/{crt0,oracle_out}.o missing (run make kernel-exepubs-smoke)" >&2; exit 1; }
  ( cd "$ROOT" && HOLYC_QUIET=1 HOLYC_INCLUDE_ROOT="$ROOT" ./holyc-riscv tests/arm64/kernel_k4_rv64.hc \
      -o "$R/blob.bin" ) >"$R/compile.log" 2>&1 || { echo "record-k4: rv64 compile FAILED" >&2; exit 1; }
  ( cd "$R" && "${RV}objcopy" -I binary -O elf64-littleriscv \
      --rename-section .data=.data,alloc,load,code,contents,readonly blob.bin blob_in.o \
      && "${RV}ld" -T "$ROOT/tests/exec/harness/link_exepubs.ld" -nostdlib --no-warn-mismatch \
           -o kp.elf "$ROOT/build/exec/crt0.o" "$ROOT/build/exec/oracle_out.o" blob_in.o ) \
    >"$R/link.log" 2>&1 || { echo "record-k4: rv64 link FAILED" >&2; exit 1; }
  qemu-system-riscv64 -M virt -m 128M -bios none -kernel "$R/kp.elf" -nographic </dev/null >"$R/log" 2>&1 &
  p=$!
  for _ in $(seq 1 240); do LC_ALL=C grep -aq 'ORACLE \|TRAP' "$R/log" && break; sleep 0.25; done
  kill "$p" 2>/dev/null; wait "$p" 2>/dev/null
  LC_ALL=C grep -aq '^K4rv64: fails=0' "$R/log" || { echo "record-k4: the rv64 twin did not pass:" >&2; tail -5 "$R/log" >&2; exit 1; }
  { echo "# The K4 front-end walk's lines from the rv64 twin (tests/arm64/kernel_k4_rv64.hc), recorded by"
    echo "# tests/scripts/run_kernel_smoke.sh --record-k4. Every arm's K4 run must print exactly these."
    k4lines "$R/log"; } >"$K4IC"
  echo "record-k4: wrote $K4IC"; sed 's/^/  /' "$K4IC"; exit 0
fi
for t in "${PFX}gcc" "${PFX}objcopy" "${PFX}ld" "$QEMU"; do
  command -v "$t" >/dev/null || { echo "$NAME: FAIL -- $t not found (a missing tool is not a skip)" >&2; exit 1; }
done
rm -rf "$OUT" && mkdir -p "$OUT" || exit 1
# shellcheck disable=SC2086 # GCCFLAGS is empty or one flag
"${PFX}gcc" $GCCFLAGS -ffreestanding -nostdlib -c "$HARNESS_S" -o "$OUT/harness.o" \
  || { echo "$NAME: harness build FAILED" >&2; exit 1; }

# build <name> <unit>: compile and link into $OUT/<name>/kernel.elf ("COMPILE FAILED" or
# "LINK FAILED" in $OUT/<name>.log otherwise).
build() {
  local n="$1" u="$2" d="$OUT/$1"
  mkdir -p "$d"
  ( cd "$ROOT" && HOLYC_QUIET=1 HOLYC_INCLUDE_ROOT="$ROOT" HOLYC_PROTOS="$d/protos.txt" HOLYC_MAP="$d/map.txt" \
      ./holyc-riscv "$u" --target "$ARCH" -o "$d/blob.bin" ) >"$d/compile.log" 2>&1 || { echo "COMPILE FAILED" >"$OUT/$n.log"; return 1; }
  # shellcheck disable=SC2086 # LDFLAGS is one or two words
  ( cd "$d" && "${PFX}objcopy" -I binary -O "$OBJFMT" blob.bin blob_in.o \
      && "${PFX}ld" $LDFLAGS -T "$LDS" -nostdlib -o kernel.elf "$OUT/harness.o" blob_in.o ) \
    >"$d/link.log" 2>&1 || { echo "LINK FAILED" >"$OUT/$n.log"; return 1; }
}

# boot <name> <unit>: build, run; the serial log lands in $OUT/<name>.log.
# BOOT_ARGS (an array) holds extra QEMU arguments for this boot; "-" as the unit boots the
# kernel.elf that is already in $OUT/<name>.
BOOT_ARGS=()
boot() {
  local n="$1" d="$OUT/$1"
  [ "$2" = - ] || build "$1" "$2" || return 1
  # The harness halts after ORACLE or TRAP. QEMU is killed after the poll; its exit code says
  # nothing and only the log is read. (perl's alarm does NOT stop every QEMU: background + kill.)
  "$QEMU" "${QARGS[@]}" ${BOOT_ARGS[@]+"${BOOT_ARGS[@]}"} -kernel "$d/kernel.elf" </dev/null >"$OUT/$n.log" 2>&1 &
  local p=$! _
  for _ in $(seq 1 120); do
    LC_ALL=C grep -aq 'ORACLE \|TRAP halted\|^KTRAP ' "$OUT/$n.log" && break
    sleep 0.25
  done
  kill "$p" 2>/dev/null; wait "$p" 2>/dev/null
  return 0
}

# verdict <log> <rung> <oracle>: prints the first missing property, or nothing if all hold.
verdict() {
  local l="$1" k="$2" o="$3"
  LC_ALL=C grep -aq '^COMPILE FAILED\|^LINK FAILED' "$l" && { head -1 "$l"; return; }
  LC_ALL=C grep -aq '^TRAP ' "$l" && { echo "TRAP: $(LC_ALL=C grep -a '^TRAP ' "$l" | head -1)"; return; }
  LC_ALL=C grep -aq '^KTRAP ' "$l" && { LC_ALL=C grep -a '^KTRAP ' "$l" | head -1 | cut -d' ' -f1-2; return; }
  LC_ALL=C grep -aq "ORACLE 000000000000$o" "$l" || { echo "no ORACLE $o (main did not return ${k}_PASS)"; return; }
  LC_ALL=C grep -aqF "$BANNER" "$l" || { echo "banner missing"; return; }
  LC_ALL=C tr -d '\r' <"$l" | LC_ALL=C grep -aq "^$k: fails=0" || { echo "no '$k: fails=0'"; return; }
}

# check <name> <unit> <rung> <oracle> <wanted verdict, empty for a pass>
check() {
  local v
  boot "$1" "$2"
  v="$(verdict "$OUT/$1.log" "$3" "$4")"
  [ "$v" = "$5" ] && return 0
  if [ -z "$5" ]; then echo "$NAME: FAIL $1 -- $v" >&2
  else echo "$NAME: CONTROL FAIL $1 -- wanted red for '$5', got '${v:-a pass}'" >&2; fi
  sed 's/^/    /' "$OUT/$1.log" >&2
  [ -f "$OUT/$1/compile.log" ] && sed 's/^/    compile: /' "$OUT/$1/compile.log" | head -20 >&2
  return 1
}

# pin <name>: the image's import trailer must equal <tests>/kernel_<name>_imports.txt, in both
# directions. A boot proves only the names it CALLS; this catches the rest.
pin() {
  local f="$TDIR/kernel_$1_imports.txt" got want
  [ -f "$OUT/$1/blob.bin" ] || { echo "$NAME: FAIL $1 left no blob.bin to read imports from" >&2; return 1; }
  got="$(python3 -I "$ROOT/tools/blob_imports.py" "$OUT/$1/blob.bin" | tr ' ' '\n' | sed '/^$/d' | sort -u)"
  want="$(LC_ALL=C grep -v '^#' "$f" | sed '/^$/d' | sort -u)"
  [ "$got" = "$want" ] && return 0
  echo "$NAME: FAIL $1 imports differ from $f (< pinned, > image):" >&2
  diff <(echo "$want") <(echo "$got") | LC_ALL=C grep '^[<>]' | sed 's/^/    /' >&2
  return 1
}

# The prompt (Compiler/StkRepl.HC in <tests>/kernel_repl.hc): these lines are TYPED into its UART
# (CR-terminated, as a terminal sends them) once its banner is up, and the session ends at the
# last line's answer. They cover a function defined on one line and called on later ones, a
# varargs Print, planted kernel functions, a compile error, a call with one argument too many, a FAULT in a line (an unmapped read)
# followed by more lines, an unplanted kernel function, a switch, a varargs DEFINITION (argc
# and argv[] after a fixed argument, then two calls in one expression, so the run-time-sized
# argument block must be popped exactly), a NARROW fixed parameter before `...` (big-endian m68k
# must copy it to its slot's head in the varargs prologue too: it answered 2, not 902), the power operator (a call to the kernel's Pow), the
# planted F64 library (Sqrt, Sin, Pow), a line the guest BACK END refuses (the
# carry flag, IC_CARRY, as a numbered `_intern 109`, which a stack machine has no flag for; `$$` was the
# probe until IC_RIP was lowered, then the time counter IC_RDTSC, then the bit scan IC_BSF, until each
# was too: the refusal names the IC, the
# line answers 0, the next line still answers), and a
# global kept across lines: defined, changed by a function, and through a pointer; chained
# compares (1<x<5: IC_PUSH_CMP, integer, 3-long, F64 and mixed, an integer chain in a branch, and F64,
# mixed, ==, negated and 3-long F64 chains in branches, Kl's answer x1000 being the sp drift
# across them: a slot left pushed on a taken branch shows there), and 3- and 4-long chains under
# stacked temporaries (Kc/Kd/Ke: the first && must lift the next link's parked word, BSParkAbove;
# before it, (x>0)+(0<x<3<5) on 4 answered 2); C prefix casts (Kp: each digit one cast --
# (U8) masks, (I8) sign-extends, (U16) masks, a (U16 *) store reads back as two bytes on either
# endianness, (U64) of a NEGATIVE value shifts logically and compares unsigned (IC_ULESS on the
# host); each digit is 0 if its cast does nothing. Before IC_HOLYC_TYPECAST was a move in
# BackStk, Kp answered 1000); the task and CPU registers (Ff: IC_FS and IC_MOV_FS, 0x15, under a
# test's own names, since the prompt's Fs is a global of its own; a digit each for the task's pointer
# to itself through IC_FS and through IC_MOV_FS, its win_inhibit (TaskInit's
# WIG_TASK_DFT, 0x52F3FF) as four bytes and as a U32, and
# the CPU's pointer to the task, IC_MOV_GS); pointer post-steps and StrLen (Pp: IC_STRLEN under a
# test's own name SLen, 0x84, a call to the image's StrLen; *d++=*s++ copying a string, ASSIGN_PP
# and DEREF_PP on locals by value; *cp->h++ on an I16 member through a pointer, DEREF_PP NOT by
# value, sign-extended, stepping 2; *pp_w++ on a global I32 pointer, ASSIGN_PP by value, stepping 4
# and leaving the next I32 alone; *q-- and *pp_w--, the MM forms. A digit each; Pq: *cp->h++=v,
# ASSIGN_PP NOT by value; *pq_g++ on a global, DEREF_PP by value through the global's address; and
# a loop of them and SLen whose sp must not drift, Ks() x1000 as in Kl); bit strings in a branch
# (Bk: Bt and LBtr under their own `_intern`s, so the guest front end mirrors the index on m68k
# as for the kernel's; a digit each for an I16 local whose bit 8 is in its second byte, a U8
# array's bit 9, a pointer, a global with a variable index, and LBtr on a global, which OptPass4
# folded into a by-value operand: refused, and Bt(&global,8) answered FALSE on m68k; LBtr's old bit
# x1000000, taken outside the branch); Bts/Btr/Btc/LBts (Bo, also under their own `_intern`s, bit
# 9 of an I16 that has bit 10 set too, so a missing mask or a set for a complement shows): by
# value, and fused into each of BR_BTS/BR_NOT_BTS/BR_BTR/BR_NOT_BTR/BR_BTC/BR_NOT_BTC (`if (!Bts(..))`
# is BR_BTS: the branch skips the body), LBts in one keeping its lock, a digit each and Ks() drift
# x10000000; the interns that are calls to the image's own functions (Qu, BackStk.HC BSRtIntern):
# QueInit/QueIns/QueInsRev/QueRem walked in ring order with three entries (swapped arguments
# change the order), ToUpper, and Sqr/Sqrt/Abs, which have no CALL_START (3 x100000: a live 2.0
# across Sqr in a loop); and the integer ones (Iq: AbsI64, SqrI64 and SqrU64, MaxI64/MinI64, ModU64
# dividing through its pointer, SwapI64, a digit each, Max and Sqr in a loop, and Bsf/Bsr
# of a nonzero, a zero and a negative value); the frame register (Mm: GetRBP and GetRSP, calls to the
# image's Kernel/Arch/<isa>/ArchStack.HC bodies: a local lies between them, a callee's saved frame
# pointer is ours; SetRBP moves the frame register and GetRBP sees it) and `--x` in a branch
# (IC_BR_MM_ZERO/NOT_ZERO: a while loop, a U8 through a pointer wrapping to 255, an I32 * stepping
# by 4; `--q[0]`); `INT 3` (Tp, a recovered trap); GetRAX (Gx: the return register after a call,
# 43); `--*q` and `++*q` step the U8 q points at, not q (Pd, 11111: stock's front end, and this
# one's until 2026-12-21, stepped q, as `*--q`); then the
# arm's ASM_LINES (asm{} blocks run by value, and three refused).
# AsmList/AsmDoc (Compiler/StkAsmDoc.HC) over the arm's rendered catalog: the count AsmList
# reports must be the number of records in Kernel/Arch/<isa>/ArchAsmDoc.HC, and AsmDoc of the
# first record, typed in UPPER case, must print its summary; an unknown mnemonic is refused.
# A #exe{} block that declares zx (StkPubs.HC BSExeNames), then __DIR__ with no drive mounted: IsDir
# used to leave the console silent there, so the last line never answered.
ASM_DOC_HC="$ROOT/Kernel/Arch/${ISA_TSV//-/_}/ArchAsmDoc.HC"
ASM_DOC_RAW="$(LC_ALL=C sed -n 's/^  arch_asm_doc_raw = "\(.*\)";$/\1/p' "$ASM_DOC_HC")"
ASM_DOC_N="$(printf '%s' "$ASM_DOC_RAW" | tr -cd ';' | wc -c | tr -d ' ')"
ASM_DOC_MN="$(printf '%s' "$ASM_DOC_RAW" | cut -d'|' -f1)"
ASM_DOC_SUM="$(printf '%s' "$ASM_DOC_RAW" | cut -d';' -f1 | cut -d'|' -f6)"
REPL_LINES=('1+2;' 'I64 Sq(I64 a){return a*a;} Sq(12);' 'Sq(3)+1;' 'Print("hi %d\n",6*7);' \
  'StrLen("hello")+MemCmp("ab","ab",2);' '1+;' "I64 Pk(I64 *p){return *p;} Pk(${REPL_UNMAPPED:-0x4000000000});" \
  'Sq(7);' 'Nope(1);' 'Sq(1,2);' 'I64 Sw(I64 a){switch(a){case 1: return 10;} return 0;} Sw(1)+Sw(2);' \
  'I64 Va(I64 a,...){return a*100+argc*10+argv[argc-1];} Va(5,7,3);' 'Va(1,9)+Va(2,4,6,8);' \
  'I64 Vn(U8 a,...){return a*10+argc;} Vn(0x5A,1,2);' \
  'I64 Pw(I64 a){return a`2;} Pw(3);' \
  'I64 Fq(F64 d){return Sqrt(d)*1000000;} Fq(2.0);' 'I64 Fs(){return Sin(0.5)*1000000+Pow(2.0,10.0);} Fs;' \
  'public _intern 109 I64 CaP(); I64 Rb(I64 v){return CaP+v;} Rb(8)>0;' \
  'I64 gx=40;' 'I64 Ug(){gx++; return gx;} Ug+1;' 'I64 *gp=&gx; *gp+=1; gx;' \
  'I64 Ch(I64 x){return (1<x<5)*1000+(1<x<2)*100+(5>x>=3)*10+(0<x<4<9);} Ch(3)+Ch(2)*10000;' \
  'I64 Cf(F64 f){return (1.0<f<5.0)*10+(f<2<9);} Cf(1.5)+Cf(0.5)*100;' \
  'I64 Cb(I64 x){if (1<x<5) return 7; return 8;} Cb(3)*10+Cb(9);' \
  'I64 Fk(F64 f){if (-1.0<f<0.0<f+2.0) return 3; if (1.0<f<5.0) return 7; if (f<2<9) return 5; return 8;} Fk(-0.5)*1000+Fk(3.0)*100+Fk(0.5)*10+Fk(9.0);' \
  'I64 Kq(F64 f){if (1.0==f==1.0) return 1; if (!(1<f<5.0)) return 2; return 3;} Kq(1.0)*100+Kq(9.0)*10+Kq(3.0);' \
  'I64 Ks(){I64 x; return &x;} I64 Kl(){I64 i,n=0,a=Ks(); for (i=0;i<9;i++) {if (1.0<i<5.0) n++; if (!(0.0<i<3.0)) n+=10;} return (Ks()-a)*1000+n;} Kl;' \
  'I64 Kc(I64 x){return (x>0)+((x>0)+((x>0)+(0<x<3<5)));} I64 Kd(F64 f){return (f>0.0)+((f>0.0)+(0.0<f<1.0<2.0<3.0));} I64 Ke(I64 x){I64 i,n=0,a=Ks(); for (i=0;i<3;i++) n+=(x>0)+(0<x<3<5); return (Ks()-a)*1000+n;} Kc(1)*100000+Kc(4)*10000+Kd(0.5)*1000+Kd(4.0)*100+Ke(4)*10+Ke(1);' \
  'I64 Kp(I64 x){U8 b[2]; *(U16 *)b=0x1234; return ((U8)x==0xFF)*10000+((I8)(x&0xFF)==-1)*1000+((U16)(x<<12)==0xF000)*100+(b[0]+b[1]==0x46)*10+((U64)-x>>60==15 && !((U64)-x<5));} Kp(0x1FF);' \
  'class CFsT {I64 self; U32 sig; U8 i0,i1,i2,i3;}; class CFsU {I64 self; U32 sig,inh;}; class CGsT {I64 pad[7]; CFsT *seth;}; public _intern 0x15 CFsT *FsReg(); public _intern 0x15 CFsU *FsInh(); public _intern 0x17 CGsT *GsReg();' \
  'I64 Ff(){CFsT *t=FsReg; return (t->self==t)*10000+(FsReg->self==t)*1000+(FsReg->i0+FsReg->i1+FsReg->i2+FsReg->i3==0x244)*100+(FsInh->inh==0x52F3FF)*10+(GsReg->seth==t);} Ff;' \
  'class CPp {I64 pad; I16 *h;}; public _intern 0x84 I64 SLen(U8 *s);' \
  'U8 pp_b[8]; I32 *pp_w; I64 Pp(U8 *s){U8 *d=pp_b; I16 hs[3], *q; I32 ws[3]; CPp c, *cp=&c; I64 k=0, x, y, r; hs[0]=-7; hs[1]=300; hs[2]=5; ws[2]=0x12345; c.h=hs; r=(SLen(s)==5 && !SLen(""))*10000; while (*d++=*s++) k++; r+=(k==5 && d==&pp_b[6] && pp_b[4]==0x6F && !pp_b[5])*1000; x=*cp->h++; y=*cp->h++; r+=(x==-7 && y==300 && c.h==&hs[2])*100; pp_w=ws; *pp_w++=-2; *pp_w++=70000; r+=(ws[0]==-2 && ws[1]==70000 && ws[2]==0x12345 && pp_w==&ws[2])*10; q=&hs[2]; x=*q--; y=*q--; *pp_w--=11; r+=(x==5 && y==300 && q==hs && ws[2]==11 && pp_w==&ws[1]); return r;} Pp("hello");' \
  'I16 *pq_g; I64 Pq(){I16 hs[3], gs[2]; CPp c, *cp=&c; I64 i, x, r, a=Ks(); c.h=hs; *cp->h++=-9; *cp->h++=0x1234; r=(hs[0]==-9 && hs[1]==0x1234 && c.h==&hs[2])*100; gs[0]=-3; gs[1]=7; pq_g=gs; x=*pq_g++; r+=(x==-3 && *pq_g++==7 && pq_g==&gs[2])*10; for (i=0;i<3;i++) {pq_g=gs; x+=SLen("ab")+*pq_g++; c.h=hs; *cp->h++=i;} return r+(Ks()==a && x==-3+3*(2-3) && hs[0]==2)+(Ks()-a)*1000;} Pq;' \
  'public _intern 0x77 Bool Bt(U8 *f, I64 b); public _intern 0x7C Bool LBtr(U8 *f, I64 b);' \
  'I64 bt_g=0x100; I64 Bk(I64 *p, I64 i){I64 r=0, a=Ks(); U8 x[2]; I16 h=0x100; x[0]=0; x[1]=2; if (Bt(&h,8)) r+=10000; if (Bt(x,9) && !Bt(x,8)) r+=1000; if (Bt(p,3) && !Bt(p,2)) r+=100; if (Bt(&bt_g,i) && !Bt(&bt_g,i+1)) r+=10; r+=LBtr(&bt_g,8)*1000000; if (!bt_g) r++; return r+(Ks()-a)*100000;} I64 bk=8; Bk(&bk,8);' \
  'public _intern 0x78 Bool Bts(U8 *f, I64 b); public _intern 0x79 Bool Btr(U8 *f, I64 b); public _intern 0x7A Bool Btc(U8 *f, I64 b); public _intern 0x7B Bool LBts(U8 *f, I64 b);' \
  'I64 bo_g=0; I64 Bo(I64 i){I64 r=0, a=Ks(), x, k; I16 h=0x400; U8 v; v=Bts(&h,i); r+=(!v && h==0x600); x=Bt(&h,i)+Bt(&h,i-1)*2; v=Bts(&h,i); r+=(x==1 && v==1 && h==0x600)*10; k=0; if (Btr(&h,i)) k+=1; if (!Btr(&h,i)) k+=2; r+=(k==3 && h==0x400)*100; k=0; if (!Bts(&bo_g,i)) k+=1; if (!Bts(&bo_g,i)) k+=2; r+=(k==1 && bo_g==0x200)*1000; x=bo_g; k=0; if (Btc(&bo_g,i)) k=1; r+=(k && x==0x200 && !bo_g)*10000; k=0; if (!Btc(&bo_g,i+1)) k+=1; if (!Btc(&bo_g,i+1)) k+=2; r+=(k==1 && !bo_g)*100000; bo_g=0x400; if (LBts(&bo_g,i+1) && !LBts(&bo_g,i)) r+=(bo_g==0x600)*1000000; return r+(Ks()-a)*10000000;} Bo(9);' \
  'public _intern 0x80 U0 QI(I64 *h); public _intern 0x81 U0 QIn(I64 *e,I64 *p); public _intern 0x82 U0 QIr(I64 *e,I64 *s); public _intern 0x83 U0 QR(I64 *e); public _intern 0x1E I64 TU(U8 ch); public _intern 0xB2 F64 Sq2(F64 d); public _intern 0xB4 F64 Rt2(F64 d); public _intern 0xB3 F64 Ab2(F64 d);' \
  'I64 qh[2], qa[2], qb[2], qc[2]; I64 Qw(){I64 w=0, *p=qh[0]; while (p!=qh) {w=w*10+(p==qa)+(p==qb)*2+(p==qc)*3; p=*p;} return w;} I64 Qu(){I64 r=0, a=Ks(), i; QI(qh); r+=(qh[0]==qh && qh[1]==qh); QIn(qa,qh); QIn(qb,qh); QIr(qc,qh); r+=(Qw==213 && qh[1]==qc)*10; QR(qa); r+=(Qw==23 && qb[0]==qc && qc[1]==qb)*100; r+=(TU(0x71)==0x51 && TU(0x51)==0x51 && TU(0x35)==0x35)*1000; r+=(Sq2(3.0)==9.0 && Rt2(16.0)==4.0 && Ab2(-2.5)==2.5)*10000; for (i=0;i<3;i++) r+=(2.0+Sq2(i+1.0)==3.0+i*(i+2))*100000; return r+(Ks()-a)*10000000;} Qu;' \
  'public _intern 0xA9 I64 Ab3(I64 i); public _intern 0xB0 I64 Sq3(I64 i); public _intern 0xB1 U64 Sq4(U64 i); public _intern 0xAD I64 Mx(I64 a,I64 b); public _intern 0xAB I64 Mn(I64 a,I64 b); public _intern 0xAF U64 Md(U64 *q,U64 d); public _intern 0xA8 U0 Sw(I64 *a,I64 *b); public _intern 0x7E I64 Bf(I64 v); public _intern 0x7F I64 Br(I64 v);' \
  'I64 iq_a, iq_b; U64 iq_q; I64 Iq(I64 n){I64 r=0, a=Ks(), i, s=0; r+=(Ab3(-n)==n && Ab3(n)==n); r+=(Sq3(-n)==49 && Sq4(n+1)==64)*10; r+=(Mx(n,-3)==n && Mx(-3,n)==n && Mn(n,-3)==-3 && Mn(-3,n)==-3)*100; iq_q=100; r+=(Md(&iq_q,n)==2 && iq_q==14)*1000; iq_a=n; iq_b=-n; Sw(&iq_a,&iq_b); r+=(iq_a==-n && iq_b==n)*10000; for (i=0;i<3;i++) s+=1+Mx(i,1)*Sq3(i); r+=(s==12)*100000; r+=(Bf(n*16)==4 && Br(n*16)==6 && Bf(n-7)==-1 && Br(n-7)==-1 && Bf(-n)==0 && Br(-n)==63)*1000000; return r+(Ks()-a)*10000000;} Iq(7);' \
  'public _intern 0x71 U8 *GR(); public _intern 0x73 U8 *GS(); public _intern 0x72 U0 SR(U8 *d);' \
  'U8 *sx_m; I64 sx_r; I64 Sx(){sx_m=GR; SR(sx_m-0x200); sx_r=(GR==sx_m-0x200); SR(sx_m); return sx_r;} U8 **Gq(){return GR;} I64 Mm(I64 n){I64 r=0, a=Ks(), i=n, k=0, x; U8 b=2, *q=&b, **f=GR, *s=GS, **g=Gq, *xp=&x; I32 *p; while (--i) r++; r+=(i==0)*10; if (--q[0]) k+=1; if (--q[0]) k+=2; if (!--q[0]) k+=4; k+=(b==255)*8; p=8; if (--p) k+=10; if (!--p) k+=20; r+=k*100; r+=(*g==f)*100000+(s<xp<f)*1000000+(Sx==1)*10000000; return r+(Ks()-a)*100000000;} Mm(4);' \
  'I64 tp_n=5; U0 Tp(){tp_n=7; INT 3; tp_n=9;} Tp;' 'tp_n;' \
  'public _intern 0x6F I64 GX(); I64 Rv(I64 a){return a*3+1;} I64 Gx(){Rv(14); return GX;} Gx;' \
  'I64 Pd(){U8 b[3], *q=&b[1]; I64 r=0, x; b[0]=10; b[1]=20; b[2]=30; x=--*q; r+=(x==19)+(b[1]==19)*10+(q==&b[1])*100; ++*q; r+=(b[1]==20)*1000+(q==&b[1])*10000; return r;} Pd;' ${ASM_LINES[@]+"${ASM_LINES[@]}"} \
  'AsmRepl;' "$KEEP_A" 'frob' "$KEEP_FAULT" 'r' 'q' \
  'AsmList;' "AsmDoc(\"$(printf '%s' "$ASM_DOC_MN" | tr '[:lower:]' '[:upper:]')\");" 'AsmDoc("frob");' \
  '#exe{StreamPrint("I64 zx=%d;",40+ON);} zx+1;' '__DIR__;' '0x4B36;')
REPL_LAST='ans=19254'
# repl_session <name> <unit>: the transcript lands in $OUT/<name>.log.
repl_session() {
  local n="$1" d="$OUT/$1" p _
  # unit "-": the prompt image repl_session repl built
  if [ "$2" = - ]; then mkdir -p "$d" && cp "$OUT/repl/kernel.elf" "$d/kernel.elf" || return 1
  else build "$1" "$2" || return 1; fi
  rm -f "$d/in" && mkfifo "$d/in" || return 1
  "$QEMU" "${QARGS[@]}" -kernel "$d/kernel.elf" <"$d/in" >"$OUT/$n.log" 2>&1 &
  p=$!
  exec 3>"$d/in"
  for _ in $(seq 1 240); do
    LC_ALL=C grep -aq 'HolyC prompt:\|TRAP halted\|^KTRAP ' "$OUT/$n.log" && break
    sleep 0.25
  done
  # One line per prompt: a burst of every line overran m68k's UART input and lost the tail
  # (the last line never echoed). Each send waits for one more "> " than before it.
  local ln k
  for ln in "${REPL_LINES[@]}"; do
    k="$(LC_ALL=C tr -d '\r' <"$OUT/$n.log" | LC_ALL=C grep -acE '^(asm)?> ')"
    printf '%s\r' "$ln" >&3
    for _ in $(seq 1 120); do
      [ "$(LC_ALL=C tr -d '\r' <"$OUT/$n.log" | LC_ALL=C grep -acE '^(asm)?> ')" -gt "$k" ] && break
      LC_ALL=C grep -aq 'TRAP halted\|^KTRAP ' "$OUT/$n.log" && break 2
      sleep 0.1
    done
  done
  for _ in $(seq 1 240); do
    LC_ALL=C tr -d '\r' <"$OUT/$n.log" | LC_ALL=C grep -aq "^$REPL_LAST\$\|TRAP halted\|^KTRAP " && break
    sleep 0.25
  done
  exec 3>&-
  kill "$p" 2>/dev/null; wait "$p" 2>/dev/null
  return 0
}

# --repl: build the prompt image and run it on this terminal (Ctrl-A x quits QEMU).
if [ -n "$REPL" ]; then
  build repl "$TDIR/kernel_repl.hc" || { cat "$OUT/repl.log" "$OUT/repl/compile.log" >&2; exit 1; }
  [ "$REPL" = build ] && { echo "$OUT/repl/kernel.elf"; exit 0; }
  echo "$NAME: $OUT/repl/kernel.elf -- Ctrl-A x quits" >&2
  exec "$QEMU" "${QARGS[@]}" -kernel "$OUT/repl/kernel.elf"
fi

# --run <unit>: boot ONE unit on the arm and print its serial log (a development probe, not a
# gate: it asserts nothing and exits 0 whatever the log says).
if [ -n "$RUN_UNIT" ]; then
  boot run "$RUN_UNIT"; LC_ALL=C tr -d '\r' <"$OUT/run.log"
  [ -f "$OUT/run/compile.log" ] && LC_ALL=C grep -a -i 'error' "$OUT/run/compile.log" | head -20
  exit 0
fi
rc=0
check k2 "$TDIR/kernel_boot.hc" K2 4b32 "" || rc=1
check control "$TDIR/kernel_boot_control.hc" K2 4b32 "banner missing" || rc=1
if [ "${TOP_RUNG:-5}" = 2 ]; then
  pin k2 || rc=1
  [ "$rc" = 0 ] && {
    echo "$NAME: OK -- K2 (this arm's top rung so far): the HolyC kernel boots on $QEMU ${QARGS[1]};"
    echo "  its own console printed the banner, and timer, heap, StrPrint, Floor/Trunc/Round, CPUId"
    echo "  and hash checks passed (ORACLE 4b32); the control (console moved off the data register)"
    echo "  went red for the banner alone; K1: the K2 image's import list equals its pin"
  }
  exit "$rc"
fi
check k3 "$TDIR/kernel_k3.hc" K3 4b33 "" || rc=1
check k3control "$TDIR/kernel_k3_control.hc" K3 4b33 "$K3CTRL" || rc=1
if [ "${TOP_RUNG:-5}" = 3 ]; then
  pin k2 || rc=1
  pin k3 || rc=1
  [ "$rc" = 0 ] && {
    echo "$NAME: OK -- K3 (this arm's top rung so far): the HolyC kernel boots on $QEMU ${QARGS[1]}"
    echo "  (K2: banner from its own console, ORACLE 4b32; its control went red for the banner alone);"
    echo "  K3: the image's own vector table recovered an illegal instruction and an access fault,"
    echo "  jiffies tick, RVTaskSwitch and the kernel Yield switch tasks, throw/catch lands (ORACLE 4b33);"
    echo "  its control (first fault unarmed) went red for $K3CTRL from that table;"
    echo "  K1: the K2 and K3 images' import lists equal their pins"
  }
  exit "$rc"
fi
check k4 "$TDIR/kernel_k4.hc" K4 4b34 "" || rc=1
check k4control "$TDIR/kernel_k4_control.hc" K4 4b34 "no ORACLE 4b34 (main did not return K4_PASS)" || rc=1
# K4's IC lines must equal the rv64 twin's: the same front end, two ISAs, one answer.
if [ "$(k4lines "$OUT/k4.log")" != "$(LC_ALL=C grep -v '^#' "$K4IC")" ]; then
  echo "$NAME: FAIL k4 IC lines differ from the rv64 golden $K4IC:" >&2
  diff <(LC_ALL=C grep -v '^#' "$K4IC") <(k4lines "$OUT/k4.log") | sed 's/^/    /' >&2
  rc=1
fi
if [ "${TOP_RUNG:-5}" = 4 ]; then
  pin k2 || rc=1
  pin k3 || rc=1
  pin k4 || rc=1
  [ "$rc" = 0 ] && {
    echo "$NAME: OK -- K4 (this arm's top rung so far): the HolyC kernel boots on $QEMU ${QARGS[1]}"
    echo "  (K2: banner from its own console, ORACLE 4b32; its control went red for the banner alone);"
    echo "  K3: the image's own vector table recovered both faults, tasks switch, throw/catch lands"
    echo "  (ORACLE 4b33; its control went red for $K3CTRL);"
    echo "  K4: the guest front end parsed and folded 1+2*3<<2 to 25 on its own stack, IC for IC as on"
    echo "  rv64 (ORACLE 4b34); its control (no passes) went red for the missing ORACLE alone;"
    echo "  K1: the K2, K3 and K4 images' import lists equal their pins"
  }
  exit "$rc"
fi
check k5 "$TDIR/kernel_k5.hc" K5 4b35 "" || rc=1
# The guest-compiled varargs call into the kernel's Print must have printed.
if ! LC_ALL=C tr -d '\r' <"$OUT/k5.log" | LC_ALL=C grep -aq '^K5 says 42$'; then
  echo "$NAME: FAIL k5 -- the guest-compiled Print line 'K5 says 42' is missing" >&2; rc=1
fi
# Every enc row of tests/isa/<arm>.tsv (GNU as holds its bytes) assembled by the GUEST assembler
# on the arm to the same bytes: as many rows as the table has, none refused, none different.
ASM_ROWS="$(LC_ALL=C grep -c '^enc' "$ROOT/tests/isa/$ISA_TSV.tsv")"
if ! LC_ALL=C tr -d '\r' <"$OUT/k5.log" | LC_ALL=C grep -aqx "K5 asm rows: equal=$ASM_ROWS refused=0 differ=0"; then
  echo "$NAME: FAIL k5 -- want 'K5 asm rows: equal=$ASM_ROWS refused=0 differ=0':" >&2
  LC_ALL=C tr -d '\r' <"$OUT/k5.log" | LC_ALL=C grep -a '^asmrow\|^K5 asm rows' | head -20 | sed 's/^/    /' >&2; rc=1
fi
# Every signature the guest planted from prototype TEXT (Compiler/StkPubs.HC) must be the host
# compiler's own for the function this image DEFINES (HOLYC_PROTOS), and the lines must be as
# many as the guest says it planted. A prototype that disagrees with its definition, or names a
# function the image only imports, has no host line.
k5protos() {
  local l="$OUT/k5.log" h="$OUT/k5/protos.txt" g n bad=0
  [ -s "$h" ] || { echo "no host signatures ($h)"; return; }
  g="$(LC_ALL=C tr -d '\r' <"$l" | LC_ALL=C grep -a '^proto ')"
  n="$(LC_ALL=C tr -d '\r' <"$l" | LC_ALL=C sed -n 's/^K5 pubs: planted=\([0-9]*\) bad=0$/\1/p')"
  [ -n "$n" ] && [ "$n" -gt 0 ] || { echo "no 'K5 pubs: planted=N bad=0' line"; return; }
  [ "$(printf '%s\n' "$g" | sed '/^$/d' | wc -l | tr -d ' ')" = "$n" ] \
    || { echo "$n planted but $(printf '%s\n' "$g" | sed '/^$/d' | wc -l | tr -d ' ') proto lines"; return; }
  while IFS= read -r x; do
    [ -z "$x" ] && continue
    LC_ALL=C grep -qxF "$x" "$h" && continue
    echo "guest '$x' != host '$(LC_ALL=C grep "^proto $(echo "$x" | cut -d' ' -f2) " "$h")'"; bad=1
  done <<<"$g"
  [ "$bad" = 0 ] || return
}
v="$(k5protos)"
[ -z "$v" ] || { echo "$NAME: FAIL k5 planted signatures -- $v" >&2; rc=1; }
# The prompt: every answer in order, the Print line, TWO faults reported and the prompt still
# answering after it, and all three compile errors reported (one is a call with an argument too many).
# A line whose compile failed answers 0 (ExePutS's catch); the faulting line answers nothing.
# Tp's `INT 3` (IC_LINT, the trap word) is the second fault: tp_n answers 7 (9 = it ran as a nop,
# 0 = refused).
# The asm lines: five definitions answer 0, Ga = 5*55+1+42, each refused block answers 0.
REPL_ANS='ans=3 ans=144 ans=10 ans=5 ans=0 ans=49 ans=0 ans=0 ans=10 ans=523 ans=357 ans=902 ans=9 ans=1414213 ans=480449 ans=0 ans=0 ans=42 ans=42 ans=10011011 ans=111 ans=78 ans=3758 ans=123 ans=73 ans=433236 ans=11111 ans=0 ans=11111 ans=0 ans=11111 ans=111 ans=0 ans=1011111 ans=0 ans=1111111 ans=0 ans=311111 ans=0 ans=1111111 ans=0 ans=11103913 ans=7 ans=43 ans=11111 ans=0 ans=0 ans=0 ans=0 ans=0 ans=318 ans=0 ans=0 ans=0 ans=42 ans=19254'
repl_verdict() {
  local t
  t="$(LC_ALL=C tr -d '\r' <"$1")"
  LC_ALL=C grep -aq '^COMPILE FAILED\|^LINK FAILED' <<<"$t" && { head -1 "$1"; return; }
  LC_ALL=C grep -aq '^KTRAP \|TRAP halted' <<<"$t" && { echo "the image trapped"; return; }
  local np
  np="$(LC_ALL=C sed -n 's/^#define BS_PUBS_KERNEL \([0-9]*\).*/\1/p' "$ROOT/Compiler/StkPubs.HC")"
  LC_ALL=C grep -aq "TempleOS/$ARCH HolyC prompt: .*($np kernel functions)$" <<<"$t" \
    || { echo "no prompt banner with all $np kernel functions planted (Compiler/StkPubs.HC BS_PUBS_KERNEL)"; return; }
  [ "$(LC_ALL=C grep -ao '^ans=[-0-9]*' <<<"$t" | tr '\n' ' ' | sed 's/ $//')" = "$REPL_ANS" ] \
    || { echo "answers '$(LC_ALL=C grep -ao '^ans=[-0-9]*' <<<"$t" | tr '\n' ' ')' want '$REPL_ANS'"; return; }
  LC_ALL=C grep -aqx 'hi 42' <<<"$t" || { echo "no 'hi 42' from the guest-compiled Print"; return; }
  [ "$(LC_ALL=C grep -ac '^\*\*\* fault in that line -- back at the prompt$' <<<"$t")" = 2 ] \
    || { echo "not exactly two recovered faults (Pk's load, Tp's INT)"; return; }
  LC_ALL=C grep -aq 'Missing expression' <<<"$t" || { echo "no compile error for '1+;'"; return; }
  LC_ALL=C grep -aq 'Undefined identifier' <<<"$t" || { echo "no compile error for 'Nope(1);'"; return; }
  LC_ALL=C grep -aq "Fun 'Sq' wants 1 args, more given" <<<"$t" || { echo "no too-many-arguments error for 'Sq(1,2);'"; return; }
  LC_ALL=C grep -aq 'no lowering for IC CARRY (not lowered yet)' <<<"$t" || { echo "no back-end refusal for IC_CARRY"; return; }
  LC_ALL=C grep -aq "no $ARCH encoder for this form (frob with 1 operand(s))" <<<"$t" || { echo "no refusal of the unknown asm form"; return; }
  LC_ALL=C grep -aq "asm{} on $ARCH: the block must start \`Name::\`" <<<"$t" || { echo "no refusal of the unlabelled (RISC-V) asm block"; return; }
  LC_ALL=C grep -aq "Fe is $ASM_OTHER code, and this compiler emits $ARCH" <<<"$t" || { echo "no refusal of the other ISA's asm block"; return; }
  [ "$ASM_DOC_N" -gt 0 ] && [ -n "$ASM_DOC_MN" ] || { echo "no records read from $ASM_DOC_HC"; return; }
  LC_ALL=C grep -aqx "AsmList: $ASM_DOC_N $ARCH mnemonics -- AsmDoc(\"<mnemonic>\"); for one" <<<"$t" \
    || { echo "no 'AsmList: $ASM_DOC_N $ARCH mnemonics' line"; return; }
  LC_ALL=C grep -aqxF "     $ASM_DOC_MN - $ASM_DOC_SUM" <<<"$t" || { echo "AsmDoc did not print '$ASM_DOC_MN - $ASM_DOC_SUM'"; return; }
  LC_ALL=C grep -aqF "AsmDoc: unknown 'frob' on $ARCH" <<<"$t" || { echo "AsmDoc did not refuse 'frob'"; return; }
  # AsmRepl (Compiler/StkAsmRepl.HC): the changed register by name, the assembler's own refusal,
  # a fault named and recovered, every register on `r`, and `q` back to HolyC (the answers after
  # it are the HolyC prompt's, checked above).
  LC_ALL=C grep -aqx "asm> $KEEP_A" <<<"$t" || { echo "AsmRepl: no 'asm> ' prompt echoing '$KEEP_A'"; return; }
  LC_ALL=C grep -aqx "  $ASM_REPL_REG=5" <<<"$t" || { echo "AsmRepl: '$KEEP_A' did not print '$ASM_REPL_REG=5'"; return; }
  LC_ALL=C grep -aqxF "  ? line 1: 'frob': no $ARCH encoder for this form (frob with 0 operand(s))" <<<"$t" \
    || { echo "AsmRepl: no one-line refusal of 'frob'"; return; }
  LC_ALL=C grep -aqE "^  FAULT [0-9A-F]+: $ASM_REPL_FAULT -- registers as before the line$" <<<"$t" \
    || { echo "AsmRepl: '$KEEP_FAULT' did not print a FAULT naming '$ASM_REPL_FAULT'"; return; }
  LC_ALL=C grep -aqE "^  $ASM_REPL_REG=5  " <<<"$t" || { echo "AsmRepl: 'r' did not list $ASM_REPL_REG=5 (kept across the fault)"; return; }
  LC_ALL=C grep -aqx '  back to HolyC (AsmRepl; returns, with the registers kept)' <<<"$t" || { echo "AsmRepl: 'q' did not leave"; return; }
}
repl_session repl "$TDIR/kernel_repl.hc"
v="$(repl_verdict "$OUT/repl.log")"
[ -z "$v" ] || { echo "$NAME: FAIL repl -- $v" >&2; sed 's/^/    /' "$OUT/repl.log" >&2; rc=1; }
# T4 (docs/SELF_HOST_PER_ISA.md section 9): the T3 scripted session, NATIVELY on the same prompt
# image. tools/asm_tether.py --native types each line of tests/tether/<arm>.script as
# AsmStkStep("<line>") (Compiler/StkAsmStep.HC): the GUEST assembler assembles it, the stepper
# runs it with the register context, and the same checker asserts the exact changed set.
# CONTROL: AsmStkBoot(1) drops one register on store; the script must go red NAMING it.
case "$ARCH" in arm64) NATIVE_DROP=x1 ;; x86-64) NATIVE_DROP=rcx ;; m68k) NATIVE_DROP=d1 ;; esac
NATIVE_STEPS=""
if python3 -I "$ROOT/tools/asm_tether.py" "$ISA_TSV" --native "$OUT/repl/kernel.elf" \
     --script "$ROOT/tests/tether/$ISA_TSV.script" >"$OUT/native.log" 2>&1; then
  NATIVE_STEPS="$(sed -n 's/.*OK -- \([0-9]*\) step(s).*/\1/p' "$OUT/native.log")"
else
  echo "$NAME: FAIL T4 native asm session:" >&2; sed 's/^/    /' "$OUT/native.log" >&2; rc=1
fi
if python3 -I "$ROOT/tools/asm_tether.py" "$ISA_TSV" --native "$OUT/repl/kernel.elf" \
     --script "$ROOT/tests/tether/$ISA_TSV.script" --control >"$OUT/native.control.log" 2>&1; then
  echo "$NAME: CONTROL FAIL T4 -- a stepper that drops $NATIVE_DROP passes the script" >&2; rc=1
elif ! grep -q "FAIL .*expected .*\b$NATIVE_DROP=" "$OUT/native.control.log"; then
  echo "$NAME: CONTROL FAIL T4 -- red WITHOUT naming $NATIVE_DROP:" >&2; sed 's/^/    /' "$OUT/native.control.log" >&2; rc=1
fi
# AsmRepl's FULL SCREEN (Compiler/StkAsmReplUi.HC), same prompt image. The repl session above is a
# pipe, which never answers the size probe, so it only sees the plain mode; tests/scripts/
# check_stk_asm_ui.py is a small VT100 on a pty and asserts the cells and colours a person sees. Seven
# sessions at once: 25x80 (panes above), 50x160 (a sidebar), 25x102 (a sidebar and a narrow text column), a terminal that never answers (plain, no escapes after the
# probe, typed-ahead input intact), one too small for the panes, and two CONTROLS, a terminal that
# ignores the scroll region and, for the sidebar, one that ignores the erase to end of line: each must go
# red NAMING what broke the panes: the listing, and for the sidebar a line on a full screen.
asm_ui() {
  local log="$OUT/asm_ui.$1.log"; shift
  python3 -I "$ROOT/tests/scripts/check_stk_asm_ui.py" "$@" "$ARCH" "$OUT/repl/kernel.elf" \
    -- "$QEMU" "${QARGS[@]}" >"$log" 2>&1
}
UI_RUNS=(full wide plain small narrow control control-side); UI_PIDS=()
asm_ui full & UI_PIDS+=($!)
asm_ui wide --size 50x160 & UI_PIDS+=($!)
asm_ui plain --no-answer & UI_PIDS+=($!)
asm_ui small --small & UI_PIDS+=($!)
asm_ui narrow --narrow & UI_PIDS+=($!)
asm_ui control --no-region & UI_PIDS+=($!)
asm_ui control-side --size 50x160 --no-erase & UI_PIDS+=($!)
for i in 0 1 2 3 4 5 6; do
  if wait "${UI_PIDS[$i]}"; then ui=0; else ui=1; fi
  if [[ "${UI_RUNS[$i]}" = control* ]]; then
    want='a long listing scrolls below the panes'
    [ "${UI_RUNS[$i]}" = control-side ] && want='a line on a full screen leaves the panes as they were'
    if [ "$ui" = 0 ]; then
      echo "$NAME: CONTROL FAIL asm-ui ${UI_RUNS[$i]} -- a terminal without a scroll region, or without an erase, passes" >&2; rc=1
    elif ! grep -q "FAIL $want" "$OUT/asm_ui.${UI_RUNS[$i]}.log"; then
      echo "$NAME: CONTROL FAIL asm-ui ${UI_RUNS[$i]} -- red WITHOUT naming '$want':" >&2; sed 's/^/    /' "$OUT/asm_ui.${UI_RUNS[$i]}.log" >&2; rc=1
    fi
  elif [ "$ui" != 0 ]; then
    echo "$NAME: FAIL asm-ui ${UI_RUNS[$i]}:" >&2; sed 's/^/    /' "$OUT/asm_ui.${UI_RUNS[$i]}.log" >&2; rc=1
  fi
done
# EVERY LINE `p` SHOWS, typed as printed at `asm> ` in one boot with the registers carried: none may
# stop the CPU, be refused, fault unless its try row says so, or lose the scratch register or sp.
# Then lines that halt, loop or run away, which must each FAULT and leave the prompt working.
# The CONTROL takes the training wheels off (`wheels off`), types the arm's halt instruction, and must
# go red naming it.
asm_examples() {
  python3 -I "$ROOT/tests/scripts/check_stk_asm_examples.py" "$@" "$ARCH" "$OUT/repl/kernel.elf" -- "$QEMU" "${QARGS[@]}"
}
asm_examples --control >"$OUT/asm_examples.control.log" 2>&1 & exctl=$!
# `u` AND `t` (Compiler/StkAsmDis.HC): GNU as and objdump judge every line `u` prints, for the table
# rows, for kernel functions with every shape of instruction in the image, and for code compiled at the
# prompt; `t` steps functions to the answer a call gives. The CONTROL judges each text against another
# line's bytes and must go red saying what the bytes are.
asm_dis() {
  python3 -I "$ROOT/tests/scripts/check_stk_asm_dis.py" "$@" "$ARCH" "$OUT/repl/kernel.elf" "$OUT/repl/map.txt" \
    -- "$QEMU" "${QARGS[@]}"
}
asm_dis >"$OUT/asm_dis.log" 2>&1 & dis=$!
asm_dis --control >"$OUT/asm_dis.control.log" 2>&1 & disctl=$!
if ! asm_examples >"$OUT/asm_examples.log" 2>&1; then
  echo "$NAME: FAIL asm-examples:" >&2; sed 's/^/    /' "$OUT/asm_examples.log" >&2; rc=1
fi
if ! wait "$dis"; then
  echo "$NAME: FAIL asm-dis:" >&2; sed 's/^/    /' "$OUT/asm_dis.log" >&2; rc=1
fi
if wait "$disctl"; then
  echo "$NAME: CONTROL FAIL asm-dis -- texts judged against other instructions' bytes pass" >&2; rc=1
elif ! grep -q "FAIL .*[0-9A-F]: [0-9A-F]* is '.*\`u\` says" "$OUT/asm_dis.control.log"; then
  echo "$NAME: CONTROL FAIL asm-dis -- red WITHOUT naming an instruction:" >&2; sed 's/^/    /' "$OUT/asm_dis.control.log" >&2; rc=1
fi
if wait "$exctl"; then
  echo "$NAME: CONTROL FAIL asm-examples -- a session that halts the CPU passes" >&2; rc=1
elif ! grep -Eq "FAIL no prompt after '(stop #0x2000|hlt|wfi)'" "$OUT/asm_examples.control.log"; then
  echo "$NAME: CONTROL FAIL asm-examples -- red WITHOUT naming the halt:" >&2; sed 's/^/    /' "$OUT/asm_examples.control.log" >&2; rc=1
fi
# THE LINE EDITOR at the HolyC prompt (Compiler/StkRepl.HC), the same way and after the seven above
# (each session is a QEMU polling its UART, a whole CPU): arrows, Tab, a line wider than the screen,
# Ctrl-C, a block; a terminal that never answers; and the CONTROL, one that lies about its width.
UI_RUNS=(holyc silent lie); UI_PIDS=()
asm_ui holyc --holyc & UI_PIDS+=($!)
asm_ui silent --holyc-silent & UI_PIDS+=($!)
asm_ui lie --lie & UI_PIDS+=($!)
for i in 0 1 2; do
  if wait "${UI_PIDS[$i]}"; then ui=0; else ui=1; fi
  if [ "${UI_RUNS[$i]}" = lie ]; then
    if [ "$ui" = 0 ]; then
      echo "$NAME: CONTROL FAIL editor -- a terminal that lies about its width passes" >&2; rc=1
    elif ! grep -q 'FAIL .*the wrapped line to be redrawn on one row' "$OUT/asm_ui.lie.log"; then
      echo "$NAME: CONTROL FAIL editor -- red WITHOUT naming the wide line:" >&2; sed 's/^/    /' "$OUT/asm_ui.lie.log" >&2; rc=1
    fi
  elif [ "$ui" != 0 ]; then
    echo "$NAME: FAIL editor ${UI_RUNS[$i]}:" >&2; sed 's/^/    /' "$OUT/asm_ui.${UI_RUNS[$i]}.log" >&2; rc=1
  fi
done
# KEEP and REFUSE: what T4's script cannot see, on the same prompt image.
# KEEP: a step that faults must hand its caller back the callee-saved registers a step without a
# fault does. The probe Kk (KEEP_ASM, asm at the prompt) loads 0x51.. into the arm's callee-saved
# registers, calls f, and stores what they hold after it. Kn runs a good line, Kf a faulting one;
# Kr prints "KEEP kept=<registers Kn kept>" plus " lost<i>" for each of those Kf did not. A fault
# leaves the LINE's values in them; only AsmStkUnpark (Kernel/Arch/<isa>/ArchAsmStk.HC), reading
# what the wrapper parked, puts them back -- and it must run before any call, as the parked block
# is dead stack after recovery (a Disarm call first lost r12/r13 on x86-64, x20/x21/x23 on arm64).
# kn and kf are zeroed first: a prompt global is heap memory as it was, and m68k's probe stores
# only the low half of each slot, so a reused block read as lost registers.
# PASS: "KEEP kept=$KEEP_WANT" with no lost register, and two F lines (both Kf steps faulted).
# CONTROL, same session: AsmStkBoot(2) unparks again from a zeroed parked block;
# the line must go red, naming a register. REFUSE: a line the guest assembler refuses ("A
# refused") between two good lines leaves the context exactly as before it, and the NEXT line
# runs its own text (KEEP_B, which changes the state; a rerun of KEEP_A would not).
REPL_N=${#REPL_LINES[@]}
REPL_LINES=('extern U0 Kk(U8 *f,I64 *o);' "$KEEP_ASM" 'I64 kn[10];' 'I64 kf[10];' 'I64 kc=0;' \
  'I64 ki; for (ki=0;ki<10;ki++) {kn[ki]=0; kf[ki]=0;}' \
  "U0 Kn(){AsmStkBoot; AsmStkStep(\"$KEEP_A\");}" "U0 Kf(){AsmStkBoot(kc); AsmStkStep(\"$KEEP_FAULT\");}" \
  'U0 Kr(){I64 i,k=0; Print("KEEP"); for (i=0;i<10;i++) if (kn[i]==0x51+i) {k++; if (kf[i]!=0x51+i) Print(" lost%d",i);} Print(" kept=%d\n",k);}' \
  'Kk(&Kn,kn); Kk(&Kf,kf); Kr;' 'kc=2; Kk(&Kf,kf); Kr;' \
  "U0 Ka(){AsmStkBoot; AsmStkStep(\"$KEEP_A\"); Print(\"REFUSE\\n\"); AsmStkStep(\"frob\"); AsmStkStep(\"$KEEP_B\");}" 'Ka;' '0x4B37;')
REPL_LAST='ans=19255'
repl_session keep -
# lost_names "<KEEP line>": the registers its lost<i> name (KEEP_NAMES order)
lost_names() {
  local names i s=""
  read -r -a names <<<"$KEEP_NAMES"
  while read -r i; do [ -n "$i" ] && s="$s ${names[$i]}"; done < <(LC_ALL=C grep -o 'lost[0-9]' <<<"$1" | cut -c5-)
  echo "${s# }"
}
keep_verdict() {
  local t k c s
  t="$(LC_ALL=C tr -d '\r' <"$OUT/keep.log")"
  LC_ALL=C grep -aq '^KTRAP \|TRAP halted' <<<"$t" && { echo "the image trapped"; return; }
  LC_ALL=C grep -aqx "$REPL_LAST" <<<"$t" || { echo "no $REPL_LAST: the session did not finish"; return; }
  [ "$(LC_ALL=C grep -ac '^F ' <<<"$t")" = 2 ] || { echo "not two F lines: a Kf step did not fault"; return; }
  k="$(LC_ALL=C grep -a '^KEEP' <<<"$t" | sed -n 1p)"; c="$(LC_ALL=C grep -a '^KEEP' <<<"$t" | sed -n 2p)"
  [ "$k" = "KEEP kept=$KEEP_WANT" ] || { echo "want 'KEEP kept=$KEEP_WANT', got '$k' (lost: $(lost_names "$k"))"; return; }
  [ -n "$(lost_names "$c")" ] || { echo "CONTROL: AsmStkBoot(2) overwrote the parked registers and none came back wrong: '$c'"; return; }
  # REFUSE: the S lines after "REFUSE": [0] after KEEP_A, then "A refused" and [1], then [2] after KEEP_B.
  s="$(awk '/^REFUSE$/{f=1} f' <<<"$t")"
  LC_ALL=C grep -aqx 'A refused' <<<"$s" || { echo "REFUSE: no 'A refused' for frob"; return; }
  local s0 s1 s2
  s0="$(awk '/^TETHER /{n++} n==4' <<<"$t" | LC_ALL=C grep -a '^S ' | sed -n 2p)"
  s1="$(LC_ALL=C grep -a '^S ' <<<"$s" | sed -n 1p)"; s2="$(LC_ALL=C grep -a '^S ' <<<"$s" | sed -n 2p)"
  [ -n "$s0" ] && [ "$s1" = "$s0" ] || { echo "REFUSE: the context changed across the refused line: '$s0' -> '$s1'"; return; }
  [ -n "$s2" ] && [ "$s2" != "$s1" ] || { echo "REFUSE: the line after the refusal did not run its own text: '$s2'"; return; }
}
KEEP_CTRL_LOST=""
v="$(keep_verdict)"
[ -z "$v" ] || { echo "$NAME: FAIL keep -- $v" >&2; sed 's/^/    /' "$OUT/keep.log" >&2; rc=1; }
[ -z "$v" ] && KEEP_CTRL_LOST="$(lost_names "$(LC_ALL=C tr -d '\r' <"$OUT/keep.log" | LC_ALL=C grep -a '^KEEP' | sed -n 2p)")"
check k5control "$TDIR/kernel_k5_control.hc" K5 4b35 "$K3CTRL" || rc=1
# The big-endian rules (docs/MULTIARCH.md M12b/c/d) in the GUEST front end, big-endian arms only:
# kernel_k5_no_m12<r>.hc turns ONE rule off (Compiler/PrsExp.HC CMP_NO_M12<R>). Its own k5 line
# must answer the unmirrored byte view, EXACTLY (not merely "not want": a compile error differs
# too), and the other two rules' lines must stay ok.
# be_control <r> <its line> <the byte-view answer> <the other two lines>
be_control() {
  local n="k5nom12$1" l t o
  boot "$n" "$TDIR/kernel_k5_no_m12$1.hc"
  l="$OUT/$n.log"
  t="$(LC_ALL=C tr -d '\r' <"$l")"
  if LC_ALL=C grep -aq '^COMPILE FAILED\|^LINK FAILED' <<<"$t"; then head -1 "$l"; return; fi
  LC_ALL=C grep -aq "^k5 $2: got $3 want " <<<"$t" \
    || { echo "line $2 is not the byte view $3: $(LC_ALL=C grep -a "^k5 $2:" <<<"$t")"; return; }
  for o in $4; do
    LC_ALL=C grep -aq "^k5 $o: .* ok$" <<<"$t" || { echo "line $o is not ok: $(LC_ALL=C grep -a "^k5 $o:" <<<"$t")"; return; }
  done
  LC_ALL=C grep -aq '^K5: fails=1 bad=1 ' <<<"$t" || echo "not exactly one bad line"
}
BE_RULES=""
if [ "$ARCH" = m68k ]; then
  # M12b: Bts on an I64, U32 element, U16 lands in the HIGH bytes; M12c: v.u8[0] reads 0x11;
  # M12d: U16 class members at their declared offsets read 0x12 as `lo`.
  for c in "b 41 580964489906683904 43 45" "c 45 147173098513 41 43" "d 43 1450718226 41 45"; do
    read -r br bl bv bo1 bo2 <<<"$c"
    v="$(be_control "$br" "$bl" "$bv" "$bo1 $bo2")"
    [ -z "$v" ] || { echo "$NAME: CONTROL FAIL k5 without M12$br -- $v" >&2; sed 's/^/    /' "$OUT/k5nom12$br.log" >&2; rc=1; }
  done
  BE_RULES=1
fi
# The disk (m68k only so far): Kernel/BlkDev/DskVirtioMmio2.HC against an image disk_img.py wrote.
# PASS needs "DISK: fails=0" (all 3001 sectors read as the host wrote them, the capacity, an I/O
# error one past the end, one sector written), ORACLE 4b44, no guest error logged by QEMU's device
# models, AND the host finding exactly that one sector changed in the file. CONTROL: the request's
# sector number left in the CPU's byte order must fail at sector 1 with the device's I/O error, and
# disk_img.py must call its untouched image unwritten, which proves the host half can go red. With
# no disk attached, init must answer -1.
#
# The file system on it: kernel_files.hc runs tests/kernel/files_body.hc (the kernel's own RedSea,
# which rv64 runs too, in kernel-virtiofs-smoke) on an image the host seeded and, with the same
# kernel.elf, on a blank one it must format. PASS needs "FILES: fails=0", ORACLE 4b46, AND
# tests/kernel/redsea_img.py, its own reader of the little-endian format, finding the exact tree,
# contents, dates and allocation bitmap. Seen red: the dir records left in the CPU's order, and the
# bitmap indexed as U32s (docs/SELF_HOST_PER_ISA.md 5.5).
img_args() {
  BOOT_ARGS=(-drive "file=$OUT/$1.img,if=none,format=raw,id=d0" -device "virtio-blk-device,drive=d0"
    -d guest_errors -D "$OUT/$1.qemu")
}
qemu_quiet() {
  [ -s "$OUT/$1.qemu" ] || return 0
  echo "$NAME: FAIL $1 -- QEMU logged guest errors:" >&2; head -5 "$OUT/$1.qemu" >&2; return 1
}
# A .BIN module on it: kernel_bin.hc packs one with the compiler's header and patch-table writers,
# FileWrites it, Loads it and calls its exports; check-bin compares every byte of the file with the
# module built on the host from the format. PASS needs both. CONTROL: header integers in the CPU's
# order -- Load must throw BinModul and the host must name the header bytes.
# files <seed|blank> <unit, or - for the kernel.elf already built> <the disk the guest must say it saw>
files() {
  local n="files$1" v
  python3 -I "$ROOT/tests/kernel/redsea_img.py" "$1" "$OUT/$n.img" >/dev/null || return 1
  img_args "$n"
  if [ "$2" = - ]; then mkdir -p "$OUT/$n" && cp "$OUT/filesseed/kernel.elf" "$OUT/$n/kernel.elf" || return 1; fi
  check "$n" "$2" FILES 4b46 "" || return 1
  disk_has "$n" "FILES: $3 disk" || { echo "$NAME: FAIL $n -- the guest did not see a $3 disk" >&2; return 1; }
  v="$(python3 -I "$ROOT/tests/kernel/redsea_img.py" "check-$1" "$OUT/$n.img" | tail -1; exit "${PIPESTATUS[0]}")" \
    || { echo "$NAME: FAIL $n -- the host reads the image back: $v" >&2; return 1; }
  qemu_quiet "$n"
}
disk_args() {
  python3 -I "$TDIR/disk_img.py" make "$OUT/$1.img" || return 1
  img_args "$1"
}
disk_has() { LC_ALL=C tr -d '\r' <"$OUT/$1.log" | LC_ALL=C grep -aqx "$2"; }
DISK_DONE=""
if [ "$ARCH" = m68k ]; then
  disk_args disk || rc=1
  if check disk "$TDIR/kernel_disk.hc" DISK 4b44 ""; then
    v="$(python3 -I "$TDIR/disk_img.py" check "$OUT/disk.img")" \
      || { echo "$NAME: FAIL disk -- the host reads the image back: $v" >&2; rc=1; }
    qemu_quiet disk || rc=1
  else rc=1; fi
  files seed "$TDIR/kernel_files.hc" seeded || rc=1
  files blank - blank || rc=1
  # bin <name> <unit> <wanted guest verdict> <wanted host verdict> [<rung> <oracle> <host check>]
  bin() {
    local v
    python3 -I "$ROOT/tests/kernel/redsea_img.py" blank "$OUT/$1.img" || return 1
    img_args "$1"
    check "$1" "$2" "${5:-BIN}" "${6:-4b42}" "$3" || return 1
    v="$(python3 -I "$ROOT/tests/kernel/redsea_img.py" "${7:-check-bin}" "$OUT/$1.img" 2>&1 | tail -1)"
    [ "$v" = "$4" ] || { echo "$NAME: FAIL $1 -- the host on its BINs: '${v:-as the format says}', want '${4:-as the format says}'" >&2; return 1; }
    qemu_quiet "$1"
  }
  bin bin "$TDIR/kernel_bin.hc" "" "" || rc=1
  bin bincontrol "$TDIR/kernel_bin_control.hc" "no ORACLE 4b42 (main did not return BIN_PASS)" \
    "Mod.BIN: 10 bytes differ, first at 4" || rc=1
  disk_has bincontrol 'BIN: Load threw BinModul' \
    || { echo "$NAME: CONTROL FAIL bin -- Load did not refuse a header in the CPU's byte order" >&2; rc=1; }
  # Modules the GUEST compiles with Cmp (BackStk.HC, AOT), Loads and calls. CONTROL: a store to a
  # module's global through its bare module offset still compiles, and only the read from outside
  # the module sees it.
  bin aot "$TDIR/kernel_aot.hc" "" "" AOT 4b41 check-aot || rc=1
  bin aotcontrol "$TDIR/kernel_aot_control.hc" "no ORACLE 4b41 (main did not return AOT_PASS)" "" AOT 4b41 check-aot || rc=1
  disk_has aotcontrol 'AOT: two_g after TwoMul is 5, want C' \
    || { echo "$NAME: CONTROL FAIL aot -- the control's store did not miss the module's global" >&2; rc=1; }
  # CONTROL: the compiling image's helper addresses in the module, no import. That image Loads it, so
  # every answer is right; the host must miss exactly the helpers' imports in the file.
  bin aotrtcontrol "$TDIR/kernel_aot_rt_control.hc" "" \
    "Rt.BIN: imports used [('M68BsDivMod', 0), ('M68BsF2I', 0), ('M68BsI2F', 0), ('bs_m68k_tsc', 0)]" AOT 4b41 check-aot || rc=1
  disk_args diskcontrol || rc=1
  check diskcontrol "$TDIR/kernel_disk_control.hc" DISK 4b44 "no ORACLE 4b44 (main did not return DISK_PASS)" || rc=1
  disk_has diskcontrol 'DISK: sector 1 status 1' \
    || { echo "$NAME: CONTROL FAIL disk -- a sector number in the CPU's order did not fail as 'DISK: sector 1 status 1'" >&2
         sed 's/^/    /' "$OUT/diskcontrol.log" >&2; rc=1; }
  v="$(python3 -I "$TDIR/disk_img.py" check "$OUT/diskcontrol.img")" || true
  [ "$v" = "sector 515 was never written" ] \
    || { echo "$NAME: CONTROL FAIL disk -- the control's image: '${v:-accepted as written}'" >&2; rc=1; }
  BOOT_ARGS=()
  mkdir -p "$OUT/nodisk" && cp "$OUT/disk/kernel.elf" "$OUT/nodisk/kernel.elf" && boot nodisk -
  disk_has nodisk 'DISK: init -1, 0 sectors, registers at 0' \
    || { echo "$NAME: FAIL nodisk -- init without a disk did not answer -1" >&2; sed 's/^/    /' "$OUT/nodisk.log" >&2; rc=1; }
  DISK_DONE=1
fi
[ "$ARCH" != arm64 ] && { pin k2 || rc=1; }
pin k3 || rc=1
pin k4 || rc=1
pin k5 || rc=1
pin repl || rc=1
if [ "$rc" = 0 ]; then
  echo "$NAME: OK -- the HolyC kernel boots on $QEMU ${QARGS[1]}; its own console printed the"
  echo "  banner, and timer, heap, StrPrint and hash checks passed (ORACLE 4b32); the control"
  echo "  (console moved off the data register) went red for the banner alone"
  echo "  K3: the image's own vector recovered a breakpoint-class trap and a translation fault,"
  echo "  jiffies tick, RVTaskSwitch and the kernel Yield switch tasks, throw/catch lands (ORACLE 4b33);"
  echo "  its control (first fault unarmed) went red for $K3CTRL from that vector"
  echo "  K4: the guest front end parsed and folded 1+2*3<<2 to 25 on its own stack, IC for IC as on"
  echo "  rv64 (ORACLE 4b34); its control (passes skipped) went red for the ORACLE alone"
  echo "  K5: the guest compiler emitted $ARCH and ran it: 46 lines (loops, 8-argument and nested"
  echo "  calls, pointers, globals, switch, F64, calls through a pointer and to an extern, narrow types, unsigned, ++/--, varargs Print, host callees with 8 arguments,"
  echo "  a narrow return and a guest function pointer, compile errors) agree with their"
  echo "  host-compiled twins (ORACLE 4b35); the $(LC_ALL=C tr -d '\r' <"$OUT/k5.log" | LC_ALL=C grep -ac '^proto ') functions it planted from prototype text"
  echo "  carry the host compiler's signatures; its control (emitted code overwritten by traps)"
  echo "  went red for $K3CTRL"
  [ -n "$BE_RULES" ] && echo "  K5 big-endian: the guest front end mirrors bit strings (M12b), integer-union subscripts (M12c) and scalar-class members (M12d); with each rule off its line answers the unmirrored byte view and the other two stay ok"
  echo "  K5 asm: all $ASM_ROWS enc rows of tests/isa/$ISA_TSV.tsv assembled by the GUEST assembler on the arm to GNU as's bytes"
  echo "  prompt: $REPL_N lines typed into the UART of kernel_repl.hc were compiled to $ARCH and run:"
  echo "  answers in order, a function kept across lines, Print, three compile errors (one an extra argument), a switch,"
  echo "  an F64 line the back end refuses by name, a global kept across lines, an unmapped read"
  echo "  recovered back to the prompt, and asm{} blocks of $ARCH text run (a loop, a forward"
  echo "  branch, an extern's arguments) with three wrong blocks refused by name"
  echo "  T4: the T3 asm session (tests/tether/$ISA_TSV.script, $NATIVE_STEPS steps) ran NATIVELY through the"
  echo "  guest assembler with the same changed registers; its control (AsmStkBoot(1) drops"
  echo "  $NATIVE_DROP on store) went red naming $NATIVE_DROP"
  echo "  asm-ui: AsmRepl's full screen on a pty VT100 (25x80 and 50x160): changed registers and memory in"
  echo "  red, history, Tab, a resize; plain on a terminal that does not answer or is too small; its"
  echo "  control (a terminal without a scroll region) went red for text over the panes"
  echo "  editor: at the HolyC prompt history, cursor keys, Tab over the symbol table, a line wider than the"
  echo "  screen, Ctrl-C and a source block; a terminal that never answers is asked its width once; its"
  echo "  control (a terminal that lies about its width) went red for the wide line"
  echo "  keep: a faulting step handed its caller back the $KEEP_WANT callee-saved registers a good step"
  echo "  keeps; its control (an unpark from a zeroed parked block) went red naming $KEEP_CTRL_LOST;"
  echo "  a refused line left the context unchanged and the next line ran its own text"
  [ -n "$DISK_DONE" ] && echo "  disk: 3001 sectors of a host-written virtio-blk image read back exact, one written and found by the host;" \
    && echo "  its control (sector number in the CPU's byte order) got the device's I/O error at sector 1 and wrote nothing" \
    && echo "  files: RedSea on a host-seeded and on a blank disk; the host's own reader found the exact tree, contents, dates and bitmap" \
    && echo "  bin: a module with ten patch records written to the disk, Loaded, patched and called; the host finds" \
    && echo "  every byte of the file as the format says; its control (header in the CPU's order) was refused by both" \
    && echo "  aot: Cmp on the guest wrote a two-function module (twice, the same bytes) and one with forward calls, imports," \
    && echo "  strings and code across a 64 KiB block; Load ran them; its control (a global's module offset as an address) went red;" \
    && echo "  a third divides, converts F64, reads the counter and uses try/catch/throw through imports by name; its control" \
    && echo "  (the compiling image's own helper addresses) answered right on the guest and the host missed the imports;" \
    && echo "  a fourth has asm{} blocks, called from HolyC and from the image, their bytes the ones GNU as makes; six bad blocks refused"
  if [ "$ARCH" != arm64 ]; then echo "  K1: the K2, K3, K4, K5 and prompt images' import lists equal their pins"
  else echo "  K1: the K3, K4, K5 and prompt images' import lists equal their pins"; fi
fi
exit "$rc"
