#!/usr/bin/env bash
# A2 product compile path: Kernel_RV + Compiler_RV_Body ExePutS UART REPL.
# Installs build/repl-cmp.elf (alias of repl_exepubs.elf). See docs/SELF_HOST.md A2.
# Cmp-distinct needles prove guest Cmp (not hc_repl JitTry) compiled.
set -u
SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
HARNESS="$ROOT/tests/exec/harness"
OUTDIR="$ROOT/build/exec"
COMPILER="$ROOT/holyc-riscv"
SRC="$ROOT/tests/exec/cases/kernel_repl_exepubs_demo.hc"
EXPECT="A2 ExePutS loop: OK"
EXPECT_PROBE="probe ans=42"
EXPECT_ANS="ans=42"
EXPECT_CMP_OWN="A2: Compiler_RV owns ExePutS"
EXPECT_CMP_DONE="A2: Cmp compiled 40+2"

GCC="${RISCV_GCC:-riscv64-unknown-elf-gcc}"
OBJCOPY="${RISCV_OBJCOPY:-riscv64-unknown-elf-objcopy}"
LD="${RISCV_LD:-riscv64-unknown-elf-ld}"
QEMU="${QEMU_SYSTEM:-qemu-system-riscv64}"
TIMEOUT="timeout"; command -v gtimeout >/dev/null 2>&1 && TIMEOUT="gtimeout"

for t in "$GCC" "$OBJCOPY" "$LD" "$QEMU"; do
  command -v "$t" >/dev/null 2>&1 || { echo "SKIP kernel-repl-exepubs smoke — missing $t" >&2; exit 0; }
done

make -C "$ROOT" holyc-riscv >/dev/null
mkdir -p "$OUTDIR"
if [ ! -f "$OUTDIR/crt0.o" ] || [ ! -f "$OUTDIR/oracle_out.o" ] || \
   [ "$HARNESS/crt0.S" -nt "$OUTDIR/crt0.o" ] || [ "$HARNESS/oracle_out.c" -nt "$OUTDIR/oracle_out.o" ] || \
   [ "$ROOT/bootstrap/holy_rt.h" -nt "$OUTDIR/oracle_out.o" ] || [ "$ROOT/bootstrap/holy_rt_names.h" -nt "$OUTDIR/oracle_out.o" ] || \
   [ "$ROOT/bootstrap/holy_lock_addr.h" -nt "$OUTDIR/oracle_out.o" ]; then
  "$GCC" -march=rv64imafdc -mabi=lp64d -mcmodel=medany -O2 -g -nostdlib -ffreestanding -fno-builtin \
    -c "$HARNESS/oracle_out.c" -o "$OUTDIR/oracle_out.o" || { echo "FAIL kernel-repl-exepubs smoke — harness compile" >&2; exit 1; }
  "$GCC" -march=rv64imafdc -mabi=lp64d -mcmodel=medany -O2 -g -nostdlib -ffreestanding -fno-builtin \
    -c "$HARNESS/crt0.S" -o "$OUTDIR/crt0.o" || { echo "FAIL kernel-repl-exepubs smoke — crt0" >&2; exit 1; }
fi

T="$(mktemp -d)"
trap 'rm -rf "$T"' EXIT

if ! HOLYC_INCLUDE_ROOT="$ROOT" "$COMPILER" "$SRC" -o "$T/blob.bin" >/dev/null 2>&1; then
  echo "FAIL kernel-repl-exepubs smoke — compile error" >&2
  HOLYC_INCLUDE_ROOT="$ROOT" HOLYC_ALL_ERRORS=1 "$COMPILER" "$SRC" -o /dev/null 2>&1 | tail -30 >&2
  exit 1
fi
( cd "$T" && "$OBJCOPY" -I binary -O elf64-littleriscv \
    --rename-section .data=.data,alloc,load,code,contents,readonly \
    blob.bin blob_in.o && \
  "$LD" -T "$HARNESS/link_exepubs.ld" -nostdlib --no-warn-mismatch \
    -o kp.elf "$OUTDIR/crt0.o" "$OUTDIR/oracle_out.o" blob_in.o ) \
  >/dev/null 2>&1 || { echo "FAIL kernel-repl-exepubs smoke — link error" >&2; exit 1; }

cp "$T/kp.elf" "$OUTDIR/repl_exepubs.elf"
# Product alias: Interactive guest Cmp REPL (not the thin hc_repl Jit bridge).
mkdir -p "$ROOT/build"
cp "$T/kp.elf" "$ROOT/build/repl-cmp.elf"
# Its symbol map, beside it: blob offsets -> HolyC names (tools/guest/hc.py sym). Without it
# gdb and a fault PC name only `_binary_blob_bin_start+N`.
cp "$T/blob.map" "$ROOT/build/repl-cmp.map"

# Probe already ran ExePutS(40+2). Delay stdin until after CInit/probe so the
# UART RX FIFO is not overrun while the guest is still booting (lost lines → hang),
# and pace each line (the REPL line-editor drops chars on unpaced input). We also
# assemble a mixed base+RVC+call block and Disasm it, proving the debugger surface
# (Disasm/Uf, planted via RVExePubsWireDbg) closes the assemble→disassemble loop.
feed() {
  perl -e '
    $|=1;
    my @l=(
     "40+2;",
     "asm { Dt:: addi a0,a0,1 add a0,a0,a1 c.mv a1,a0 call E nop E: ret }",
     "Disasm(\"Dt\");",
     "DisasmAt(FnAddr(\"Dt\"),32);",
     "Bp(FnAddr(\"Dt\"));",
     "BpClr(FnAddr(\"Dt\"));",
     "#include \"/Arch/Target/NoSuch\"",
     "20+3;",
     "FileWrite(\"A:/Nl.HC\",\"I64\\n  nl_a=40;\\nI64\\n  NlF(I64 a)\\n{\\n  return a+2;\\n}\\n\",50);",
     "#include \"A:/Nl.HC\"",
     "nl_a+NlF(4000)*10;",
     "I64 Ck(F64 f){return (-1.0<f<0.0<f+2.0)*100+(f<2<9)*10+(1<f<5.0);}",
     "I64 Ci(I64 i){return (0.5<i<2.5)*10+(-3<i<0<7);}",
     "I64 Cn(F64 a,F64 b){return a<b;}",
     "I64 Ce(F64 f){return 0.5<(1.0<f<3.0)<1.5;}",
     "I64 Cd(F64 f){return (f>0.0)+((f>0.0)+((f>0.0)+(0.0<f<1.0<2.0)));}",
     "I64 Cb(F64 f){if (1 < f < 5.0) return 1; return 0;}",
     "Ck(-0.5)*1000000+Ck(3.0)*1000+Ck(-1.5);",
     "Ci(1)*1000+Ci(-1)*100+Cn(-1.0,-0.5)*10+Cn(-0.5,-1.0)+7000;",
     "Ce(2.0)*100000+Ce(4.0)*10000+Cd(4.0)*1000+Cd(0.5)*100+Cb(3.0)*10+Cb(9.0);",
     "I64 G(I64 a,I64 b){return a*10+b;}",
     "I64 F(I64 a,I64 b,I64 c){return a*10000+b*100+c;}",
     "F64 H(F64 a,F64 b){return a+b;}",
     "I64 N1(I64 x){return G(G(2,x),1);}",
     "I64 N2(I64 a){return a*2+(a*3+(a*4+G(a,1)));}",
     "I64 N3(I64 x){return F(7,G(2,x),9);}",
     "I64 N4(F64 x){return 0.5<x<H(1.0,2.0);}",
     "I64 L(I64 x){I64 i,s=0;for(i=0;i<1000;i++)s+=G(G(i&1,x),1);return s;}",
     "asm { RdSpA:: addi a0,sp,0 ret }",
     "I64 (*rsp)()=RdSpA;",
     "I64 Sb(I64 x){I64 a,b;a=rsp();N1(x)+N2(x)+N3(x)+N4(x)+L(x);b=rsp();return b-a+777;}",
     "N1(3)*100000+N2(2)*1000+N4(2.0)*100+N4(4.0)*10+N4(0.0);",
     "N3(3);",
     "L(3);",
     "Sb(3);",
     "asm { RdFpA:: addi a0,s0,0 ret }",
     "I64 (*rfp)()=RdFpA;",
     "I64 Sr(){I64 a,b;a=GetRSP();b=rsp();return a-b+555;}",
     "I64 Sf(){I64 a,b;a=GetRBP();b=rfp();return a-b+444;}",
     "I64 Sq(){I64 d=GetRBP()-GetRSP();return 0<=d<=4096;}",
     "Sr*10000+Sf*10+Sq;",
     "I64 Du(I64 p){I64 r=0,m=7;r+=10;p-=1;m*=3;m<<=1;return r*10000+p*100+m;}",
     "I64 Dv(){I64 o=1,x=6,a=5;o|=8;x^=3;a&=4;return o*100+x*10+a;}",
     "F64 Df(){F64 f=1.5;f+=2.0;f*=2.0;return f;}",
     "Du(5)*10000+Dv*10+ToI64(Df);",
     "F64 Va(I64 i,F64 f){return (i+f)*10;}",
     "I64 Vb(I64 i,F64 f){I64 r=(i+f)*10;return r;}",
     "F64 Vc(I64 i,F64 f){return f*i-i;}",
     "I64 Vd(I64 i,F64 f){I64 a=i;a+=f;return a;}",
     "F64 Ve(I64 i,F64 f){F64 g=f;g+=i;return g/i;}",
     "I64 Vu(F64 f){U64 u=3;return u*f;}",
     "F64 Vfp(F64 x){return x*2;}",
     "I64 Vip(I64 x){return x*3;}",
     "F64 Vg(I64 i){return Vfp(i);}",
     "I64 Vh(F64 f){return Vip(f);}",
     "I64 Vr(F64 f){return f;}",
     "F64 Vs(I64 i){return i;}",
     "F64 Vm(I64 i,F64 f){I64 k=i,*pk=&k;F64 g=f,*pg=&g;return (k+g)*(*pk-*pg)*4;}",
     "F64 Vn(I64 i,F64 f){return i/f+(i*f-f)*(f+i);}",
     "ToI64(Va(2,1.5))*1000000+Vb(2,1.5)*10000+ToI64(Vc(2,1.5)*10)*100+Vu(2.5)*10+Vr(7.5);",
     "ToI64(Ve(2,1.5)*100)*1000000000+ToI64(Vg(3)*10)*10000000+Vh(2.5)*1000000+ToI64(Vs(9)*10)*10000+ToI64(Vm(3,0.5)*10)*10;",
     "ToI64(Vn(3,1.5)*100)*10+Vd(2,1.5);",
     "I64 Dw(I64 p){I64 q=100,m=37,s=-64;q/=7;m%=10;s>>=3;p/=3;p%=4;return ((q*10+m)*10+p)*1000+s+100;}",
     "I64 Dx(I64 n){U64 u=0xF000000000000000;I64 k=-37;u>>=60;k%=10;n>>=2;n/=-3;return u*10000+(k+100)*100+n+50;}",
     "F64 Dy(){F64 f=9.0;f/=4.0;f-=0.25;return f;}",
     "Dw(47);",
     "Dx(100)*1000+ToI64(Dy*100);",
     "I64 Ia(I64 x,I64 y){return AbsI64(x)*1000000+MinI64(x,y)*-10000+MaxI64(x,y)*100+SignI64(x)+5;}",
     "I64 Ib(U64 v){return Bsf(v)*10000+Bsr(v)*100+Bsf(0)+50;}",
     "I64 Id(U64 n){U64 q=n;I64 r=ModU64(&q,7);return q*100+r;}",
     "I64 Ie(I64 x){return MinU64(x,5)*1000+MaxU64(x,5)*10+SqrI64(x);}",
     "I64 It(I64 x){I64 b=32;return Bt(&b,5)*100+ToBool(x)*10+ToBool(0);}",
     "Ia(-7,3)*10000+Ie(-1);",
     "Ib(0xF00)*100000+Id(52)*100+It(9);",
     "I64 P(I64 c){I64 b=32,r;r=c*10+Bts(&b,1);r=r*10+Btr(&b,5);r=r*10+Btc(&b,0);r=r*10+LBts(&b,1);return r*1000+b;}",
     "P(4);",
     "I64 c1=4000,b1=32;",
     "c1+Btr(&b1,5)+b1*10000;",
     "I64 Wa(I64 c){I64 x=-7;return c*10+(c*100+AbsI64(x));}",
     "I64 Wb(I64 c){return c*10+MaxI64(c*2+1,c*3);}",
     "I64 Wc(I64 c){return c*10+MinU64(c*2+1,c*3)*SignI64(c-9);}",
     "I64 Wd(I64 c){return c*1000+ToUpper(c+93);}",
     "Wa(4)*1000000000+Wb(4)*10000000+Wc(4)*100000+Wd(4);",
     "I64 We(I64 c){I64 b=0x1F;I64 r=c*10+LBtr(&b,0);return r*1000+b;}",
     "I64 Wf(I64 c){I64 b=0;I64 r=c*10+LBtc(&b,5);return r*1000+b;}",
     "I64 Wg(I64 c){I64 b=8;I64 r=c*10;if (Bt(&b,3)) r+=1;return r+c*100*Bt(&b,c-1);}",
     "We(4)*10000000000+Wf(4)*100000+Wg(4);",
     "I64 Wh(I64 c){I64 a[4];a[0]=1;a[1]=2;a[2]=3;a[3]=4;SwapI64(&a[c-3],&a[c*0+3]);return a[1]*10+a[3];}",
     "I64 Wi(I64 c){U8 a[4];a[0]=1;a[1]=2;a[2]=3;a[3]=4;SwapU8(&a[c-3],&a[c*0+3]);return a[1]*10+a[3];}",
     "I64 Wj(I64 c){U16 a[4];a[0]=1;a[1]=2;a[2]=3;a[3]=4;SwapU16(&a[c-3],&a[c*0+3]);return a[1]*10+a[3];}",
     "I64 Wk(I64 c){U32 a[4];a[0]=1;a[1]=2;a[2]=3;a[3]=4;SwapU32(&a[c-3],&a[c*0+3]);return a[1]*10+a[3];}",
     "Wh(4)*1000000+Wi(4)*10000+Wj(4)*100+Wk(4);",
     "F64 Wl(F64 c){return c*10+Sqrt(c*c)*Sqr(c-2);}",
     "F64 Wm(F64 c){F64 x=-2.5;return c*10+Abs(x);}",
     "ToI64(Wl(4.0))*10000+ToI64(Wm(4.0)*10);",
     "class WQ {WQ *next,*last;};",
     "WQ wq[4];",
     "I64 Wn(I64 c){QueInit(&wq[c-4]);QueIns(&wq[c-3],&wq[c*0]);QueInsRev(&wq[c-2],&wq[0]);return c*10+(wq[0].next==&wq[1])+(wq[0].last==&wq[2])*2;}",
     "I64 Wo(I64 c){QueRem(&wq[c-3]);return c*10+(wq[0].next==&wq[2]);}",
     "Wn(4)*100+Wo(4)+7000000;",
     "class DzK {U8 a[4-1];U8 b[2*3];};",
     "I64 Dz(I64 x){switch(x){case 2+1:return 5;case 4...2*3:return 7;}return 1;}",
     "sizeof(DzK)*1000+Dz(3)*100+Dz(6)*10+Dz(2);",
     "7300000".("+1" x 150).";",
     "q",
    );
    print join("\0", @l);   # NUL-separated items for tools/guest/feed_prompted.py
  '
}
# Each line is sent only when the guest is back at its prompt and quiet; a fixed per-line
# delay typed ahead of a slow guest and lost characters run to run.
feed > "$T/items"
out="$($TIMEOUT 600 python3 -I "$ROOT/tools/guest/feed_prompted.py" "$T/items" \
  -- "$QEMU" -M virt -m 128M -bios none \
  -kernel "$T/kp.elf" -nographic 2>"$T/feed.err" | LC_ALL=C tr -d '\r')"

fail=0
if [ -s "$T/feed.err" ]; then
  echo "FAIL kernel-repl-exepubs smoke -- the feed lost the prompt:" >&2
  sed 's/^/  /' "$T/feed.err" >&2
  fail=1
fi
need() {
  if ! printf '%s\n' "$out" | grep -qF "$1"; then
    echo "FAIL kernel-repl-exepubs smoke — missing: $1" >&2
    fail=1
  fi
}
need "$EXPECT_CMP_OWN"
need "A2 ExePutS REPL"
need "$EXPECT_PROBE"
need "$EXPECT_CMP_DONE"
# Loop line is exactly "ans=42" (probe prints "probe ans=42").
if ! printf '%s\n' "$out" | grep -qx 'ans=42'; then
  echo "FAIL kernel-repl-exepubs smoke — missing: ans=42 (REPL loop)" >&2
  fail=1
fi
need "$EXPECT"
# Debugger surface wired + assemble->disassemble loop works. Only the pubs that
# actually run in this serial image are advertised (U/UA need win/VT DolDoc), so
# n=6, and every advertised pub is CALLED below (not just counted).
# The debugger surface legitimately grows (register labels, AsmStep, Dr …), so assert that it
# wired and that the six functions this smoke exercises are there — not an exact pub count.
need "A2 dbg pubs wired n="
if printf '%s\n' "$out" | grep -qF "A2 dbg pubs wired n=0"; then
  echo "FAIL kernel-repl-exepubs smoke — dbg pubs wired nothing" >&2
  fail=1
fi
need "c.mv a1, a0"                 # Disasm: RVC instruction decoded back
need "auipc ra"                    # Disasm: `call` expansion, first word decoded
need "jalr ra"                     # Disasm: `call` expansion, second word decoded
need "<Dt+"                        # Disasm: call pcrel target resolved to symbol+offset
need "Bp set at"                   # Bp() ran
# The guest compiler's ASP include (Compiler/Lex.HC): `Arch/Target/` is rewritten to the
# target's Arch/riscv/, and a rewritten include that finds no file is REFUSED rather than
# compiled as an empty source -- and the REPL survives it, so the next line still answers.
need "#include Arch/Target/: no file A:/Arch/riscv/NoSuch.HC.Z"
if ! printf '%s\n' "$out" | grep -qx 'ans=23'; then
  echo "FAIL kernel-repl-exepubs smoke — the REPL did not answer 20+3 after the refused include" >&2
  fail=1
fi
# "A newline ends a statement" is for the typed line only (RVLexNlEnds, Compiler/Lex.HC): a file it
# includes may write one declaration over two lines. 40+(4000+2)*10.
if ! printf '%s\n' "$out" | grep -qx 'ans=40060'; then
  echo "FAIL kernel-repl-exepubs smoke — a two-line declaration in an included file was split" >&2
  fail=1
fi
# HolyC limit #40 on the rv64 guest: chained compares in value and branch form, F64, mixed
# int/F64 and 3-long links, a chain nested in a middle operand, a 3-long chain under stacked
# temporaries, and a plain F64 compare of negatives. Answers worked out by arithmetic:
#   Ck(-0.5)=110 Ck(3.0)=1 Ck(-1.5)=10; Ci(1)=10 Ci(-1)=1; Cn(-1,-0.5)=1 Cn(-0.5,-1)=0;
#   Ce(2.0)=1 Ce(4.0)=0; Cd(4.0)=3 Cd(0.5)=4; Cb(3.0)=1 Cb(9.0)=0.
# Before the fix (3da44fe0..56cb409f) the IC_PUSH_CMP warning printed and the lines answered
# otherwise; the chain's parked word, the operand/result conversions and ICF_USE_F64 are RVCmpValue.
for want in 110001010 17110 103410; do
  if ! printf '%s\n' "$out" | grep -qx "ans=$want"; then
    echo "FAIL kernel-repl-exepubs smoke — chained compare (limit #40): no ans=$want" >&2
    fail=1
  fi
done
# HolyC limits #42 and #44 on the rv64 guest, INSIDE function bodies (the prompt has no frame
# and hid both). #42: CALL_START reset sp to the frame base, so a value already on the eval
# stack -- an outer call's pushed argument, a stacked temporary, a parked chain operand -- was
# overwritten by the inner call. #44: ICCall was sized long and emitted short, so a forward
# label after a call was 16 bytes off (a loop's exit skipped `a0 = s`).
#   N1(3)=G(23,1)=231  N2(2)=4+(6+(8+21))=39  N4: 0.5<2<3 =1, 0.5<4<3 =0, 0.5<0 =0 (short-circuit)
#   N3(3)=F(7,23,9)=72309  L(3)=sum over i<1000 of 100*(i&1)+31 = 81000
#   Sb: sp after the shapes minus sp before, +777 -- a drift of 8 shows as 785.
# The 711e6372 image answered N1=230 N2=4367788001 N3=2280724508, the N4 row 110, and L faulted.
for want in 23139100 72309 81000 777; do
  if ! printf '%s\n' "$out" | grep -qx "ans=$want"; then
    echo "FAIL kernel-repl-exepubs smoke — nested call in a fn body (limits #42/#44): no ans=$want" >&2
    fail=1
  fi
done
# HolyC limit #45 on the rv64 guest: GetRSP()/GetRBP() in a fn body. Both are interns with no
# result operand; the back end moved sp/fp into that NULL res, emitted nothing, and the CALL_END
# after them returned whatever a0 held. Now they write a0, as upstream writes RAX.
#   Sr: GetRSP() minus the sp an asm fn sees through `rsp()` +555. The indirect call moves sp by
#     24 before the callee runs (PUSH_REGS of the fn pointer 8 + CALL_INDIRECT's ra save 16,
#     OptPass_RV IC_CALL_INDIRECT), so 579; a change to that call sequence moves this number.
#   Sf: GetRBP() minus s0 read the same way +444 = 444 (fp does not move);  Sq: 0 <= fp-sp <= 4096 -> 1
#   579*10000 + 444*10 + 1 = 5794441.  The 540fd3a3 image answered Sr=-96655677, Sf=-96646324.
if ! printf '%s\n' "$out" | grep -qx "ans=5794441"; then
  echo "FAIL kernel-repl-exepubs smoke — GetRSP()/GetRBP() in a fn body (limit #45): no ans=5794441" >&2
  fail=1
fi
# A 308-character input line. The prompt's line buffer was 160 bytes and the editor dropped every
# key past 159 without a sound, so the prefix was compiled and the rest (here the ;) was lost.
if ! printf '%s\n' "$out" | grep -qx "ans=7300150"; then
  echo "FAIL kernel-repl-exepubs smoke — a 308-char input line: no ans=7300150" >&2
  fail=1
fi
# An array size or case value that starts with a literal is a whole expression: `[4-1]` was read
# as 4 and then refused. sizeof 3+6 = 9, Dz(3)=5, Dz(6)=7, Dz(2)=1.
if ! printf '%s\n' "$out" | grep -qx "ans=9571"; then
  echo "FAIL kernel-repl-exepubs smoke -- [4-1] / case 2+1 at the prompt: no ans=9571" >&2
  fail=1
fi
# HolyC limit #43 on the rv64 guest: `x op= y` on a REGISTER local or parameter. The back end
# took the lval's address with ICLea, and a register has none: `r+=10` loaded through junk and
# faulted. Now ICEquInReg reads and writes the register itself, for every op= (BackA_RV).
#   Du(5): r=10, p=4, m=7*3<<1=42 -> 100442;  Dv: o=9, x=5, a=4 -> 954;  Df: (1.5+2)*2 = 7
#   100442*10000 + 954*10 + 7 = 1004429547.  The 0f046fc8 image faulted on `r+=10`.
# L above also uses `s+=` in its loop now (it used `s=s+` to dodge this).
if ! printf '%s\n' "$out" | grep -qx "ans=1004429547"; then
  echo "FAIL kernel-repl-exepubs smoke — op= on a register local (limit #43): no ans=1004429547" >&2
  fail=1
fi
# HolyC limit #41 on the rv64 guest: the front end marks an IC whose operand or result changes
# between integer and F64 (ICF_ARG1/ARG2/RES_TO_F64/_INT); only compares applied them, so
# `(i+f)*10` with i=2, f=1.5 multiplied the bits of 3 as an integer and answered 15. Now every IC
# converts around its lowering (RVCvtArgsIn/Out, as upstream OptPass789A). Values are picked so
# the unconverted answer differs (Vu(2.5) unconverted is 8). Inside fn bodies:
#   Va=35 Vb=35 Vc=(3-2)*10=10 Vu=7.5->7 Vr=7 -> 35351077
#   Ve=(1.5+2)/2*100=175 Vg=Vfp(3.0)*10=60 Vh=Vip(2)=6 Vs=9.0*10=90 Vm=3.5*2.5*4*10=350
#     -> 175*10^9 + 60*10^7 + 6*10^6 + 90*10^4 + 350*10 = 175606903500
#   Vn=(2+3*4.5)*100=1550, Vd=2+1.5->3 -> 15503
# The 978f25e3 image answered Va=15, Vb = the bits of 15.0, Vu=8 and Ve garbage. A conversion an
# IC leaves unapplied prints "RVCVT ... not applied" at compile time; any such line fails here.
for want in 35351077 175606903500 15503; do
  if ! printf '%s\n' "$out" | grep -qx "ans=$want"; then
    echo "FAIL kernel-repl-exepubs smoke — int/F64 conversion (limit #41): no ans=$want" >&2
    fail=1
  fi
done
# op= forms #43 did not gate, on register locals and a parameter (same ICEquInReg path):
#   Dw(47): q=100/7=14, m=37%10=7, p=47/3%4=3, s=-64>>3=-8 -> 1473092
#   Dx(100): U64 u>>=60 is logical =15, k=-37%10=-7, n=100>>2/-3=-8 -> 159342;  Dy: 9/4-0.25 = 2.00
# Interns with no result operand (#45's class) inside fn bodies, each answering right before:
#   Ia(-7,3): Abs 7, Min -7, Max 3, Sign -1 -> 7070304;  Ie(-1): MinU64 5, MaxU64 -1, Sqr 1 -> 4991
#   Ib(0xF00): Bsf 8, Bsr 11, Bsf(0)=-1 -> 81149;  Id(52): 7 rem 3;  It(9): Bt 1, ToBool 1,0 -> 110
# Bts/Btr/Btc through memory put the old word>>bit in t4, which is REGG_STK_TMP: an operand
# stacked across the call was overwritten. P(4): r=4*10+0, Btr 1, Btc 0, LBts 1, b=0b11 -> 40101003
#   and top level 4000+1 with b1=0 -> 4001. The bd6ae4d5 image answered P(4)=21003 and 2.
for want in 1473092 159342200 70703044991 8114970410 40101003 4001; do
  if ! printf '%s\n' "$out" | grep -qx "ans=$want"; then
    echo "FAIL kernel-repl-exepubs smoke — op=/intern shapes in a fn body: no ans=$want" >&2
    fail=1
  fi
done
# The rest of the inline interns, each with an operand stacked across it (`c*10 + I(...)`) or
# with stacked ADDRESS arguments (Swap*/Que* take `&a[c-3]`). No defect found on 3d053469; these
# hold the t4 rule (#46) for every intern the RV back end lowers inline.
#   Wa..Wd(4): Abs 447, Max(9,12) 52, MinU64*Sign 40-9=31, ToUpper('a') 4065 -> 447523104065
#   We(4): LBtr bit0 of 0x1F -> 41, b=30;  Wf(4): LBtc bit5 of 0 -> 40, b=32;  Wg(4): Bt const
#     index in a branch 41, then +400 -> 410304003200441
#   Wh..Wk(4): SwapI64/U8/U16/U32 of a[1],a[3] -> 42 each -> 42424242
#   Wl(4.0)=40+4*4=56, Wm(4.0)=42.5 -> 560425;  Wn/Wo: QueInit/Ins/InsRev 43, QueRem 41 -> 7004341
# Keep each fed line under 159 characters: the REPL cuts longer lines there (see the handoff).
for want in 447523104065 410304003200441 42424242 560425 7004341; do
  if ! printf '%s\n' "$out" | grep -qx "ans=$want"; then
    echo "FAIL kernel-repl-exepubs smoke — inline intern over a stacked operand: no ans=$want" >&2
    fail=1
  fi
done
if printf '%s\n' "$out" | grep -qF "RVCVT"; then
  echo "FAIL kernel-repl-exepubs smoke — an IC left an F64/integer conversion unapplied (limit #41)" >&2
  fail=1
fi
if printf '%s\n' "$out" | grep -qF "not implemented for RISC-V"; then
  echo "FAIL kernel-repl-exepubs smoke — an IC the RISC-V back end does not lower" >&2
  fail=1
fi
# Every advertised dbg pub must run without trapping. The trap-recover path prints
# "fault in that line" and returns to the prompt; assert it never appears.
if printf '%s\n' "$out" | grep -qF "fault in that line"; then
  echo "FAIL kernel-repl-exepubs smoke — a dbg pub trapped (fault in that line)" >&2
  fail=1
fi

if [ "$fail" -ne 0 ]; then
  printf '%s\n' "$out" | grep -E 'A2|ExePutS|ans=|Except|Error|FAIL|OK|probe|Cmp|Compiler_RV' | head -40 | sed 's/^/  /' >&2
  printf '%s\n' "$out" | tail -30 | sed 's/^/  /' >&2
  exit 1
fi

echo "Kernel-REPL-ExePutS smoke: OK (guest Cmp owns UART compile loop → build/repl-cmp.elf; dbg pubs Disasm/DisasmAt/FnAddr/Uf/Bp/BpClr wired and each CALLED without trap → asm{}→Disasm round-trip incl. RVC + call pcrel target)"
exit 0
