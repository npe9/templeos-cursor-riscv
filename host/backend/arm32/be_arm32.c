/* host/backend/arm32/be_arm32.c — the ARM A32 TargetBackend (host/backend/target_backend.h).
 *
 * WHAT THIS IS AT THIS MILESTONE: a registered arm with a role map and NO IC LOWERING. Every
 * IC is refused by name, so `--target arm32` fails loudly and writes no artifact. See
 * host/backend/arm64/be_arm64.c for why the arms are registered together before any of them
 * is finished.
 *
 * THIS IS THE ARM THAT COSTS SOMETHING, AND rv32 IS NOT THE PRECEDENT IT LOOKS LIKE.
 * rv64, x86-64 and AArch64 hold an `I64` in one register. ARM32 does not: every 64-bit value
 * is a register PAIR, which is axis M8 in docs/MULTIARCH.md §3a. rv32 is ILP32 too and solves
 * it ALREADY — it agrees with rv64 on all 14 cross-ISA oracle cases — but it solves it in a
 * way this arm cannot borrow:
 *
 *   rv32 lifts PER WORD, below the IC walker. host/compiler.c still lowers ICs to rv64 words;
 *   `Rv32Lift` rewrites each word into rv32 words with lo/hi register pairs (a0:a1, t0:t3,
 *   t1:t4, t2:t5) and keeps the 8-byte slot stride as {lo @+0, hi @+4}. That trick exists
 *   only because rv32 and rv64 ARE THE SAME ISA: there is a 64-bit word stream to rewrite.
 *   ARM32 has no 64-bit sibling stream, so its pairs have to be produced at the IC level —
 *   which is exactly where `RegFile`'s one-physical-register-per-role bites (see regs.h).
 *
 * What DOES transfer from rv32 is convention, not code: the slot layout {lo @+0, hi @+4}, call
 * arguments as pairs, and the sizing invariant that an expansion's WORD COUNT may depend only
 * on opcode/registers/shift amount, never on an immediate — break that and the AOT sizing pass
 * and the emit pass disagree. Writing an ARM-shaped pair expander inside this file is still the
 * wrong move; the point is that it is not rv32's expander either.
 *
 * So this arm stays a skeleton on purpose, and `HOLYC_IC_SURVEY=1` plus the refusal are what
 * order the work.
 */
#include "holyc_compiler.h"
#include "backend/target_backend.h"
#include "backend/emit.h"
#include "backend/arm32/regs.h"
#include "asm_text.h"
#include <stdio.h>
#include <ctype.h>
#include <stdlib.h>
#include <string.h>
#include <strings.h>

#include "ic_names.inc"

const RegFile *arm32_regfile(void) { return &a32_regfile; }

/* ── A32 ENCODERS ──────────────────────────────────────────────────────────────────────────
 *
 * ARM mode: one 32-bit little-endian word per instruction, top nibble = condition, 0xE = AL.
 * Thumb-2 is the same register file and ABI in a different encoding (axis M10) and is NOT a
 * second target; when it lands it is a second encoder behind these same entry points.
 *
 * EVERY `I64` IS A PAIR HERE, so the encoders come in flag-setting and carry-consuming forms
 * (`adds`/`adc`, `subs`/`sbc`) from the start rather than being added later: a 64-bit add that
 * forgets the carry is right for every operand under 2^32, which is most of a test corpus.
 *
 * THE PROGRAM COUNTER READS AS +8 FROM THE INSTRUCTION. That is this ISA's one trap for a
 * port coming from RISC-V or x86, where a branch is relative to its own address. A branch or
 * a PC-relative address that forgets the bias is off by exactly two instructions, which is
 * near enough to look like a lowering bug. The catalog has a row for a branch in each
 * direction and one for a PC-relative address, all checked against `as`.
 */
static void A32W(U8 *b, U8 **p, I64 *r, U32 w) {
  U8 o[4] = { (U8)w, (U8)(w >> 8), (U8)(w >> 16), (U8)(w >> 24) };
  emit_bytes(b, p, r, o, 4);
}

/* A32 data-processing immediates are an 8-bit value rotated RIGHT by an even amount. Returns
 * the 12-bit field, or -1 when the constant has no such form (the caller then materialises
 * it with movw/movt). */
static int A32Imm12(U32 v) {
  for (int rot = 0; rot < 16; rot++) {
    U32 x = (v << (2 * rot)) | (v >> ((32 - 2 * rot) & 31));
    if (rot == 0) x = v;
    if (x <= 0xFF) return (rot << 8) | (int)x;
  }
  return -1;
}

/* add/sub Rd, Rn, #imm  (op: 0 = add, 1 = sub). Returns 1 if the immediate has no A32 form. */
static int A32AddSubImm(U8 *b, U8 **p, I64 *r, int rd, int rn, I64 imm, int sub) {
  U32 base = sub ? 0xE2400000u : 0xE2800000u;
  if (imm < 0) { base = sub ? 0xE2800000u : 0xE2400000u; imm = -imm; }
  int f = A32Imm12((U32)imm);
  if (f < 0 || imm > 0xFFFFFFFFLL) return 1;
  A32W(b, p, r, base | ((U32)rn << 16) | ((U32)rd << 12) | (U32)f);
  return 0;
}

/* The register forms, with the four variants a 64-bit add/sub needs:
 *   s == 0, carry == 0 : add  Rd, Rn, Rm      (a 32-bit quantity)
 *   s == 1, carry == 0 : adds Rd, Rn, Rm      (the LOW half of an I64)
 *   carry == 1         : adc  Rd, Rn, Rm      (the HIGH half)                               */
static void A32AddSubReg(U8 *b, U8 **p, I64 *r, int rd, int rn, int rm, int sub, int s, int carry) {
  U32 op = sub ? (carry ? 0xE0C00000u : 0xE0400000u)    /* sbc : sub */
               : (carry ? 0xE0A00000u : 0xE0800000u);   /* adc : add */
  if (s) op |= (1u << 20);
  A32W(b, p, r, op | ((U32)rn << 16) | ((U32)rd << 12) | (U32)rm);
}

/* REVERSE subtract, which is how a 64-bit NEGATE is spelled on this arm: `rsbs lo, lo, #0`
 * then `rsc hi, hi, #0` -- the second consumes the borrow the first produced. There is no
 * 64-bit `neg`, and negating the halves independently is wrong for every value whose low half
 * is non-zero. */
static int A32RsbImm(U8 *b, U8 **p, I64 *r, int rd, int rn, I64 imm, int s, int carry) {
  U32 op = carry ? 0xE2E00000u : 0xE2600000u;
  int f = A32Imm12((U32)imm);
  if (f < 0) return 1;
  if (s) op |= (1u << 20);
  A32W(b, p, r, op | ((U32)rn << 16) | ((U32)rd << 12) | (U32)f);
  return 0;
}

/* CONDITION CODES AND DATA-PROCESSING OPCODES. Named because the pair comparisons below pick
 * among them by reasoning about THIS arm's flags, and a bare 0xB in a lowering would hide
 * which reasoning. */
enum { A32_EQ = 0, A32_NE = 1, A32_HS = 2, A32_LO = 3, A32_GE = 10, A32_LT = 11,
       A32_GT = 12, A32_LE = 13, A32_AL = 14 };
enum { A32_AND = 0x0, A32_EOR = 0x1, A32_SUB = 0x2, A32_SBC = 0x6, A32_ORR = 0xC,
       A32_MOV = 0xD, A32_CMP = 0xA, A32_BIC = 0xE };

/* FLOATING POINT (VFP), and THE AXIS THIS ARM SITS ON THE OTHER SIDE OF. rv64, x86-64 and
 * arm64 each convert a 64-bit integer to a double in ONE instruction. VFP converts 32-BIT
 * integers only -- there is no 64-bit form at all, in any VFP version -- so both directions
 * are assembled here out of 32-bit pieces. That is not a workaround for this compiler; it is
 * what every toolchain does on this arm (libgcc calls them __floatdidf and __fixdfdi).
 *
 * The arithmetic is chosen so that exactly ONE rounding happens, which is what the single
 * instruction on the other arms does:
 *
 *   i64 -> f64   (double)(s32)hi * 2^32 + (double)(u32)lo
 *                Both converts are EXACT (32 significant bits into a 53-bit significand) and
 *                the multiply by a power of two is exact, so only the final add rounds. Doing
 *                it in three 16-bit or 22-bit pieces instead would round TWICE and get
 *                2^53+1 wrong -- which is why that value is a row in x_f64_conv.hc.
 *   f64 -> i64   from |x|: hi = trunc(|x| * 2^-32), rem = |x| - hi*2^32, lo = trunc(rem).
 *                Scaling by a power of two is exact and the subtraction is exact (the result
 *                is an integer below 2^32 plus at most 20 fractional bits), so no rounding
 *                happens at all -- truncation toward zero is what VCVT.U32.F64 already does.
 *                The sign is applied last, branchlessly, with the arithmetic-shift mask trick.
 *
 * The low half must be treated as UNSIGNED, which VFP has an instruction for and the 68k does
 * not; x_f64_conv.hc has rows with bit 31 of the low half set for exactly that reason.
 *
 * Register note: s8 is the low half of d4, so d4 is never used as a double here. */
#define A32_VADD 0xEE300B00u
#define A32_VSUB 0xEE300B40u
#define A32_VMUL 0xEE200B00u
#define A32_VDIV 0xEE800B00u

/* VCMP.F64 Dd, Dm, then VMRS APSR_nzcv, FPSCR to get the flags into the integer condition
 * codes. UNORDERED arrives as N=0 Z=0 C=1 V=1, the same as AArch64 -- so the conditions are MI
 * and LS, NOT LT and LE, which are both TRUE for a NaN. VCMP (E=0) is the non-signalling form;
 * VCMPE would raise Invalid on a quiet NaN, which this compiler never reads but which is the
 * wrong instruction for a `<` that must simply answer false. */
#define A32_VCMP 0xEEB40B40u
#define A32_CC_EQ 0
#define A32_CC_NE 1
#define A32_CC_MI 4
#define A32_CC_LS 9
#define A32_CC_GE 10
#define A32_CC_GT 12
static void A32Vcmp(U8 *b, U8 **p, I64 *r, int dd, int dm) {
  A32W(b, p, r, A32_VCMP | ((U32)dd << 12) | (U32)dm);
}
static void A32Vmrs(U8 *b, U8 **p, I64 *r) {
  A32W(b, p, r, 0xEEF1FA10u);
}
/* mov<cond> Rd, #imm8 -- A32MovImm is unconditional (it hard-codes 0xE) and picks its own
 * encoding by value, so the conditional form is its own encoder with its own catalog row. */
static void A32MovImmCond(U8 *b, U8 **p, I64 *r, int cond, int rd, U32 imm8) {
  A32W(b, p, r, ((U32)cond << 28) | 0x03A00000u | ((U32)rd << 12) | (imm8 & 0xFF));
}
static void A32VfpBin(U8 *b, U8 **p, I64 *r, U32 base, int dd, int dn, int dm) {
  A32W(b, p, r, base | ((U32)dn << 16) | ((U32)dd << 12) | (U32)dm);
}
static void A32VabsF64(U8 *b, U8 **p, I64 *r, int dd, int dm) {
  A32W(b, p, r, 0xEEB00BC0u | ((U32)dd << 12) | (U32)dm);
}
/* VMOV between a core register and a SINGLE register, both directions. */
static void A32VmovSR(U8 *b, U8 **p, I64 *r, int sn, int rt, int from_single) {
  A32W(b, p, r, (from_single ? 0xEE100A10u : 0xEE000A10u) |
                (((U32)sn >> 1) << 16) | ((U32)rt << 12) | (((U32)sn & 1) << 7));
}
/* VMOV between a core register PAIR and a double, both directions. Rt is the LOW half. */
static void A32VmovDRR(U8 *b, U8 **p, I64 *r, int dm, int rt, int rt2, int from_double) {
  A32W(b, p, r, (from_double ? 0xEC500B10u : 0xEC400B10u) |
                ((U32)rt2 << 16) | ((U32)rt << 12) | (U32)dm);
}
static void A32VcvtF64Int(U8 *b, U8 **p, I64 *r, int dd, int sm, int sgn) {
  A32W(b, p, r, (sgn ? 0xEEB80BC0u : 0xEEB80B40u) |
                ((U32)dd << 12) | ((U32)sm >> 1) | (((U32)sm & 1) << 5));
}
/* VCVT.U32.F64 -- the form that rounds TOWARD ZERO, which is the conversion HolyC wants. */
static void A32VcvtU32F64(U8 *b, U8 **p, I64 *r, int sd, int dm) {
  A32W(b, p, r, 0xEEBC0BC0u | (((U32)sd >> 1) << 12) | (((U32)sd & 1) << 22) | (U32)dm);
}

/* The data-processing REGISTER form, with a condition and the S bit: and/eor/orr/mov/cmp. */
static void A32DpReg(U8 *b, U8 **p, I64 *r, int cond, U32 opc, int s, int rd, int rn, int rm) {
  A32W(b, p, r, ((U32)cond << 28) | (opc << 21) | ((U32)s << 20) |
                ((U32)rn << 16) | ((U32)rd << 12) | (U32)rm);
}

/* ... and the IMMEDIATE form. Returns 1 when the constant has no rotated-immediate form,
 * which for the 0 and 1 this is used for cannot happen -- the check is here so that a future
 * caller with a real constant gets a refusal instead of a wrong encoding. */
static int A32DpImm(U8 *b, U8 **p, I64 *r, int cond, U32 opc, int s, int rd, int rn, I64 imm) {
  int f = A32Imm12((U32)imm);
  if (f < 0) return 1;
  A32W(b, p, r, ((U32)cond << 28) | (1u << 25) | (opc << 21) | ((U32)s << 20) |
                ((U32)rn << 16) | ((U32)rd << 12) | (U32)f);
  return 0;
}

/* THE SHIFT TYPE, which on this arm is a FIELD OF AN OPERAND rather than an instruction. Every
 * data-processing instruction can shift its second register operand, so `lsl r3, r5, r6` is a
 * `mov` whose operand is shifted and `orr r3, r3, r4, lsr r12` folds a shift into the OR. That
 * is why a pair shift is eight instructions here and fourteen on m68k, where every term needs
 * its own instruction and its own temporary. */
enum { A32_LSL = 0, A32_LSR = 1, A32_ASR = 2, A32_ROR = 3 };

/* The shift amount in a REGISTER. ARM takes it from the low BYTE of Rs, so an amount of 32 or
 * more yields 0 for LSL/LSR and the sign for ASR. THE BRANCHLESS PAIR SHIFT BELOW IS BUILT ON
 * THAT RULE, AND THE RULE IS NOT PORTABLE: RISC-V masks the amount to 5 bits, which is why
 * rv32's lift has to BRANCH on n < 32 (host/rv32_lift.c), and m68k reaches ARM's answer by a
 * third rule again (modulo 64). Three arms, three rules, one algebra -- derived per arm. */
static void A32DpShiftReg(U8 *b, U8 **p, I64 *r, int cond, U32 opc, int s,
                          int rd, int rn, int rm, int sht, int rs) {
  A32W(b, p, r, ((U32)cond << 28) | (opc << 21) | ((U32)s << 20) | ((U32)rn << 16) |
                ((U32)rd << 12) | ((U32)rs << 8) | ((U32)sht << 5) | (1u << 4) | (U32)rm);
}

/* ... and the same operand with a 5-bit IMMEDIATE amount (0-31). */
static void A32DpShiftImm(U8 *b, U8 **p, I64 *r, int cond, U32 opc, int s,
                          int rd, int rn, int rm, int sht, int imm5) {
  A32W(b, p, r, ((U32)cond << 28) | (opc << 21) | ((U32)s << 20) | ((U32)rn << 16) |
                ((U32)rd << 12) | ((U32)imm5 << 7) | ((U32)sht << 5) | (U32)rm);
}

/* umull RdLo, RdHi, Rn, Rm — the 32x32 -> 64 multiply that makes a 64-bit product reachable at
 * all on this arm. RdLo and RdHi must be DIFFERENT registers; the caller picks them. */
static void A32Umull(U8 *b, U8 **p, I64 *r, int rdlo, int rdhi, int rn, int rm) {
  A32W(b, p, r, 0xE0800090u | ((U32)rdhi << 16) | ((U32)rdlo << 12) | ((U32)rm << 8) | (U32)rn);
}

/* mla Rd, Rm, Rs, Rn  —  Rd = Rm * Rs + Rn. The accumulate is what makes the two cross terms
 * of a pair multiply free. */
static void A32Mla(U8 *b, U8 **p, I64 *r, int rd, int rm, int rs, int rn) {
  A32W(b, p, r, 0xE0200090u | ((U32)rd << 16) | ((U32)rn << 12) | ((U32)rs << 8) | (U32)rm);
}

static void A32MovReg(U8 *b, U8 **p, I64 *r, int rd, int rm) {
  A32W(b, p, r, 0xE1A00000u | ((U32)rd << 12) | (U32)rm);
}
/* mvn Rd, Rm — the register form, for `~x` on each half of a pair. It exists as a named
 * encoder with a catalog row rather than an inline word in the lowering: the first draft wrote
 * the opcode straight into the IC case, which is precisely the thing `encoder-check` cannot
 * see and therefore cannot check. */
static void A32MvnReg(U8 *b, U8 **p, I64 *r, int rd, int rm) {
  A32W(b, p, r, 0xE1E00000u | ((U32)rd << 12) | (U32)rm);
}

/* mov Rd, #imm32: the rotated-immediate form when it exists, else movw + movt (ARMv7). The
 * word count depends on the value, which is safe only for a constant -- A32MovAddr is the
 * fixed-size form for an address pass 1 does not know. */
/* movw (top 0) / movt (top 1) of a 16-bit half: the two words A32MovImm and A32MovAddr build a
 * 32-bit constant from, and an asm{} form (T2). */
static void A32MovHalf(U8 *b, U8 **p, I64 *r, int rd, U32 imm16, int top) {
  A32W(b, p, r, (top ? 0xE3400000u : 0xE3000000u) | (((imm16 >> 12) & 0xF) << 16) | ((U32)rd << 12) |
                (imm16 & 0xFFF));
}
static void A32MovImm(U8 *b, U8 **p, I64 *r, int rd, U32 v) {
  int f = A32Imm12(v);
  if (f >= 0) { A32W(b, p, r, 0xE3A00000u | ((U32)rd << 12) | (U32)f); return; }
  int fn = A32Imm12(~v);
  if (fn >= 0) { A32W(b, p, r, 0xE3E00000u | ((U32)rd << 12) | (U32)fn); return; }  /* mvn */
  A32MovHalf(b, p, r, rd, v & 0xFFFF, 0);
  if (v >> 16) A32MovHalf(b, p, r, rd, v >> 16, 1);
}

static void A32MovAddr(U8 *b, U8 **p, I64 *r, int rd, U32 v) {
  A32MovHalf(b, p, r, rd, v & 0xFFFF, 0);
  A32MovHalf(b, p, r, rd, v >> 16, 1);
}

/* ldr/str Rt, [Rn, #off] — 12-bit unsigned offset plus a direction bit, so +-4095. */
static int A32MemImm(U8 *b, U8 **p, I64 *r, int rt, int rn, I64 off, int load) {
  U32 u = off >= 0 ? (1u << 23) : 0;
  I64 a = off >= 0 ? off : -off;
  if (a > 0xFFF) return 1;
  A32W(b, p, r, (load ? 0xE5100000u : 0xE5000000u) | u | ((U32)rn << 16) | ((U32)rt << 12) | (U32)a);
  return 0;
}

/* push/pop a register MASK (stmdb sp!, {..} / ldmia sp!, {..}) — one instruction for the whole
 * prologue save, which has no equivalent on the other arms. */
/* ldrb/strb — THE SAME ENCODING CLASS as ldr/str, with bit 22 selecting the byte width. */
static int A32MemByte(U8 *b, U8 **p, I64 *r, int rt, int rn, I64 off, int load) {
  U32 u = off >= 0 ? (1u << 23) : 0;
  I64 a = off >= 0 ? off : -off;
  if (a > 0xFFF) return 1;
  A32W(b, p, r, (load ? 0xE5500000u : 0xE5400000u) | u | ((U32)rn << 16) | ((U32)rt << 12) | (U32)a);
  return 0;
}

/* ldrh / ldrsh / ldrsb / strh — AND THESE ARE A DIFFERENT CLASS AGAIN, not the byte form with
 * another size bit: the offset is only 8 bits and it is SPLIT into two nibbles either side of
 * the operation field. So this arm needs THREE memory encoders for what rv64 does with one
 * funct3 and arm64 with one size field, and the widths do not even share a range: +-4095 for
 * byte and word, +-255 here. `sh` is the bits-7-4 field: 0xB halfword, 0xD signed byte,
 * 0xF signed halfword (with `load` clear, 0xB is `strh`). There is NO signed-byte or
 * signed-halfword STORE, because a store does not extend. */
enum { A32_SH_H = 0xB, A32_SH_SB = 0xD, A32_SH_SH = 0xF };
static int A32MemHalf(U8 *b, U8 **p, I64 *r, int rt, int rn, I64 off, int load, U32 sh) {
  U32 u = off >= 0 ? (1u << 23) : 0;
  I64 a = off >= 0 ? off : -off;
  if (a > 0xFF) return 1;
  A32W(b, p, r, 0xE1400000u | u | ((U32)load << 20) | ((U32)rn << 16) | ((U32)rt << 12) |
                ((U32)((a >> 4) & 0xF) << 8) | (sh << 4) | (U32)(a & 0xF));
  return 0;
}

static void A32PushMask(U8 *b, U8 **p, I64 *r, U32 mask) { A32W(b, p, r, 0xE92D0000u | mask); }
static void A32PopMask(U8 *b, U8 **p, I64 *r, U32 mask)  { A32W(b, p, r, 0xE8BD0000u | mask); }

static void A32BxLr(U8 *b, U8 **p, I64 *r) { A32W(b, p, r, 0xE12FFF1Eu); }
static void A32Blx(U8 *b, U8 **p, I64 *r, int rm) { A32W(b, p, r, 0xE12FFF30u | (U32)rm); }
/* bx rm -- an indirect jump that does NOT link, two nibbles from the BLX above and from the
 * `bx lr` this arm already had. IC_THROW must not leave a return address: the frame it would
 * return to has just been discarded. */
static void A32Bx(U8 *b, U8 **p, I64 *r, int rm) { A32W(b, p, r, 0xE12FFF10u | (U32)rm); }
/* udf #0 -- ARM's PERMANENTLY undefined encoding (the architecture guarantees it stays
 * undefined, unlike an arbitrary unallocated word). The no-handler trap; rv64 uses ebreak,
 * arm64 brk, x86 ud2. Unreachable from the oracle by construction -- the reference traps too,
 * so there is no agreed answer to compare against. */
static void A32Udf(U8 *b, U8 **p, I64 *r) { A32W(b, p, r, 0xE7F000F0u); }
/* The forms Kernel/Arch/arm32's bodies need and no lowering does (T2): a conditional bx (Call's
 * NULL return), a generic coprocessor write (ICIALLU), dsb sy, and the F64 load and square root
 * ArchF64.HC uses. Each has a catalog row. */
static void A32BxCond(U8 *b, U8 **p, I64 *r, int cond, int rm) {
  A32W(b, p, r, ((U32)cond << 28) | 0x012FFF10u | (U32)rm);
}
static void A32Mcr(U8 *b, U8 **p, I64 *r, int cp, int opc1, int rt, int crn, int crm, int opc2) {
  A32W(b, p, r, 0xEE000010u | ((U32)opc1 << 21) | ((U32)crn << 16) | ((U32)rt << 12) |
                ((U32)cp << 8) | ((U32)opc2 << 5) | (U32)crm);
}
static void A32DsbSy(U8 *b, U8 **p, I64 *r) { A32W(b, p, r, 0xF57FF04Fu); }
static int A32Vldr(U8 *b, U8 **p, I64 *r, int dd, int rn, I64 off) {
  U32 u = off >= 0 ? (1u << 23) : 0;
  I64 a = off >= 0 ? off : -off;
  if (a % 4 || a > 1020) return 1;
  A32W(b, p, r, 0xED100B00u | u | ((U32)rn << 16) | ((U32)dd << 12) | (U32)(a / 4));
  return 0;
}
static void A32Vsqrt(U8 *b, U8 **p, I64 *r, int dd, int dm) {
  A32W(b, p, r, 0xEEB10BC0u | ((U32)dd << 12) | (U32)dm);
}

/* ── THE SYSTEM-OP GROUP ────────────────────────────────────────────────────────────────────
 *
 * The reference's mstatus.MIE work (host/compiler.c:1128) is CPSR here. Two spellings exist
 * and BOTH are used below, for the reason each is better at one job:
 *
 *   mrs/msr  reads and writes the WHOLE word, which is what PUSHFD/POPFD need -- the point of
 *            the pair is to restore every bit the caller had, not just the I bit.
 *   cpsid/cpsie  change ONE flag and touch nothing else, which is what CLI/STI need; doing
 *            them with a read-modify-write through mrs/msr would clobber the condition flags
 *            between a compare and its branch.
 *
 * `msr CPSR_c, Rm` writes the CONTROL byte only (bits 0..7: mode and the I/F masks), never
 * the flags byte -- so POPFD here restores the mask without disturbing NZCV. That asymmetry
 * with the mrs is deliberate and is the kind of thing a single "write CPSR" encoder would
 * have hidden.
 *
 * THE PARKED VALUE IS CHECKED, by comparing a window above SpProbe's return across three
 * snapshots -- so a CLI/STI swap here is caught (x_sysops.hc rows 0x10000/0x20000/0x40000,
 * the third of which is what catches a CLI lowered to nothing). The NZCV sharing this word
 * could have faked that signal, and a32-sys-sti-noop rules it out by measurement: 0x2FFFF,
 * 0x2FFFF, where row 0x10000 SURVIVING would have meant the compare, not STI, moved the
 * slot. What is
 * NOT checked is a POPFD that never writes CPSR: this arm's NZCV ride in the same word as
 * the I bit, so snapshots from different code paths differ for reasons unrelated to the
 * restore, and the mask that isolates the bit is per-arm. Measured: unmasked this arm reports
 * its own (correct) restore as broken. See be_arm64.c's note and MULTIARCH 3al. */
static void A32MrsCpsr(U8 *b, U8 **p, I64 *r, int rd) {
  A32W(b, p, r, 0xE10F0000u | ((U32)(rd & 15) << 12));
}
static void A32MsrCpsrC(U8 *b, U8 **p, I64 *r, int rm) {
  A32W(b, p, r, 0xE121F000u | (U32)(rm & 15));
}
/* msr cpsr_fc, rm: the control byte AND the flags byte (NZCVQ). IC_SET_FLAGS's write, so that
 * Set(Get()) restores the whole word the way popfq and `move dn,sr` do on the other arms. */
static void A32MsrCpsrFc(U8 *b, U8 **p, I64 *r, int rm) {
  A32W(b, p, r, 0xE129F000u | (U32)(rm & 15));
}
/* cpsid/cpsie #iflags -- the operand is a MASK over {A,I,F} in bits 8..6; 0x80 is I alone. */
static void A32Cpsid(U8 *b, U8 **p, I64 *r, U32 iflags) { A32W(b, p, r, 0xF10C0000u | iflags); }
static void A32Cpsie(U8 *b, U8 **p, I64 *r, U32 iflags) { A32W(b, p, r, 0xF1080000u | iflags); }
static void A32Yield(U8 *b, U8 **p, I64 *r) { A32W(b, p, r, 0xE320F001u); }
static void A32Wfi(U8 *b, U8 **p, I64 *r)   { A32W(b, p, r, 0xE320F003u); }

/* ── THE `lock` STATEMENT: LDREX / STREX ────────────────────────────────────────────────────
 *
 * The narrowest of the five lowerings, and the one that shows why the fixture reads the lock
 * word a BYTE AT A TIME. ARMv7's exclusive pair has no 64-bit single-register form -- LDREXD
 * exists but needs an even/odd register PAIR -- so this arm takes the lock by writing 1 into
 * the LOW FOUR BYTES of the eight-byte cell and clears it by writing 0 back there. Every
 * other arm writes all eight (or, on m68k, sets one bit of one byte). "Taken" therefore means
 * "some byte is non-zero", not "the word equals 1", on pain of a row that is right on three
 * arms and wrong on two.
 *
 * DMB is explicit here, unlike arm64's STLR and x86's plain store: ARMv7 has no ordered
 * load/store-exclusive form, so the barrier IS the acquire and the release. */
static void A32Ldrex(U8 *b, U8 **p, I64 *r, int rt, int rn) {
  A32W(b, p, r, 0xE1900F9Fu | ((U32)rn << 16) | ((U32)rt << 12));
}
static void A32Strex(U8 *b, U8 **p, I64 *r, int rd, int rt, int rn) {
  A32W(b, p, r, 0xE1800F90u | ((U32)rn << 16) | ((U32)rd << 12) | (U32)rt);
}
static void A32DmbIsh(U8 *b, U8 **p, I64 *r) { A32W(b, p, r, 0xF57FF05Bu); }
/* IC_INVLPG's pieces. TLBIMVAAIS (mcr p15,0,Rt,c8,c3,3) is the ALL-ASID, inner-shareable form:
 * it ignores the operand's low 12 bits, where the by-ASID TLBIMVA (c8,c7,1) would read an
 * unaligned address's low byte as an ASID. dsb ishst before, dsb ish + isb after, as on arm64. */
static void A32TlbiMvaaIs(U8 *b, U8 **p, I64 *r, int rt) { A32W(b, p, r, 0xEE080F73u | ((U32)rt << 12)); }
/* mrrc p15, 1, rlo, rhi, c14: CNTVCT, the generic timer's 64-bit virtual count, in ONE
 * instruction (no torn read). Rt is the LOW word and Rt2 the HIGH; swapped halves would stay
 * monotonic for a minute at a time, so the catalog row and the tsc suite pin both. */
static void A32MrrcCntvct(U8 *b, U8 **p, I64 *r, int lo, int hi) {
  A32W(b, p, r, 0xEC500F1Eu | ((U32)hi << 16) | ((U32)lo << 12));
}
static void A32DsbIshst(U8 *b, U8 **p, I64 *r) { A32W(b, p, r, 0xF57FF04Au); }
static void A32DsbIsh(U8 *b, U8 **p, I64 *r)   { A32W(b, p, r, 0xF57FF04Bu); }
static void A32Isb(U8 *b, U8 **p, I64 *r)      { A32W(b, p, r, 0xF57FF06Fu); }
/* The BYTE exclusives (ARMv6K+, so cortex-a15 has them), for IC_LOCK_BT*: one byte holds the
 * whole bit, so those ops never meet a byte-order question. */
static void A32Ldrexb(U8 *b, U8 **p, I64 *r, int rt, int rn) {
  A32W(b, p, r, 0xE1D00F9Fu | ((U32)rn << 16) | ((U32)rt << 12));
}
static void A32Strexb(U8 *b, U8 **p, I64 *r, int rd, int rt, int rn) {
  A32W(b, p, r, 0xE1C00F90u | ((U32)rn << 16) | ((U32)rd << 12) | (U32)rt);
}
/* The DOUBLEWORD exclusive pair, ARMv7-A (the harness runs a Cortex-A15). Rt must be EVEN and
 * Rt2 is Rt+1 implicitly, so a pair is named by its low register; strexd's status Rd must differ
 * from Rn, Rt and Rt+1. Words from arm-none-eabi-as: e1bc4f9f = ldrexd r4,r5,[ip] and
 * e1ac3f96 = strexd r3,r6,r7,[ip]. */
static void A32Ldrexd(U8 *b, U8 **p, I64 *r, int rt, int rn) {
  A32W(b, p, r, 0xE1B00F9Fu | ((U32)rn << 16) | ((U32)rt << 12));
}
static void A32Strexd(U8 *b, U8 **p, I64 *r, int rd, int rt, int rn) {
  A32W(b, p, r, 0xE1A00F90u | ((U32)rn << 16) | ((U32)rd << 12) | (U32)rt);
}
/* bkpt #imm16 -- the resumable DEBUG breakpoint, and it DOES exist in ARM state: `bkpt #0`
 * assembles to 0xE1200070. An earlier version of this file claimed it did not and used `udf`
 * for IC_INT, which would have made a debugger entry and a throw-with-no-handler the same
 * instruction on this arm alone. The immediate is split: bits 19..8 hold imm16's high 12,
 * bits 3..0 the low 4. */
static void A32Bkpt(U8 *b, U8 **p, I64 *r, U32 imm16) {
  A32W(b, p, r, 0xE1200070u | ((imm16 & 0xFFF0u) << 4) | (imm16 & 0xFu));
}

/* b{cond} / bl: the offset field counts words from PC, and PC is this instruction + 8. The
 * condition is a parameter rather than a second encoder because a fused compare-and-branch is
 * the same instruction with a different four bits, and two encoders would be two places for a
 * PC-bias error to live. Reports an out-of-range target; the caller refuses in the final pass
 * only (the sizing pass sees label sentinels -- docs/MULTIARCH.md §3q). */
static int A32Branch(U8 *b, U8 **p, I64 *r, int cond, I64 target, int link) {
  I64 d = target - (*r + 8);
  int bad = 0;
  if (d & 3) bad = 1;
  d >>= 2;
  if (d < -(1 << 23) || d > (1 << 23) - 1) bad = 1;
  A32W(b, p, r, ((U32)cond << 28) | (link ? 0x0B000000u : 0x0A000000u) | ((U32)d & 0xFFFFFFu));
  return bad;
}

/* ── A PC-RELATIVE ADDRESS THAT CANNOT BE OUT OF RANGE ────────────────────────────────────
 *
 * `rd = target`, three words, THE SAME THREE WORDS WHATEVER THE DISTANCE: movw/movt of the
 * displacement, then `add rd, pc, rd`. The `add rd, pc, #imm` this replaced was one word and
 * carried an 8-bit rotated immediate, so it refused any literal more than a rotated constant
 * away from its own instruction -- which is every string in a blob of any size, and is why
 * `x_str.hc` refused on this arm alone while m68k, whose `lea d(pc),an` reaches +-32 KiB,
 * compiled it. A one-word form that works for small blobs and refuses for real ones is the
 * shape that passes a test suite and fails a kernel.
 *
 * A FIXED SIZE IS NOT A CONVENIENCE HERE, IT IS THE REQUIREMENT. During the sizing passes
 * `target` is still a label sentinel, and a sequence whose LENGTH depends on the value moves
 * everything after it between passes, so the two passes never converge (§3q). movw/movt holds
 * any 32-bit displacement, so there is no range to check and no refusal to report.
 *
 * THE PC BIAS IS THE ADD'S, NOT THE SEQUENCE'S: the add sits two words in, and r15 reads as
 * its own address + 8, so the displacement is measured from *r + 16. Measuring it from *r
 * leaves every address eight bytes short -- which still points INSIDE a long string and prints
 * a plausible tail. */
/* Address of a planted global (__try_top, __task, Fs) into rd. Refuses rather than falling
 * back on the reference's absolute HOST pointer, which is meaningless on a cross target --
 * see the arm64 twin. 0 ok, 2 no addressable global. */
/* Acquire: spin until a STREX of 1 succeeds over a word that read 0, then a DMB. */
static int A32LockEnter(U8 *b, U8 **p, I64 *r, I64 addr) {
  int bad = 0;
  A32MovAddr(b, p, r, M_SCR0, (U32)addr);
  A32MovImm(b, p, r, M_SCR2, 1);
  I64 loop = *r;
  A32Ldrex(b, p, r, M_SCR1, M_SCR0);
  bad |= A32DpImm(b, p, r, A32_AL, A32_CMP, 1, 0, M_SCR1, 0);
  bad |= A32Branch(b, p, r, A32_NE, loop, 0);          /* held -- read it again             */
  A32Strex(b, p, r, M_SCR1, M_SCR2, M_SCR0);
  bad |= A32DpImm(b, p, r, A32_AL, A32_CMP, 1, 0, M_SCR1, 0);
  bad |= A32Branch(b, p, r, A32_NE, loop, 0);          /* STREX failed -- start over        */
  A32DmbIsh(b, p, r);
  return bad;
}

/* Release: DMB, then a plain store of 0 to the same four bytes STREX wrote. */
static int A32LockLeave(U8 *b, U8 **p, I64 *r, I64 addr) {
  int bad = 0;
  A32MovAddr(b, p, r, M_SCR0, (U32)addr);
  A32MovImm(b, p, r, M_SCR1, 0);
  A32DmbIsh(b, p, r);
  bad |= A32MemImm(b, p, r, M_SCR1, M_SCR0, 0, 0);
  return bad;
}

static void A32AdrFar(U8 *b, U8 **p, I64 *r, int rd, I64 target);
static int A32GlblAddr(U8 *b, U8 **p, I64 *r, Compiler *cc, int rd, CHashGlblVar *g, I64 data_base) {
  I64 goff = 0;
  if (!g || !HolyAotGlobalBlobOff(cc, (I64)g->data_addr, data_base, &goff)) return 2;
  A32AdrFar(b, p, r, rd, goff);
  return 0;
}

static void A32AdrFar(U8 *b, U8 **p, I64 *r, int rd, I64 target) {
  I64 d = target - (*r + 16);
  A32MovAddr(b, p, r, rd, (U32)d);
  A32AddSubReg(b, p, r, rd, M_PC, rd, 0, 0, 0);
}

/* Forward declarations so the catalog can hold rows for the COMPOSITE sequences below -- the
 * pair push/pop and the 64-bit immediate. Those are where this arm's slot layout
 * ({lo@+0, hi@+4}) and pair order live, so they are exactly what wants checking against the
 * assembler; their parts being correct individually does not make the sequence correct. */
static void A32PushPair(U8 *b, U8 **p, I64 *r, I64 *psd, int lo, int hi);
static void A32PopPair(U8 *b, U8 **p, I64 *r, I64 *psd, int lo, int hi);
static void A32MovImm64(U8 *b, U8 **p, I64 *r, int lo, int hi, I64 v);

/* ── THE ENCODER CATALOG (see target_backend.h's hook note) ───────────────────────────────── */
static U8  g_cat[64];
static U8 *g_cat_p;
static I64 g_cat_r;
#define CB g_cat, &g_cat_p, &g_cat_r
static void CatBegin(void) { g_cat_p = g_cat; g_cat_r = 0; }
static int CatEnd(const char *text, int enc_rc) {
  int n = (int)(g_cat_p - g_cat);
  if (enc_rc) { fprintf(stderr, "catalog: encoder REFUSED a row it must encode: %s\n", text); return 1; }
  if (!n)     { fprintf(stderr, "catalog: row emitted no bytes: %s\n", text); return 1; }
  for (int i = 0; i < n; i++) printf("%02x", g_cat[i]);
  printf("\t%s\n", text);
  return 0;
}

static int A32Catalog(void) {
  int rc = 0;
  CatBegin(); rc |= CatEnd("sub sp, sp, #48",  A32AddSubImm(CB, M_SP, M_SP, 48, 1));
  CatBegin(); rc |= CatEnd("add r11, sp, #48", A32AddSubImm(CB, M_FP, M_SP, 48, 0));
  /* a rotated immediate: 0x3F000 is 0xFC ror 22, which the plain 8-bit field cannot hold */
  CatBegin(); rc |= CatEnd("sub sp, sp, #258048", A32AddSubImm(CB, M_SP, M_SP, 258048, 1));
  CatBegin(); rc |= CatEnd("add sp, sp, #48",  A32AddSubImm(CB, M_SP, M_SP, -48, 1));
  /* the four register forms: a 32-bit add, then the two halves of a 64-bit add and subtract */
  CatBegin(); A32AddSubReg(CB, M_ACC, M_SCR0, M_SCR1, 0, 0, 0); rc |= CatEnd("add r4, r6, r7", 0);
  CatBegin(); A32AddSubReg(CB, M_ACC, M_SCR0, M_SCR1, 0, 1, 0); rc |= CatEnd("adds r4, r6, r7", 0);
  CatBegin(); A32AddSubReg(CB, M_ACCHI, M_SCR0, M_SCR1, 0, 0, 1); rc |= CatEnd("adc r5, r6, r7", 0);
  CatBegin(); A32AddSubReg(CB, M_ACC, M_SCR0, M_SCR1, 1, 1, 0); rc |= CatEnd("subs r4, r6, r7", 0);
  CatBegin(); A32AddSubReg(CB, M_ACCHI, M_SCR0, M_SCR1, 1, 0, 1); rc |= CatEnd("sbc r5, r6, r7", 0);
  CatBegin(); A32MovReg(CB, M_ACC, M_SCR0); rc |= CatEnd("mov r4, r6", 0);
  /* immediates: rotated form, inverted form, and the movw/movt pair */
  CatBegin(); A32MovImm(CB, M_ACC, 0xFF);        rc |= CatEnd("mov r4, #255", 0);
  CatBegin(); A32MovImm(CB, M_ACC, 0xFFFFFF00u); rc |= CatEnd("mvn r4, #255", 0);
  CatBegin(); A32MovImm(CB, M_ACC, 0x12345678u);
  rc |= CatEnd("movw r4, #0x5678; movt r4, #0x1234", 0);
  CatBegin(); A32MovAddr(CB, M_ACC, 0x40000000u);
  rc |= CatEnd("movw r4, #0x0; movt r4, #0x4000", 0);
  /* memory, both directions of the offset: the negative one is the frame case */
  CatBegin(); rc |= CatEnd("str lr, [sp]",       A32MemImm(CB, M_LR, M_SP, 0, 0));
  CatBegin(); rc |= CatEnd("str r11, [sp, #4]",  A32MemImm(CB, M_FP, M_SP, 4, 0));
  CatBegin(); rc |= CatEnd("ldr r4, [r11, #-8]", A32MemImm(CB, M_ACC, M_FP, -8, 1));
  CatBegin(); rc |= CatEnd("ldr r4, [r6, #4095]",A32MemImm(CB, M_ACC, M_SCR0, 4095, 1));
  /* the whole-prologue save, and the pair in the other direction */
  CatBegin(); A32PushMask(CB, (1u << M_LR) | (1u << M_FP) | (1u << M_ACC) | (1u << M_ACCHI));
  rc |= CatEnd("push {r4, r5, r11, lr}", 0);
  CatBegin(); A32PopMask(CB, (1u << M_LR) | (1u << M_FP) | (1u << M_ACC) | (1u << M_ACCHI));
  rc |= CatEnd("pop {r4, r5, r11, lr}", 0);
  /* branches BOTH ways: a +8 PC bias error is invisible in only one direction */
  CatBegin(); rc |= CatEnd("b . + 16", A32Branch(CB, A32_AL, 16, 0));
  /* The unwind's two. BX is two nibbles from the BLX this arm already had, and UDF is the
   * encoding the architecture PROMISES stays undefined -- both exactly the kind of row where
   * an assembler's opinion is worth more than mine. */
  CatBegin(); A32Bx(CB, M_SCR0);                                        rc |= CatEnd("bx r6", 0);
  CatBegin(); A32Blx(CB, M_SCR0);                                       rc |= CatEnd("blx r6", 0);
  CatBegin(); A32Udf(CB);                                               rc |= CatEnd("udf #0", 0);
  /* the Kernel/Arch bodies' own forms (T2) */
  CatBegin(); A32BxCond(CB, A32_EQ, M_LR);                              rc |= CatEnd("bxeq lr", 0);
  CatBegin(); A32BxCond(CB, A32_AL, M_SCR0);                            rc |= CatEnd("bx r6", 0);
  CatBegin(); A32Mcr(CB, 15, 0, 0, 7, 5, 0);                            rc |= CatEnd("mcr p15, 0, r0, c7, c5, 0", 0);
  CatBegin(); A32Mcr(CB, 15, 7, M_SCR1, 15, 14, 7);                     rc |= CatEnd("mcr p15, 7, r7, c15, c14, 7", 0);
  CatBegin(); A32DsbSy(CB);                                             rc |= CatEnd("dsb", 0);
  CatBegin(); rc |= CatEnd("vldr d0, [sp]",        A32Vldr(CB, 0, M_SP, 0));
  CatBegin(); rc |= CatEnd("vldr d15, [r6, #-1020]", A32Vldr(CB, 15, M_SCR0, -1020));
  CatBegin(); A32MovHalf(CB, M_SCR2, 0xFFFF, 0);                        rc |= CatEnd("movw r12, #0xffff", 0);
  CatBegin(); A32MovHalf(CB, M_SCR0, 0x8001, 1);                        rc |= CatEnd("movt r6, #0x8001", 0);
  CatBegin(); A32Vsqrt(CB, 1, 2);                                       rc |= CatEnd("vsqrt.f64 d1, d2", 0);
  /* the system-op group. cpsid/cpsie are UNCONDITIONAL-space words (0xF1..), a different
   * encoding family from everything else here, and their #0x80 is the I bit alone. */
  CatBegin(); A32MrsCpsr(CB, M_SCR0);   rc |= CatEnd("mrs r6, CPSR", 0);
  CatBegin(); A32MsrCpsrC(CB, M_SCR0);  rc |= CatEnd("msr CPSR_c, r6", 0);
  CatBegin(); A32MsrCpsrFc(CB, M_SCR0); rc |= CatEnd("msr CPSR_fc, r6", 0);
  CatBegin(); A32Cpsid(CB, 0x80);       rc |= CatEnd("cpsid i", 0);
  CatBegin(); A32Cpsie(CB, 0x80);       rc |= CatEnd("cpsie i", 0);
  CatBegin(); A32Yield(CB);             rc |= CatEnd("yield", 0);
  CatBegin(); A32Wfi(CB);               rc |= CatEnd("wfi", 0);
  CatBegin(); A32Bkpt(CB, 0);           rc |= CatEnd("bkpt #0", 0);
  CatBegin(); A32Bkpt(CB, 0x1234);      rc |= CatEnd("bkpt #0x1234", 0);
  CatBegin(); rc |= CatEnd("bl . - 8", A32Branch(CB, A32_AL, -8, 1));
  CatBegin(); A32Blx(CB, M_SCR2);  rc |= CatEnd("blx r12", 0);
  CatBegin(); A32BxLr(CB);         rc |= CatEnd("bx lr", 0);
  /* the far PC-relative address, as ONE row: the three words are individually above, and
   * what wants checking is the +16 bias the composite depends on. */
  CatBegin(); A32AdrFar(CB, M_ACC, 0x12345678 + 16);
  rc |= CatEnd("movw r4, #0x5678; movt r4, #0x1234; add r4, pc, r4", 0);
  /* the 64-bit negate's two halves */
  CatBegin(); rc |= CatEnd("rsbs r4, r4, #0", A32RsbImm(CB, M_ACC, M_ACC, 0, 1, 0));
  CatBegin(); rc |= CatEnd("rsc r5, r5, #0",  A32RsbImm(CB, M_ACCHI, M_ACCHI, 0, 0, 1));
  /* add rd, pc, rm -- the register form the global-address sequence ends with */
  CatBegin(); A32AddSubReg(CB, M_ACC, M_PC, M_ACC, 0, 0, 0); rc |= CatEnd("add r4, pc, r4", 0);
  CatBegin(); A32MvnReg(CB, M_ACC, M_SCR0); rc |= CatEnd("mvn r4, r6", 0);
  /* the divide loop's two new spellings: the doubling that IS a 128-bit shift, and the
   * flag-setting subtract-immediate the counter needs. */
  CatBegin(); A32AddSubReg(CB, M_R0, M_R0, M_R0, 0, 1, 1); rc |= CatEnd("adcs r0, r0, r0", 0);
  CatBegin(); rc |= CatEnd("subs r2, r2, #1", A32DpImm(CB, A32_AL, A32_SUB, 1, M_R2, M_R2, 1));
  /* floating point. Every field here is one the manual packs oddly: the single-register
   * number is SPLIT across two places and the split differs between the VMOV form (bit 7 /
   * bits 19:16) and the VCVT form (bit 22 / bits 15:12), so ODD single registers get their
   * own rows. A wrong split still assembles -- as a different register. */
  CatBegin(); A32VfpBin(CB, A32_VADD, 1, 1, 2);     rc |= CatEnd("vadd.f64 d1, d1, d2", 0);
  CatBegin(); A32VfpBin(CB, A32_VDIV, 1, 1, 2);     rc |= CatEnd("vdiv.f64 d1, d1, d2", 0);
  CatBegin(); A32Vcmp(CB, 1, 2);                    rc |= CatEnd("vcmp.f64 d1, d2", 0);
  CatBegin(); A32Vmrs(CB);                          rc |= CatEnd("vmrs APSR_nzcv, fpscr", 0);
  CatBegin(); A32MovImmCond(CB, A32_CC_MI, 0, 1);   rc |= CatEnd("movmi r0, #1", 0);
  CatBegin(); A32MovImmCond(CB, A32_CC_LS, 0, 1);   rc |= CatEnd("movls r0, #1", 0);
  CatBegin(); A32VfpBin(CB, A32_VSUB, 1, 1, 2);     rc |= CatEnd("vsub.f64 d1, d1, d2", 0);
  CatBegin(); A32VfpBin(CB, A32_VMUL, 1, 1, 3);     rc |= CatEnd("vmul.f64 d1, d1, d3", 0);
  CatBegin(); A32VabsF64(CB, 1, 1);                 rc |= CatEnd("vabs.f64 d1, d1", 0);
  CatBegin(); A32VmovSR(CB, 8, M_ACC, 0);           rc |= CatEnd("vmov s8, r4", 0);
  CatBegin(); A32VmovSR(CB, 9, M_ACC, 0);           rc |= CatEnd("vmov s9, r4", 0);
  CatBegin(); A32VmovSR(CB, 8, M_ACC, 1);           rc |= CatEnd("vmov r4, s8", 0);
  CatBegin(); A32VmovDRR(CB, 1, M_ACC, M_ACCHI, 0); rc |= CatEnd("vmov d1, r4, r5", 0);
  CatBegin(); A32VmovDRR(CB, 1, M_ACC, M_ACCHI, 1); rc |= CatEnd("vmov r4, r5, d1", 0);
  CatBegin(); A32VcvtF64Int(CB, 1, 8, 1);           rc |= CatEnd("vcvt.f64.s32 d1, s8", 0);
  CatBegin(); A32VcvtF64Int(CB, 1, 9, 1);           rc |= CatEnd("vcvt.f64.s32 d1, s9", 0);
  CatBegin(); A32VcvtF64Int(CB, 2, 8, 0);           rc |= CatEnd("vcvt.f64.u32 d2, s8", 0);
  CatBegin(); A32VcvtU32F64(CB, 8, 1);              rc |= CatEnd("vcvt.u32.f64 s8, d1", 0);
  CatBegin(); A32VcvtU32F64(CB, 9, 1);              rc |= CatEnd("vcvt.u32.f64 s9, d1", 0);
  CatBegin(); rc |= CatEnd("cmp r5, #0", A32DpImm(CB, A32_AL, A32_CMP, 1, 0, M_ACCHI, 0));
  CatBegin(); A32DpReg(CB, A32_HS, A32_MOV, 0, M_R0, 0, M_SCR3); rc |= CatEnd("movhs r0, r3", 0);
  CatBegin(); rc |= CatEnd("orrhs r4, r4, #1", A32DpImm(CB, A32_HS, A32_ORR, 0, M_ACC, M_ACC, 1));
  /* sbcs -- the HIGH half of a 64-bit compare, which is the one that leaves N, V and C
   * describing the whole value. The plain `sbc` row above is the arithmetic form; this is the
   * flag-setting one, and they differ in exactly the bit that makes the comparison work. */
  CatBegin(); A32AddSubReg(CB, M_SCR2, M_ACCHI, M_SCR1, 1, 1, 1); rc |= CatEnd("sbcs r12, r5, r7", 0);
  /* the logical group, per half, and the orrs that reduces a pair to one Z bit */
  CatBegin(); A32DpReg(CB, A32_AL, A32_AND, 0, M_ACC, M_ACC, M_SCR0);   rc |= CatEnd("and r4, r4, r6", 0);
  CatBegin(); A32DpReg(CB, A32_AL, A32_ORR, 0, M_ACCHI, M_ACCHI, M_SCR1); rc |= CatEnd("orr r5, r5, r7", 0);
  CatBegin(); A32DpReg(CB, A32_AL, A32_EOR, 0, M_SCR2, M_ACC, M_SCR0);  rc |= CatEnd("eor r12, r4, r6", 0);
  CatBegin(); A32DpReg(CB, A32_AL, A32_ORR, 1, M_SCR2, M_ACC, M_ACCHI); rc |= CatEnd("orrs r12, r4, r5", 0);
  CatBegin(); A32DpReg(CB, A32_AL, A32_CMP, 1, 0, M_ACC, M_SCR0);       rc |= CatEnd("cmp r4, r6", 0);
  /* the `lock` statement's exclusive pair and its barrier. STREX's three register fields are
   * in an order nothing else in this encoder uses (Rn in 19:16, Rd in 15:12, Rt in 3:0), and
   * swapping Rd with Rt gives a working instruction that reports the wrong status. DMB's
   * domain nibble is likewise a value `as` can check and a single hart cannot. */
  CatBegin(); A32Ldrex(CB, M_SCR1, M_SCR0);        rc |= CatEnd("ldrex r7, [r6]", 0);
  CatBegin(); A32Strex(CB, M_SCR1, M_SCR2, M_SCR0); rc |= CatEnd("strex r7, r12, [r6]", 0);
  CatBegin(); A32DmbIsh(CB);                       rc |= CatEnd("dmb ish", 0);
  CatBegin(); A32TlbiMvaaIs(CB, M_SCR0);           rc |= CatEnd("mcr p15, 0, r6, c8, c3, 3", 0);
  CatBegin(); A32DsbIshst(CB);                     rc |= CatEnd("dsb ishst", 0);
  CatBegin(); A32DsbIsh(CB);                       rc |= CatEnd("dsb ish", 0);
  CatBegin(); A32Isb(CB);                          rc |= CatEnd("isb", 0);
  CatBegin(); A32MrrcCntvct(CB, M_ACC, M_ACCHI);   rc |= CatEnd("mrrc p15, 1, r4, r5, c14", 0);
  /* IC_XCHG_I64's doubleword pair: Rt names an even/odd PAIR, and strexd's status Rd sits
   * where strex's does -- the same swap hazard, one register wider. */
  CatBegin(); A32Ldrexd(CB, M_ACC, M_SCR2);         rc |= CatEnd("ldrexd r4, r5, [r12]", 0);
  CatBegin(); A32Strexd(CB, M_SCR3, M_SCR0, M_SCR2); rc |= CatEnd("strexd r3, r6, r7, [r12]", 0);
  CatBegin(); A32Ldrexb(CB, M_ACC, M_SCR2);         rc |= CatEnd("ldrexb r4, [r12]", 0);
  CatBegin(); A32Strexb(CB, M_SCR3, M_ACCHI, M_SCR2); rc |= CatEnd("strexb r3, r5, [r12]", 0);
  CatBegin(); A32DpReg(CB, A32_AL, A32_BIC, 0, M_ACCHI, M_ACC, M_SCR1); rc |= CatEnd("bic r5, r4, r7", 0);
  CatBegin(); A32DpShiftImm(CB, A32_AL, A32_ORR, 0, M_SCR3, M_SCR3, M_SCR1, A32_LSL, 29);
  rc |= CatEnd("orr r3, r3, r7, lsl #29", 0);
  /* the conditional moves a boolean is built from -- one row per CONDITION FAMILY, because the
   * condition field is what the comparison lowering computes and a wrong one is a wrong answer
   * rather than a wrong encoding */
  CatBegin(); rc |= CatEnd("moveq r4, #1", A32DpImm(CB, A32_EQ, A32_MOV, 0, M_ACC, 0, 1));
  CatBegin(); rc |= CatEnd("movne r4, #0", A32DpImm(CB, A32_NE, A32_MOV, 0, M_ACC, 0, 0));
  CatBegin(); rc |= CatEnd("movlt r4, #1", A32DpImm(CB, A32_LT, A32_MOV, 0, M_ACC, 0, 1));
  CatBegin(); rc |= CatEnd("movge r4, #0", A32DpImm(CB, A32_GE, A32_MOV, 0, M_ACC, 0, 0));
  CatBegin(); rc |= CatEnd("movlo r4, #1", A32DpImm(CB, A32_LO, A32_MOV, 0, M_ACC, 0, 1));
  CatBegin(); rc |= CatEnd("movhs r4, #0", A32DpImm(CB, A32_HS, A32_MOV, 0, M_ACC, 0, 0));
  CatBegin(); rc |= CatEnd("mov r5, #0",   A32DpImm(CB, A32_AL, A32_MOV, 0, M_ACCHI, 0, 0));
  /* the 32x32 -> 64 multiply and the accumulating cross terms */
  CatBegin(); A32Umull(CB, M_SCR2, M_SCR3, M_ACC, M_SCR0); rc |= CatEnd("umull r12, r3, r4, r6", 0);
  CatBegin(); A32Mla(CB, M_SCR3, M_ACC, M_SCR1, M_SCR3);   rc |= CatEnd("mla r3, r4, r7, r3", 0);
  /* the shifted-operand forms, register amount and immediate amount */
  CatBegin(); A32DpShiftReg(CB, A32_AL, A32_MOV, 0, M_SCR3, 0, M_ACCHI, A32_LSL, M_SCR0);
  rc |= CatEnd("lsl r3, r5, r6", 0);
  CatBegin(); A32DpShiftReg(CB, A32_AL, A32_ORR, 0, M_SCR3, M_SCR3, M_ACC, A32_LSR, M_SCR2);
  rc |= CatEnd("orr r3, r3, r4, lsr r12", 0);
  CatBegin(); A32DpShiftReg(CB, A32_AL, A32_MOV, 0, M_ACCHI, 0, M_ACCHI, A32_ASR, M_SCR0);
  rc |= CatEnd("asr r5, r5, r6", 0);
  CatBegin(); A32DpShiftImm(CB, A32_AL, A32_MOV, 0, M_SCR2, 0, M_SCR0, A32_LSR, 5);
  rc |= CatEnd("lsr r12, r6, #5", 0);
  /* the two amount constants the pair shift computes with */
  CatBegin(); rc |= CatEnd("and r6, r6, #63",  A32DpImm(CB, A32_AL, A32_AND, 0, M_SCR0, M_SCR0, 63));
  CatBegin(); rc |= CatEnd("rsb r12, r6, #32", A32RsbImm(CB, M_SCR2, M_SCR0, 32, 0, 0));
  /* the three memory classes this arm needs for five widths, both directions */
  CatBegin(); rc |= CatEnd("ldrb r4, [r6]",        A32MemByte(CB, M_ACC, M_SCR0, 0, 1));
  CatBegin(); rc |= CatEnd("strb r4, [r11, #-8]",  A32MemByte(CB, M_ACC, M_FP, -8, 0));
  CatBegin(); rc |= CatEnd("ldrh r4, [r6]",        A32MemHalf(CB, M_ACC, M_SCR0, 0, 1, A32_SH_H));
  CatBegin(); rc |= CatEnd("ldrsb r4, [r11, #-8]", A32MemHalf(CB, M_ACC, M_FP, -8, 1, A32_SH_SB));
  CatBegin(); rc |= CatEnd("ldrsh r4, [r11, #255]",A32MemHalf(CB, M_ACC, M_FP, 255, 1, A32_SH_SH));
  CatBegin(); rc |= CatEnd("strh r4, [r11, #-8]",  A32MemHalf(CB, M_ACC, M_FP, -8, 0, A32_SH_H));
  /* the sign of a narrow value's high half, and a PC-relative address BEHIND the instruction */
  CatBegin(); A32DpShiftImm(CB, A32_AL, A32_MOV, 0, M_ACCHI, 0, M_ACC, A32_ASR, 31);
  rc |= CatEnd("asr r5, r4, #31", 0);
  /* ... and BACKWARDS, which is where a function entry sits: the displacement is negative
   * and movw/movt must carry it as the low and high halves of a 32-bit two's complement. */
  CatBegin(); A32AdrFar(CB, M_ACC, -0x1000 + 16);
  rc |= CatEnd("movw r4, #0xf000; movt r4, #0xffff; add r4, pc, r4", 0);
  /* a CONDITIONAL branch, which is the fused compare-and-branch's whole point */
  CatBegin(); rc |= CatEnd("blt . + 16", A32Branch(CB, A32_LT, 16, 0));
  CatBegin(); rc |= CatEnd("bne . - 8",  A32Branch(CB, A32_NE, -8, 0));
  /* the composites: the slot's LAYOUT and the pair's halves, in bytes `as` agrees with */
  { I64 sd = 0;
    CatBegin(); A32PushPair(CB, &sd, M_ACC, M_ACCHI);
    rc |= CatEnd("sub sp, sp, #8; str r4, [sp]; str r5, [sp, #4]", 0);
    CatBegin(); A32PopPair(CB, &sd, M_ACC, M_ACCHI);
    rc |= CatEnd("ldr r4, [sp]; ldr r5, [sp, #4]; add sp, sp, #8", 0);
    CatBegin(); A32MovImm64(CB, M_ACC, M_ACCHI, 0x1122334455667788LL);
    rc |= CatEnd("movw r4, #0x7788; movt r4, #0x5566; movw r5, #0x3344; movt r5, #0x1122", 0); }
  return rc;
}

/* The eval slot, read from the descriptor: 8 bytes here, holding an I64 as {lo@+0, hi@+4}.
 * THAT LAYOUT IS rv32's CONVENTION AND IT IS LITTLE-ENDIAN, which is why it transfers to this
 * arm and must NOT be copied to m68k (docs/MULTIARCH.md §3p). */
/* A FRAME QUANTITY IS NOT AN IMMEDIATE QUESTION, so it does not get an immediate-shaped
 * refusal. Every `sp`/`fp` adjustment and every `fp + local_offset` goes through here: try
 * the immediate form, and when the bit pattern does not fit, materialise the constant and
 * use the register form -- which is exactly what the encoder's own closing comment has
 * always said the caller should do, and what no caller did.
 *
 * It replaced six sites that refused instead, with two measured boundaries behind them:
 * arm64 compiled a 2048-byte frame and refused 4096 (the text said "24-bit immediate", which
 * is what the LSL #12 form WOULD give if the low 12 bits were clear), and arm32's was not a
 * boundary at all but a HOLE -- 1008 ok, 1016 refused, 1024 ok, 1032 refused, 1040 ok, 2400
 * ok, 4096 refused -- because an A32 immediate is an 8-bit value rotated by an even amount.
 * Adding one I64 to a function could make it uncompilable and removing it could fix it.
 *
 * The scratch is the eval scratch, never an argument or return register: it is dead at every
 * caller (a prologue before the spill loop, an epilogue after the return value is placed, and
 * the start of an IC_LEA's own lowering). */
static void A32FrameAdj(U8 *b, U8 **p, I64 *r, int rd, int rn, I64 imm, int sub) {
  if (!A32AddSubImm(b, p, r, rd, rn, imm, sub)) return;
  A32MovImm(b, p, r, M_SCR2, (U32)(imm < 0 ? -imm : imm));
  A32AddSubReg(b, p, r, rd, rn, M_SCR2, imm < 0 ? !sub : sub, 0, 0);
}

static I64 g_slot = 8;

static void A32BeginCompile(Compiler *cc) { g_slot = cc->tgt->slot_size; }
static void A32BeginPass(Compiler *cc)    { (void)cc; }

static int A32Refuse(const char *why, U8 code) {
  fprintf(stderr, "holyc: --target arm32: %s -- %s (%#04x)\n", why, IcName(code), (unsigned)code);
  return 1;
}

static int A32EmitExprPrologue(Compiler *cc, U8 *buf, U8 **pptr, I64 *prip) {
  (void)cc; (void)buf; (void)pptr; (void)prip;
  fprintf(stderr, "holyc: --target arm32: no frameless-expression prologue yet\n");
  return 1;
}

static int A32EmitHelpers(Compiler *cc, U8 *buf, U8 **pptr, I64 *prip) {
  (void)cc; (void)buf; (void)pptr; (void)prip;
  return 0;
}

/* ── THE PAIR, WHICH IS THIS ARM'S WHOLE POINT ─────────────────────────────────────────────
 *
 * An `I64` does not fit a register, so every value is (lo, hi). ACC is r4:r5, the ABI's return
 * is r0:r1 (low first -- the OPPOSITE of m68k's d0:d1), and a slot on the eval stack is
 * {lo@+0, hi@+4}. Everything below moves pairs; there is no 64-bit anything in the ISA.
 */
static void A32PushPair(U8 *b, U8 **p, I64 *r, I64 *psd, int lo, int hi) {
  A32AddSubImm(b, p, r, M_SP, M_SP, g_slot, 1);
  A32MemImm(b, p, r, lo, M_SP, 0, 0);
  A32MemImm(b, p, r, hi, M_SP, 4, 0);
  (*psd)++;
}
static void A32PopPair(U8 *b, U8 **p, I64 *r, I64 *psd, int lo, int hi) {
  A32MemImm(b, p, r, lo, M_SP, 0, 1);
  A32MemImm(b, p, r, hi, M_SP, 4, 1);
  A32AddSubImm(b, p, r, M_SP, M_SP, g_slot, 0);
  (*psd)--;
}
/* A 64-bit immediate is two 32-bit immediates; the high half is NOT optional and NOT derivable
 * from the low one -- a 32-bit arm that leaves it at whatever was there prints a right answer
 * for every value below 2^32, which is most of a corpus (hence tests/x86/exec/x_imm_*.hc). */
static void A32MovImm64(U8 *b, U8 **p, I64 *r, int lo, int hi, I64 v) {
  A32MovImm(b, p, r, lo, (U32)((U64)v & 0xFFFFFFFFu));
  A32MovImm(b, p, r, hi, (U32)(((U64)v >> 32) & 0xFFFFFFFFu));
}

/* ── A TYPED ACCESS, WIDENED INTO A PAIR ──────────────────────────────────────────────────
 *
 * HolyC loads and stores a narrow object at its own width and keeps the value in a register
 * as a full 64-bit quantity — two registers here, so every narrow LOAD has a second half to
 * produce and every narrow STORE has one to drop. The high half is the sign of the low one
 * (`asr #31`) or zero, and getting that wrong is invisible for small positive values, which
 * is most of a corpus: `tests/x86/exec/x_narrow.hc` is the case that reads it.
 *
 * A STORE WRITES THE LOW HALF ONLY, and that is not a shortcut — assigning an I64 to an I32
 * object truncates, which is the same thing. */
/* A FRAME OFFSET OUT OF ITS FORM'S REACH IS AN ADDRESS, NOT A REFUSAL. ldr/str/ldrb/strb take
 * +-4095 and the halfword/signed-byte class only +-255 (A32MemHalf), so a big frame -- the
 * REPL image's ICToRISCV is the first -- refused its far narrow locals while the near ones
 * compiled. Past the reach, the address goes into r12 (fp + off, which A32FrameAdj forms
 * whatever the value) and the access is at 0. The offset is a frame constant, the same in
 * both passes, so the choice cannot change an instruction's size between them. The pair form
 * also reads off+4, so its reach is 4091. r12 is free here: the callers pass the value in
 * ACC/ACCHI and nothing else live is in it. */
static int A32FarBase(U8 *b, U8 **p, I64 *r, int *rn, I64 *off, U8 pty) {
  I64 a = *off < 0 ? -*off : *off, reach;
  switch (pty) {
    case RT_I8: case RT_I16: case RT_U16: reach = 0xFF;      break;  /* the split-nibble class */
    case RT_U8: case RT_I32: case RT_U32: reach = 0xFFF;     break;
    default:                              reach = 0xFFF - 4; break;  /* two words: off, off+4 */
  }
  if (a <= reach) return 0;
  A32FrameAdj(b, p, r, M_SCR2, *rn, *off, 0);
  *rn = M_SCR2; *off = 0;
  return 1;
}

static int A32TypedLoad(U8 *b, U8 **p, I64 *r, int lo, int hi, int rn, I64 off, U8 pty) {
  int rc, sgn;
  A32FarBase(b, p, r, &rn, &off, pty);
  switch (pty) {
    /* RT_F64 is EIGHT BYTES and nothing else: F64 travels as its raw pattern in integer
     * registers here, so an F64 slot is an I64 slot. x86-64 reaches the same answer through
     * its `default:` -- a silent 64-bit fallback -- which is why THIS kind of explicit
     * refusal is what found the missing row, rather than a wrong answer finding it later. */
    case 0: case RT_I64: case RT_U64: case RT_F64:
      return A32MemImm(b, p, r, lo, rn, off, 1) || A32MemImm(b, p, r, hi, rn, off + 4, 1);
    case RT_I8:  rc = A32MemHalf(b, p, r, lo, rn, off, 1, A32_SH_SB); sgn = 1; break;
    case RT_U8:  rc = A32MemByte(b, p, r, lo, rn, off, 1);            sgn = 0; break;
    case RT_I16: rc = A32MemHalf(b, p, r, lo, rn, off, 1, A32_SH_SH); sgn = 1; break;
    case RT_U16: rc = A32MemHalf(b, p, r, lo, rn, off, 1, A32_SH_H);  sgn = 0; break;
    case RT_I32: rc = A32MemImm(b, p, r, lo, rn, off, 1);             sgn = 1; break;
    case RT_U32: rc = A32MemImm(b, p, r, lo, rn, off, 1);             sgn = 0; break;
    default: return 1;
  }
  if (rc) return 1;
  if (sgn) A32DpShiftImm(b, p, r, A32_AL, A32_MOV, 0, hi, 0, lo, A32_ASR, 31);
  else     A32MovImm(b, p, r, hi, 0);
  return 0;
}
static int A32TypedStore(U8 *b, U8 **p, I64 *r, int lo, int hi, int rn, I64 off, U8 pty) {
  A32FarBase(b, p, r, &rn, &off, pty);
  switch (pty) {
    case 0: case RT_I64: case RT_U64: case RT_F64:  /* see the load above */
      return A32MemImm(b, p, r, lo, rn, off, 0) || A32MemImm(b, p, r, hi, rn, off + 4, 0);
    case RT_I8:  case RT_U8:  return A32MemByte(b, p, r, lo, rn, off, 0);
    case RT_I16: case RT_U16: return A32MemHalf(b, p, r, lo, rn, off, 0, A32_SH_H);
    case RT_I32: case RT_U32: return A32MemImm(b, p, r, lo, rn, off, 0);
    default: return 1;
  }
}

/* ── 64-BIT DIVISION, WHICH NEITHER PAIR ARM HAS ──────────────────────────────────────────
 *
 * ARMv7-A's `sdiv`/`udiv` are OPTIONAL -- the Integer Divide extension is mandatory only on
 * the R and M profiles -- and are 32-bit even where they exist. m68k's `divs.l`/`divu.l` reach
 * 64/32 on the 68020 and no further. So a 64-bit divide is a LOOP on both arms: restoring
 * shift-and-subtract, one quotient bit per iteration, the same algebra expressed in two
 * different sets of flags.
 *
 * THE 128-BIT SHIFT IS FOUR INSTRUCTIONS, FROM THIS ARM'S OWN CARRY RULE. `adds rd, rn, rn`
 * doubles a register and leaves the bit that fell out in C; `adcs` shifts that C back in at
 * the bottom of the next one. So remainder:quotient moves left as one 128-bit quantity in
 * four instructions. m68k reaches four as well, through `lsl` followed by three `roxl` -- a
 * rotate THROUGH the X flag, which ARM has only in the right direction (`rrx`). Same count,
 * unrelated reasons, and neither sequence was copied from the other.
 *
 * IT IS EMITTED INLINE RATHER THAN CALLED. `emit_helpers` runs AFTER the IC stream, so a
 * helper would be a forward branch to an address the sizing pass has not placed; inline costs
 * about twenty words per divide and needs no convergence argument. Size is what to revisit
 * here, not correctness.
 *
 * `x / 0` AND INT64_MIN / -1 ARE NOT DEFINED, deliberately. tests/x86/exec/x_div.hc records
 * why it asks about neither: RISC-V defines them, x86 faults, and this port follows x86 as
 * TempleOS did. This loop would answer a third thing again -- dividing by zero never
 * subtracts, so it shifts out ~0 -- and an answer nothing checks is not a specification.
 *
 * THE SIGNS ARE PARKED BELOW sp, NOT PUSHED. The eval stack is the same stack, and `psd`
 * accounts for every slot on it; eight bytes taken and given back between two ICs are
 * invisible to that accounting, where a push would not be. */
static int A32DivMod(U8 *b, U8 **p, I64 *r, I64 *psd, int want_rem, int is_signed) {
  I64 loop, skip;
  A32PopPair(b, p, r, psd, M_SCR0, M_SCR1);      /* divisor  r6:r7                        */
  A32PopPair(b, p, r, psd, M_ACC,  M_ACCHI);     /* dividend r4:r5, which BECOMES the quotient */

  if (is_signed) {
    if (A32AddSubImm(b, p, r, M_SP, M_SP, 8, 1))
      return A32Refuse("the divide's sign slots have no immediate form", IC_DIV);
    A32MemImm(b, p, r, M_ACCHI, M_SP, 0, 0);                         /* dividend's sign  */
    A32DpReg(b, p, r, A32_AL, A32_EOR, 0, M_SCR3, M_ACCHI, M_SCR1);
    A32MemImm(b, p, r, M_SCR3, M_SP, 4, 0);                          /* quotient's sign  */
    /* |dividend| and |divisor|, each behind a branch rather than predicated: the negate is
     * `rsbs` then `rsc`, and the first half SETS the flags the second half consumes, so the
     * pair cannot carry a condition computed before it. */
    A32DpImm(b, p, r, A32_AL, A32_CMP, 1, 0, M_ACCHI, 0);
    skip = *r + 12;
    A32Branch(b, p, r, A32_GE, skip, 0);
    A32RsbImm(b, p, r, M_ACC,   M_ACC,   0, 1, 0);
    A32RsbImm(b, p, r, M_ACCHI, M_ACCHI, 0, 0, 1);
    if (*r != skip) return A32Refuse("internal: the divide's negate is not two words", IC_DIV);
    A32DpImm(b, p, r, A32_AL, A32_CMP, 1, 0, M_SCR1, 0);
    skip = *r + 12;
    A32Branch(b, p, r, A32_GE, skip, 0);
    A32RsbImm(b, p, r, M_SCR0, M_SCR0, 0, 1, 0);
    A32RsbImm(b, p, r, M_SCR1, M_SCR1, 0, 0, 1);
    if (*r != skip) return A32Refuse("internal: the divide's negate is not two words", IC_DIV);
  }

  A32MovImm(b, p, r, M_R0, 0);                   /* remainder, which starts empty         */
  A32MovImm(b, p, r, M_R1, 0);
  A32MovImm(b, p, r, M_R2, 64);                  /* one iteration per bit of the quotient */
  loop = *r;
  A32AddSubReg(b, p, r, M_ACC,   M_ACC,   M_ACC,   0, 1, 0);   /* adds r4,r4,r4 : q_lo<<1 */
  A32AddSubReg(b, p, r, M_ACCHI, M_ACCHI, M_ACCHI, 0, 1, 1);   /* adcs ... q_hi           */
  A32AddSubReg(b, p, r, M_R0,    M_R0,    M_R0,    0, 1, 1);   /* adcs ... rem_lo         */
  A32AddSubReg(b, p, r, M_R1,    M_R1,    M_R1,    0, 1, 1);   /* adcs ... rem_hi         */
  A32AddSubReg(b, p, r, M_SCR3,  M_R0, M_SCR0, 1, 1, 0);       /* subs t  = rem_lo - d_lo */
  A32AddSubReg(b, p, r, M_SCR2,  M_R1, M_SCR1, 1, 1, 1);       /* sbcs t2 : C=1 if rem>=d */
  /* The three conditional instructions do NOT set flags, so HS survives all three. */
  A32DpReg(b, p, r, A32_HS, A32_MOV, 0, M_R0, 0, M_SCR3);
  A32DpReg(b, p, r, A32_HS, A32_MOV, 0, M_R1, 0, M_SCR2);
  A32DpImm(b, p, r, A32_HS, A32_ORR, 0, M_ACC, M_ACC, 1);      /* ... and the quotient bit */
  A32DpImm(b, p, r, A32_AL, A32_SUB, 1, M_R2, M_R2, 1);        /* subs r2, r2, #1          */
  A32Branch(b, p, r, A32_NE, loop, 0);

  if (want_rem) { A32MovReg(b, p, r, M_ACC, M_R0); A32MovReg(b, p, r, M_ACCHI, M_R1); }
  if (is_signed) {
    /* `/` takes the XOR of the two signs; `%` takes the DIVIDEND's, which is what makes
     * -17 % 5 == -2 and 17 % -5 == 2 -- the pair x_div.hc checks in both directions. */
    A32MemImm(b, p, r, M_SCR3, M_SP, want_rem ? 0 : 4, 1);
    if (A32AddSubImm(b, p, r, M_SP, M_SP, 8, 0))
      return A32Refuse("the divide's sign slots have no immediate form", IC_DIV);
    A32DpImm(b, p, r, A32_AL, A32_CMP, 1, 0, M_SCR3, 0);
    skip = *r + 12;
    A32Branch(b, p, r, A32_GE, skip, 0);
    A32RsbImm(b, p, r, M_ACC,   M_ACC,   0, 1, 0);
    A32RsbImm(b, p, r, M_ACCHI, M_ACCHI, 0, 0, 1);
    if (*r != skip) return A32Refuse("internal: the divide's negate is not two words", IC_DIV);
  }
  A32PushPair(b, p, r, psd, M_ACC, M_ACCHI);
  return 0;
}

/* ARGUMENTS 9 AND UP ARE READ WHERE THE CALLER LEFT THEM. The frontend addresses parameter
 * 8+j at fp + j*8, POSITIVE offsets, the layout rv64's caller builds. This arm's caller pushes
 * every argument on the eval stack, argument 0 first, so argument i is at fp + (n-1-i)*8 (bl
 * pushes nothing; see IC_ENTER) and argument 8+j is at fp + (n-9)*8 - j*8: the same slots,
 * counted from the other end. Every frame-offset access goes through here; a negative offset
 * is a frame slot and passes through. n is the current function's, set at its IC_ENTER. */
static I64 g_a32_nparam;
static I64 A32FpOff(I64 off) { return off >= 0 ? (g_a32_nparam - 9) * 8 - off : off; }

static I64 A32Frame(CIntermediateCode *ic, I64 *n_out) {
  I64 n = ic->ic_data & 0xffffffff, l = ic->ic_data >> 32;
  I64 rp = n > 8 ? 8 : n;
  if (n_out) *n_out = n;
  return 16 + rp * 8 + l;
}

/* ── 64-BIT COMPARISON ON A 32-BIT ARM, AND WHY THESE CONDITIONS AND NOT OTHERS ───────────
 *
 * `subs` on the low halves then `sbcs` on the high halves leaves N, V and C describing the
 * WHOLE 64-bit subtraction, so `lt`/`ge` (signed: N vs V) and `lo`/`hs` (unsigned: C) are
 * exact. **Z IS NOT**: `sbcs` sets it from the high half alone, so `gt`, `le`, `eq` and `ne`
 * must not be read from these flags. `gt` and `le` are therefore expressed by SWAPPING the
 * operands and using `lt`/`ge`, and equality uses the flagless xor/orr form below.
 *
 * m68k has the same restriction for a DIFFERENT reason -- its `subx` leaves Z sticky across
 * the halves -- so the two arms are written from their own flag rules rather than from each
 * other's. Transliterating the sequence between them is the mistake this comment exists to
 * prevent: it would be right on one arm by accident.
 *
 * Returns the condition under which the comparison is TRUE, or -1 if this IC is not a
 * comparison. The eval stack is consumed either way. */
static int A32PairCmp(U8 *b, U8 **p, I64 *r, I64 *psd, U8 code) {
  int swap = 0, cond;
  switch (code) {
    case IC_LESS:          cond = A32_LT; break;
    case IC_GREATER_EQU:   cond = A32_GE; break;
    case IC_GREATER:       cond = A32_LT; swap = 1; break;   /* a > b  ==  b < a            */
    case IC_LESS_EQU:      cond = A32_GE; swap = 1; break;   /* a <= b ==  !(b < a)         */
    case IC_ULESS:         cond = A32_LO; break;
    case IC_UGREATER_EQU:  cond = A32_HS; break;
    case IC_UGREATER:      cond = A32_LO; swap = 1; break;
    case IC_ULESS_EQU:     cond = A32_HS; swap = 1; break;
    case IC_EQU_EQU:       cond = A32_EQ; break;
    case IC_NOT_EQU:       cond = A32_NE; break;
    default:               return -1;
  }
  A32PopPair(b, p, r, psd, M_SCR0, M_SCR1);                  /* the RIGHT operand            */
  A32PopPair(b, p, r, psd, M_ACC,  M_ACCHI);                 /* the LEFT                     */
  if (cond == A32_EQ || cond == A32_NE) {
    /* Equality reads BOTH halves or it calls 0x100000000 and 0 equal -- which every test
     * whose values fit in 32 bits agrees with. */
    A32DpReg(b, p, r, A32_AL, A32_EOR, 0, M_SCR2, M_ACC,   M_SCR0);
    A32DpReg(b, p, r, A32_AL, A32_EOR, 0, M_SCR0, M_ACCHI, M_SCR1);   /* SCR0 dies here      */
    A32DpReg(b, p, r, A32_AL, A32_ORR, 1, M_SCR2, M_SCR2,  M_SCR0);   /* orrs: sets Z        */
  } else if (swap) {
    A32AddSubReg(b, p, r, M_SCR2, M_SCR0, M_ACC,   1, 1, 0);          /* subs t, blo, alo    */
    A32AddSubReg(b, p, r, M_SCR2, M_SCR1, M_ACCHI, 1, 1, 1);          /* sbcs t, bhi, ahi    */
  } else {
    A32AddSubReg(b, p, r, M_SCR2, M_ACC,   M_SCR0, 1, 1, 0);
    A32AddSubReg(b, p, r, M_SCR2, M_ACCHI, M_SCR1, 1, 1, 1);
  }
  return cond;
}

/* The INVERSE condition, for materialising a boolean in two moves. */
static int A32CondInv(int cond) {
  switch (cond) {
    case A32_EQ: return A32_NE;  case A32_NE: return A32_EQ;
    case A32_LT: return A32_GE;  case A32_GE: return A32_LT;
    case A32_LO: return A32_HS;  case A32_HS: return A32_LO;
    default:     return A32_AL;                              /* unreachable for the set above */
  }
}

/* I64 <-> F64 ON ONE EVAL-STACK SLOT, IN PLACE -- lifted verbatim out of the IC_TO_F64 /
 * IC_TO_I64 case so that IC_FMOD can use the same two sequences. FMOD is
 * `a - trunc(a/b)*b` and the reference truncates by going THROUGH A SIGNED 64-BIT INTEGER
 * (fcvt.l.d then fcvt.d.l), not with an FP round-to-zero -- so it needs both directions,
 * and a second copy of either would be a place for them to drift apart. Returns nonzero if
 * the slot is out of immediate reach, which is the caller's refusal to report.
 *
 * The move is PURE and was checked as one: every F64 case in the corpus compiled to
 * BYTE-IDENTICAL output on all four arms before and after. */
static int A32ConvertSlot(U8 *b, U8 **p, I64 *r, I64 off, int to_f64) {
  if (A32MemImm(b, p, r, M_ACC, M_SP, off, 1) ||
      A32MemImm(b, p, r, M_ACCHI, M_SP, off + 4, 1))
    return 1;
  if (to_f64) {
    A32VmovSR(b, p, r, 8, M_ACCHI, 0);
    A32VcvtF64Int(b, p, r, 1, 8, 1);                      /* d1 = (double)(s32)hi */
    A32VmovSR(b, p, r, 8, M_ACC, 0);
    A32VcvtF64Int(b, p, r, 2, 8, 0);                      /* d2 = (double)(u32)lo */
    A32MovImm64(b, p, r, M_SCR0, M_SCR1, (I64)0x41F0000000000000LL);
    A32VmovDRR(b, p, r, 3, M_SCR0, M_SCR1, 0);            /* d3 = 2^32 */
    A32VfpBin(b, p, r, A32_VMUL, 1, 1, 3);
    A32VfpBin(b, p, r, A32_VADD, 1, 1, 2);                /* the one rounding */
    A32VmovDRR(b, p, r, 1, M_ACC, M_ACCHI, 1);
  } else {
    A32DpShiftImm(b, p, r, A32_AL, A32_MOV, 0, M_SCR2, 0, M_ACCHI, A32_ASR, 31);
    A32VmovDRR(b, p, r, 1, M_ACC, M_ACCHI, 0);
    A32VabsF64(b, p, r, 1, 1);                            /* d1 = |x| */
    A32MovImm64(b, p, r, M_SCR0, M_SCR1, (I64)0x3DF0000000000000LL);
    A32VmovDRR(b, p, r, 3, M_SCR0, M_SCR1, 0);            /* d3 = 2^-32 */
    A32VfpBin(b, p, r, A32_VMUL, 2, 1, 3);
    A32VcvtU32F64(b, p, r, 8, 2);                         /* s8 = hi, toward zero */
    A32VmovSR(b, p, r, 8, M_ACCHI, 1);
    A32VcvtF64Int(b, p, r, 2, 8, 0);                      /* back, exactly */
    A32MovImm64(b, p, r, M_SCR0, M_SCR1, (I64)0x41F0000000000000LL);
    A32VmovDRR(b, p, r, 3, M_SCR0, M_SCR1, 0);            /* d3 = 2^32 */
    A32VfpBin(b, p, r, A32_VMUL, 2, 2, 3);
    A32VfpBin(b, p, r, A32_VSUB, 1, 1, 2);                /* rem, exactly */
    A32VcvtU32F64(b, p, r, 8, 1);
    A32VmovSR(b, p, r, 8, M_ACC, 1);
    /* (v ^ m) - m, branchlessly: m is 0 or -1, and is its own high half. */
    A32DpReg(b, p, r, A32_AL, A32_EOR, 0, M_ACC,   M_ACC,   M_SCR2);
    A32DpReg(b, p, r, A32_AL, A32_EOR, 0, M_ACCHI, M_ACCHI, M_SCR2);
    A32DpReg(b, p, r, A32_AL, A32_SUB, 1, M_ACC,   M_ACC,   M_SCR2);   /* subs */
    A32DpReg(b, p, r, A32_AL, A32_SBC, 0, M_ACCHI, M_ACCHI, M_SCR2);
  }
  A32MemImm(b, p, r, M_ACC, M_SP, off, 0);
  A32MemImm(b, p, r, M_ACCHI, M_SP, off + 4, 0);
  return 0;
}

static int A32EmitOneIC(Compiler *cc, CIntermediateCode *ic, U8 *buf, U8 **pptr, I64 *prip,
                        I64 *psd, I64 *pcf, I64 data_base, Bool is_function, Bool has_call) {
  U8 *b = buf; U8 **p = pptr; I64 *r = prip;
  U8 pty = ic->arg1_type_pointed_to ? ic->arg1_type_pointed_to : RT_I64;
  (void)is_function; (void)has_call;

  switch (ic->ic_code) {
    case IC_NOP1: case IC_NOP2:
    case IC_PUSH_RES:
    case IC_CALL_START: case IC_CALL_END:
      break;

    case IC_LABEL: {
      CLabel *lb = (CLabel *)ic->ic_data;
      if (lb) lb->addr = *r;
      if (lb && lb->sd_set) *psd = lb->sd;
      break;
    }

    case IC_ENTER: {
      I64 n = 0, f = A32Frame(ic, &n);
      I64 fa = (f + 7) & ~(I64)7;              /* AAPCS: 8-byte aligned, not 16 */
      /* ── M8: THE ARGUMENT BLOCK IS THE CALLER'S EVAL STACK ────────────────────────────
       *
       * THE ARGUMENT REGISTERS CANNOT CARRY THE FRONTEND'S ARGUMENT COUNT. The frontend gives
       * every argument one 8-byte slot and assumes argument i arrives in REGISTER i; here an
       * I64 argument IS A PAIR, so argument 1 would already be (r0,r1) and four argument
       * registers would hold two arguments. Rather than invent a register mapping, nothing
       * travels in a register at all: the caller's pushed eval-stack slots ARE the callee's
       * incoming argument block, and the callee copies them into the frame slots the frontend
       * already computed. m68k's ABI passes everything on the stack anyway, so stack-only is
       * the shape the two pair arms SHARE -- which is the whole reason they are brought up
       * together (§3a).
       *
       * WHERE THE BLOCK IS. `fp = sp_at_entry` below, and `bl` pushes NOTHING on this arm, so
       * the block starts at [fp + 0]. m68k's `jsr` has already pushed four bytes of return
       * address, so its block starts at [fp + 4] -- the one constant that differs, and it is
       * written out in each arm rather than shared, because sharing it would hide which arm
       * the 4 belongs to.
       *
       * The eval stack pushes argument 0 FIRST and grows DOWN, so argument i is the (n-1-i)th
       * slot up from fp. Getting that backwards is the failure this layout invites, which is
       * why tests/x86/exec/x_call_args.hc returns a - b - c rather than a + b + c.
       *
       * A PLAIN 8-BYTE COPY IS CORRECT FOR EVERY WIDTH ON THIS ARM, and deliberately not on
       * m68k. The body reads a narrow parameter at the slot's own address; little-endian puts
       * the low byte there, so copying the whole slot leaves it where the body looks. On a
       * big-endian arm that address holds the MOST significant byte, so m68k's prologue has to
       * know each parameter's width. Same milestone, two different prologues, for a reason
       * stated in both. */
      /* Parameters 0-7 are copied into frame slots below; 8 and up stay in the caller's block
       * and A32FpOff maps the frontend's positive offsets onto it. A plain copy would be
       * correct too on this little-endian arm, but leaving them costs nothing. */
      g_a32_nparam = n;
      /* A FRAME SIZE IS NOT AN IMMEDIATE QUESTION, and on THIS arm the refusal was not even
       * a range -- it was a HOLE. An A32 data-processing immediate is an 8-bit value rotated
       * right by an even amount, so whether a frame fits depends on its bit pattern and not
       * its size. Measured, one local at a time: 1008 ok, 1016 REFUSED, 1024 ok, 1032
       * REFUSED, 1040 ok, 2400 ok, 4096 REFUSED. Adding a single I64 to a function could make
       * it uncompilable and taking it away could fix it, which is the worst shape a limit can
       * have: it is not a boundary anyone can learn.
       *
       * A32MovImm handles any 32-bit value (movw + movt), so the fallback is unconditional.
       * r12 is AAPCS's intra-procedure-call scratch and holds nothing at IC_ENTER -- the
       * incoming arguments are in r0-r3 and in the caller's block, both of which the spill
       * loop below still needs. */
      A32FrameAdj(b, p, r, M_SP, M_SP, fa, 1);
      A32MemImm(b, p, r, M_LR, M_SP, 0, 0);    /* [sp+0] = return address        */
      A32MemImm(b, p, r, M_FP, M_SP, 4, 0);    /* [sp+4] = caller's frame        */
      A32FrameAdj(b, p, r, M_FP, M_SP, fa, 0);
      /* THE SPILL DESTINATIONS ARE ADDRESSED FROM A BASE, not from fp, for the reason the
       * frame adjustment above is not an immediate either: `-(f - 16 - i*8)` is a DEEP
       * NEGATIVE offset, and a negative offset is the narrowest form each of these arms has
       * -- 256 bytes on arm64's unscaled `stur`, 4095 on arm32's `str`. Computing
       * `base = fp - (f - 16)` once turns every destination into `base + i*8`, which is
       * small, positive, and in the widest form both arms have. It is also fewer
       * instructions than the eight that refused.
       *
       * The base register is not an argument register and must not be: x0-x7 (r0-r3 here)
       * still hold the incoming arguments this loop is spilling. */
      if (n > 0) {
        A32FrameAdj(b, p, r, M_SCR2, M_FP, -(f - 16), 0);   /* r12, which AAPCS lends us  */
        for (I64 i = 0; i < n && i < 8; i++) {
          I64 src = (n - 1 - i) * 8;           /* caller's block, DELTA 0 on this arm    */
          if (A32MemImm(b, p, r, M_SCR0, M_FP,   src + 0, 1) ||
              A32MemImm(b, p, r, M_SCR1, M_FP,   src + 4, 1) ||
              A32MemImm(b, p, r, M_SCR0, M_SCR2, i * 8 + 0, 0) ||
              A32MemImm(b, p, r, M_SCR1, M_SCR2, i * 8 + 4, 0))
            return A32Refuse("an argument slot is beyond a +-4095 byte displacement from fp, "
                             "or a parameter slot from the frame base", ic->ic_code);
        }
      }
      *pcf = fa;
      break;
    }

    case IC_LEAVE: {
      I64 f = A32Frame(ic, NULL);
      I64 fa = (f + 7) & ~(I64)7;
      *pcf = -1;
      A32FrameAdj(b, p, r, M_SP, M_FP, fa, 1);
      A32MemImm(b, p, r, M_LR, M_SP, 0, 1);
      A32MemImm(b, p, r, M_FP, M_SP, 4, 1);
      A32FrameAdj(b, p, r, M_SP, M_SP, fa, 0);
      A32BxLr(b, p, r);
      break;
    }

    case IC_IMM_I64:
    case IC_IMM_F64: {     /* the raw 64-bit pattern; rv64 shares this case label too */
      I64 goff = 0;
      if (ic->ic_flags == ICF_GLBL_ADDR &&
          HolyAotGlobalBlobOff(cc, ic->ic_data, data_base, &goff)) {
        /* THE ADDRESS OF A GLOBAL, PC-RELATIVE, SO THE BLOB STAYS POSITION-INDEPENDENT --
         * the same far form a string literal and a function entry now use, which is where its
         * note lives. An address is 32 bits on this arm, so the pair's HIGH half is zero and
         * not sign-extended. */
        A32AdrFar(b, p, r, M_ACC, goff);
        A32MovImm(b, p, r, M_ACCHI, 0);
        A32PushPair(b, p, r, psd, M_ACC, M_ACCHI);
        break;
      }
      A32MovImm64(b, p, r, M_ACC, M_ACCHI, ic->ic_data);
      A32PushPair(b, p, r, psd, M_ACC, M_ACCHI);
      break;
    }

    case IC_PUSH_ARG: A32PushPair(b, p, r, psd, M_ACC, M_ACCHI); break;
    case IC_POP_ARG:  A32PopPair(b, p, r, psd, M_ACC, M_ACCHI); break;

    case IC_ASSIGN:
      if (ic->ic_flags & ICF_ASSIGN_ZERO)
        return A32Refuse("ICF_ASSIGN_ZERO is set by the RISC-V backend only", ic->ic_code);
      if (ic->ic_flags & ICF_FRAME_SLOT) {
        if (*psd) A32PopPair(b, p, r, psd, M_ACC, M_ACCHI);
        if (A32TypedStore(b, p, r, M_ACC, M_ACCHI, M_FP, A32FpOff(ic->ic_data), pty))
          return A32Refuse("frame-slot store width or offset is not lowered", ic->ic_code);
      } else {
        if (*psd < 2) return A32Refuse("assignment without [address, value] on the eval stack", ic->ic_code);
        A32PopPair(b, p, r, psd, M_ACC, M_ACCHI);
        A32PopPair(b, p, r, psd, M_SCR0, M_SCR1);   /* the address: only the LOW half is one */
        if (A32TypedStore(b, p, r, M_ACC, M_ACCHI, M_SCR0, 0, pty))
          return A32Refuse("store width through an address is not lowered", ic->ic_code);
      }
      A32PushPair(b, p, r, psd, M_ACC, M_ACCHI);
      break;

    case IC_MOV:
      if (ic->ic_flags & ICF_REG_LOCAL)
        return A32Refuse("promoted register local: lowers_reg_local is 0 for this arm", ic->ic_code);
      if (A32TypedLoad(b, p, r, M_ACC, M_ACCHI, M_FP, A32FpOff(ic->ic_data), pty))
        return A32Refuse("local's load width or frame offset is not lowered", ic->ic_code);
      A32PushPair(b, p, r, psd, M_ACC, M_ACCHI);
      break;

    case IC_JMP: {
      CLabel *lb = (CLabel *)ic->ic_data;
      if (!lb) return A32Refuse("jump with no label", ic->ic_code);
      lb->sd = *psd; lb->sd_set = true;
      { int rcb = A32Branch(b, p, r, A32_AL, lb->addr, 0);
        if (b && rcb) return A32Refuse("branch out of range (+-32 MiB) or misaligned", ic->ic_code); }
      break;
    }

    case IC_CALL: {
      CLabel *lb = (CLabel *)ic->ic_data;
      I64 argc = ic->ic_flags;
      if (!lb) return A32Refuse("call target is an import or indirect; not wired yet", ic->ic_code);
      { int rcb = A32Branch(b, p, r, A32_AL, lb->addr, 1);
        if (b && rcb) return A32Refuse("call out of range (+-32 MiB) or misaligned", ic->ic_code); }
      /* M8: the pushed arguments WERE the callee's incoming block, and it built its frame
       * BELOW them, so the block is still ours to drop. Popping here and not in the callee is
       * what lets the same convention serve a varargs callee, whose argument count only the
       * caller knows. r0/r1 hold the result and this does not touch them. */
      if (argc > 0) {
        if (A32AddSubImm(b, p, r, M_SP, M_SP, argc * g_slot, 0))
          return A32Refuse("argument block larger than an A32 immediate", ic->ic_code);
        *psd -= argc;
      }
      /* THE RESULT ARRIVES IN (r0 low, r1 high) AND ACC IS (r4, r5). Two moves, in an order
       * that cannot clobber: r0/r1 and r4/r5 do not overlap. */
      A32MovReg(b, p, r, M_ACC, M_R0);
      A32MovReg(b, p, r, M_ACCHI, M_R1);
      A32PushPair(b, p, r, psd, M_ACC, M_ACCHI);
      break;
    }

    case IC_RETURN_VAL: case IC_RETURN_VAL2:
      if (*psd > 0) A32PopPair(b, p, r, psd, M_ACC, M_ACCHI);
      /* CONVERT TO THE DECLARED RETURN TYPE -- and on a pair arm that is TWO jobs where the
       * 64-bit arms have one. x86 and rv64 shift left and back inside a single register; here
       * the narrow value is the LOW half and THE HIGH HALF HAS TO BE REBUILT, because what is
       * in it belongs to the wide value that was computed, not to the narrow one being
       * returned. Leaving it is right for every value that already fitted, which is most of a
       * corpus -- x_narrow.hc hands each width a value with bits set ABOVE it and its own sign
       * bit set, so neither the truncation nor the rebuild can be skipped.
       *
       * The conversion exists at all because HolyC takes its narrowing from typed stores and
       * the sign-extending loads that follow, so a value that never visits memory is never
       * converted: an I32 status came back zero-extended and `f() < 0` was false for a
       * negative code. That bug is recorded in the RISC-V backend and was reproduced on x86
       * by omitting this; this arm starts with it. */
      if (ic->ic_data) {
        int sh = 0, sgn = 1, conv = 1;
        switch (ic->ic_data) {
          case RT_I8:  sh = 24; sgn = 1; break;
          case RT_U8:  sh = 24; sgn = 0; break;
          case RT_I16: sh = 16; sgn = 1; break;
          case RT_U16: sh = 16; sgn = 0; break;
          case RT_I32: sh = 0;  sgn = 1; break;
          case RT_U32: sh = 0;  sgn = 0; break;
          case RT_I64: case RT_U64: case RT_I0: case RT_U0: conv = 0; break;
          case RT_F64:
            /* NO CONVERSION, and the comment below used to say why there could not be one.
             * It was written when nothing lowered F64 at all. Under the contract rv64
             * actually uses -- the raw 64-bit pattern in integer registers -- an F64 return
             * is byte for byte an I64 return, and rv64 itself converts neither. Narrowing or
             * extending here is what WOULD return "the integer half of a double".
             * x_float.hc's second row returns 0.1 from a callee and compares the whole
             * pattern, so a conversion sneaking back in fails loudly. */
            conv = 0; break;
          default:
            return A32Refuse("a return type that is not an integer width this arm converts",
                             ic->ic_code);
        }
        if (conv) {
          /* `and rd, rd, #0xFFFF` is NOT available -- 0xFFFF has no 8-bit rotated form -- so
           * both the signed and the unsigned narrowing go through a shift pair, which also
           * keeps the two spellings the same shape. */
          if (sh) {
            A32DpShiftImm(b, p, r, A32_AL, A32_MOV, 0, M_ACC, 0, M_ACC, A32_LSL, sh);
            A32DpShiftImm(b, p, r, A32_AL, A32_MOV, 0, M_ACC, 0, M_ACC,
                          sgn ? A32_ASR : A32_LSR, sh);
          }
          if (sgn) A32DpShiftImm(b, p, r, A32_AL, A32_MOV, 0, M_ACCHI, 0, M_ACC, A32_ASR, 31);
          else     A32MovImm(b, p, r, M_ACCHI, 0);
        }
      }
      /* INTO (r0, r1), LOW FIRST. m68k's pair is the other way round, which is the one fact
       * this arm and that one disagree about and the reason both are in the differential. */
      A32MovReg(b, p, r, M_R0, M_ACC);
      A32MovReg(b, p, r, M_R1, M_ACCHI);
      *psd = 0;
      break;

    case IC_CALL_INDIRECT: {
      /* THE TARGET IS ON TOP OF THE ARGUMENTS, not under them -- host/parser.c:2168 says so,
       * and parks it in a frame temp to keep it there. Popping it first leaves sp pointing at
       * the argument block, which is exactly the state IC_CALL branches in, so under M8 the
       * two calls differ by one instruction and nothing else.
       *
       * ON x86 THE POINTER HAS TO DODGE THE ARGUMENT REGISTERS (its backend's comment calls
       * that the a0 coincidence a fifth time) and on RISC-V it has to dodge a0 in particular.
       * Here there are none to dodge: M8 passes everything on the stack, so the target can
       * live in the ordinary scratch pair and no argument setup can reach it. */
      I64 argc = ic->ic_flags;
      if (*psd < 1) return A32Refuse("indirect call with no target on the eval stack", ic->ic_code);
      A32PopPair(b, p, r, psd, M_SCR0, M_SCR1);   /* an address is 32 bits: the LOW half */
      A32Blx(b, p, r, M_SCR0);
      if (argc > 0) {
        if (A32AddSubImm(b, p, r, M_SP, M_SP, argc * g_slot, 0))
          return A32Refuse("argument block larger than an A32 immediate", ic->ic_code);
        *psd -= argc;
      }
      A32MovReg(b, p, r, M_ACC, M_R0);
      A32MovReg(b, p, r, M_ACCHI, M_R1);
      A32PushPair(b, p, r, psd, M_ACC, M_ACCHI);
      break;
    }

    /* ── CALL THROUGH AN IMPORT SLOT ─────────────────────────────────────────────────────
     * IC_CALL_INDIRECT with one step changed: the target is LOADED FROM A GLOBAL rather than
     * popped off the eval stack. The slot is an ordinary global named __imp_<Fn> that the
     * parser creates beside the function (host/parser.c:1092-1104); be_arm64.c carries the
     * full reasoning, including why the `&fn->exe_addr` producer is refused.
     *
     * THE SLOT IS EIGHT BYTES AND AN ADDRESS HERE IS FOUR, so only half of it is the target
     * -- the same split IC_CALL_INDIRECT names when it pops a pair and uses the low half.
     * Little-endian puts that half at +0. THE SAME SLOT IS READ AT +4 ON m68k, which is the
     * pair-arm disagreement that the unwinding increment hit in IC_THROW's record and is the
     * reason both 32-bit arms exist in this tree rather than one standing in for the other.
     *
     * NOTHING WAS PUSHED FOR THE TARGET, so *psd is untouched before the argument block, and
     * getting that wrong is LOUD rather than quiet: the a32-imp-depth-off-by-one control
     * decrements it and the compiler refuses on an eval-stack depth guard before emitting
     * anything. An earlier draft of this comment called it the silent failure; it is not. */
    case IC_CALL_INDIRECT2: {
      CHashGlblVar *g = (CHashGlblVar *)ic->ic_class;
      I64 argc = ic->ic_flags;
      if (!g) return A32Refuse("call through exe_addr, not an import slot", ic->ic_code);
      if (A32GlblAddr(b, p, r, cc, M_SCR0, g, data_base))
        return A32Refuse("import slot is not an addressable global", ic->ic_code);
      if (A32MemImm(b, p, r, M_SCR0, M_SCR0, 0, 1))   /* LOW half at +0: little-endian */
        return A32Refuse("import slot load", ic->ic_code);
      A32Blx(b, p, r, M_SCR0);
      if (argc > 0) {
        if (A32AddSubImm(b, p, r, M_SP, M_SP, argc * g_slot, 0))
          return A32Refuse("argument block larger than an A32 immediate", ic->ic_code);
        *psd -= argc;
      }
      A32MovReg(b, p, r, M_ACC, M_R0);
      A32MovReg(b, p, r, M_ACCHI, M_R1);
      A32PushPair(b, p, r, psd, M_ACC, M_ACCHI);
      break;
    }

    case IC_END_EXP:
      if (*psd > 0) {
        A32MemImm(b, p, r, M_ACC, M_SP, 0, 1);
        A32MemImm(b, p, r, M_ACCHI, M_SP, 4, 1);
        if (*pcf >= 0) A32FrameAdj(b, p, r, M_SP, M_FP, *pcf, 1);
        else           A32AddSubImm(b, p, r, M_SP, M_SP, *psd * g_slot, 0);
      }
      *psd = 0;
      break;

    /* ── THE SYSTEM-OP GROUP ─────────────────────────────────────────────────────────────
     * Encoders and what is checkable are at A32MrsCpsr above. The park is ONE g_slot (8
     * bytes, AAPCS alignment) holding a 32-bit CPSR in its low half -- the high half is
     * never read, so it is never written. *psd is NOT touched: the parked word is not an
     * eval-stack value, and a function that parks flags has IC_END_EXP's frame-pointer
     * unwind disabled by FnParksFlags in the neutral walk, or `sp = fp - frame` would throw
     * the park away at the next statement boundary. */
    /* IC_GET_TSC: GetTSC's body. */
    case IC_GET_TSC:
      A32MrrcCntvct(b, p, r, M_ACC, M_ACCHI);
      A32PushPair(b, p, r, psd, M_ACC, M_ACCHI);
      break;
    /* IC_INVLPG: InvlPg's body. An address is 32 bits, so the LOW half; the encoders say why
     * each instruction is there. */
    case IC_INVLPG:
      if (*psd < 1) return A32Refuse("TLB flush with an empty eval stack", ic->ic_code);
      A32PopPair(b, p, r, psd, M_SCR0, M_SCR1);
      A32DsbIshst(b, p, r);
      A32TlbiMvaaIs(b, p, r, M_SCR0);
      A32DsbIsh(b, p, r);
      A32Isb(b, p, r);
      A32MovImm64(b, p, r, M_ACC, M_ACCHI, 0);
      A32PushPair(b, p, r, psd, M_ACC, M_ACCHI);
      break;
    /* IC_GET_FLAGS / IC_SET_FLAGS: CPSR, the word PUSHFD/POPFD park. Unlike POPFD the write is
     * cpsr_fc, the flags byte as well as the control byte. Get reads NZCV, so a cpsr_c write left whatever condition
     * codes the code between them produced, and x_rflags.hc measured exactly that (0x67, its
     * "Set wins" rows failing). x86's popfq and m68k's `move dn,sr` restore theirs too, and
     * across a call the condition codes are dead, so this costs nothing. */
    case IC_GET_FLAGS:
      A32MrsCpsr(b, p, r, M_ACC);
      A32MovImm(b, p, r, M_ACCHI, 0);
      A32PushPair(b, p, r, psd, M_ACC, M_ACCHI);
      break;
    case IC_SET_FLAGS:
      if (*psd < 1) return A32Refuse("flag write with an empty eval stack", ic->ic_code);
      A32PopPair(b, p, r, psd, M_SCR0, M_SCR1);
      A32MsrCpsrFc(b, p, r, M_SCR0);
      A32MovImm64(b, p, r, M_ACC, M_ACCHI, 0);
      A32PushPair(b, p, r, psd, M_ACC, M_ACCHI);
      break;
    case IC_PUSHFD:
      A32MrsCpsr(b, p, r, M_SCR0);
      if (A32AddSubImm(b, p, r, M_SP, M_SP, g_slot, 1))
        return A32Refuse("flag park: sp adjust", ic->ic_code);
      if (A32MemImm(b, p, r, M_SCR0, M_SP, 0, 0))
        return A32Refuse("flag park: store", ic->ic_code);
      break;
    case IC_POPFD:
      if (A32MemImm(b, p, r, M_SCR0, M_SP, 0, 1))
        return A32Refuse("flag unpark: load", ic->ic_code);
      if (A32AddSubImm(b, p, r, M_SP, M_SP, g_slot, 0))
        return A32Refuse("flag unpark: sp adjust", ic->ic_code);
      A32MsrCpsrC(b, p, r, M_SCR0);
      break;
    case IC_CLI:   A32Cpsid(b, p, r, 0x80); break;   /* mask IRQs   <- csrci mstatus,8 */
    case IC_STI:   A32Cpsie(b, p, r, 0x80); break;   /* unmask IRQs <- csrsi mstatus,8 */
    case IC_PAUSE: A32Yield(b, p, r); break;
    case IC_HLT:   A32Wfi(b, p, r); break;
    /* `INT n` is debugger entry and the reference emits a bare `ebreak`, ignoring n. `bkpt` is
     * this arm's resumable breakpoint, so INT and the no-handler trap (`udf`) stay DISTINCT
     * here, as they do on rv64, arm64 and x86. This case first said ARM state had no such
     * instruction and used `udf`; that was simply wrong -- `bkpt #0` is 0xE1200070, and the
     * catalog now pins it. Unreachable from the oracle: the reference traps too. */
    case IC_INT:   A32Bkpt(b, p, r, 0); break;
    case IC_LOCK_ENTER:
      if (A32LockEnter(b, p, r, (I64)cc->tgt->stmt_lock_addr)) return A32Refuse("lock acquire (spin branch or cmp immediate)", ic->ic_code);
      break;
    case IC_LOCK_LEAVE:
      if (A32LockLeave(b, p, r, (I64)cc->tgt->stmt_lock_addr)) return A32Refuse("lock release (store offset)", ic->ic_code);
      break;

    /* ── PORT I/O: THIS ISA HAS NO PORT SPACE ────────────────────────────────────────────
     * `PortInU8`..`PortOutU32` are `_intern IC_PORT_*` names the HolyC accessors call only
     * BELOW `1 << 16` (docs/MULTIARCH.md 3ay). Only x86-64 has a second address space to
     * reach, and it emits a real `in`/`out`; here the answer is the one the assembly in
     * Kernel/Arch/riscv/ArchUtils.HC already gives on that branch: a read of ZERO, a write DROPPED.
     *
     * THE CONTRACT IS IC_CALL'S, because the frontend emitted this in a call's place -- the
     * arguments are on the eval stack, arg0 deepest, and the IC must leave the accumulator
     * set and PUSHED even where the callee returns U0. `SetCallArgCnt` stamps only IC_CALL*,
     * so the arity is the IC code itself, 1 for a read and 2 for a write.
     *
     * THE ARGUMENTS ARE DROPPED WITHOUT BEING USED, which is deliberate: nothing on this arm
     * can use a port number. The slots must still go, or every later pop is off by one. */
    case IC_PORT_IN_U8: case IC_PORT_IN_U16: case IC_PORT_IN_U32:
    case IC_PORT_OUT_U8: case IC_PORT_OUT_U16: case IC_PORT_OUT_U32: {
      int argc = (ic->ic_code == IC_PORT_OUT_U8 || ic->ic_code == IC_PORT_OUT_U16 ||
                  ic->ic_code == IC_PORT_OUT_U32) ? 2 : 1;
      int i;
      if (*psd < argc) return A32Refuse("port op with fewer eval-stack operands than its arity", ic->ic_code);
      for (i = 0; i < argc; i++) A32PopPair(b, p, r, psd, M_SCR0, M_SCR1);
      A32MovImm64(b, p, r, M_ACC, M_ACCHI, 0);
      A32PushPair(b, p, r, psd, M_ACC, M_ACCHI);
      break;
    }

    /* ── ATOMIC EXCHANGE (IC_XCHG_I64, LXchgI64's body) ─────────────────────────────────
     * An I64 is a register PAIR here, so the exchange is the doubleword exclusive pair:
     * ldrexd the old {lo, hi} into ACC:ACCHI (r4:r5), strexd d's pair (r6:r7) back, and retry
     * if the monitor was lost. Both pairs are even/odd as the instructions require. DMB on both
     * sides makes it a full barrier, which is what the reference's `.aqrl` promises. */
    case IC_XCHG_I64: {
      int bad = 0;
      I64 loop;
      if (*psd < 2) return A32Refuse("exchange with fewer than 2 eval-stack operands", ic->ic_code);
      A32PopPair(b, p, r, psd, M_SCR0, M_SCR1);        /* d -> r6:r7                          */
      A32PopPair(b, p, r, psd, M_SCR2, M_SCR3);        /* dst -> ip (its high half is unused) */
      A32DmbIsh(b, p, r);
      loop = *r;
      A32Ldrexd(b, p, r, M_ACC, M_SCR2);               /* r4:r5 = *dst, exclusive            */
      A32Strexd(b, p, r, M_SCR3, M_SCR0, M_SCR2);      /* *dst = r6:r7 if still exclusive    */
      bad |= A32DpImm(b, p, r, A32_AL, A32_CMP, 1, 0, M_SCR3, 0);
      bad |= A32Branch(b, p, r, A32_NE, loop, 0);      /* monitor lost -- start over          */
      A32DmbIsh(b, p, r);
      if (bad) return A32Refuse("exchange: retry branch out of range", ic->ic_code);
      A32PushPair(b, p, r, psd, M_ACC, M_ACCHI);       /* the old value                       */
      break;
    }
    /* IC_LOCK_BTS/BTR/BTC: LBts/LBtr/LBtc's bodies, on the ONE BYTE field+(bit>>3) with an
     * ldrexb/strexb loop between dmbs (the same fences IC_XCHG_I64 uses). Byte-wide, so there is
     * no word or byte order involved.
     *
     * THE BYTE OFFSET IS THE LOW WORD OF THE 64-BIT `bit >> 3`, which is (lo >> 3) | (hi << 29).
     * Shifting the low word alone would be wrong for any negative bit: -1 is lo 0xFFFFFFFF, and
     * lo >> 3 would give +0x1FFFFFFF where the arithmetic answer's low word is 0xFFFFFFFF.
     * Registers: r6:r7 bit, r12 field (r3 takes its unused high half, then the offset, then the
     * store status -- which must differ from r5 and r12, and does), r4 old byte, r5 new byte,
     * r7 mask. The loop branches back to the LOAD: the new byte depends on the old one. */
    case IC_LOCK_BTS: case IC_LOCK_BTR: case IC_LOCK_BTC: {
      int bad = 0;
      I64 loop;
      U32 op = ic->ic_code == IC_LOCK_BTS ? A32_ORR : ic->ic_code == IC_LOCK_BTR ? A32_BIC : A32_EOR;
      if (*psd < 2) return A32Refuse("locked bit op with fewer than 2 eval-stack operands", ic->ic_code);
      A32PopPair(b, p, r, psd, M_SCR0, M_SCR1);        /* bit -> r6:r7                        */
      A32PopPair(b, p, r, psd, M_SCR2, M_SCR3);        /* field -> r12                        */
      A32DpShiftImm(b, p, r, A32_AL, A32_MOV, 0, M_SCR3, 0, M_SCR0, A32_LSR, 3);
      A32DpShiftImm(b, p, r, A32_AL, A32_ORR, 0, M_SCR3, M_SCR3, M_SCR1, A32_LSL, 29);
      A32AddSubReg(b, p, r, M_SCR2, M_SCR2, M_SCR3, 0, 0, 0);   /* the byte's address           */
      bad |= A32DpImm(b, p, r, A32_AL, A32_AND, 0, M_SCR0, M_SCR0, 7);   /* bit & 7            */
      A32MovImm(b, p, r, M_SCR1, 1);
      A32DpShiftReg(b, p, r, A32_AL, A32_MOV, 0, M_SCR1, 0, M_SCR1, A32_LSL, M_SCR0);   /* mask */
      A32DmbIsh(b, p, r);
      loop = *r;
      A32Ldrexb(b, p, r, M_ACC, M_SCR2);               /* old byte, exclusive                 */
      A32DpReg(b, p, r, A32_AL, op, 0, M_ACCHI, M_ACC, M_SCR1);   /* new byte                  */
      A32Strexb(b, p, r, M_SCR3, M_ACCHI, M_SCR2);     /* store if still exclusive            */
      bad |= A32DpImm(b, p, r, A32_AL, A32_CMP, 1, 0, M_SCR3, 0);
      bad |= A32Branch(b, p, r, A32_NE, loop, 0);      /* monitor lost -- reload              */
      A32DmbIsh(b, p, r);
      A32DpReg(b, p, r, A32_AL, A32_AND, 1, M_ACC, M_ACC, M_SCR1);   /* ands: the old bit      */
      A32MovImmCond(b, p, r, A32_NE, M_ACC, 1);        /* exactly 0 or 1                      */
      A32MovImm(b, p, r, M_ACCHI, 0);
      if (bad) return A32Refuse("locked bit op: an operand or branch out of range", ic->ic_code);
      A32PushPair(b, p, r, psd, M_ACC, M_ACCHI);
      break;
    }

    /* ── UNWINDING ──────────────────────────────────────────────────────────────────
     * The handler context is four 8-byte fields {prev, sp, fp, catch_pc} in a frame local
     * whose address IC_LEA left in the accumulator's LOW half.
     *
     * THREE OF THE FOUR FIELDS HOLD 32-BIT QUANTITIES ON THIS ARM, and every one of them is
     * written and read ONLY by the three cases below -- so the layout is private and the
     * low-half-plus-zero convention this arm uses for pointers (§3p, and IC_LEA's comment
     * above) is followed rather than invented: the address in the low word, zero in the high
     * one. That matters for __try_top, which is an 8-byte GLOBAL: a stale high half there
     * would make the null test below read a non-zero value for an empty chain.
     *
     * THE EXCEPTION IS THE CODE ITSELF. `except_ch` is an I64 that HolyC reads back through
     * `Fs->except_ch`, so it goes through A32TypedStore at RT_I64 -- both halves. x_try.hc
     * reads the two 32-bit halves of an eight-character code SEPARATELY for that reason: a
     * store and a load that drop the same half agree with each other and with nothing else. */
    case IC_TRY_ENTER: {
      CLabel *lb = (CLabel *)ic->ic_data;
      if (!lb) return A32Refuse("try with no catch label", ic->ic_code);
      if (A32GlblAddr(b, p, r, cc, M_SCR0, cc->try_top_var, data_base))
        return A32Refuse("try with no addressable __try_top global", ic->ic_code);
      A32MovImm(b, p, r, M_SCR2, 0);                                  /* the zero high halves */
      if (A32MemImm(b, p, r, M_SCR1, M_SCR0, 0, 1)) return A32Refuse("__try_top load (enter)", ic->ic_code);
      if (A32MemImm(b, p, r, M_SCR1, M_ACC, 0, 0) ||
          A32MemImm(b, p, r, M_SCR2, M_ACC, 4, 0))  return A32Refuse("ctx->prev store", ic->ic_code);
      if (A32MemImm(b, p, r, M_SP, M_ACC, 8, 0) ||
          A32MemImm(b, p, r, M_SCR2, M_ACC, 12, 0)) return A32Refuse("ctx->sp store", ic->ic_code);
      if (A32MemImm(b, p, r, M_FP, M_ACC, 16, 0) ||
          A32MemImm(b, p, r, M_SCR2, M_ACC, 20, 0)) return A32Refuse("ctx->fp store", ic->ic_code);
      A32AdrFar(b, p, r, M_SCR1, lb->addr);                           /* scr1 = catch pc      */
      if (A32MemImm(b, p, r, M_SCR1, M_ACC, 24, 0) ||
          A32MemImm(b, p, r, M_SCR2, M_ACC, 28, 0)) return A32Refuse("ctx->pc store", ic->ic_code);
      if (A32MemImm(b, p, r, M_ACC, M_SCR0, 0, 0) ||
          A32MemImm(b, p, r, M_SCR2, M_SCR0, 4, 0)) return A32Refuse("__try_top store (enter)", ic->ic_code);
      break;
    }

    case IC_TRY_LEAVE: {
      if (A32GlblAddr(b, p, r, cc, M_SCR0, cc->try_top_var, data_base))
        return A32Refuse("try-leave with no addressable __try_top global", ic->ic_code);
      A32MovImm(b, p, r, M_SCR2, 0);
      if (A32MemImm(b, p, r, M_SCR1, M_SCR0, 0, 1)) return A32Refuse("__try_top load (leave)", ic->ic_code);
      if (A32MemImm(b, p, r, M_SCR1, M_SCR1, 0, 1)) return A32Refuse("ctx->prev load (leave)", ic->ic_code);
      if (A32MemImm(b, p, r, M_SCR1, M_SCR0, 0, 0) ||
          A32MemImm(b, p, r, M_SCR2, M_SCR0, 4, 0)) return A32Refuse("__try_top store (leave)", ic->ic_code);
      break;
    }

    case IC_THROW: {
      if (*psd > 0) A32PopPair(b, p, r, psd, M_ACC, M_ACCHI);         /* the code, if pushed  */
      if (A32GlblAddr(b, p, r, cc, M_SCR0, cc->except_ch_var, data_base))
        return A32Refuse("throw with no addressable __task global", ic->ic_code);
      if (A32TypedStore(b, p, r, M_ACC, M_ACCHI, M_SCR0, 0, RT_I64))
        return A32Refuse("except_ch store", ic->ic_code);
      /* And Fs->except_ch, the cell HolyC catchers read. Kernel-free it is the SAME cell, so
       * only x_try.hc's last row separates the two stores -- it keeps a handle on __task
       * before repointing Fs at a local, and reads the code back through BOTH pointers. */
      {
        CHashClass *tcls = (CHashClass *)HashFind("CTask", cc->hash_table, HTT_CLASS);
        CMemberLst *m = NULL;
        for (CHashClass *c = tcls; c && !m; c = c->base_class)
          for (CMemberLst *mm = c->member_lst; mm; mm = mm->next)
            if (mm->str && strcmp(mm->str, "except_ch") == 0) { m = mm; break; }
        if (m && cc->fs_var && m->offset >= 0 && m->offset < 2048 &&
            !A32GlblAddr(b, p, r, cc, M_SCR0, cc->fs_var, data_base)) {
          if (A32MemImm(b, p, r, M_SCR1, M_SCR0, 0, 1)) return A32Refuse("Fs load", ic->ic_code);
          A32DpImm(b, p, r, A32_AL, A32_CMP, 1, 0, M_SCR1, 0);
          /* Branch over BOTH halves when Fs is null. A32Branch's target is an absolute blob
           * offset and its encoding already accounts for the +8 pipeline, so skipping the two
           * 4-byte stores that follow is `*r + 4 + 8`. A32MemImm takes no condition code, so
           * predicating the stores -- which would be this ISA's own idiom and shorter -- is
           * not available without a cond-capable variant, and inventing one for two
           * instructions would be a worse trade than the branch. */
          A32Branch(b, p, r, A32_EQ, *r + 12, 0);
          if (A32MemImm(b, p, r, M_ACC, M_SCR1, m->offset, 0))
            return A32Refuse("Fs->except_ch store", ic->ic_code);
          if (A32MemImm(b, p, r, M_ACCHI, M_SCR1, m->offset + 4, 0))
            return A32Refuse("Fs->except_ch store high", ic->ic_code);
        }
      }
      if (A32GlblAddr(b, p, r, cc, M_SCR0, cc->try_top_var, data_base))
        return A32Refuse("throw with no addressable __try_top global", ic->ic_code);
      if (A32MemImm(b, p, r, M_SCR1, M_SCR0, 0, 1)) return A32Refuse("__try_top load (throw)", ic->ic_code);
      A32DpImm(b, p, r, A32_AL, A32_CMP, 1, 0, M_SCR1, 0);
      A32Branch(b, p, r, A32_NE, *r + 8, 0);                          /* over the udf         */
      A32Udf(b, p, r);
      A32MovImm(b, p, r, M_SCR2, 0);
      if (A32MemImm(b, p, r, M_ACC, M_SCR1, 0, 1)) return A32Refuse("ctx->prev load (throw)", ic->ic_code);
      if (A32MemImm(b, p, r, M_ACC, M_SCR0, 0, 0) ||
          A32MemImm(b, p, r, M_SCR2, M_SCR0, 4, 0)) return A32Refuse("__try_top store (throw)", ic->ic_code);
      /* sp LAST: the two loads below still read the record, which lives in the frame sp is
       * about to be re-aimed at. */
      if (A32MemImm(b, p, r, M_SCR2, M_SCR1, 24, 1)) return A32Refuse("ctx->pc load", ic->ic_code);
      if (A32MemImm(b, p, r, M_FP, M_SCR1, 16, 1))   return A32Refuse("ctx->fp load", ic->ic_code);
      if (A32MemImm(b, p, r, M_SP, M_SCR1, 8, 1))    return A32Refuse("ctx->sp load", ic->ic_code);
      A32Bx(b, p, r, M_SCR2);
      break;
    }

    case IC_EVAL_DROP: {
      I64 slots = ic->ic_data / 8;             /* the frontend's byte count, 8 per slot (§3o) */
      if (ic->ic_data % 8)
        return A32Refuse("IC_EVAL_DROP's byte count is not a whole number of slots", ic->ic_code);
      if (slots > 0)      { A32AddSubImm(b, p, r, M_SP, M_SP, slots * g_slot, 0); *psd -= slots; }
      else if (slots < 0) { A32AddSubImm(b, p, r, M_SP, M_SP, (-slots) * g_slot, 1); *psd -= slots; }
      break;
    }

    case IC_ADD: case IC_SUB:
      /* 64-BIT ARITHMETIC FROM 32-BIT INSTRUCTIONS: the low half sets the carry (`adds`) and
       * the high half consumes it (`adc`). Dropping the carry gives the right answer for every
       * operand pair that does not cross 2^32 -- the failure a small-constant test cannot see. */
      if (*psd == 1) A32PushPair(b, p, r, psd, M_ACC, M_ACCHI);
      if (*psd < 2) return A32Refuse("binary op with fewer than 2 eval-stack operands", ic->ic_code);
      A32PopPair(b, p, r, psd, M_SCR0, M_SCR1);          /* right */
      A32PopPair(b, p, r, psd, M_ACC, M_ACCHI);          /* left  */
      A32AddSubReg(b, p, r, M_ACC, M_ACC, M_SCR0, ic->ic_code == IC_SUB, 1, 0);
      A32AddSubReg(b, p, r, M_ACCHI, M_ACCHI, M_SCR1, ic->ic_code == IC_SUB, 0, 1);
      A32PushPair(b, p, r, psd, M_ACC, M_ACCHI);
      break;

      /* IC_FNEG: FLIP BIT 63. F64 travels as its raw 64-bit pattern in integer registers and
       * eval slots, so a sign change needs no FP unit -- which is why it lands in the same
       * increment as IC_IMM_F64 and before any arithmetic.
       *
       * IT DOES NOT PUSH, and that is not an oversight. The integer unary ops above pop, work
       * and push; rv64's EmitF64Op pops and leaves the result in ACC only (host/compiler.c),
       * as its binary F64 ops do, and the eval depth has to agree arm for arm or every later
       * slot address is off by one. The reference is the contract here, not the local
       * convention.
       *
       * A flip, not a SET and not an integer negate: x_float.hc has a row for each. -0.0
       * catches `0 - x`, and a double negation catches `orr bit63`. */
      /* ON A PAIR ARM BIT 63 IS BIT 31 OF THE HIGH HALF, and which register that is differs
       * between the two pair arms (AAPCS r0:r1 is low:high, m68k d0:d1 is high:low). Touching
       * the wrong half would leave the mantissa's top bits flipped and the sign alone, which
       * x_float.hc's whole-pattern rows catch and an XOR-cancelling test would not. */
    case IC_FNEG:
      if (*psd > 0) A32PopPair(b, p, r, psd, M_ACC, M_ACCHI);
      A32MovImm(b, p, r, M_SCR2, 0x80000000u);
      A32DpReg(b, p, r, A32_AL, A32_EOR, 0, M_ACCHI, M_ACCHI, M_SCR2);
      /* AND THEN IT PUSHES. EmitF64Op's push is in the SHARED TAIL after its if/else, so
       * IC_FNEG pops its operand (when there is one) and pushes the flipped value back --
       * net zero, or +1 from a lone accumulator. The first version of this lowering stopped
       * at the flip, which agreed with rv64 on every x_float.hc row because each one consumed
       * the result straight out of ACC. WHAT SEES IT is which FORM of IC_ASSIGN consumes
       * the result, and the two forms differ in how hard they look at the eval stack:
       *   ICF_FRAME_SLOT (flags=0x2, destination in ic_data) pops the value ONLY IF THE
       *     STACK IS NON-EMPTY and otherwise takes it from ACC -- so a missing push is
       *     invisible. `a = -a` and `a = -*p` are this, and so is every x_float.hc row,
       *     which is why removing the push again leaves that file green at 0x1F.
       *   the general form (flags=0, data=0) REQUIRES [address, value] and refuses below
       *     depth 2. A CALL in the right-hand side makes the frontend evaluate the
       *     destination address first, so `a = Tenth()` and `a = -Tenth()` are this --
       *     the call, not the negation, is what selects it.
       * x_f64_conv.hc's `g = -FId(2.7)` is the second shape. An argument push also reads
       * the stack, so Bits(-FId(2.7)) CRASHES instead of refusing (and passes unmutated).
       * No conversion is involved; two earlier drafts of this comment said otherwise, both
       * plausible, both unmeasured. */
      A32PushPair(b, p, r, psd, M_ACC, M_ACCHI);
      break;

    /* I64 <-> F64. See the VFP note at the top of this file for WHY this is a sequence and not
     * an instruction, and for the exactness argument behind each step. The pieces:
     *
     *   to F64    (double)(s32)hi * 2^32 + (double)(u32)lo -- one rounding, in the final add.
     *   to I64    from |x|: hi = trunc(|x| * 2^-32), rem = |x| - hi*2^32, lo = trunc(rem),
     *             then a branchless negate by the sign mask. VCVT.U32.F64 already truncates
     *             toward zero, which is the rounding HolyC's cast wants.
     *
     * The sign mask is taken BEFORE the pair is overwritten, which is the ordering bug waiting
     * to happen here: the high half is reused as the result's high half four instructions on. */
    case IC_TO_F64: case IC_TO_I64: {
      I64 off = ic->ic_data * g_slot;
      if (A32ConvertSlot(b, p, r, off, ic->ic_code == IC_TO_F64))
        return A32Refuse("eval slot out of reach for a conversion", ic->ic_code);
      if (ic->ic_data) {
        A32MemImm(b, p, r, M_ACC, M_SP, 0, 1);
        A32MemImm(b, p, r, M_ACCHI, M_SP, 4, 1);
      }
      break;
    }
    case IC_FADD: case IC_FSUB: case IC_FMUL: case IC_FDIV: {
      /* d1 = LEFT, d2 = RIGHT; VSUB/VDIV compute d1 OP d2, so the pop order is the operand
       * order. VDIV is NOT in the 0xEE?00B00 run the other three share -- it is 0xEE800B00. */
      U32 vop = ic->ic_code == IC_FADD ? A32_VADD : ic->ic_code == IC_FSUB ? A32_VSUB
              : ic->ic_code == IC_FMUL ? A32_VMUL : A32_VDIV;
      if (*psd == 1) A32PushPair(b, p, r, psd, M_ACC, M_ACCHI);
      if (*psd < 2) return A32Refuse("F64 binary op with fewer than 2 eval-stack operands", ic->ic_code);
      A32PopPair(b, p, r, psd, M_SCR0, M_SCR1);     /* right */
      A32PopPair(b, p, r, psd, M_ACC, M_ACCHI);     /* left  */
      A32VmovDRR(b, p, r, 1, M_ACC, M_ACCHI, 0);
      A32VmovDRR(b, p, r, 2, M_SCR0, M_SCR1, 0);
      A32VfpBin(b, p, r, vop, 1, 1, 2);
      A32VmovDRR(b, p, r, 1, M_ACC, M_ACCHI, 1);
      A32PushPair(b, p, r, psd, M_ACC, M_ACCHI);
      break;
    }

    case IC_FMOD: {
      /* `a % b` = `a - trunc(a/b)*b`, five steps, three of them rounded, replicated from the
       * reference rather than taken from an instruction -- this arm has no remainder
       * instruction at all, so the only question was HOW TO TRUNCATE. VCVT.S32.F64 would be
       * one instruction and is WRONG TWICE: it is 32-bit, and an FP round-toward-zero KEEPS
       * THE SIGN OF A ZERO where the reference's trip through a signed 64-bit integer
       * destroys it, so `-0.0 % 3.0` would come out +0.0 here and -0.0 everywhere else.
       *
       * SO IT CALLS A32ConvertSlot TWICE, which is why that helper exists. And that decides
       * the shape of everything else: the helper clobbers ACC, ACCHI, SCR0, SCR1, SCR2, d1,
       * d2, d3 and s8 -- every register this lowering could have held an operand in -- so
       * BOTH OPERANDS STAY IN THEIR EVAL-STACK SLOTS across it and a THIRD slot carries the
       * quotient. d0 holds the quotient only until it is pushed, and d0 is chosen because s8
       * is d4's low half and d1-d3 are the helper's. */
      if (*psd == 1) A32PushPair(b, p, r, psd, M_ACC, M_ACCHI);
      if (*psd < 2) return A32Refuse("F64 modulo with fewer than 2 eval-stack operands", ic->ic_code);
      /* q = left / right, read straight out of the two slots: [left, right] with right on top */
      if (A32MemImm(b, p, r, M_ACC,  M_SP, g_slot,     1) ||
          A32MemImm(b, p, r, M_ACCHI, M_SP, g_slot + 4, 1) ||
          A32MemImm(b, p, r, M_SCR0, M_SP, 0,          1) ||
          A32MemImm(b, p, r, M_SCR1, M_SP, 4,          1))
        return A32Refuse("F64 modulo: an operand slot is beyond +-4095 from sp", ic->ic_code);
      A32VmovDRR(b, p, r, 1, M_ACC,  M_ACCHI, 0);          /* d1 = left                    */
      A32VmovDRR(b, p, r, 2, M_SCR0, M_SCR1,  0);          /* d2 = right                   */
      A32VfpBin(b, p, r, A32_VDIV, 0, 1, 2);               /* d0 = a/b                     */
      A32VmovDRR(b, p, r, 0, M_ACC, M_ACCHI, 1);
      A32PushPair(b, p, r, psd, M_ACC, M_ACCHI);           /* [left, right, q]             */
      if (A32ConvertSlot(b, p, r, 0, 0) ||                 /* q -> trunc(q) as a signed i64 */
          A32ConvertSlot(b, p, r, 0, 1))                   /* ... and back to a double      */
        return A32Refuse("F64 modulo: the quotient slot is beyond +-4095 from sp", ic->ic_code);
      /* [left, right, t] -- rebuild left - t*right, every operand reloaded from its slot */
      if (A32MemImm(b, p, r, M_ACC,  M_SP, 0,              1) ||
          A32MemImm(b, p, r, M_ACCHI, M_SP, 4,             1) ||
          A32MemImm(b, p, r, M_SCR0, M_SP, g_slot,         1) ||
          A32MemImm(b, p, r, M_SCR1, M_SP, g_slot + 4,     1))
        return A32Refuse("F64 modulo: a slot is beyond +-4095 from sp", ic->ic_code);
      A32VmovDRR(b, p, r, 1, M_ACC,  M_ACCHI, 0);          /* d1 = t                       */
      A32VmovDRR(b, p, r, 2, M_SCR0, M_SCR1,  0);          /* d2 = right                   */
      A32VfpBin(b, p, r, A32_VMUL, 1, 1, 2);               /* d1 = t*right                 */
      if (A32MemImm(b, p, r, M_SCR0, M_SP, 2 * g_slot,     1) ||
          A32MemImm(b, p, r, M_SCR1, M_SP, 2 * g_slot + 4, 1))
        return A32Refuse("F64 modulo: the left slot is beyond +-4095 from sp", ic->ic_code);
      A32VmovDRR(b, p, r, 2, M_SCR0, M_SCR1, 0);           /* d2 = left                    */
      A32VfpBin(b, p, r, A32_VSUB, 1, 2, 1);               /* d1 = left - t*right          */
      A32VmovDRR(b, p, r, 1, M_ACC, M_ACCHI, 1);
      /* Drop the quotient slot and the right operand, KEEPING LEFT'S for the result: the
       * value is already in the accumulator pair, so one store finishes it. */
      if (A32AddSubImm(b, p, r, M_SP, M_SP, 2 * g_slot, 0))
        return A32Refuse("F64 modulo: two slots have no immediate form", ic->ic_code);
      *psd -= 2;
      if (A32MemImm(b, p, r, M_ACC, M_SP, 0, 0) ||
          A32MemImm(b, p, r, M_ACCHI, M_SP, 4, 0))
        return A32Refuse("F64 modulo: the result slot is beyond +-4095 from sp", ic->ic_code);
      break;
    }

    case IC_FLESS: case IC_FLESS_EQU: case IC_FGREATER: case IC_FGREATER_EQU:
    case IC_FEQU_EQU: case IC_FNOT_EQU: {
      /* The result is an INTEGER 0 or 1 in a REGISTER PAIR, so the high half is written too --
       * leaving it holding the left operand's high word would pass every row that only tests
       * truthiness and fail every row that compares against an exact 1. */
      int cc = ic->ic_code == IC_FLESS        ? A32_CC_MI : ic->ic_code == IC_FLESS_EQU    ? A32_CC_LS
             : ic->ic_code == IC_FGREATER     ? A32_CC_GT : ic->ic_code == IC_FGREATER_EQU ? A32_CC_GE
             : ic->ic_code == IC_FEQU_EQU     ? A32_CC_EQ : A32_CC_NE;
      if (*psd == 1) A32PushPair(b, p, r, psd, M_ACC, M_ACCHI);
      if (*psd < 2) return A32Refuse("F64 compare with fewer than 2 eval-stack operands", ic->ic_code);
      A32PopPair(b, p, r, psd, M_SCR0, M_SCR1);     /* right */
      A32PopPair(b, p, r, psd, M_ACC, M_ACCHI);     /* left  */
      A32VmovDRR(b, p, r, 1, M_ACC, M_ACCHI, 0);
      A32VmovDRR(b, p, r, 2, M_SCR0, M_SCR1, 0);
      A32Vcmp(b, p, r, 1, 2);                       /* left ? right */
      A32Vmrs(b, p, r);
      A32MovImm(b, p, r, M_ACC, 0);
      A32MovImmCond(b, p, r, cc, M_ACC, 1);
      A32MovImm(b, p, r, M_ACCHI, 0);
      A32PushPair(b, p, r, psd, M_ACC, M_ACCHI);
      break;
    }

    case IC_UNARY_MINUS: case IC_COM:
      if (*psd > 0) A32PopPair(b, p, r, psd, M_ACC, M_ACCHI);
      if (ic->ic_code == IC_UNARY_MINUS) {
        A32RsbImm(b, p, r, M_ACC, M_ACC, 0, 1, 0);        /* rsbs lo, lo, #0 */
        A32RsbImm(b, p, r, M_ACCHI, M_ACCHI, 0, 0, 1);    /* rsc  hi, hi, #0 */
      } else {
        /* ~x on a pair is per-half and carries nothing, unlike the negate above. */
        A32MvnReg(b, p, r, M_ACC, M_ACC);
        A32MvnReg(b, p, r, M_ACCHI, M_ACCHI);
      }
      A32PushPair(b, p, r, psd, M_ACC, M_ACCHI);
      break;

    case IC_NOT:
      /* `!x` is TRUE when the WHOLE pair is zero. Reading the low half alone makes
       * `!0x100000000` true, which is the shape x_pair_wide.hc checks. */
      if (*psd > 0) A32PopPair(b, p, r, psd, M_ACC, M_ACCHI);
      A32DpReg(b, p, r, A32_AL, A32_ORR, 1, M_SCR2, M_ACC, M_ACCHI);     /* orrs: sets Z     */
      A32DpImm(b, p, r, A32_EQ, A32_MOV, 0, M_ACC, 0, 1);
      A32DpImm(b, p, r, A32_NE, A32_MOV, 0, M_ACC, 0, 0);
      A32DpImm(b, p, r, A32_AL, A32_MOV, 0, M_ACCHI, 0, 0);              /* a boolean's high
                                                                            half is ZERO     */
      A32PushPair(b, p, r, psd, M_ACC, M_ACCHI);
      break;

    case IC_AND: case IC_OR: case IC_XOR: {
      /* The only pair operation with no interaction between the halves. */
      U32 opc = ic->ic_code == IC_AND ? A32_AND : (ic->ic_code == IC_OR ? A32_ORR : A32_EOR);
      if (*psd == 1) A32PushPair(b, p, r, psd, M_ACC, M_ACCHI);
      if (*psd < 2) return A32Refuse("binary op with fewer than 2 eval-stack operands", ic->ic_code);
      A32PopPair(b, p, r, psd, M_SCR0, M_SCR1);
      A32PopPair(b, p, r, psd, M_ACC,  M_ACCHI);
      A32DpReg(b, p, r, A32_AL, opc, 0, M_ACC,   M_ACC,   M_SCR0);
      A32DpReg(b, p, r, A32_AL, opc, 0, M_ACCHI, M_ACCHI, M_SCR1);
      A32PushPair(b, p, r, psd, M_ACC, M_ACCHI);
      break;
    }

    case IC_MUL:
      /* THE LOW 64 BITS OF A 64x64 PRODUCT, FROM 32x32 PIECES. `umull` gives the full 64-bit
       * product of the two LOW halves; the two cross terms contribute only to the high half,
       * and the fourth term (hi*hi) contributes only above bit 63, so it is not computed at
       * all. Dropping either cross term is right for every operand that fits in 32 bits --
       * most of a test corpus, and the reason x_pair_wide.hc multiplies values that do not. */
      if (*psd == 1) A32PushPair(b, p, r, psd, M_ACC, M_ACCHI);
      if (*psd < 2) return A32Refuse("multiply with fewer than 2 eval-stack operands", ic->ic_code);
      A32PopPair(b, p, r, psd, M_SCR0, M_SCR1);                /* right: (lo, hi)            */
      A32PopPair(b, p, r, psd, M_ACC,  M_ACCHI);               /* left                       */
      A32Umull(b, p, r, M_SCR2, M_SCR3, M_ACC, M_SCR0);        /* SCR2:SCR3 = xlo * ylo      */
      A32Mla(b, p, r, M_SCR3, M_ACC,   M_SCR1, M_SCR3);        /* += xlo * yhi               */
      A32Mla(b, p, r, M_SCR3, M_ACCHI, M_SCR0, M_SCR3);        /* += xhi * ylo               */
      A32MovReg(b, p, r, M_ACC,   M_SCR2);
      A32MovReg(b, p, r, M_ACCHI, M_SCR3);
      A32PushPair(b, p, r, psd, M_ACC, M_ACCHI);
      break;


    case IC_LEA:
      /* acc = fp + offset, AND THE HIGH HALF MUST BE ZEROED. A pointer occupies the whole
       * 8-byte slot with the address in its LOW half (§3p), so leaving the high half as
       * whatever was there still DEREFERENCES correctly — the deref reads the low half — while
       * every pointer comparison and the pair add that implements `ptr + n` reads garbage.
       * That is the shape of bug this arm exists to expose, so it is written out rather than
       * left to the next lowering to discover. */
      A32FrameAdj(b, p, r, M_ACC, M_FP, A32FpOff(ic->ic_data), 0);
      A32MovImm(b, p, r, M_ACCHI, 0);
      break;

    case IC_DEREF:
      /* THE ADDRESS IS MOVED OUT OF THE WAY FIRST. It arrives in the accumulator's LOW half,
       * which is also where the loaded value's low half goes — so an 8-byte load would use a
       * base register the first of its two loads has already overwritten. A single-register
       * arm cannot have this bug. */
      A32MovReg(b, p, r, M_SCR0, M_ACC);
      if (A32TypedLoad(b, p, r, M_ACC, M_ACCHI, M_SCR0, 0, pty))
        return A32Refuse("load of this pointed-to type is not lowered yet", ic->ic_code);
      A32PushPair(b, p, r, psd, M_ACC, M_ACCHI);
      break;

    case IC_STR_CONST: {
      /* The literal's bytes follow the code and its address is PC-relative, so the blob stays
       * position-independent. `sl->offset` is already a blob offset. */
      StringLiteral *sl = (StringLiteral *)ic->ic_data;
      if (!sl) return A32Refuse("string constant with no literal", ic->ic_code);
      A32AdrFar(b, p, r, M_ACC, sl->offset);
      A32MovImm(b, p, r, M_ACCHI, 0);
      A32PushPair(b, p, r, psd, M_ACC, M_ACCHI);
      break;
    }

    case IC_FN_ADDR: {
      /* A function's address, PC-relative for the same reason. `lb->addr` is a blob offset the
       * two-pass convergence fills in, so the range check waits for the final pass. */
      CLabel *lb = (CLabel *)ic->ic_data;
      if (!lb) return A32Refuse("function address with no label", ic->ic_code);
      A32AdrFar(b, p, r, M_ACC, lb->addr);
      A32MovImm(b, p, r, M_ACCHI, 0);
      A32PushPair(b, p, r, psd, M_ACC, M_ACCHI);
      break;
    }

    case IC_DIV:  case IC_UDIV:
    case IC_MOD:  case IC_UMOD:
      if (*psd == 1) A32PushPair(b, p, r, psd, M_ACC, M_ACCHI);
      if (*psd < 2) return A32Refuse("divide with fewer than 2 eval-stack operands", ic->ic_code);
      if (A32DivMod(b, p, r, psd,
                    ic->ic_code == IC_MOD || ic->ic_code == IC_UMOD,
                    ic->ic_code == IC_DIV || ic->ic_code == IC_MOD))
        return 1;
      break;

    case IC_SHL: case IC_SHR: case IC_USHR: {
      /* A 64-BIT SHIFT BY A VARIABLE AMOUNT, WITHOUT A BRANCH.
       *
       * Each half of the answer is an OR of up to three terms, and the terms that should not
       * contribute are made to vanish ON THEIR OWN rather than being branched around: ARM
       * reads the amount from the low byte of the register, so a term shifted by `32 - n` or
       * `n - 32` is exactly 0 whenever that count is >= 32 or negative (negative values have a
       * low byte of 0xE0 or more). For a left shift:
       *
       *     hi' = (hi << n) | (lo >> (32-n)) | (lo << (n-32));   lo' = lo << n
       *
       * and n = 0, 31, 32, 33 and 63 each land on a different pair of surviving terms, which
       * is why tests/x86/exec/x_pair_wide.hc shifts by all five.
       *
       * THE ARITHMETIC RIGHT SHIFT IS THE ONE THAT CANNOT BE DONE THIS WAY. Its low half is
       * `lo >> n | hi << (32-n)` for n < 32 but `hi ASR (n-32)` for n >= 32, and that second
       * form is NOT zero when it should be silent -- it is all sign bits. So the two candidates
       * are both computed and SELECTED with a mask, which is branchless as well:
       *
       *     sel = -((n >> 5) & 1)        0 when n < 32, -1 when n >= 32
       *     lo' = A ^ ((A ^ B) & sel)
       *
       * The high half needs no select: `hi ASR n` with n >= 32 already saturates to the sign.
       *
       * The amount is masked to 63 FIRST, which is RISC-V's `sll`/`srl` rule and therefore
       * HolyC's -- it is what rv64 does and so what the differential compares against. */
      int lft = ic->ic_code == IC_SHL, arith = ic->ic_code == IC_SHR;
      if (*psd == 1) A32PushPair(b, p, r, psd, M_ACC, M_ACCHI);
      if (*psd < 2) return A32Refuse("shift with fewer than 2 eval-stack operands", ic->ic_code);
      A32PopPair(b, p, r, psd, M_SCR0, M_SCR1);        /* the AMOUNT; its high half is unused */
      A32PopPair(b, p, r, psd, M_ACC,  M_ACCHI);       /* the value                           */
      A32DpImm(b, p, r, A32_AL, A32_AND, 0, M_SCR0, M_SCR0, 63);
      A32RsbImm(b, p, r, M_SCR2, M_SCR0, 32, 0, 0);                        /* SCR2 = 32 - n   */
      if (lft) {
        A32DpShiftReg(b, p, r, A32_AL, A32_MOV, 0, M_SCR3, 0,      M_ACCHI, A32_LSL, M_SCR0);
        A32DpShiftReg(b, p, r, A32_AL, A32_ORR, 0, M_SCR3, M_SCR3, M_ACC,   A32_LSR, M_SCR2);
        A32AddSubImm(b, p, r, M_SCR2, M_SCR0, 32, 1);                      /* SCR2 = n - 32   */
        A32DpShiftReg(b, p, r, A32_AL, A32_ORR, 0, M_SCR3, M_SCR3, M_ACC,   A32_LSL, M_SCR2);
        A32DpShiftReg(b, p, r, A32_AL, A32_MOV, 0, M_ACC,  0,      M_ACC,   A32_LSL, M_SCR0);
        A32MovReg(b, p, r, M_ACCHI, M_SCR3);
      } else {
        A32DpShiftReg(b, p, r, A32_AL, A32_MOV, 0, M_SCR3, 0,      M_ACC,   A32_LSR, M_SCR0);
        A32DpShiftReg(b, p, r, A32_AL, A32_ORR, 0, M_SCR3, M_SCR3, M_ACCHI, A32_LSL, M_SCR2);
        A32AddSubImm(b, p, r, M_SCR2, M_SCR0, 32, 1);                      /* SCR2 = n - 32   */
        if (arith) {
          A32DpShiftReg(b, p, r, A32_AL, A32_MOV, 0, M_SCR1, 0, M_ACCHI, A32_ASR, M_SCR2);
          A32DpReg(b, p, r, A32_AL, A32_EOR, 0, M_SCR1, M_SCR1, M_SCR3);   /* A ^ B           */
          A32DpShiftImm(b, p, r, A32_AL, A32_MOV, 0, M_SCR2, 0, M_SCR0, A32_LSR, 5);
          A32RsbImm(b, p, r, M_SCR2, M_SCR2, 0, 0, 0);                     /* sel = 0 or -1   */
          A32DpReg(b, p, r, A32_AL, A32_AND, 0, M_SCR1, M_SCR1, M_SCR2);
          A32DpReg(b, p, r, A32_AL, A32_EOR, 0, M_SCR3, M_SCR3, M_SCR1);   /* lo'             */
          A32DpShiftReg(b, p, r, A32_AL, A32_MOV, 0, M_ACCHI, 0, M_ACCHI, A32_ASR, M_SCR0);
        } else {
          A32DpShiftReg(b, p, r, A32_AL, A32_ORR, 0, M_SCR3, M_SCR3, M_ACCHI, A32_LSR, M_SCR2);
          A32DpShiftReg(b, p, r, A32_AL, A32_MOV, 0, M_ACCHI, 0, M_ACCHI, A32_LSR, M_SCR0);
        }
        A32MovReg(b, p, r, M_ACC, M_SCR3);
      }
      A32PushPair(b, p, r, psd, M_ACC, M_ACCHI);
      break;
    }

    case IC_EQU_EQU: case IC_NOT_EQU:
    case IC_LESS: case IC_GREATER: case IC_LESS_EQU: case IC_GREATER_EQU:
    case IC_ULESS: case IC_UGREATER: case IC_ULESS_EQU: case IC_UGREATER_EQU: {
      if (*psd == 1) A32PushPair(b, p, r, psd, M_ACC, M_ACCHI);
      if (*psd < 2) return A32Refuse("comparison with fewer than 2 eval-stack operands", ic->ic_code);
      int cond = A32PairCmp(b, p, r, psd, ic->ic_code);
      A32DpImm(b, p, r, cond, A32_MOV, 0, M_ACC, 0, 1);
      A32DpImm(b, p, r, A32CondInv(cond), A32_MOV, 0, M_ACC, 0, 0);
      A32DpImm(b, p, r, A32_AL, A32_MOV, 0, M_ACCHI, 0, 0);
      A32PushPair(b, p, r, psd, M_ACC, M_ACCHI);
      break;
    }

    case IC_ADD_EQU: case IC_SUB_EQU: case IC_MUL_EQU:
    case IC_DIV_EQU: case IC_MOD_EQU:
    case IC_AND_EQU: case IC_OR_EQU:  case IC_XOR_EQU:
    case IC_SHL_EQU: case IC_SHR_EQU:
    case IC_FADD_EQU: case IC_FSUB_EQU: case IC_FMUL_EQU: case IC_FDIV_EQU: {
      /* ── A READ-MODIFY-WRITE THAT RE-ENTERS THE BINARY OP RATHER THAN RESTATING IT ────────
       *
       * The eval stack holds [lvalue ADDRESS, rhs]. The obvious lowering loads through the
       * address, applies the operation from a second copy of the arithmetic, and stores back
       * -- which is what arm64 does, and it means every pair rule (the carry between halves,
       * the three multiply terms, the whole divide) exists TWICE on this arm and can drift in
       * one copy. So this one pushes the loaded value and the rhs back onto the eval stack and
       * RE-ENTERS this function with the plain binary IC. `x += y` and `x = x + y` are then
       * the same instructions by construction, not by review.
       *
       * AND THE ADDRESS IS PEEKED TWICE, NEVER HELD. A 64-bit divide on this arm uses r0-r7
       * and r12 -- every register there is -- so nothing survives it. The lvalue slot is still
       * on the eval stack across the operation, so it is read again for the store and the two
       * slots are dropped only at the end. arm64 can keep the address in SCR0; a pair arm with
       * a software divide cannot, and that is the difference the two files record.
       *
       * The WIDTH is the lvalue's and only the load and store narrow: a 64-bit
       * read-modify-write on a narrow struct member corrupts its NEIGHBOUR, which is the bug
       * CompoundStoreType in host/parser.c exists for and which x_compound.hc's CPair checks. */
      CIntermediateCode bin = *ic;
      switch (ic->ic_code) {
        case IC_ADD_EQU: bin.ic_code = IC_ADD; break;
        case IC_SUB_EQU: bin.ic_code = IC_SUB; break;
        case IC_MUL_EQU: bin.ic_code = IC_MUL; break;
        case IC_DIV_EQU: bin.ic_code = IC_DIV; break;
        case IC_MOD_EQU: bin.ic_code = IC_MOD; break;
        case IC_AND_EQU: bin.ic_code = IC_AND; break;
        case IC_OR_EQU:  bin.ic_code = IC_OR;  break;
        case IC_XOR_EQU: bin.ic_code = IC_XOR; break;
        case IC_SHL_EQU: bin.ic_code = IC_SHL; break;
        /* The four F64 forms re-enter the SAME WAY, which is why they are four lines and not
         * a second emitter: the re-entered IC is the plain IC_FADD/FSUB/FMUL/FDIV already in
         * this file, so `f op= g` and `f = f op g` emit the identical vfp sequence and cannot
         * drift. The width carries itself -- RT_F64 takes A32TypedLoad's 64-bit row, the one
         * an I64 takes -- and the ORDER is the integer path's: the loaded value is pushed
         * first and the rhs second, so the binary IC pops rhs as the right operand. */
        case IC_FADD_EQU: bin.ic_code = IC_FADD; break;
        case IC_FSUB_EQU: bin.ic_code = IC_FSUB; break;
        case IC_FMUL_EQU: bin.ic_code = IC_FMUL; break;
        case IC_FDIV_EQU: bin.ic_code = IC_FDIV; break;
        /* `>>=` is the ARITHMETIC shift, as rv64's `sra` makes it -- the difference shows only
         * on a negative destination, which x_compound.hc has a row for. */
        default:         bin.ic_code = IC_SHR; break;
      }
      if (*psd == 1) A32PushPair(b, p, r, psd, M_ACC, M_ACCHI);
      if (*psd < 2)
        return A32Refuse("compound assignment without [address, value] on the eval stack",
                         ic->ic_code);
      if (A32MemImm(b, p, r, M_SCR2, M_SP, g_slot, 1))
        return A32Refuse("the compound assignment's lvalue slot is beyond +-4095 from sp",
                         ic->ic_code);
      if (A32TypedLoad(b, p, r, M_ACC, M_ACCHI, M_SCR2, 0, pty))
        return A32Refuse("compound assignment's load width is not lowered", ic->ic_code);
      A32PushPair(b, p, r, psd, M_ACC, M_ACCHI);          /* [addr, rhs, value]          */
      A32MemImm(b, p, r, M_SCR0, M_SP, g_slot, 1);        /* the rhs, copied up          */
      A32MemImm(b, p, r, M_SCR1, M_SP, g_slot + 4, 1);
      A32PushPair(b, p, r, psd, M_SCR0, M_SCR1);          /* [addr, rhs, value, rhs]     */
      if (A32EmitOneIC(cc, &bin, buf, pptr, prip, psd, pcf, data_base, is_function, has_call))
        return 1;                                         /* it printed its own reason   */
      A32PopPair(b, p, r, psd, M_ACC, M_ACCHI);           /* [addr, rhs], result in ACC  */
      A32MemImm(b, p, r, M_SCR2, M_SP, g_slot, 1);        /* the address AGAIN           */
      if (A32TypedStore(b, p, r, M_ACC, M_ACCHI, M_SCR2, 0, pty))
        return A32Refuse("compound assignment's store width is not lowered", ic->ic_code);
      if (A32AddSubImm(b, p, r, M_SP, M_SP, 2 * g_slot, 0))
        return A32Refuse("the compound assignment's two slots have no immediate form",
                         ic->ic_code);
      *psd -= 2;
      A32PushPair(b, p, r, psd, M_ACC, M_ACCHI);          /* an assignment IS a value    */
      break;
    }

    case IC_PP_: case IC_MM_: case IC__PP: case IC__MM: {
      /* The address arrives in the accumulator UNPUSHED -- IC_LEA leaves it there and the
       * parser retracts the auto-deref -- so there is nothing to pop. `step` is a POINTER
       * step, which for a class pointer is a whole structure's size and only for a scalar is
       * 1; x_incdec.hc checks 8 and 16 as well as 1. It is added as a PAIR: a step that
       * carried no high half would be right for every ++ that does not cross 2^32, and
       * x_params.hc's BigInc is the row that does. */
      I64 step = ic->ic_data ? ic->ic_data : 1;
      I64 delta = (ic->ic_code == IC_MM_ || ic->ic_code == IC__MM) ? -step : step;
      int post = (ic->ic_code == IC__PP || ic->ic_code == IC__MM);
      A32MovReg(b, p, r, M_SCR2, M_ACC);                  /* the address, out of the way */
      if (A32TypedLoad(b, p, r, M_SCR0, M_SCR1, M_SCR2, 0, pty))
        return A32Refuse("++/--: the target's load width is not lowered", ic->ic_code);
      A32MovReg(b, p, r, M_ACC,   M_SCR0);
      A32MovReg(b, p, r, M_ACCHI, M_SCR1);
      A32MovImm64(b, p, r, M_R2, M_R3, delta);
      A32AddSubReg(b, p, r, M_ACC,   M_ACC,   M_R2, 0, 1, 0);
      A32AddSubReg(b, p, r, M_ACCHI, M_ACCHI, M_R3, 0, 0, 1);
      if (A32TypedStore(b, p, r, M_ACC, M_ACCHI, M_SCR2, 0, pty))
        return A32Refuse("++/--: the target's store width is not lowered", ic->ic_code);
      if (post) {                                         /* ... and yield the OLD value */
        A32MovReg(b, p, r, M_ACC,   M_SCR0);
        A32MovReg(b, p, r, M_ACCHI, M_SCR1);
      }
      A32PushPair(b, p, r, psd, M_ACC, M_ACCHI);
      break;
    }

    case IC_PC:
      /* `$$` -- the address of THIS instruction, at run time, which is why it is PC-relative
       * and not a constant: the blob is loaded wherever the harness puts it. The far form is
       * reused rather than a one-word `add r4, pc, #imm`, so that `$$` costs the same three
       * words everywhere and the sizing pass has nothing to converge. `*r` is read BEFORE the
       * call, so the address is the sequence's first word and not its third. */
      A32AdrFar(b, p, r, M_ACC, *r);
      A32MovImm(b, p, r, M_ACCHI, 0);
      A32PushPair(b, p, r, psd, M_ACC, M_ACCHI);
      break;

    case IC_CHAIN_CMP: {
      /* HolyC's `a < b < c` is (a<b) && (b<c), not C's ((a<b)<c): ONE link of that chain. It
       * leaves the link's boolean AND the right operand on the eval stack, because `b` is the
       * next link's LEFT operand and the frontend does not re-evaluate it.
       *
       * SO `b` HAS TO SURVIVE THE COMPARISON, and it is copied out FIRST rather than read back
       * from wherever the comparison left it. A32PairCmp overwrites a different operand
       * depending on the relation -- the `>` and `<=` forms are expressed by SWAPPING, so they
       * clobber the opposite register pair from the unswapped ones -- and code that knew which
       * one survived would be right for two of the four relations. r2 and r3 are free: no
       * value lives in r0-r3 between ICs on this arm (regs.h), and nothing between the copy
       * and its use touches them. */
      if (*psd == 1) A32PushPair(b, p, r, psd, M_ACC, M_ACCHI);
      if (*psd < 2)
        return A32Refuse("chained comparison with fewer than 2 eval-stack operands", ic->ic_code);
      A32MemImm(b, p, r, M_R2, M_SP, 0, 1);
      A32MemImm(b, p, r, M_R3, M_SP, 4, 1);
      { int cond = A32PairCmp(b, p, r, psd, (U8)ic->ic_data);
        if (cond < 0)
          return A32Refuse("chained comparison whose relation is not a comparison", ic->ic_code);
        A32DpImm(b, p, r, cond, A32_MOV, 0, M_ACC, 0, 1);
        A32DpImm(b, p, r, A32CondInv(cond), A32_MOV, 0, M_ACC, 0, 0);
        A32DpImm(b, p, r, A32_AL, A32_MOV, 0, M_ACCHI, 0, 0); }
      A32PushPair(b, p, r, psd, M_ACC, M_ACCHI);      /* the link's result          */
      A32MovReg(b, p, r, M_ACC, M_R2);
      A32MovReg(b, p, r, M_ACCHI, M_R3);
      A32PushPair(b, p, r, psd, M_ACC, M_ACCHI);      /* ... and b, for the next link */
      break;
    }

    case IC_BR_ZERO: case IC_BR_NOT_ZERO: {
      CLabel *lb = (CLabel *)ic->ic_data;
      if (!lb) return A32Refuse("branch with no label", ic->ic_code);
      if (*psd > 0) A32PopPair(b, p, r, psd, M_ACC, M_ACCHI);
      lb->sd = *psd; lb->sd_set = true;
      A32DpReg(b, p, r, A32_AL, A32_ORR, 1, M_SCR2, M_ACC, M_ACCHI);
      { int rcb = A32Branch(b, p, r, ic->ic_code == IC_BR_ZERO ? A32_EQ : A32_NE, lb->addr, 0);
        if (b && rcb) return A32Refuse("branch out of range (+-32 MiB) or misaligned", ic->ic_code); }
      break;
    }

    case IC_BR_EQU_EQU: case IC_BR_NOT_EQU:
    case IC_BR_LESS: case IC_BR_GREATER_EQU:
    case IC_BR_GREATER: case IC_BR_LESS_EQU: {
      /* FUSED COMPARE-AND-BRANCH: the same pair comparison, with the condition spent on the
       * branch instead of on a mov. The IC codes differ from the plain comparisons, so the
       * relation has to be mapped -- IC_BR_LESS means `lhs < rhs`, like IC_LESS. */
      CLabel *lb = (CLabel *)ic->ic_data;
      if (!lb) return A32Refuse("compare-and-branch with no label", ic->ic_code);
      if (ic->ic_flags & ICF_CMP_IMM) {
        if (*psd >= 1) A32PopPair(b, p, r, psd, M_ACC, M_ACCHI);
        A32MovImm64(b, p, r, M_SCR0, M_SCR1, ic->arg2.disp);
        A32PushPair(b, p, r, psd, M_ACC, M_ACCHI);
        A32PushPair(b, p, r, psd, M_SCR0, M_SCR1);
      } else if (*psd == 1) {
        /* the right operand is still in acc, never pushed -- the binary-op convention */
        A32MovReg(b, p, r, M_SCR0, M_ACC);
        A32MovReg(b, p, r, M_SCR1, M_ACCHI);
        A32PopPair(b, p, r, psd, M_ACC, M_ACCHI);
        A32PushPair(b, p, r, psd, M_ACC, M_ACCHI);
        A32PushPair(b, p, r, psd, M_SCR0, M_SCR1);
      } else if (*psd < 2) {
        return A32Refuse("compare-and-branch with an empty eval stack", ic->ic_code);
      }
      U8 as_cmp = ic->ic_code == IC_BR_EQU_EQU    ? IC_EQU_EQU
                : ic->ic_code == IC_BR_NOT_EQU    ? IC_NOT_EQU
                : ic->ic_code == IC_BR_LESS       ? IC_LESS
                : ic->ic_code == IC_BR_GREATER    ? IC_GREATER
                : ic->ic_code == IC_BR_LESS_EQU   ? IC_LESS_EQU
                                                  : IC_GREATER_EQU;
      int cond = A32PairCmp(b, p, r, psd, as_cmp);
      lb->sd = *psd; lb->sd_set = true;
      { int rcb = A32Branch(b, p, r, cond, lb->addr, 0);
        if (b && rcb) return A32Refuse("branch out of range (+-32 MiB) or misaligned", ic->ic_code); }
      break;
    }

    default:
      return A32Refuse("no lowering yet for", ic->ic_code);
  }
  return 0;
}

/* ── THE asm{} TEXT ASSEMBLER (docs/SELF_HOST_PER_ISA.md section 9, T2) ─────────────────────
 *
 * One GNU-syntax (UAL, ARM mode) statement in, its bytes out, ONLY through the encoders above,
 * each with catalog rows `make encoder-check` holds against arm-none-eabi-as. Thumb is out of
 * scope and is an error. A form with no encoder is refused by name. `make isa-table-check`
 * runs every row of tests/isa/arm32.tsv through this. */
static int A32AsmR(const char *s) {
  if (AsmTextEq(s, "sp")) return 13;
  if (AsmTextEq(s, "lr")) return 14;
  if (AsmTextEq(s, "pc")) return 15;
  if (AsmTextEq(s, "fp")) return 11;
  if (AsmTextEq(s, "ip")) return 12;
  if ((s[0] == 'r' || s[0] == 'R') && isdigit((unsigned char)s[1])) {
    char *e; long n = strtol(s + 1, &e, 10);
    if (!*e && n >= 0 && n <= 15) return (int)n;
  }
  return -1;
}
static int A32AsmVfp(const char *s, char kind) {   /* sN or dN */
  if ((s[0] == kind || s[0] == kind - 32) && isdigit((unsigned char)s[1])) {
    char *e; long n = strtol(s + 1, &e, 10);
    if (!*e && n >= 0 && n <= (kind == 'd' ? 15 : 31)) return (int)n;   /* VFPv3-D16 */
  }
  return -1;
}
static int A32AsmImm2(const char *s, I64 *v) { return AsmTextNum(s[0] == '#' ? s + 1 : s, v); }
static int A32AsmCr(const char *s) {
  if ((s[0] == 'c' || s[0] == 'C') && isdigit((unsigned char)s[1])) {
    char *e; long n = strtol(s + 1, &e, 10);
    if (!*e && n >= 0 && n <= 15) return (int)n;
  }
  return -1;
}
static int A32AsmImm(const char *s, I64 *v) { return s[0] == '#' && AsmTextNum(s + 1, v); }
static int A32AsmCond(const char *s, int *cond) {
  static const char *const cc[] = { "eq", "ne", "hs", "lo", "mi", "pl", "vs", "vc",
                                    "hi", "ls", "ge", "lt", "gt", "le", "al" };
  if (!*s) { *cond = A32_AL; return 1; }
  for (int i = 0; i < 15; i++) if (AsmTextEq(s, cc[i])) { *cond = i; return 1; }
  if (AsmTextEq(s, "cs")) { *cond = A32_HS; return 1; }
  if (AsmTextEq(s, "cc")) { *cond = A32_LO; return 1; }
  return 0;
}
/* [rn] or [rn, #+-off]; no writeback, no register offset. */
static int A32AsmMem(const char *s0, int *rn, I64 *off) {
  char t[96], *ops[3], *mn;
  size_t L = strlen(s0);
  if (L < 3 || s0[0] != '[' || s0[L - 1] != ']' || L >= sizeof t) return 0;
  t[0] = 'm'; t[1] = ' '; memcpy(t + 2, s0 + 1, L - 2); t[L] = 0;
  int n = AsmTextSplit(t, &mn, ops, 3);
  if (n < 1 || n > 2 || (*rn = A32AsmR(ops[0])) < 0) return 0;
  *off = 0;
  return n == 1 || A32AsmImm(ops[1], off);
}
/* {r4, r5-r7, lr}: a register mask. GNU encodes a ONE-register push/pop as str/ldr with
 * writeback, a different instruction, so a list of one is refused rather than mis-encoded. */
static int A32AsmList(const char *s0, U32 *mask) {
  char t[128];
  size_t L = strlen(s0);
  if (L < 3 || s0[0] != '{' || s0[L - 1] != '}' || L >= sizeof t) return 0;
  memcpy(t, s0 + 1, L - 2); t[L - 2] = 0;
  *mask = 0;
  int count = 0;
  for (char *tok = strtok(t, ","); tok; tok = strtok(NULL, ",")) {
    while (*tok == ' ') tok++;
    char *e = tok + strlen(tok);
    while (e > tok && e[-1] == ' ') *--e = 0;
    char *dash = strchr(tok, '-');
    int lo, hi;
    if (dash) { *dash = 0; lo = A32AsmR(tok); hi = A32AsmR(dash + 1); }
    else lo = hi = A32AsmR(tok);
    if (lo < 0 || hi < lo) return 0;
    for (int k = lo; k <= hi; k++) { *mask |= 1u << k; count++; }
  }
  return count >= 2;
}
/* The data-processing mnemonics: base, then optional `s`, then optional condition (UAL). */
static const struct { const char *mn; int opc, kind; } a32_dp[] = {   /* kind 3: rd,rn,op2  2: rd,op2  1: rn,op2 */
  { "and", A32_AND, 3 }, { "eor", A32_EOR, 3 }, { "sub", A32_SUB, 3 }, { "rsb", 3, 3 },
  { "add", 4, 3 },       { "adc", 5, 3 },       { "sbc", A32_SBC, 3 }, { "rsc", 7, 3 },
  { "tst", 8, 1 },       { "teq", 9, 1 },       { "cmp", A32_CMP, 1 }, { "cmn", 11, 1 },
  { "orr", A32_ORR, 3 }, { "mov", A32_MOV, 2 }, { "bic", A32_BIC, 3 }, { "mvn", 15, 2 },
};
static int A32AsmShift(const char *s, int *sht) {
  static const char *const n[] = { "lsl", "lsr", "asr", "ror" };
  for (int i = 0; i < 4; i++) if (AsmTextEq(s, n[i])) { *sht = i; return 1; }
  return 0;
}
#define A32_ASM_FAIL(...) do { snprintf(err, errcap, __VA_ARGS__); return -1; } while (0)
/* op2 of a data-processing instruction: #imm, rm, `rm, <shift> #n`, or `rm, <shift> rs`
 * (`sh` is the operand after rm, or NULL). */
static int A32AsmDp(U8 *b, U8 **p, I64 *r, int cond, int opc, int s, int rd, int rn,
                    const char *op2, const char *sh, char *err, int errcap) {
  I64 v;
  int rm, sht, rs;
  if (A32AsmImm(op2, &v)) {
    if (sh) A32_ASM_FAIL("an immediate operand takes no shift");
    if (A32DpImm(b, p, r, cond, (U32)opc, s, rd, rn, v)) A32_ASM_FAIL("#%lld is not an ARM rotated immediate", (long long)v);
    return 0;
  }
  if ((rm = A32AsmR(op2)) < 0) A32_ASM_FAIL("bad operand '%s'", op2);
  if (!sh) { A32DpReg(b, p, r, cond, (U32)opc, s, rd, rn, rm); return 0; }
  char t[48]; snprintf(t, sizeof t, "%s", sh);
  char *amt = t; while (*amt && *amt != ' ') amt++;
  if (*amt) *amt++ = 0;
  while (*amt == ' ') amt++;
  if (!A32AsmShift(t, &sht)) A32_ASM_FAIL("bad shift '%s'", sh);
  if (A32AsmImm(amt, &v)) {
    if (v < 1 || v > 31) A32_ASM_FAIL("shift #%lld out of 1..31", (long long)v);
    A32DpShiftImm(b, p, r, cond, (U32)opc, s, rd, rn, rm, sht, (int)v);
  } else if ((rs = A32AsmR(amt)) >= 0) A32DpShiftReg(b, p, r, cond, (U32)opc, s, rd, rn, rm, sht, rs);
  else A32_ASM_FAIL("bad shift amount '%s'", amt);
  return 0;
}
static int A32AsmStmt(AsmText *a, char *stmt, U8 *out, char *err, int errcap) {
  char *mn, *op[6];
  int n = AsmTextSplit(stmt, &mn, op, 6);
  if (n < 0) A32_ASM_FAIL("too many operands");
  U8 *p = out;
  I64 r = AsmTextPc(a), v = 0, t = 0;
  int rc = 0, d, x, y, z, cond;
  U32 mask;
  size_t ml = strlen(mn);
#define B out, &p, &r
#define IS(m, k) (AsmTextEq(mn, m) && n == (k))
  /* branches first: `bl`/`blx`/`bx` and `b`+cond overlap as prefixes */
  if ((IS("bl", 1)) || (ml == 4 && !strncasecmp(mn, "bl", 2) && !AsmTextEq(mn, "blx") && n == 1 &&
                       A32AsmCond(mn + 2, &cond) && strncasecmp(mn, "bx", 2))) {
    if (ml == 2) cond = A32_AL;
    if (AsmTextTarget(a, op[0], &t, err, errcap)) return -1;
    rc = A32Branch(B, cond, t, 1);
  } else if (n == 1 && !strncasecmp(mn, "blx", 3) && A32AsmCond(mn + 3, &cond) && (x = A32AsmR(op[0])) >= 0) {
    if (cond != A32_AL) A32_ASM_FAIL("no encoder for a conditional blx");
    A32Blx(B, x);
  } else if (n == 1 && !strncasecmp(mn, "bx", 2) && A32AsmCond(mn + 2, &cond) && (x = A32AsmR(op[0])) >= 0) {
    A32BxCond(B, cond, x);
  } else if (n == 1 && (mn[0] == 'b' || mn[0] == 'B') && (ml == 1 || ml == 3) && A32AsmCond(mn + 1, &cond)) {
    if (AsmTextTarget(a, op[0], &t, err, errcap)) return -1;
    rc = A32Branch(B, cond, t, 0);
  }
  else if ((IS("movw", 2) || IS("movt", 2)) && (d = A32AsmR(op[0])) >= 0 && A32AsmImm(op[1], &v) &&
           v >= 0 && v <= 0xFFFF)
    A32MovHalf(B, d, (U32)v, mn[3] == 't' || mn[3] == 'T');
  else if (IS("udf", 1) && A32AsmImm(op[0], &v) && v == 0) A32Udf(B);
  else if (IS("bkpt", 1) && A32AsmImm(op[0], &v) && v >= 0 && v <= 0xFFFF) A32Bkpt(B, (U32)v);
  else if (IS("yield", 0)) A32Yield(B);
  else if (IS("wfi", 0)) A32Wfi(B);
  else if (IS("isb", 0)) A32Isb(B);
  else if (IS("dsb", 0)) A32DsbSy(B);
  else if (IS("dsb", 1) && AsmTextEq(op[0], "ish")) A32DsbIsh(B);
  else if (IS("dsb", 1) && AsmTextEq(op[0], "ishst")) A32DsbIshst(B);
  else if (IS("dmb", 1) && AsmTextEq(op[0], "ish")) A32DmbIsh(B);
  else if (IS("cpsid", 1) && AsmTextEq(op[0], "i")) A32Cpsid(B, 0x80);
  else if (IS("cpsie", 1) && AsmTextEq(op[0], "i")) A32Cpsie(B, 0x80);
  else if (IS("mrs", 2) && (d = A32AsmR(op[0])) >= 0 && AsmTextEq(op[1], "cpsr")) A32MrsCpsr(B, d);
  else if (IS("msr", 2) && AsmTextEq(op[0], "cpsr_c") && (x = A32AsmR(op[1])) >= 0) A32MsrCpsrC(B, x);
  else if (IS("msr", 2) && AsmTextEq(op[0], "cpsr_fc") && (x = A32AsmR(op[1])) >= 0) A32MsrCpsrFc(B, x);
  else if (IS("vmrs", 2) && AsmTextEq(op[0], "apsr_nzcv") && AsmTextEq(op[1], "fpscr")) A32Vmrs(B);
  else if (IS("mcr", 6) && AsmTextEq(op[0], "p15") && A32AsmImm2(op[1], &v) && (x = A32AsmR(op[2])) >= 0 &&
           (y = A32AsmCr(op[3])) >= 0 && (z = A32AsmCr(op[4])) >= 0 && A32AsmImm2(op[5], &t) &&
           v >= 0 && v <= 7 && t >= 0 && t <= 7)
    A32Mcr(B, 15, (int)v, x, y, z, (int)t);
  else if (IS("mrrc", 5) && AsmTextEq(op[0], "p15") && A32AsmImm2(op[1], &v) && v == 1 &&
           (x = A32AsmR(op[2])) >= 0 && (y = A32AsmR(op[3])) >= 0 && AsmTextEq(op[4], "c14"))
    A32MrrcCntvct(B, x, y);
  else if ((IS("push", 1) || IS("pop", 1)) && A32AsmList(op[0], &mask)) {
    if (AsmTextEq(mn, "push")) A32PushMask(B, mask); else A32PopMask(B, mask);
  } else if ((IS("ldr", 2) || IS("str", 2) || IS("ldrb", 2) || IS("strb", 2) || IS("ldrh", 2) ||
              IS("strh", 2) || IS("ldrsb", 2) || IS("ldrsh", 2)) && (d = A32AsmR(op[0])) >= 0 &&
             A32AsmMem(op[1], &x, &v)) {
    int load = mn[0] == 'l' || mn[0] == 'L';
    if (ml == 3) rc = A32MemImm(B, d, x, v, load);
    else if (mn[3] == 'b' || mn[3] == 'B') rc = A32MemByte(B, d, x, v, load);
    else rc = A32MemHalf(B, d, x, v, load, ml == 4 ? A32_SH_H : (mn[4] == 'b' || mn[4] == 'B') ? A32_SH_SB : A32_SH_SH);
  } else if (IS("vldr", 2) && (d = A32AsmVfp(op[0], 'd')) >= 0 && A32AsmMem(op[1], &x, &v))
    rc = A32Vldr(B, d, x, v);
  else if (IS("ldrex", 2) && (d = A32AsmR(op[0])) >= 0 && A32AsmMem(op[1], &x, &v) && !v) A32Ldrex(B, d, x);
  else if (IS("ldrexb", 2) && (d = A32AsmR(op[0])) >= 0 && A32AsmMem(op[1], &x, &v) && !v) A32Ldrexb(B, d, x);
  else if (IS("ldrexd", 3) && (d = A32AsmR(op[0])) >= 0 && A32AsmR(op[1]) == d + 1 && A32AsmMem(op[2], &x, &v) && !v)
    A32Ldrexd(B, d, x);
  else if (IS("strex", 3) && (z = A32AsmR(op[0])) >= 0 && (d = A32AsmR(op[1])) >= 0 && A32AsmMem(op[2], &x, &v) && !v)
    A32Strex(B, z, d, x);
  else if (IS("strexb", 3) && (z = A32AsmR(op[0])) >= 0 && (d = A32AsmR(op[1])) >= 0 && A32AsmMem(op[2], &x, &v) && !v)
    A32Strexb(B, z, d, x);
  else if (IS("strexd", 4) && (z = A32AsmR(op[0])) >= 0 && (d = A32AsmR(op[1])) >= 0 && A32AsmR(op[2]) == d + 1 &&
           A32AsmMem(op[3], &x, &v) && !v)
    A32Strexd(B, z, d, x);
  else if (IS("umull", 4) && (d = A32AsmR(op[0])) >= 0 && (x = A32AsmR(op[1])) >= 0 && (y = A32AsmR(op[2])) >= 0 &&
           (z = A32AsmR(op[3])) >= 0)
    A32Umull(B, d, x, y, z);
  else if (IS("mla", 4) && (d = A32AsmR(op[0])) >= 0 && (x = A32AsmR(op[1])) >= 0 && (y = A32AsmR(op[2])) >= 0 &&
           (z = A32AsmR(op[3])) >= 0)
    A32Mla(B, d, x, y, z);
  else if ((IS("vadd.f64", 3) || IS("vsub.f64", 3) || IS("vmul.f64", 3) || IS("vdiv.f64", 3)) &&
           (d = A32AsmVfp(op[0], 'd')) >= 0 && (x = A32AsmVfp(op[1], 'd')) >= 0 && (y = A32AsmVfp(op[2], 'd')) >= 0)
    A32VfpBin(B, mn[1] == 'a' ? A32_VADD : mn[1] == 's' ? A32_VSUB : mn[1] == 'm' ? A32_VMUL : A32_VDIV, d, x, y);
  else if (IS("vcmp.f64", 2) && (d = A32AsmVfp(op[0], 'd')) >= 0 && (x = A32AsmVfp(op[1], 'd')) >= 0) A32Vcmp(B, d, x);
  else if (IS("vabs.f64", 2) && (d = A32AsmVfp(op[0], 'd')) >= 0 && (x = A32AsmVfp(op[1], 'd')) >= 0) A32VabsF64(B, d, x);
  else if (IS("vsqrt.f64", 2) && (d = A32AsmVfp(op[0], 'd')) >= 0 && (x = A32AsmVfp(op[1], 'd')) >= 0) A32Vsqrt(B, d, x);
  else if (IS("vmov", 2) && (d = A32AsmVfp(op[0], 's')) >= 0 && (x = A32AsmR(op[1])) >= 0) A32VmovSR(B, d, x, 0);
  else if (IS("vmov", 2) && (x = A32AsmR(op[0])) >= 0 && (d = A32AsmVfp(op[1], 's')) >= 0) A32VmovSR(B, d, x, 1);
  else if (IS("vmov", 3) && (d = A32AsmVfp(op[0], 'd')) >= 0 && (x = A32AsmR(op[1])) >= 0 && (y = A32AsmR(op[2])) >= 0)
    A32VmovDRR(B, d, x, y, 0);
  else if (IS("vmov", 3) && (x = A32AsmR(op[0])) >= 0 && (y = A32AsmR(op[1])) >= 0 && (d = A32AsmVfp(op[2], 'd')) >= 0)
    A32VmovDRR(B, d, x, y, 1);
  else if ((IS("vcvt.f64.s32", 2) || IS("vcvt.f64.u32", 2)) && (d = A32AsmVfp(op[0], 'd')) >= 0 &&
           (x = A32AsmVfp(op[1], 's')) >= 0)
    A32VcvtF64Int(B, d, x, mn[9] == 's' || mn[9] == 'S');
  else if (IS("vcvt.u32.f64", 2) && (d = A32AsmVfp(op[0], 's')) >= 0 && (x = A32AsmVfp(op[1], 'd')) >= 0)
    A32VcvtU32F64(B, d, x);
  else {
    /* data processing, and lsl/lsr/asr/ror as `mov rd, rm, <shift>` */
    int done = 0;
    for (unsigned i = 0; i < sizeof a32_dp / sizeof a32_dp[0] && !done; i++) {
      size_t bl = strlen(a32_dp[i].mn);
      if (ml < bl || strncasecmp(mn, a32_dp[i].mn, bl)) continue;
      const char *rest = mn + bl;
      int s = 0;
      if (a32_dp[i].kind != 1 && (*rest == 's' || *rest == 'S') && A32AsmCond(rest + 1, &cond)) { s = 1; rest++; }
      if (!A32AsmCond(rest, &cond)) continue;
      int kind = a32_dp[i].kind, need = kind == 3 ? 3 : 2;
      if (n != need && n != need + 1) A32_ASM_FAIL("%s takes %d operands", a32_dp[i].mn, need);
      const char *sh = n == need + 1 ? op[need] : NULL;
      int rd = 0, rn = 0;
      if (kind == 3 && ((rd = A32AsmR(op[0])) < 0 || (rn = A32AsmR(op[1])) < 0)) A32_ASM_FAIL("bad register");
      if (kind == 2 && (rd = A32AsmR(op[0])) < 0) A32_ASM_FAIL("bad register");
      if (kind == 1) { if ((rn = A32AsmR(op[0])) < 0) A32_ASM_FAIL("bad register"); s = 1; }
      if (A32AsmDp(B, cond, a32_dp[i].opc, s, rd, rn, op[need - 1], sh, err, errcap)) return -1;
      done = 1;
    }
    if (!done && n == 3) {
      int sht;
      char base[4]; snprintf(base, sizeof base, "%.3s", mn);
      const char *rest = ml >= 3 ? mn + 3 : "";
      int s = 0;
      if ((*rest == 's' || *rest == 'S') && A32AsmCond(rest + 1, &cond)) { s = 1; rest++; }
      if (A32AsmShift(base, &sht) && A32AsmCond(rest, &cond) && (d = A32AsmR(op[0])) >= 0) {
        char sh[48]; snprintf(sh, sizeof sh, "%s %s", base, op[2]);
        if (A32AsmDp(B, cond, A32_MOV, s, d, 0, op[1], sh, err, errcap)) return -1;
        done = 1;
      }
    }
    if (!done) A32_ASM_FAIL("no arm32 encoder for this form (%s with %d operand(s))", mn, n);
  }
#undef IS
#undef B
  if (rc) A32_ASM_FAIL("the operand is out of range or misaligned for %s", mn);
  return (int)(p - out);
}

const TargetBackend arm32_backend = {
  /*name*/              "arm32",
  /*begin_compile*/     A32BeginCompile,
  /*begin_pass*/        A32BeginPass,
  /*emit_expr_prologue*/A32EmitExprPrologue,
  /*emit_helpers*/      A32EmitHelpers,
  /*emit_one_ic*/       A32EmitOneIC,
  /*emit_catalog*/      A32Catalog,
  /*asm_stmt*/          A32AsmStmt,
};
