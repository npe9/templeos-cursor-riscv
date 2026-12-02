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
    ASM_OTHER=x86-64; K3CTRL='KTRAP vec=4' ;;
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
  ( cd "$ROOT" && HOLYC_QUIET=1 HOLYC_INCLUDE_ROOT="$ROOT" HOLYC_PROTOS="$d/protos.txt" \
      ./holyc-riscv "$u" --target "$ARCH" -o "$d/blob.bin" ) >"$d/compile.log" 2>&1 || { echo "COMPILE FAILED" >"$OUT/$n.log"; return 1; }
  # shellcheck disable=SC2086 # LDFLAGS is one or two words
  ( cd "$d" && "${PFX}objcopy" -I binary -O "$OBJFMT" blob.bin blob_in.o \
      && "${PFX}ld" $LDFLAGS -T "$LDS" -nostdlib -o kernel.elf "$OUT/harness.o" blob_in.o ) \
    >"$d/link.log" 2>&1 || { echo "LINK FAILED" >"$OUT/$n.log"; return 1; }
}

# boot <name> <unit>: build, run; the serial log lands in $OUT/<name>.log.
boot() {
  local n="$1" d="$OUT/$1"
  build "$1" "$2" || return 1
  # The harness halts after ORACLE or TRAP. QEMU is killed after the poll; its exit code says
  # nothing and only the log is read. (perl's alarm does NOT stop every QEMU: background + kill.)
  "$QEMU" "${QARGS[@]}" -kernel "$d/kernel.elf" </dev/null >"$OUT/$n.log" 2>&1 &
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
# planted F64 library (Sqrt, Sin, Pow), a line the guest BACK END refuses (`$$`, the
# current address, IC_RIP: the refusal names the IC, the line answers 0, the next line still answers), and a
# global kept across lines: defined, changed by a function, and through a pointer; chained
# compares (1<x<5: IC_PUSH_CMP, integer, 3-long, F64 and mixed, an integer chain in a branch, and F64,
# mixed, ==, negated and 3-long F64 chains in branches, Kl's answer x1000 being the sp drift
# across them: a slot left pushed on a taken branch shows there); then the
# arm's ASM_LINES (asm{} blocks run by value, and three refused).
REPL_LINES=('1+2;' 'I64 Sq(I64 a){return a*a;} Sq(12);' 'Sq(3)+1;' 'Print("hi %d\n",6*7);' \
  'StrLen("hello")+MemCmp("ab","ab",2);' '1+;' "I64 Pk(I64 *p){return *p;} Pk(${REPL_UNMAPPED:-0x4000000000});" \
  'Sq(7);' 'Nope(1);' 'Sq(1,2);' 'I64 Sw(I64 a){switch(a){case 1: return 10;} return 0;} Sw(1)+Sw(2);' \
  'I64 Va(I64 a,...){return a*100+argc*10+argv[argc-1];} Va(5,7,3);' 'Va(1,9)+Va(2,4,6,8);' \
  'I64 Vn(U8 a,...){return a*10+argc;} Vn(0x5A,1,2);' \
  'I64 Pw(I64 a){return a`2;} Pw(3);' \
  'I64 Fq(F64 d){return Sqrt(d)*1000000;} Fq(2.0);' 'I64 Fs(){return Sin(0.5)*1000000+Pow(2.0,10.0);} Fs;' \
  'I64 Ri(){return $$;} Ri>0;' \
  'I64 gx=40;' 'I64 Ug(){gx++; return gx;} Ug+1;' 'I64 *gp=&gx; *gp+=1; gx;' \
  'I64 Ch(I64 x){return (1<x<5)*1000+(1<x<2)*100+(5>x>=3)*10+(0<x<4<9);} Ch(3)+Ch(2)*10000;' \
  'I64 Cf(F64 f){return (1.0<f<5.0)*10+(f<2<9);} Cf(1.5)+Cf(0.5)*100;' \
  'I64 Cb(I64 x){if (1<x<5) return 7; return 8;} Cb(3)*10+Cb(9);' \
  'I64 Fk(F64 f){if (-1.0<f<0.0<f+2.0) return 3; if (1.0<f<5.0) return 7; if (f<2<9) return 5; return 8;} Fk(-0.5)*1000+Fk(3.0)*100+Fk(0.5)*10+Fk(9.0);' \
  'I64 Kq(F64 f){if (1.0==f==1.0) return 1; if (!(1<f<5.0)) return 2; return 3;} Kq(1.0)*100+Kq(9.0)*10+Kq(3.0);' \
  'I64 Ks(){I64 x; return &x;} I64 Kl(){I64 i,n=0,a=Ks(); for (i=0;i<9;i++) {if (1.0<i<5.0) n++; if (!(0.0<i<3.0)) n+=10;} return (Ks()-a)*1000+n;} Kl;' ${ASM_LINES[@]+"${ASM_LINES[@]}"} '0x4B36;')
REPL_LAST='ans=19254'
# repl_session <name> <unit>: the transcript lands in $OUT/<name>.log.
repl_session() {
  local n="$1" d="$OUT/$1" p _
  build "$1" "$2" || return 1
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
    k="$(LC_ALL=C tr -d '\r' <"$OUT/$n.log" | LC_ALL=C grep -ac '^> ')"
    printf '%s\r' "$ln" >&3
    for _ in $(seq 1 120); do
      [ "$(LC_ALL=C tr -d '\r' <"$OUT/$n.log" | LC_ALL=C grep -ac '^> ')" -gt "$k" ] && break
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
# The prompt: every answer in order, the Print line, ONE fault reported and the prompt still
# answering after it, and all three compile errors reported (one is a call with an argument too many).
# A line whose compile failed answers 0 (ExePutS's catch); the faulting line answers nothing.
# The asm lines: five definitions answer 0, Ga = 5*55+1+42, each refused block answers 0.
REPL_ANS='ans=3 ans=144 ans=10 ans=5 ans=0 ans=49 ans=0 ans=0 ans=10 ans=523 ans=357 ans=902 ans=9 ans=1414213 ans=480449 ans=0 ans=0 ans=42 ans=42 ans=10011011 ans=111 ans=78 ans=3758 ans=123 ans=73 ans=0 ans=0 ans=0 ans=0 ans=0 ans=318 ans=0 ans=0 ans=0 ans=19254'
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
  [ "$(LC_ALL=C grep -ac '^\*\*\* fault in that line -- back at the prompt$' <<<"$t")" = 1 ] \
    || { echo "not exactly one recovered fault"; return; }
  LC_ALL=C grep -aq 'Missing expression' <<<"$t" || { echo "no compile error for '1+;'"; return; }
  LC_ALL=C grep -aq 'Undefined identifier' <<<"$t" || { echo "no compile error for 'Nope(1);'"; return; }
  LC_ALL=C grep -aq "Fun 'Sq' wants 1 args, more given" <<<"$t" || { echo "no too-many-arguments error for 'Sq(1,2);'"; return; }
  LC_ALL=C grep -aq 'no lowering for IC RIP (not lowered yet)' <<<"$t" || { echo "no back-end refusal for \$\$ (IC_RIP)"; return; }
  LC_ALL=C grep -aq "no $ARCH encoder for this form (frob with 1 operand(s))" <<<"$t" || { echo "no refusal of the unknown asm form"; return; }
  LC_ALL=C grep -aq "asm{} on $ARCH: the block must start \`Name::\`" <<<"$t" || { echo "no refusal of the unlabelled (RISC-V) asm block"; return; }
  LC_ALL=C grep -aq "Fe is $ASM_OTHER code, and this compiler emits $ARCH" <<<"$t" || { echo "no refusal of the other ISA's asm block"; return; }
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
  echo "  prompt: ${#REPL_LINES[@]} lines typed into the UART of kernel_repl.hc were compiled to $ARCH and run:"
  echo "  answers in order, a function kept across lines, Print, three compile errors (one an extra argument), a switch,"
  echo "  an F64 line the back end refuses by name, a global kept across lines, an unmapped read"
  echo "  recovered back to the prompt, and asm{} blocks of $ARCH text run (a loop, a forward"
  echo "  branch, an extern's arguments) with three wrong blocks refused by name"
  echo "  T4: the T3 asm session (tests/tether/$ISA_TSV.script, $NATIVE_STEPS steps) ran NATIVELY through the"
  echo "  guest assembler with the same changed registers; its control (AsmStkBoot(1) drops"
  echo "  $NATIVE_DROP on store) went red naming $NATIVE_DROP"
  if [ "$ARCH" != arm64 ]; then echo "  K1: the K2, K3, K4, K5 and prompt images' import lists equal their pins"
  else echo "  K1: the K3, K4, K5 and prompt images' import lists equal their pins"; fi
fi
exit "$rc"
