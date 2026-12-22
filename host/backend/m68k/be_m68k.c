/* host/backend/m68k/be_m68k.c — the Motorola 68000 TargetBackend: a PROBE.
 *
 * This arm is not scheduled and has no lowering. It was added as a sanity check: m68k is
 * big-endian, has two separate register files, and passes no arguments in registers, so
 * writing it down answers "does the shared code assume otherwise?" without waiting for anyone
 * to own the port. The answers are in docs/MULTIARCH.md §3n and in host/backend/m68k/regs.h.
 *
 * IT REFUSES IN TWO PLACES, and what each one means has NARROWED since this arm was added:
 *
 *   1. host/compiler.c refuses a unit that has a non-zero MULTI-BYTE INITIALISED GLOBAL,
 *      naming the global and its byte count, because the neutral AOT writer still lays the
 *      globals data section out in HOST byte order (axis M12, open). It is no longer a
 *      blanket big-endian refusal: the import trailer's words now go out in the target's
 *      order (PutTargetU64), so a unit with no such global passes this point. The narrowing
 *      was forced by measurement -- `data_total` is ~2.3 KB even for a source that declares
 *      nothing, because the compiler's own runtime globals live there, so the original
 *      "any data at all" guard refused every unit for a reason that was not true of most.
 *   2. Every IC here refuses by name, like the other skeletons. That is where any real
 *      `--target m68k` compile stops today.
 *
 * The first refusal is the one worth having: it is the compiler telling the truth about a
 * limitation that no test could have shown, since there is no lowering to run. The HARNESS,
 * by contrast, IS exercised -- `make arm-harness-check` boots this arm's harness under
 * qemu-system-m68k and reads a hand-assembled blob's d0:d1 back as an ORACLE line, so when
 * the first lowering lands only one half of the pair is new.
 */
#include "holyc_compiler.h"
#include "backend/target_backend.h"
#include "backend/emit.h"
#include "backend/m68k/regs.h"
#include "asm_text.h"
#include <stdio.h>
#include <ctype.h>
#include <stdlib.h>
#include <string.h>
#include <strings.h>

#include "ic_names.inc"

const RegFile *m68k_regfile_get(void) { return &m68k_regfile; }

/* ── M68K ENCODERS ─────────────────────────────────────────────────────────────────────────
 *
 * THREE THINGS ARE DIFFERENT HERE FROM EVERY OTHER ARM IN THIS TREE, and all three are in the
 * first instruction this file emits:
 *
 *   1. INSTRUCTIONS ARE BIG-ENDIAN, and variable length: an opcode word, then 0..n extension
 *      words, each written HIGH BYTE FIRST. `M68W` is therefore the only writer, and it is
 *      the opposite of A64W/A32W -- which is exactly the kind of difference that a single
 *      "emit a word" helper shared between arms would have hidden.
 *   2. OPERAND ORDER IN THE ASSEMBLY IS `op src,dst`, the reverse of A64/A32 and of this
 *      file's own encoder arguments. The catalog rows below are written in the assembler's
 *      order, so a row reads backwards from the call next to it on purpose.
 *   3. THE REGISTER FILES ARE SEPARATE (M15). An `ea` field names a data register or an
 *      address register by MODE, not by number, so these encoders take an explicit mode and
 *      the role map's 8+n convention never reaches an encoding.
 *
 * Only 68000 base instructions are used, so the result runs on everything from a 68000 to the
 * 68040 that `qemu-system-m68k -M virt` provides.
 */
static void M68W(U8 *b, U8 **p, I64 *r, U32 w) {           /* ONE 16-bit word, BIG-endian */
  U8 o[2] = { (U8)(w >> 8), (U8)w };
  emit_bytes(b, p, r, o, 2);
}
static void M68L(U8 *b, U8 **p, I64 *r, U32 v) {           /* a 32-bit extension, BIG-endian */
  U8 o[4] = { (U8)(v >> 24), (U8)(v >> 16), (U8)(v >> 8), (U8)v };
  emit_bytes(b, p, r, o, 4);
}

/* Effective-address field: mode in bits 5-3, register in bits 2-0. The modes used here.
 *
 * `KREG` IS WHERE M15 STOPS. regs.h records an address register as 8+n, because `RegFile` has
 * nowhere to put a register's CLASS and the number alone cannot say whether 1 means d1 or a1.
 * That convention is for the role map and NOTHING ELSE: an encoding field is three bits and
 * the class is already in the mode. The first version of these encoders passed `K_A7` (which
 * is 15) straight into the field and produced `lea -48(%sp),%a7` as nonsense -- found by the
 * first catalog run. Every encoder below masks, once, at the boundary. */
#define KREG(n)     ((n) & 7)
#define EA_D(n)     (0x00 | KREG(n))      /* Dn                                   */
#define EA_A(n)     (0x08 | KREG(n))      /* An                                   */
#define EA_AIND(n)  (0x10 | KREG(n))      /* (An)                                 */
#define EA_ADISP(n) (0x28 | KREG(n))      /* (d16,An)  -- one extension word      */
#define EA_PCDISP   (0x3A)                /* (d16,PC)  -- one extension word      */
#define EA_PCIDX    (0x3B)                /* (bd,PC,..) -- FULL extension word    */
#define EA_IMM      (0x3C)                /* #imm      -- one or two ext words    */

/* lea (d16,An),Ad  —  the frame pointer and stack adjustments both use this. */
static int M68LeaDisp(U8 *b, U8 **p, I64 *r, int ad, int an, I64 d) {
  if (d < -32768 || d > 32767) return 1;
  M68W(b, p, r, 0x41C0u | ((U32)KREG(ad) << 9) | (U32)EA_ADISP(an));
  M68W(b, p, r, (U32)(d & 0xFFFF));
  return 0;
}

/* move.l <src ea>,<dst ea>. The destination is encoded as a register+mode pair, not an ea
 * field, which is why this takes them apart. */
static void M68MoveL(U8 *b, U8 **p, I64 *r, int dst_mode, int dst_reg, int src_ea) {
  M68W(b, p, r, 0x2000u | ((U32)KREG(dst_reg) << 9) | ((U32)dst_mode << 6) | (U32)src_ea);
}

/* move.l Dn,(d16,An) and the reverse — the two the frame needs. */
/* A ZERO DISPLACEMENT TAKES THE REGISTER-INDIRECT MODE, not (0,An). Both are legal and mean
 * the same thing, but they are different instructions -- two words against one -- and the
 * catalog's first m68k run found the difference by disagreeing with `as`, which picks the short
 * form. Matching the assembler is worth doing for its own sake here: every frame save in a
 * leaf function is at displacement 0, so this is one word off the common case, and the size
 * still depends only on a constant that both sizing passes see. */
static int M68StoreDToDisp(U8 *b, U8 **p, I64 *r, int dn, int an, I64 d) {
  if (d < -32768 || d > 32767) return 1;
  if (d == 0) { M68MoveL(b, p, r, 2, KREG(an), EA_D(dn)); return 0; }
  M68MoveL(b, p, r, 5, KREG(an), EA_D(dn));
  M68W(b, p, r, (U32)(d & 0xFFFF));
  return 0;
}
static int M68LoadDFromDisp(U8 *b, U8 **p, I64 *r, int dn, int an, I64 d) {
  if (d < -32768 || d > 32767) return 1;
  if (d == 0) { M68MoveL(b, p, r, 0, dn, EA_AIND(an)); return 0; }
  M68MoveL(b, p, r, 0, dn, EA_ADISP(an));
  M68W(b, p, r, (U32)(d & 0xFFFF));
  return 0;
}

/* THE SIZE FIELD, which here is part of the `move` OPCODE rather than an operand suffix — and
 * the three values are NOT in size order: byte is 0x1000, LONG is 0x2000 and word is 0x3000.
 * The obvious guess (1/2/3 = b/w/l) assembles to something legal and wrong for two of the
 * three, so these came from `as`. */
enum { K_SZ_B = 0x1000u, K_SZ_L = 0x2000u, K_SZ_W = 0x3000u };
static void M68MoveSz(U8 *b, U8 **p, I64 *r, U32 sz, int dst_mode, int dst_reg, int src_ea) {
  M68W(b, p, r, sz | ((U32)KREG(dst_reg) << 9) | ((U32)dst_mode << 6) | (U32)src_ea);
}
static int M68LoadSzFromDisp(U8 *b, U8 **p, I64 *r, U32 sz, int dn, int an, I64 d) {
  if (d < -32768 || d > 32767) return 1;
  if (d == 0) { M68MoveSz(b, p, r, sz, 0, dn, EA_AIND(an)); return 0; }
  M68MoveSz(b, p, r, sz, 0, dn, EA_ADISP(an));
  M68W(b, p, r, (U32)(d & 0xFFFF));
  return 0;
}
static int M68StoreSzToDisp(U8 *b, U8 **p, I64 *r, U32 sz, int dn, int an, I64 d) {
  if (d < -32768 || d > 32767) return 1;
  if (d == 0) { M68MoveSz(b, p, r, sz, 2, KREG(an), EA_D(dn)); return 0; }
  M68MoveSz(b, p, r, sz, 5, KREG(an), EA_D(dn));
  M68W(b, p, r, (U32)(d & 0xFFFF));
  return 0;
}

/* ext.w (byte->word), ext.l (word->long) and extb.l (byte->long). THREE instructions for one
 * question, and `ext.w` is the one that is never what this port wants: a value in a register
 * is 64 bits here, so a byte widens straight to a long. */
static void M68ExtW(U8 *b, U8 **p, I64 *r, int dn)  { M68W(b, p, r, 0x4880u | (U32)KREG(dn)); }
static void M68ExtL(U8 *b, U8 **p, I64 *r, int dn)  { M68W(b, p, r, 0x48C0u | (U32)KREG(dn)); }
static void M68ExtbL(U8 *b, U8 **p, I64 *r, int dn) { M68W(b, p, r, 0x49C0u | (U32)KREG(dn)); }

/* move.l #imm32,Dn — and moveq for the small signed cases, which is one word instead of three.
 * The size therefore depends on the VALUE, which is safe for a constant and not for an address
 * (M68MoveAddrToD below is the fixed-size form). */
static void M68MoveImmToD(U8 *b, U8 **p, I64 *r, int dn, U32 v) {
  I32 sv = (I32)v;
  if (sv >= -128 && sv <= 127) { M68W(b, p, r, 0x7000u | ((U32)dn << 9) | (v & 0xFF)); return; }
  M68MoveL(b, p, r, 0, dn, EA_IMM);
  M68L(b, p, r, v);
}
static void M68MoveAddrToD(U8 *b, U8 **p, I64 *r, int dn, U32 v) {
  M68MoveL(b, p, r, 0, dn, EA_IMM);
  M68L(b, p, r, v);
}
/* movea.l #imm32,An — an address register is a different opcode, not a different number. */
static void M68MoveImmToA(U8 *b, U8 **p, I64 *r, int an, U32 v) {
  M68W(b, p, r, 0x2040u | ((U32)KREG(an) << 9) | (U32)EA_IMM);
  M68L(b, p, r, v);
}

/* add.l/sub.l Dy,Dx and their carry-consuming partners addx.l/subx.l, which is how a 64-bit
 * value is added on a 32-bit arm. Note the ASSEMBLY order is `add.l src,dst`. */
static void M68AddSubDD(U8 *b, U8 **p, I64 *r, int dst, int src, int sub) {
  M68W(b, p, r, (sub ? 0x9080u : 0xD080u) | ((U32)dst << 9) | (U32)EA_D(src));
}
static void M68AddSubXDD(U8 *b, U8 **p, I64 *r, int dst, int src, int sub) {
  M68W(b, p, r, (sub ? 0x9180u : 0xD180u) | ((U32)dst << 9) | (U32)src);
}

/* neg.l / negx.l / not.l on a data register. A 64-bit negate is `neg.l` on the LOW half --
 * which sets X on a borrow -- followed by `negx.l` on the high half; the order is forced by
 * that flag. `not.l` is per-half and carries nothing. */
static void M68NegL(U8 *b, U8 **p, I64 *r, int dn)  { M68W(b, p, r, 0x4480u | (U32)EA_D(dn)); }
static void M68NegXL(U8 *b, U8 **p, I64 *r, int dn) { M68W(b, p, r, 0x4080u | (U32)EA_D(dn)); }
static void M68NotL(U8 *b, U8 **p, I64 *r, int dn)  { M68W(b, p, r, 0x4680u | (U32)EA_D(dn)); }

/* CONDITION CODES. One field serves Bcc, Scc and DBcc, but codes 0 and 1 mean different
 * things per instruction: for a branch they are `bra` and `bsr`, for Scc they are "set true"
 * and "set false". Named for the branch, because that is where both are used. */
enum { KC_T = 0, KC_F = 1, KC_HI = 2, KC_LS = 3, KC_CC = 4, KC_CS = 5, KC_NE = 6, KC_EQ = 7,
       KC_PL = 10, KC_MI = 11,
       KC_GE = 12, KC_LT = 13, KC_GT = 14, KC_LE = 15 };

/* and.l/or.l Dy,Dx and eor.l Dy,Dx. EOR IS NOT SYMMETRIC WITH THE OTHER TWO: it exists only
 * as `EOR.L Dn,<ea>`, so its register operand is the SOURCE and the ea is the destination --
 * the opposite placement from AND/OR. Checked against `as`, not remembered. */
enum { K_LOG_AND, K_LOG_OR, K_LOG_EOR };
static void M68LogicDD(U8 *b, U8 **p, I64 *r, int op, int dst, int src) {
  if (op == K_LOG_EOR) { M68W(b, p, r, 0xB180u | ((U32)KREG(src) << 9) | (U32)EA_D(dst)); return; }
  M68W(b, p, r, (op == K_LOG_AND ? 0xC080u : 0x8080u) |
                ((U32)KREG(dst) << 9) | (U32)EA_D(src));
}

/* Scc Dn — sets the low BYTE to 0xFF or 0x00, which is why every caller follows it with
 * `andi.l #1` rather than trusting the register. */
static void M68Scc(U8 *b, U8 **p, I64 *r, int cond, int dn) {
  M68W(b, p, r, 0x50C0u | ((U32)cond << 8) | (U32)EA_D(dn));
}

/* andi.l #imm32,Dn */
static void M68AndiL(U8 *b, U8 **p, I64 *r, int dn, U32 imm) {
  M68W(b, p, r, 0x0280u | (U32)EA_D(dn));
  M68L(b, p, r, imm);
}

/* asr.l/lsr.l/lsl.l Dn or #count, Dn. ONE encoding serves both amount forms and all four shift
 * types; `dir` is 1 for left. The amount in a register is taken MODULO 64, so a count of 32 or
 * more shifts every bit out (0 for LS, the sign for AS) and a NEGATIVE count arrives as its
 * low six bits -- which is what makes the branchless pair shift below work here as well as on
 * ARM, by a different rule. The immediate form holds 1-8 only, which is why the select mask is
 * built with a shift of 5 and not of 31. Layout checked against `as`: lsl.l %d3,%d1 = e7a9. */
enum { K_SH_AS = 0, K_SH_LS = 1, K_SH_ROX = 2, K_SH_RO = 3 };
static void M68ShiftL(U8 *b, U8 **p, I64 *r, int type, int dir, int imm, int cnt, int dn) {
  M68W(b, p, r, 0xE000u | ((U32)(imm ? (cnt & 7) : KREG(cnt)) << 9) | ((U32)dir << 8) |
                (2u << 6) | ((U32)(imm ? 0 : 1) << 5) | ((U32)type << 3) | (U32)KREG(dn));
}

/* tst.l Dn -- N and Z from the register, nothing written. The divide needs the SIGN of an
 * operand before it makes it positive, and `move.l dn,dn` would also set the codes; `tst` says
 * what it is for. */
static void M68TstL(U8 *b, U8 **p, I64 *r, int dn) {
  M68W(b, p, r, 0x4A80u | (U32)EA_D(dn));
}

/* addq.l / subq.l #d,Dn -- one word for a constant of 1 to 8 (and 8 is encoded as 0). The
 * divide uses both: `addq #1` plants the quotient bit, which is free because the bit was just
 * shifted out of; `subq #1` counts the iterations AND sets the flags the loop branch reads, in
 * one word where arm32 needs `subs`. */
static void M68AddSubQL(U8 *b, U8 **p, I64 *r, int dn, int d, int sub) {
  M68W(b, p, r, 0x5000u | ((U32)(d & 7) << 9) | ((U32)sub << 8) | (2u << 6) | (U32)EA_D(dn));
}

/* subi.l #imm32,Dn — needed because the pair shift's second amount is `n - 32` and `sub.l`
 * takes no immediate. */
static void M68SubiL(U8 *b, U8 **p, I64 *r, int dn, U32 imm) {
  M68W(b, p, r, 0x0480u | (U32)EA_D(dn));
  M68L(b, p, r, imm);
}

/* mulu.l/muls.l Dy,Dh:Dl (wide) or Dy,Dl (32-bit). The 68020 added both, and the WIDE form is
 * what makes a 64-bit product reachable at all on a 32-bit arm: it is the only instruction
 * here that produces more bits than a register holds. Extension word layout taken from `as`
 * (mulu.l %d3,%d2:%d1 assembles to 4c03 1402): Dl in bits 14-12, signed in 11, wide in 10,
 * Dh in 2-0. */
static void M68MulL(U8 *b, U8 **p, I64 *r, int src, int dl, int dh, int sgn, int wide) {
  M68W(b, p, r, 0x4C00u | (U32)EA_D(src));
  M68W(b, p, r, ((U32)KREG(dl) << 12) | ((U32)sgn << 11) | ((U32)wide << 10) |
                (wide ? (U32)KREG(dh) : 0u));
}

/* FLOATING POINT (the 68881/68882/68040 FPU), and like arm32 this arm has NO 64-bit integer
 * conversion -- `fmove.l` is a LONG. It is also missing something arm32 has: an UNSIGNED
 * 32-bit conversion. Every fmove integer format is signed, so a low half with bit 31 set
 * cannot be converted in one step at all, and it is split into two 16-bit pieces (each
 * trivially non-negative) and reassembled. That is the one place this arm costs more than
 * arm32 for the same IC, and x_f64_conv.hc has the rows that would catch getting it wrong.
 *
 * Two useful things this arm has instead:
 *   FSCALE multiplies by a power of two EXACTLY, so no 2^32 constant has to be materialised.
 *   The rounding MODE is in FPCR, so truncation toward zero is set for the three converts and
 *     restored afterwards -- rather than relying on FINTRZ. The harness leaves FPCR at 0x0080
 *     (double precision, round-to-nearest), which is also what makes the extended-precision
 *     ALU round like a double.
 *
 * ON A REAL 68040, BOTH OF THOSE TRAP. Motorola's FPSP emulates FINT/FINTRZ (sint.sa: "called
 * from do_func to emulate the fint and fintrz unimplemented instructions") AND FSCALE
 * (scale.sa). So avoiding FINTRZ buys something only because `fmove.l fp0,<ea>` and FPCR are
 * hardware -- while FSCALE, chosen here for exactness and for needing no constant, is itself
 * on the software path. That is a correctness-and-size choice, NOT a speed one, and it is
 * stated plainly because the two halves of this comment would otherwise contradict each
 * other. If 68040 speed ever matters, FMUL by a power-of-two constant is hardware and exact;
 * it costs an immediate to materialise, which is the whole reason FSCALE was picked.
 *
 * Instruction shape: an opword 0xF200|<ea> and an extension word that says which FORM it is.
 * The four forms differ only in the extension's top bits, which is exactly the kind of field
 * the catalog exists to check. */
#define K_FOP_MOVE  0x00
#define K_FOP_ABS   0x18
#define K_FOP_ADD   0x22
#define K_FOP_MUL   0x23
#define K_FOP_DIV   0x20
/* THE TWO OPMODES THIS ARM DELIBERATELY DOES NOT USE, named because the controls that prove
 * why have to name them and because a wrong opmode would make those controls fail for the
 * wrong reason. Both have catalog rows below, so GNU `as` -- not this comment -- is what says
 * the values are right.
 *   FMOD   computes the EXACT remainder, a DIFFERENT NUMBER from the reference's three
 *          rounded steps: `1e17 % 3.0` is exactly 1.0 and the reference gives 0.0. (It also
 *          traps to the FPSP on a real 68040.)  k-fmod-native drops exactly three rows.
 *   FINTRZ truncates IN THE FP UNIT, which keeps the sign of a zero where the reference's
 *          trip through a signed 64-bit integer destroys it.  k-fmod-fintrz drops exactly
 *          ONE row, `-0.0 % 3.0`, which is the whole reason that row is in the fixture. */
#define K_FOP_FMOD  0x21
#define K_FOP_INTRZ 0x03
#define K_FOP_CMP   0x38
/* The 68881 FPcc table has TWO halves. 0x00-0x0F are the IEEE NON-AWARE (non-signalling)
 * predicates and 0x10-0x1F the signalling ones, whose names read more naturally -- GT, GE, LT,
 * LE -- and which raise Invalid on a quiet NaN. The ordered non-signalling four are what the
 * reference's semantics ask for: false when unordered, no exception. EQ is false when
 * unordered and NE is true, which is the asymmetry IC_FNOT_EQU needs. */
#define K_FPCC_EQ   0x01
#define K_FPCC_OGT  0x02
#define K_FPCC_OGE  0x03
#define K_FPCC_OLT  0x04
#define K_FPCC_OLE  0x05
#define K_FPCC_NE   0x0E
#define K_FOP_SUB   0x28
#define K_FOP_SQRT  0x04   /* Kernel/Arch/m68k/ArchF64.HC Sqrt, through the asm{} assembler (T2) */
#define K_FOP_SCALE 0x26
#define K_FMT_L     0      /* a 32-bit SIGNED integer */
#define K_FMT_D     5      /* an IEEE double          */
#define K_FPCR_RN   0x0080 /* double precision, round to nearest -- what the harness sets */
#define K_FPCR_RZ   0x0090 /* the same, rounding TOWARD ZERO                              */
/* FPn op= FPm, register to register (the operands are EXTENDED precision internally). */
static void M68FpRR(U8 *b, U8 **p, I64 *r, int opmode, int src, int dst) {
  M68W(b, p, r, 0xF200u);
  M68W(b, p, r, ((U32)src << 10) | ((U32)dst << 7) | (U32)opmode);
}
/* FPn op= <ea>, converting from the named format. The caller emits the ea's extension words. */
static void M68FpFromEa(U8 *b, U8 **p, I64 *r, int fmt, int opmode, int dst, int ea) {
  M68W(b, p, r, 0xF200u | (U32)ea);
  M68W(b, p, r, (1u << 14) | ((U32)fmt << 10) | ((U32)dst << 7) | (U32)opmode);
}
/* <ea> <- FPn, converting to the named format (the rounding MODE applies on the way out). */
static void M68FpToEa(U8 *b, U8 **p, I64 *r, int fmt, int src, int ea) {
  M68W(b, p, r, 0xF200u | (U32)ea);
  M68W(b, p, r, (3u << 13) | ((U32)fmt << 10) | ((U32)src << 7));
}
/* fmove.l <ea>,fpcr and the reverse. */
static void M68FpCtl(U8 *b, U8 **p, I64 *r, int from_ctl, int ea) {
  M68W(b, p, r, 0xF200u | (U32)ea);
  M68W(b, p, r, 0x8000u | ((U32)from_ctl << 13) | (4u << 10));
}
/* The three forms that carry an extension word of their own. They exist as encoders rather
 * than as two calls in the lowering because the catalog gate requires every function that
 * packs an instruction word to have a row -- which is how this arm's conversion was caught
 * assembling displacement words by hand inside KEmitOneIC. */
static int M68FpMemD(U8 *b, U8 **p, I64 *r, int fp, int an, I64 d, int store) {
  if (d < -32768 || d > 32767) return 1;
  if (store) M68FpToEa(b, p, r, K_FMT_D, fp, EA_ADISP(an));
  else       M68FpFromEa(b, p, r, K_FMT_D, K_FOP_MOVE, fp, EA_ADISP(an));
  M68W(b, p, r, (U32)(d & 0xFFFF));
  return 0;
}
/* FScc Dn -- set a BYTE to 0xFF or 0x00 from the FPU condition codes. It writes only the low
 * eight bits and leaves the other twenty-four ALONE, so the register must be cleared first and
 * the 0xFF narrowed to 1 afterwards; a lowering that skips either step returns 0xFF or a value
 * with the old high bits still in it, and every row in x_f64_cmp.hc compares against an exact
 * 0 or 1 to catch that. */
static int M68FScc(U8 *b, U8 **p, I64 *r, int dn, U32 cond) {
  M68W(b, p, r, (U16)(0xF240u | (U32)dn));
  M68W(b, p, r, (U16)(cond & 0x3F));
  return 0;
}
/* fscale.l #n,FPm -- multiply by a power of two, EXACTLY, with no constant to materialise. */
static void M68FpScale(U8 *b, U8 **p, I64 *r, int fp, I64 n) {
  M68FpFromEa(b, p, r, K_FMT_L, K_FOP_SCALE, fp, EA_IMM);
  M68L(b, p, r, (U32)n);
}
/* fmove.l #imm,fpcr -- on this arm the rounding MODE is part of the conversion. */
static void M68FpSetRound(U8 *b, U8 **p, I64 *r, U32 fpcr) {
  M68FpCtl(b, p, r, 0, EA_IMM);
  M68L(b, p, r, fpcr);
}

static void M68Rts(U8 *b, U8 **p, I64 *r) { M68W(b, p, r, 0x4E75u); }

/* The displacement the last PC-relative emitter computed, so that a refusal can name the
 * DISTANCE and not just the wall. It is written by M68Branch, M68BranchL and M68LeaPC, and
 * read only by KRefuseDisp -- which every caller invokes in the same statement as the emitter
 * whose non-zero return triggered it, with no other emitter in between. A limit without a
 * number says which reach was crossed but not by how much, and when the thing that grows is a
 * BLOB the margin is the entire question: the measurement that produced M68BranchL below had
 * to be taken by instrumenting this function, because no refusal had ever printed one. */
static I64 g_last_disp = 0;

/* bra.w / bsr.w / bcc.w: a 16-bit displacement from the instruction's address + 2. ALWAYS the
 * .w form, never the one-word .b form, so the size does not depend on a distance pass 1 has
 * not fixed -- and, for the same reason, it EMITS FIRST AND REPORTS AFTER. The early `return
 * 1` this used to open with was itself a size chosen from a distance: in a sizing pass it
 * emitted nothing where the final pass emits four bytes, which is the exact failure the .b
 * form was dropped to avoid.
 *
 * Every remaining caller passes a SELF-RELATIVE target this backend just sized (`*r + 4 + sz`
 * for a skip, `loop = *r` for a loop), so the distance is a small constant that is identical
 * in every pass, and three of them assert the emitted size afterwards (`if (*r != skip)`).
 * A branch to a LABEL goes through M68BranchL instead: a label's address is a sentinel until
 * the final pass places it, so its sizing distance is not a distance at all. */
static int M68Branch(U8 *b, U8 **p, I64 *r, int cond, I64 target) {
  I64 d = target - (*r + 2);
  g_last_disp = d;
  M68W(b, p, r, 0x6000u | ((U32)cond << 8));
  M68W(b, p, r, (U32)(d & 0xFFFF));
  return d < -32768 || d > 32767;
}
/* bra.l / bsr.l / bcc.l -- the 68020 long form. The 8-bit displacement FIELD is 0xFF, which
 * means "a 32-bit displacement follows"; it is measured from the instruction + 2 exactly as
 * the word form's is. Checked against m68k-elf-as (`bral`, `bsrl`, `beql`, `bnel`), not
 * assumed, and the catalog rows below hold it. Six bytes where four would usually do.
 *
 * WHY A BRANCH TO A LABEL CANNOT USE THE WORD FORM. An unplaced label's address is a small
 * sentinel, so during the two sizing passes the computed distance is approximately MINUS the
 * branch's own offset in the blob: a forward branch at offset N "reaches" to about -N. The
 * word form therefore stops being usable once a blob passes 32KB -- not because any branch is
 * really that long (the longest real one measured was a -20,438-byte `bsr` in x_strcat.hc)
 * but because the number the sizing pass works from is not yet true.
 *
 * MEASURED at bb42b6b3, by instrumenting M68Branch and compiling all 38 oracle cases: the
 * largest sizing-pass distance was -31,283 bytes, a `bra` at offset 31,282 in x_memgroup.hc,
 * leaving 1,485 bytes before -32,768. The failure that waits there is loud, not silent -- the
 * AOT driver compares the sized and emitted totals and stops with "emit size N != sized M
 * (pass 3) -- label/call mismatch", confirmed by forcing the sizing pass out of range at
 * +-16,384 -- but it names neither this arm's branch reach nor the distance, and 1,485 bytes
 * is less than one conversion increment. The long form removes the cliff rather than moving it.
 *
 * THE INVARIANT, STATED EXACTLY, because the loose version is false: no emitter here chooses
 * its size from a distance A SIZING PASS HAS NOT FIXED. Eight `(d16,An)` emitters do choose a
 * size from a displacement -- M68LeaDisp, M68StoreDToDisp, M68LoadDFromDisp, M68LoadSzFromDisp,
 * M68StoreSzToDisp, M68FpMemD, M68StoreAToDisp, M68LoadAFromDisp, five of which drop to the
 * shorter `(An)` form when it is zero -- but every displacement they are handed is a frame
 * slot, a struct member offset or a small constant, fixed by the frontend before codegen and
 * identical in every pass. The three emitters whose input CAN move between passes are the two
 * PC-relative ones and the self-relative M68Branch, and none of the three varies its size. */
static int M68BranchL(U8 *b, U8 **p, I64 *r, int cond, I64 target) {
  I64 d = target - (*r + 2);
  g_last_disp = d;
  M68W(b, p, r, 0x60FFu | ((U32)cond << 8));
  M68L(b, p, r, (U32)d);
  return d < -2147483647LL - 1 || d > 2147483647LL;
}
static void M68JsrInd(U8 *b, U8 **p, I64 *r, int an) {
  M68W(b, p, r, 0x4E80u | (U32)EA_AIND(an));
}
/* jmp (An) -- an indirect jump that does not push a return address. One bit from the JSR
 * above (0x4EC0 vs 0x4E80), and the difference is the whole point: IC_THROW's target frame
 * has just been discarded, so there is nothing to return to. */
static void M68JmpInd(U8 *b, U8 **p, I64 *r, int an) {
  M68W(b, p, r, 0x4EC0u | (U32)EA_AIND(an));
}
/* ILLEGAL -- the no-handler trap. The 68000 family RESERVES this word permanently for the
 * purpose, which is why it is used rather than some unallocated encoding that a later part
 * might define. rv64 spells it ebreak, arm64 brk, arm32 udf, x86 ud2. Unreachable from the
 * oracle by construction: the reference traps too, so there is no agreed answer to compare. */
static void M68Illegal(U8 *b, U8 **p, I64 *r) { M68W(b, p, r, 0x4AFCu); }
/* Two forms the Kernel/Arch/m68k bodies need and no lowering does (T2), each with a catalog row.
 * Bcc.s: an 8-bit displacement in the opword. 0 means "a .w word follows" and 0xFF ".l follows"
 * (020+), so neither is a short branch; both are refused, as is anything past +-127. */
static int M68BranchS(U8 *b, U8 **p, I64 *r, int cond, I64 target) {
  I64 d = target - (*r + 2);
  int bad = d < -128 || d > 127 || d == 0 || d == -1;
  M68W(b, p, r, 0x6000u | ((U32)cond << 8) | (U32)(d & 0xFF));
  return bad;
}
/* bclr #bit,Dn: the bit number is an extension word, taken mod 32 for a data register. */
static void M68BclrImmD(U8 *b, U8 **p, I64 *r, int bit, int dn) {
  M68W(b, p, r, 0x0880u | (U32)EA_D(dn));
  M68W(b, p, r, (U32)(bit & 31));
}

/* ── THE SYSTEM-OP GROUP ────────────────────────────────────────────────────────────────────
 *
 * The reference's mstatus.MIE work (host/compiler.c:1128) is the 68k STATUS REGISTER here,
 * and this arm disagrees with the other four about what "the interrupt flag" even is: rv64,
 * arm64, arm32 and x86 all have a single ENABLE or MASK bit, while the 68000 has a
 * three-bit PRIORITY LEVEL in SR bits 10..8. There is no bit to toggle. CLI raises the level
 * to 7 (mask everything below the non-maskable level) and STI lowers it to 0, so both are
 * read-modify-writes of a FIELD rather than a flag -- which is why they are `ori.w`/`andi.w`
 * against %sr and not a one-word instruction like `cpsid`/`cli`.
 *
 * `move.w %sr,Dn` IS PRIVILEGED on the 68010 and later (it was user-readable on the 68000).
 * Every exec harness here runs in supervisor mode, so both forms are legal; a user-mode port
 * would have to use `move.w %ccr,Dn` and would then be saving the CONDITION bits only, which
 * is a different instruction answering a different question.
 *
 * THE PARKED VALUE IS CHECKED, by comparing a window above SpProbe's return across three
 * snapshots, so a CLI/STI swap is caught even though this arm's "mask" is a three-bit LEVEL
 * rather than a bit -- the row names no bit index. The CCR sharing this word could have faked
 * that signal, and k-sys-sti-noop rules it out by measurement: 0x2FFFF, where row 0x10000
 * SURVIVING would have meant the compare, not STI, moved the slot. What is
 * NOT checked is a POPFD that never
 * writes SR: the CCR shares the word, and the isolating mask is per-arm (IPL is bits 10..8
 * here, bit 9 on x86). See be_arm64.c's note and docs/MULTIARCH.md 3al. */
static void M68MoveSrToD(U8 *b, U8 **p, I64 *r, int dn) {
  M68W(b, p, r, 0x40C0u | (U32)EA_D(dn));
}
static void M68MoveDToSr(U8 *b, U8 **p, I64 *r, int dn) {
  M68W(b, p, r, 0x46C0u | (U32)EA_D(dn));
}
/* MOVE from/to CCR (68010+): only the condition codes, so neither needs supervisor mode. The asm
 * stepper (Compiler/StkAsmStep.HC) saves the flags with `move.w %ccr,-(%sp)` because every MOVE of
 * a register to memory SETS them: the flags must reach memory before any register does. ea is a
 * no-extension effective address, mode << 3 | reg (M68AsmEaNoExt). */
static void M68MoveCcrToEa(U8 *b, U8 **p, I64 *r, int ea) {
  M68W(b, p, r, 0x42C0u | (U32)(ea & 63));
}
static void M68MoveEaToCcr(U8 *b, U8 **p, I64 *r, int ea) {
  M68W(b, p, r, 0x44C0u | (U32)(ea & 63));
}
static void M68OriSr(U8 *b, U8 **p, I64 *r, U32 imm16) {
  M68W(b, p, r, 0x007Cu); M68W(b, p, r, imm16 & 0xFFFFu);
}
static void M68AndiSr(U8 *b, U8 **p, I64 *r, U32 imm16) {
  M68W(b, p, r, 0x027Cu); M68W(b, p, r, imm16 & 0xFFFFu);
}
static void M68Nop(U8 *b, U8 **p, I64 *r) { M68W(b, p, r, 0x4E71u); }

/* ── THE `lock` STATEMENT: TAS ───────────────────────────────────────────────────────────────
 *
 * The shortest of the five lowerings and the one that least resembles the others. TAS is a
 * single indivisible read-modify-write on ONE BYTE: it sets the condition codes from the
 * byte's old value and then sets bit 7 of it. So the whole acquire is
 *
 *     loop:  tas (%a1)
 *            bne.w loop
 *
 * with no register for the value, no retry on a lost monitor and no barrier -- the 68000 has
 * a bus lock, not a weak memory model. It is also why the fixture asks whether the lock word
 * is NON-ZERO rather than whether it equals 1: a taken lock reads 0x80 in the byte TAS
 * touched, and since this is the only BIG-ENDIAN arm here that byte is the most significant
 * one of the eight-byte cell. An `== 1` row would fail on this arm alone, for a reason that
 * has nothing to do with the lock working.
 *
 * TAS's own trap: 0x4AFC, one encoding away in the same 0x4Axx space, is ILLEGAL -- which
 * this backend already emits as its no-handler trap. The catalog row exists for that. */
/* cas2.l Dc1:Dc2,Du1:Du2,(Rn1):(Rn2) with both bases ADDRESS registers: the 68040's two-location
 * compare-and-swap, which is how IC_XCHG_I64 is atomic on this arm. Each extension word is
 * D/A(15) Rn(14:12) Du(8:6) Dc(2:0); the D/A bit is 1 for an address register. */
static void M68Cas2L(U8 *b, U8 **p, I64 *r, int dc1, int dc2, int du1, int du2, int an1, int an2) {
  M68W(b, p, r, 0x0EFCu);
  M68W(b, p, r, 0x8000u | ((U32)KREG(an1) << 12) | ((U32)KREG(du1) << 6) | (U32)KREG(dc1));
  M68W(b, p, r, 0x8000u | ((U32)KREG(an2) << 12) | ((U32)KREG(du2) << 6) | (U32)KREG(dc2));
}
/* cas.b Dc,Du,(An): the BYTE compare-and-swap, for IC_LOCK_BT*. On a mismatch it loads the
 * byte it found into Dc, so a retry loop recomputes Du from Dc and tries again. */
static void M68CasB(U8 *b, U8 **p, I64 *r, int dc, int du, int an) {
  M68W(b, p, r, 0x0AC0u | (U32)EA_AIND(an));
  M68W(b, p, r, ((U32)KREG(du) << 6) | (U32)KREG(dc));
}
static void M68Tas(U8 *b, U8 **p, I64 *r, int an) {
  M68W(b, p, r, 0x4AC0u | (U32)EA_AIND(an));
}
static void M68ClrB(U8 *b, U8 **p, I64 *r, int an) {
  M68W(b, p, r, 0x4200u | (U32)EA_AIND(an));
}

/* Acquire: TAS until the byte read back as zero. Uses the ADDRESS scratch (a1), which is a
 * different register FILE from the data scratch -- this is the arm where that distinction is
 * in the instruction set rather than in a convention. */
static int M68LockEnter(U8 *b, U8 **p, I64 *r, I64 addr) {
  M68MoveImmToA(b, p, r, K_SCR2, (U32)addr);
  I64 loop = *r;
  M68Tas(b, p, r, K_SCR2);
  return M68Branch(b, p, r, KC_NE, loop);
}

/* Release: clear the same byte TAS set. */
static void M68LockLeave(U8 *b, U8 **p, I64 *r, I64 addr) {
  M68MoveImmToA(b, p, r, K_SCR2, (U32)addr);
  M68ClrB(b, p, r, K_SCR2);
}
/* stop #imm16 -- and it is NOT `wfi`. `stop` LOADS the status register from its immediate
 * and then halts, so it decides the interrupt level on the way in; wfi, cpsid-less `wfi` and
 * x86's `hlt` all leave the mask exactly as they found it. `CLI; HLT` therefore comes back
 * with interrupts ENABLED on this arm and MASKED on the other four. The immediate below
 * keeps wfi's INTENT (sleep until an interrupt arrives, so IPL 0) at the cost of that
 * divergence; #0x2700 would keep the mask and never wake. Unreachable from the oracle -- a
 * case that halts has no answer to print -- so no gate here can notice either choice, which
 * is the reason it is argued in the comment instead of being left to the encoding. */
static void M68Stop(U8 *b, U8 **p, I64 *r, U32 imm16) {
  M68W(b, p, r, 0x4E72u); M68W(b, p, r, imm16 & 0xFFFFu);
}
/* pflush (An): the 68040 form (0xF508|An). It flushes the ATC entries for that page whose
 * function code matches DFC (supervisor or user space), NOT every function code, so IC_INVLPG
 * sets DFC around it (movec below). The 68030 spells it differently; the harness and catalog are
 * 68040. QEMU ignores DFC here, so no row can see a wrong DFC; that is argued, not measured. */
static void M68PflushInd(U8 *b, U8 **p, I64 *r, int an) { M68W(b, p, r, 0xF508u | (U32)(an & 7)); }
/* movec ctrl,dn (0x4E7A) / movec dn,ctrl (0x4E7B); the extension word is Dn<<12 | the control
 * register's number. DFC (0x001) is the function code pflush reads; CACR (0x002) is the cache
 * control register, whose IMPLEMENTED bits name the CPU model (Kernel/Arch/m68k/ArchUtils.HC
 * CPUId); VBR (0x801) is the vector base. */
#define K_CR_DFC  0x001u
#define K_CR_CACR 0x002u
#define K_CR_VBR  0x801u
static void M68MovecToD(U8 *b, U8 **p, I64 *r, U32 cr, int dn) {
  M68W(b, p, r, 0x4E7Au); M68W(b, p, r, ((U32)(dn & 7) << 12) | cr);
}
static void M68MovecFromD(U8 *b, U8 **p, I64 *r, int dn, U32 cr) {
  M68W(b, p, r, 0x4E7Bu); M68W(b, p, r, ((U32)(dn & 7) << 12) | cr);
}
static void M68MovecDfcToD(U8 *b, U8 **p, I64 *r, int dn) { M68MovecToD(b, p, r, K_CR_DFC, dn); }
static void M68MovecDToDfc(U8 *b, U8 **p, I64 *r, int dn) { M68MovecFromD(b, p, r, dn, K_CR_DFC); }
/* The control register a movec operand names, or -1. */
static int M68AsmCtrlReg(const char *s);
/* cpusha <caches>: the 68040 push-and-invalidate of EVERY line (scope 11) of the named caches,
 * 0xF438 | caches<<6 (bit 5 = push, bits 4-3 = scope) with dc=1, ic=2, bc=3. Written code reaches the instruction stream only
 * through it: the data cache may still hold the new bytes (copyback) and the instruction cache
 * the old ones, so a code emitter ends with `cpusha %bc` (BSACodeDone, Call). QEMU models no
 * cache, so only GNU as checks this form, never behaviour. Supervisor only. */
#define K_CACHES_DC 1u
#define K_CACHES_IC 2u
#define K_CACHES_BC 3u
static void M68CpushA(U8 *b, U8 **p, I64 *r, U32 caches) {
  M68W(b, p, r, 0xF438u | ((caches & 3u) << 6));
}
/* The cache set a cpusha operand names (dc/ic/bc), or -1. */
static int M68AsmCaches(const char *s) {
  if (*s == '%') s++;
  if (AsmTextEq(s, "dc")) return (int)K_CACHES_DC;
  if (AsmTextEq(s, "ic")) return (int)K_CACHES_IC;
  if (AsmTextEq(s, "bc")) return (int)K_CACHES_BC;
  return -1;
}
/* lea (bd32,PC),An — the PC-relative address form, ALWAYS in the 68020 full-extension-word
 * shape with a 32-bit base displacement. The displacement's base is the EXTENSION word's
 * address, i.e. the instruction + 2, in both this form and the short one — measured against
 * m68k-elf-as, not assumed, and the catalog rows below hold it.
 *
 * It was the short `(d16,PC)` form until the day a blob outgrew ±32KB. That reach is not a
 * property of the code being compiled: it is the distance from an instruction to the unit's
 * DATA section, so it is crossed by the SIZE of the unit, and when it is crossed EVERY data
 * reference in that unit refuses at once. `x_memgroup.hc` crossed it when KUtilsPortable.HC
 * grew by eight bodies (MULTIARCH 3au) — nothing about the case or the lowering changed.
 *
 * IT ALWAYS EMITS THE LONG FORM, and the size does not depend on the distance, for the same
 * reason A32AdrAdd always emits: during the sizing passes `target` may still be a label
 * sentinel, so a form chosen by distance would be chosen from a number that is not yet true,
 * and an instruction that changed size between passes would move everything after it (§3q).
 * Eight bytes where four would sometimes do is the price of that invariant.
 *
 * The exec harness runs `-cpu m68040` and the catalog assembles against `.cpu 68040`, so the
 * full extension word is in the ISA both of them agree on. */
static int M68LeaPC(U8 *b, U8 **p, I64 *r, int an, I64 target) {
  I64 d = target - (*r + 2);
  g_last_disp = d;
  M68W(b, p, r, 0x41C0u | ((U32)KREG(an) << 9) | (U32)EA_PCIDX);
  /* full format: base register = PC (BS=0), index SUPPRESSED (IS=1), BD SIZE = long (0b11),
   * no memory indirection (I/IS=000). */
  M68W(b, p, r, 0x0170u);
  M68L(b, p, r, (U32)d);
  return d < -2147483647LL - 1 || d > 2147483647LL;
}

/* move.l An,(d16,An2) and back — the frame pointer's save and restore. An address register is
 * a different OPERAND KIND, not a different number (M15), so it needs its own helpers rather
 * than a register argument to the data ones. */
static int M68StoreAToDisp(U8 *b, U8 **p, I64 *r, int an, int base, I64 d) {
  if (d < -32768 || d > 32767) return 1;
  if (d == 0) { M68MoveL(b, p, r, 2, KREG(base), EA_A(an)); return 0; }
  M68MoveL(b, p, r, 5, KREG(base), EA_A(an));
  M68W(b, p, r, (U32)(d & 0xFFFF));
  return 0;
}
static int M68LoadAFromDisp(U8 *b, U8 **p, I64 *r, int an, int base, I64 d) {
  if (d < -32768 || d > 32767) return 1;
  /* movea.l (d16,base),An — destination mode 001 for an address register */
  if (d == 0) { M68W(b, p, r, 0x2040u | ((U32)KREG(an) << 9) | (U32)EA_AIND(base)); return 0; }
  M68W(b, p, r, 0x2040u | ((U32)KREG(an) << 9) | (U32)EA_ADISP(base));
  M68W(b, p, r, (U32)(d & 0xFFFF));
  return 0;
}
/* move.l Dn,Dm */
static void M68MoveDD(U8 *b, U8 **p, I64 *r, int dst, int src) {
  M68MoveL(b, p, r, 0, dst, EA_D(src));
}
/* move.l An,Dn — an address becomes a value. The one direction that matters for this port:
 * a PC-relative `lea` lands in an address register and the eval stack wants it in the pair's
 * low half. */
static void M68MoveAToD(U8 *b, U8 **p, I64 *r, int dn, int an) {
  M68MoveL(b, p, r, 0, dn, EA_A(an));
}
/* movea.l Dn,An — the other direction, and the reason M15 matters in practice: a pointer that
 * arrives on the eval stack is in a DATA register, and no m68k instruction can use a data
 * register as a memory base. It has to be moved to an address register first, and that move
 * is a different opcode from the data-to-data one. On every other arm in this tree the same
 * value would simply have been used where it sat. */
static void M68MoveDToA(U8 *b, U8 **p, I64 *r, int an, int dn) {
  M68W(b, p, r, 0x2040u | ((U32)KREG(an) << 9) | (U32)EA_D(dn));
}

/* Forward declarations so the catalog can hold rows for the composite sequences: the pair
 * push/pop, whose rows record that the HIGH half is at +0 on this big-endian arm -- the one
 * thing rv32's {lo@+0, hi@+4} convention gets backwards here. */
static void KPushPair(U8 *b, U8 **p, I64 *r, I64 *psd, int hi, int lo);
static void KPopPair(U8 *b, U8 **p, I64 *r, I64 *psd, int hi, int lo);
static void KMovImm64(U8 *b, U8 **p, I64 *r, int hi, int lo, I64 v);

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

/* One text through the EA-family encoder (M68AsmGen, below: what the asm{} assembler runs), so
 * its rows are its own bytes. No statement context, so no `.`-relative target: those rows are in
 * tests/isa/m68k.tsv and the whole space in tests/scripts/check_m68k_ea.py. */
static int M68AsmGenText(U8 *b, U8 **p, I64 *r, const char *text);

static int M68Catalog(void) {
  int rc = 0;
  /* M68AsmGen(): the forms people type that no lowering emits, each family and each of its
   * branches (register, memory, immediate and quick forms; every size) */
  static const char *const gen[] = {
    "add.w (%a0)+,%d1",
    "add.b %d1,(%a0)",
    "add.l #8,%d0",
    "add.w #9,%d0",
    "add.l #1000,%a0",
    "adda.w %d0,%a1",
    "suba.l %a0,%a1",
    "addi.b #5,(%a0)",
    "addi.l #100000,%d0",
    "subi.w #300,%d2",
    "addq.w #4,%a0",
    "addq.b #1,(%a0)+",
    "subq.w #1,8(%a0)",
    "sub.w 4(%a0),%d3",
    "sub.b #-1,%d0",
    "addx.b %d0,%d1",
    "addx.w -(%a0),-(%a1)",
    "subx.b -(%a1),-(%a0)",
    "subx.w %d2,%d3",
    "move.l #5,%d0",
    "move.l #200,(%a0)",
    "move.w (%a0)+,(%a1)+",
    "move.b #255,4(%a0)",
    "move.b (%a0,%d0.l),%d1",
    "move.l 8(%a0,%d1.w*4),%d2",
    "move.w %d2,(-4,%a0,%a1.l*2)",
    "move.l 0x1000.w,%d0",
    "move.l %d0,0x12345678.l",
    "move.w 8(%pc),%d1",
    "move.b 4(%pc,%d0.w),%d2",
    "move.w #0x2700,%sr",
    "movea.w (%a0),%a1",
    "and.b #15,%d0",
    "and.w (%a0),%d1",
    "and.l %d1,-(%a0)",
    "andi.w #255,(%a0)",
    "andi.b #0,%ccr",
    "or.b %d0,(%a0)+",
    "or.w #0x8000,%d2",
    "ori.l #1,%d0",
    "ori.b #16,%ccr",
    "eor.w %d0,(%a0)",
    "eor.b #255,%d1",
    "eori.l #-1,%d0",
    "eori.w #0x2000,%sr",
    "eori.b #1,%ccr",
    "cmp.l %d0,%d1",
    "cmp.w #5,%d0",
    "cmp.b (%a0),%d2",
    "cmp.l #100,%a0",
    "cmp.b (%a0)+,(%a1)+",
    "cmpa.l %d0,%a0",
    "cmpa.w (%a1),%a0",
    "cmpi.b #65,(%a0)",
    "cmpi.w #10,%d1",
    "cmpi.l #1000,8(%a0)",
    "cmpm.b (%a0)+,(%a1)+",
    "cmpm.w (%a1)+,(%a2)+",
    "cmpm.l (%a2)+,(%a3)+",
    "neg.b %d0",
    "neg.w (%a0)",
    "negx.b %d1",
    "negx.w -(%a0)",
    "not.b (%a0)",
    "not.w %d0",
    "clr.l %d0",
    "clr.w (%a0)+",
    "clr.l -(%sp)",
    "tst.b (%a0)+",
    "tst.w %d0",
    "tst.l %a0",
    "mulu.w %d0,%d1",
    "mulu.w #10,%d0",
    "mulu.l #10,%d0",
    "muls.w (%a0),%d1",
    "muls.l %d0,%d1",
    "muls.l %d0,%d2:%d1",
    "divu.w %d1,%d0",
    "divu.w #10,%d0",
    "divu.l %d1,%d0",
    "divu.l %d1,%d2:%d0",
    "divs.w %d1,%d0",
    "divs.l (%a0),%d0",
    "divul.l %d1,%d2:%d0",
    "divsl.l %d1,%d2:%d0",
    "asl.w #1,%d0",
    "asl.w (%a0)",
    "asl.b %d1,%d0",
    "asl.l #8,%d3",
    "asr.w #2,%d0",
    "asr.b #1,%d0",
    "lsl.b #1,%d0",
    "lsl.w %d1,%d0",
    "lsr.b #4,%d0",
    "lsr.w -(%a0)",
    "rol.b #1,%d0",
    "rol.w #8,%d0",
    "rol.l %d1,%d0",
    "ror.b #1,%d0",
    "ror.w (%a0)+",
    "roxl.b #1,%d0",
    "roxl.w (%a0)",
    "roxr.b %d1,%d0",
    "roxr.w #1,%d0",
    "roxr.l #1,%d0",
    "btst #3,%d0",
    "btst %d1,%d0",
    "btst #7,(%a0)",
    "btst %d1,4(%a0)",
    "bset #0,%d0",
    "bset %d0,(%a0)",
    "bclr #7,(%a0)",
    "bchg #1,%d0",
    "bchg %d2,-(%a0)",
    "lea (%a0),%a1",
    "lea 4(%a0,%d0.l),%a1",
    "lea 0x1000.w,%a0",
    "lea (%pc,%d0.w),%a2",
    "pea 8(%a0)",
    "pea (%a0)",
    "pea 0x1000.w",
    "jsr 4(%a0)",
    "jsr 0x1000.w",
    "jmp (%a0,%d0.w)",
    "jmp 0x12345678.l",
    "tas %d0",
    "st (%a0)",
    "sf %d0",
    "shi %d0",
    "sls -(%a0)",
    "svc %d0",
    "svs %d0",
    "spl 4(%a0)",
    "smi %d0",
    "sgt %d0",
    "sle (%a0)+",
    "swap %d0",
    "exg %d0,%d1",
    "exg %a0,%a1",
    "exg %d0,%a1",
    "exg %a1,%d2",
    "link.w %a6,#-8",
    "link.l %a6,#-100000",
    "unlk %a6",
    "trap #3",
    "trapv",
    "movem.l %d2-%d4/%a2,-(%sp)",
    "movem.l (%sp)+,%d2-%d4/%a2",
    "movem.w (%a0),%d0-%d1",
    "movem.w %d0/%a1,8(%a0)",
  };
  for (unsigned i = 0; i < sizeof gen / sizeof gen[0]; i++) {
    CatBegin(); rc |= CatEnd(gen[i], M68AsmGenText(CB, gen[i]));
  }
  /* frame: the stack adjustment and the frame pointer, both via lea */
  CatBegin(); rc |= CatEnd("lea -48(%sp),%sp", M68LeaDisp(CB, K_A7, K_A7, -48));
  CatBegin(); rc |= CatEnd("lea 48(%sp),%a6",  M68LeaDisp(CB, K_A6, K_A7, 48));
  /* the frame saves and reloads, at a negative and a zero displacement */
  CatBegin(); rc |= CatEnd("move.l %d0,(%sp)",    M68StoreDToDisp(CB, K_D0, K_A7, 0));
  CatBegin(); rc |= CatEnd("move.l %d1,-8(%a6)",  M68StoreDToDisp(CB, K_D1, K_A6, -8));
  CatBegin(); rc |= CatEnd("move.l (%sp),%d0",    M68LoadDFromDisp(CB, K_D0, K_A7, 0));
  CatBegin(); rc |= CatEnd("move.l -8(%a6),%d1",  M68LoadDFromDisp(CB, K_D1, K_A6, -8));
  /* A DATA operand against an ADDRESS operand: the same number, two different opcodes (M15) */
  CatBegin(); M68MoveImmToD(CB, K_D0, 0x11223344u); rc |= CatEnd("move.l #0x11223344,%d0", 0);
  CatBegin(); M68MoveImmToA(CB, K_A0, 0x11223344u); rc |= CatEnd("movea.l #0x11223344,%a0", 0);
  /* immediates: the one-word small form and the three-word general form */
  CatBegin(); M68MoveImmToD(CB, K_D0, (U32)-2);     rc |= CatEnd("moveq #-2,%d0", 0);
  CatBegin(); M68MoveAddrToD(CB, K_D0, 0x80000u);   rc |= CatEnd("move.l #0x80000,%d0", 0);
  /* 64-bit arithmetic: the low half sets the carry, the high half consumes it */
  CatBegin(); M68AddSubDD(CB, K_D0, K_D2, 0);       rc |= CatEnd("add.l %d2,%d0", 0);
  CatBegin(); M68AddSubXDD(CB, K_D1, K_D3, 0);      rc |= CatEnd("addx.l %d3,%d1", 0);
  CatBegin(); M68AddSubDD(CB, K_D0, K_D2, 1);       rc |= CatEnd("sub.l %d2,%d0", 0);
  CatBegin(); M68AddSubXDD(CB, K_D1, K_D3, 1);      rc |= CatEnd("subx.l %d3,%d1", 0);
  /* control flow: both branch directions, the indirect call, and a PC-relative address */
  /* the logical group: and/or with the register as DESTINATION, eor with it as SOURCE */
  CatBegin(); M68LogicDD(CB, K_LOG_AND, K_ACCLO, K_SCR0LO); rc |= CatEnd("and.l %d3,%d1", 0);
  CatBegin(); M68LogicDD(CB, K_LOG_OR,  K_ACCLO, K_SCR0LO); rc |= CatEnd("or.l %d3,%d1", 0);
  CatBegin(); M68LogicDD(CB, K_LOG_EOR, K_ACCLO, K_SCR0LO); rc |= CatEnd("eor.l %d3,%d1", 0);
  /* subx.l -- the HIGH half of a compare as well as of a subtraction */
  CatBegin(); M68AddSubXDD(CB, K_ACCHI, K_SCR0HI, 1); rc |= CatEnd("subx.l %d2,%d0", 0);
  /* one Scc row per CONDITION FAMILY: the condition is what the comparison lowering computes,
   * so a wrong one is a wrong ANSWER rather than a wrong encoding */
  CatBegin(); M68Scc(CB, KC_LT, K_ACCLO); rc |= CatEnd("slt %d1", 0);
  CatBegin(); M68Scc(CB, KC_GE, K_ACCLO); rc |= CatEnd("sge %d1", 0);
  CatBegin(); M68Scc(CB, KC_CS, K_ACCLO); rc |= CatEnd("scs %d1", 0);
  CatBegin(); M68Scc(CB, KC_CC, K_ACCLO); rc |= CatEnd("scc %d1", 0);
  CatBegin(); M68Scc(CB, KC_EQ, K_ACCLO); rc |= CatEnd("seq %d1", 0);
  CatBegin(); M68Scc(CB, KC_NE, K_ACCLO); rc |= CatEnd("sne %d1", 0);
  CatBegin(); M68AndiL(CB, K_ACCLO, 1);   rc |= CatEnd("andi.l #1,%d1", 0);
  /* the two multiply forms, which differ in one extension-word bit */
  CatBegin(); M68MulL(CB, K_SCR0LO, K_ACCLO, K_SCR1, 0, 1); rc |= CatEnd("mulu.l %d3,%d4:%d1", 0);
  CatBegin(); M68MulL(CB, K_ACCLO, K_SCR0HI, 0, 0, 0);      rc |= CatEnd("mulu.l %d1,%d2", 0);
  /* a CONDITIONAL branch, both directions */
  CatBegin(); rc |= CatEnd("blt.w . + 16", M68Branch(CB, KC_LT, 16));
  CatBegin(); rc |= CatEnd("bne.w . - 8",  M68Branch(CB, KC_NE, -8));
  CatBegin(); rc |= CatEnd("bra.w . + 16", M68Branch(CB, KC_T, 16));
  CatBegin(); rc |= CatEnd("bsr.w . - 8",  M68Branch(CB, KC_F, -8));
  /* and the LONG form, which every branch to a label uses: the 0xFF displacement field plus a
   * 32-bit displacement, in all four shapes the lowering emits (bra/bsr/beq/bne). */
  CatBegin(); rc |= CatEnd("bra.l . + 16",    M68BranchL(CB, KC_T,  16));
  CatBegin(); rc |= CatEnd("bsr.l . - 8",     M68BranchL(CB, KC_F,  -8));
  CatBegin(); rc |= CatEnd("beq.l . + 40000", M68BranchL(CB, KC_EQ, 40000));
  CatBegin(); rc |= CatEnd("bne.l . - 40000", M68BranchL(CB, KC_NE, -40000));
  CatBegin(); M68JsrInd(CB, K_A0);         rc |= CatEnd("jsr (%a0)", 0);
  /* The unwind's two: JMP is one bit from the JSR above, and ILLEGAL is the word the family
   * reserves permanently for a trap. */
  CatBegin(); M68JmpInd(CB, K_A0);         rc |= CatEnd("jmp (%a0)", 0);
  CatBegin(); M68JmpInd(CB, K_SCR4);       rc |= CatEnd("jmp (%a2)", 0);
  CatBegin(); M68Illegal(CB);              rc |= CatEnd("illegal", 0);
  /* the system-op group. The SR moves differ by ONE NIBBLE (0x40C0 vs 0x46C0) and the
   * ori/andi forms by one bit of their first word, so each gets its own row. */
  CatBegin(); M68MoveSrToD(CB, K_SCR0LO); rc |= CatEnd("move.w %sr,%d3", 0);
  CatBegin(); M68MoveDToSr(CB, K_SCR0LO); rc |= CatEnd("move.w %d3,%sr", 0);
  CatBegin(); M68MoveCcrToEa(CB, EA_D(K_SCR0LO)); rc |= CatEnd("move.w %ccr,%d3", 0);
  CatBegin(); M68MoveEaToCcr(CB, EA_D(K_SCR0LO)); rc |= CatEnd("move.w %d3,%ccr", 0);
  CatBegin(); M68OriSr(CB, 0x0700);       rc |= CatEnd("ori.w #0x0700,%sr", 0);
  CatBegin(); M68AndiSr(CB, 0xF8FF);      rc |= CatEnd("andi.w #0xf8ff,%sr", 0);
  CatBegin(); M68Nop(CB);                 rc |= CatEnd("nop", 0);
  CatBegin(); M68CpushA(CB, K_CACHES_BC);  rc |= CatEnd("cpusha %bc", 0);
  CatBegin(); M68CpushA(CB, K_CACHES_DC);  rc |= CatEnd("cpusha %dc", 0);
  CatBegin(); M68CpushA(CB, K_CACHES_IC);  rc |= CatEnd("cpusha %ic", 0);
  CatBegin(); M68Stop(CB, 0x2000);        rc |= CatEnd("stop #0x2000", 0);
  CatBegin(); M68PflushInd(CB, K_A1);     rc |= CatEnd("pflush (%a1)", 0);
  CatBegin(); M68MovecDfcToD(CB, K_SCR0HI); rc |= CatEnd("movec %dfc,%d2", 0);
  CatBegin(); M68MovecDToDfc(CB, K_SCR0LO); rc |= CatEnd("movec %d3,%dfc", 0);
  CatBegin(); M68MovecToD(CB, K_CR_CACR, K_D0);   rc |= CatEnd("movec %cacr,%d0", 0);
  CatBegin(); M68MovecFromD(CB, K_D1, K_CR_CACR); rc |= CatEnd("movec %d1,%cacr", 0);
  CatBegin(); M68MovecToD(CB, K_CR_VBR, K_D1);    rc |= CatEnd("movec %vbr,%d1", 0);
  CatBegin(); M68MovecFromD(CB, K_D0, K_CR_VBR);  rc |= CatEnd("movec %d0,%vbr", 0);
  /* The PC-relative address form, in the 68020 FULL extension word it now always emits.
   * `as` picks the short (d16,PC) form for a near target unless the displacement is
   * written `.l`, so the near row says so explicitly -- without it this row would check
   * a form the backend no longer produces. The far rows are the ones a 16-bit
   * displacement could not have reached at all, in both directions, because the sign
   * extension of a negative base displacement is its own way to be wrong. */
  CatBegin(); rc |= CatEnd("lea (. + 16.l,%pc),%a0",    M68LeaPC(CB, K_A0, 16));
  CatBegin(); rc |= CatEnd("lea (. + 40000.l,%pc),%a1", M68LeaPC(CB, K_A1, 40000));
  CatBegin(); rc |= CatEnd("lea (. - 40000.l,%pc),%a2", M68LeaPC(CB, K_A2, -40000));
  CatBegin(); M68Rts(CB);                  rc |= CatEnd("rts", 0);
  /* floating point: the four extension-word FORMS, which differ only in their top bits, plus
   * the two that carry an immediate. A wrong form bit assembles as a different instruction. */
  CatBegin(); M68FpFromEa(CB, K_FMT_L, K_FOP_MOVE, 0, EA_D(K_D0));  rc |= CatEnd("fmove.l %d0,%fp0", 0);
  CatBegin(); M68FpToEa(CB, K_FMT_L, 0, EA_D(K_D0));                rc |= CatEnd("fmove.l %fp0,%d0", 0);
  CatBegin(); rc |= CatEnd("fmove.d (8,%a7),%fp0", M68FpMemD(CB, 0, K_SP, 8, 0));
  CatBegin(); rc |= CatEnd("fmove.d %fp0,(8,%a7)", M68FpMemD(CB, 0, K_SP, 8, 1));
  CatBegin(); M68FpRR(CB, K_FOP_ADD, 1, 0);                         rc |= CatEnd("fadd.x %fp1,%fp0", 0);
  CatBegin(); M68FpRR(CB, K_FOP_MUL, 1, 0);                         rc |= CatEnd("fmul.x %fp1,%fp0", 0);
  CatBegin(); M68FpRR(CB, K_FOP_DIV, 1, 0);                         rc |= CatEnd("fdiv.x %fp1,%fp0", 0);
  CatBegin(); M68FpRR(CB, K_FOP_FMOD, 1, 0);                        rc |= CatEnd("fmod.x %fp1,%fp0", 0);
  CatBegin(); M68FpRR(CB, K_FOP_INTRZ, 2, 2);                       rc |= CatEnd("fintrz.x %fp2,%fp2", 0);
  CatBegin(); M68FpRR(CB, K_FOP_CMP, 1, 0);                         rc |= CatEnd("fcmp.x %fp1,%fp0", 0);
  CatBegin(); rc |= CatEnd("fsolt %d0", M68FScc(CB, K_D0, K_FPCC_OLT));
  CatBegin(); rc |= CatEnd("fsne %d1",  M68FScc(CB, K_D1, K_FPCC_NE));
  CatBegin(); M68FpRR(CB, K_FOP_SUB, 1, 0);                         rc |= CatEnd("fsub.x %fp1,%fp0", 0);
  CatBegin(); M68FpRR(CB, K_FOP_ABS, 0, 0);                         rc |= CatEnd("fabs.x %fp0,%fp0", 0);
  CatBegin(); M68FpScale(CB, 0, 32);                                rc |= CatEnd("fscale.l #32,%fp0", 0);
  CatBegin(); M68FpScale(CB, 1, -32);                               rc |= CatEnd("fscale.l #-32,%fp1", 0);
  CatBegin(); M68FpSetRound(CB, K_FPCR_RZ);                         rc |= CatEnd("fmove.l #144,%fpcr", 0);
  /* the OTHER direction of the control-register move, which is where the dr bit lives */
  CatBegin(); M68FpCtl(CB, 1, EA_D(K_D0));                          rc |= CatEnd("fmove.l %fpcr,%d0", 0);
  /* the shifts: a register amount in both directions, both types, and the immediate form */
  CatBegin(); M68ShiftL(CB, K_SH_LS, 1, 0, K_SCR0LO, K_ACCHI); rc |= CatEnd("lsl.l %d3,%d0", 0);
  CatBegin(); M68ShiftL(CB, K_SH_LS, 0, 0, K_SCR0HI, K_ACCLO); rc |= CatEnd("lsr.l %d2,%d1", 0);
  CatBegin(); M68ShiftL(CB, K_SH_AS, 0, 0, K_SCR0HI, K_ACCHI); rc |= CatEnd("asr.l %d2,%d0", 0);
  CatBegin(); M68ShiftL(CB, K_SH_LS, 0, 1, 5, K_SCR0HI);       rc |= CatEnd("lsr.l #5,%d2", 0);
  /* the divide loop's own words: the rotate THROUGH X that makes the 128-bit shift four
   * instructions, the quick add and subtract, and the sign test. */
  CatBegin(); M68ShiftL(CB, K_SH_ROX, 1, 1, 1, K_ACCHI);      rc |= CatEnd("roxl.l #1,%d0", 0);
  CatBegin(); M68ShiftL(CB, K_SH_LS,  1, 1, 1, K_ACCLO);      rc |= CatEnd("lsl.l #1,%d1", 0);
  CatBegin(); M68AddSubQL(CB, K_ACCLO, 1, 0);                 rc |= CatEnd("addq.l #1,%d1", 0);
  CatBegin(); M68AddSubQL(CB, K_D7, 1, 1);                    rc |= CatEnd("subq.l #1,%d7", 0);
  CatBegin(); M68TstL(CB, K_ACCHI);                           rc |= CatEnd("tst.l %d0", 0);
  CatBegin(); M68Branch(CB, KC_PL, 8);                        rc |= CatEnd("bpl.w . + 8", 0);
  /* the `lock` statement's TAS. 0x4AC0 is one encoding from 0x4AFC, which is ILLEGAL and is
   * this backend's no-handler trap -- neighbours in the same 0x4Axx space, which is exactly
   * the pair a catalog exists to separate. CLR.B is checked too, because CLR.W or CLR.L would
   * clear bytes TAS never touched and would pass every row the corpus can write. */
  CatBegin(); M68Tas(CB, K_SCR2);                             rc |= CatEnd("tas (%a1)", 0);
  CatBegin(); M68ClrB(CB, K_SCR2);                            rc |= CatEnd("clr.b (%a1)", 0);
  /* IC_XCHG_I64's compare-and-swap: two extension words whose Dc/Du/Rn fields are three
   * registers each, any of which swapped still assembles and runs -- compare against the new
   * value, or update the wrong long -- so `as` checks every field. */
  CatBegin(); rc |= CatEnd("beq.s . + 8",   M68BranchS(CB, KC_EQ, 8));
  CatBegin(); rc |= CatEnd("bne.s . - 126", M68BranchS(CB, KC_NE, -126));
  CatBegin(); rc |= CatEnd("bra.s . + 129", M68BranchS(CB, KC_T, 129));
  CatBegin(); M68BclrImmD(CB, 31, K_D0);            rc |= CatEnd("bclr #31,%d0", 0);
  CatBegin(); M68FpRR(CB, K_FOP_SQRT, 1, 0);        rc |= CatEnd("fsqrt.x %fp1,%fp0", 0);
  CatBegin(); M68Cas2L(CB, K_D0, K_D1, K_D2, K_D3, K_A1, K_A2); rc |= CatEnd("cas2.l %d0:%d1,%d2:%d3,(%a1):(%a2)", 0);
  CatBegin(); M68CasB(CB, K_D0, K_D1, K_A1);        rc |= CatEnd("cas.b %d0,%d1,(%a1)", 0);
  CatBegin(); M68ShiftL(CB, K_SH_RO, 0, 1, 3, K_ACCLO); rc |= CatEnd("ror.l #3,%d1", 0);
  CatBegin(); M68ShiftL(CB, K_SH_LS, 0, 1, 3, K_ACCHI); rc |= CatEnd("lsr.l #3,%d0", 0);
  CatBegin(); M68MoveSz(CB, K_SZ_B, 0, K_ACCHI, EA_AIND(K_A1)); rc |= CatEnd("move.b (%a1),%d0", 0);
  CatBegin(); M68Illegal(CB);                                 rc |= CatEnd("illegal", 0);
  /* the two amount constants the pair shift computes with */
  CatBegin(); M68SubiL(CB, K_SCR0HI, 32);  rc |= CatEnd("subi.l #32,%d2", 0);
  CatBegin(); M68AndiL(CB, K_SCR0LO, 63);  rc |= CatEnd("andi.l #63,%d3", 0);
  /* the narrow widths, both directions, with and without a displacement */
  CatBegin(); rc |= CatEnd("move.b (%a0),%d1",   M68LoadSzFromDisp(CB, K_SZ_B, K_D1, K_A0, 0));
  CatBegin(); rc |= CatEnd("move.w -8(%a6),%d1", M68LoadSzFromDisp(CB, K_SZ_W, K_D1, K_A6, -8));
  CatBegin(); rc |= CatEnd("move.b %d1,(%a0)",   M68StoreSzToDisp(CB, K_SZ_B, K_D1, K_A0, 0));
  CatBegin(); rc |= CatEnd("move.w %d1,-8(%a6)", M68StoreSzToDisp(CB, K_SZ_W, K_D1, K_A6, -8));
  CatBegin(); M68MoveSz(CB, K_SZ_W, 0, K_D1, EA_AIND(K_A0)); rc |= CatEnd("move.w (%a0),%d1", 0);
  /* the three sign-extenders, all of them, so the unused one cannot rot unnoticed */
  CatBegin(); M68ExtbL(CB, K_D1); rc |= CatEnd("extb.l %d1", 0);
  CatBegin(); M68ExtL(CB, K_D1);  rc |= CatEnd("ext.l %d1", 0);
  CatBegin(); M68ExtW(CB, K_D1);  rc |= CatEnd("ext.w %d1", 0);
  /* the frame pointer's save and restore: an ADDRESS register to and from memory */
  CatBegin(); rc |= CatEnd("move.l %a6,8(%sp)",   M68StoreAToDisp(CB, K_A6, K_A7, 8));
  CatBegin(); rc |= CatEnd("movea.l 8(%sp),%a6",  M68LoadAFromDisp(CB, K_A6, K_A7, 8));
  CatBegin(); rc |= CatEnd("movea.l (%sp),%a6",   M68LoadAFromDisp(CB, K_A6, K_A7, 0));
  CatBegin(); M68MoveDD(CB, K_D2, K_D0);          rc |= CatEnd("move.l %d0,%d2", 0);
  /* the generic EA form every typed move above is built from: mode 0 (Dn), src EA = %d0 */
  CatBegin(); M68MoveL(CB, 0, K_D2, 0 | KREG(K_D0)); rc |= CatEnd("move.l %d0,%d2", 0);
  CatBegin(); M68MoveAToD(CB, K_D1, K_A0);        rc |= CatEnd("move.l %a0,%d1", 0);
  CatBegin(); M68MoveDToA(CB, K_A0, K_D1);        rc |= CatEnd("movea.l %d1,%a0", 0);
  CatBegin(); M68NegL(CB, K_D1);                  rc |= CatEnd("neg.l %d1", 0);
  CatBegin(); M68NegXL(CB, K_D0);                 rc |= CatEnd("negx.l %d0", 0);
  CatBegin(); M68NotL(CB, K_D1);                  rc |= CatEnd("not.l %d1", 0);
  /* the composites. Read the two store offsets: d0 (the HIGH half) goes to +0. */
  { I64 sd = 0;
    CatBegin(); KPushPair(CB, &sd, K_ACCHI, K_ACCLO);
    rc |= CatEnd("lea -8(%sp),%sp; move.l %d0,(%sp); move.l %d1,4(%sp)", 0);
    CatBegin(); KPopPair(CB, &sd, K_ACCHI, K_ACCLO);
    rc |= CatEnd("move.l (%sp),%d0; move.l 4(%sp),%d1; lea 8(%sp),%sp", 0);
    CatBegin(); KMovImm64(CB, K_ACCHI, K_ACCLO, 0x1122334455667788LL);
    rc |= CatEnd("move.l #0x11223344,%d0; move.l #0x55667788,%d1", 0); }
  return rc;
}

static void KBeginCompile(Compiler *cc) { (void)cc; }
static void KBeginPass(Compiler *cc)    { (void)cc; }

static int KRefuse(const char *why, U8 code) {
  fprintf(stderr, "holyc: --target m68k: %s -- %s (%#04x)\n", why, IcName(code), (unsigned)code);
  return 1;
}

/* The same refusal, plus the distance that did not fit -- see g_last_disp above. */
static int KRefuseDisp(const char *why, U8 code) {
  char msg[192];
  snprintf(msg, sizeof msg, "%s (displacement %lld bytes)", why, (long long)g_last_disp);
  return KRefuse(msg, code);
}

static int KEmitExprPrologue(Compiler *cc, U8 *buf, U8 **pptr, I64 *prip) {
  (void)cc; (void)buf; (void)pptr; (void)prip;
  fprintf(stderr, "holyc: --target m68k: no frameless-expression prologue yet\n");
  return 1;
}

static int KEmitHelpers(Compiler *cc, U8 *buf, U8 **pptr, I64 *prip) {
  (void)cc; (void)buf; (void)pptr; (void)prip;
  return 0;
}

/* ── THE PAIR, BIG-ENDIAN ──────────────────────────────────────────────────────────────────
 *
 * An `I64` is (d0 HIGH, d1 LOW) -- the SysV m68k return pair, and the opposite order from
 * arm32's (r0 low, r1 high). In memory the high half is at +0 because the machine is
 * big-endian, so an 8-byte slot is {hi@+0, lo@+4}: rv32's {lo@+0, hi@+4} convention is a
 * little-endian fact and does NOT transfer here (docs/MULTIARCH.md §3p).
 *
 * THERE IS NO LINK REGISTER. `jsr`/`bsr` push the return address, so this arm's frame follows
 * x86-64's shape rather than AArch64's: the prologue saves only the caller's frame pointer,
 * and `rts` pops the address the caller pushed.
 */
static I64 g_slot = 8;

static void KPushPair(U8 *b, U8 **p, I64 *r, I64 *psd, int hi, int lo) {
  M68LeaDisp(b, p, r, K_A7, K_A7, -g_slot);
  M68StoreDToDisp(b, p, r, hi, K_A7, 0);          /* big-endian: the HIGH half is at +0 */
  M68StoreDToDisp(b, p, r, lo, K_A7, 4);
  (*psd)++;
}
static void KPopPair(U8 *b, U8 **p, I64 *r, I64 *psd, int hi, int lo) {
  M68LoadDFromDisp(b, p, r, hi, K_A7, 0);
  M68LoadDFromDisp(b, p, r, lo, K_A7, 4);
  M68LeaDisp(b, p, r, K_A7, K_A7, g_slot);
  (*psd)--;
}
static void KMovImm64(U8 *b, U8 **p, I64 *r, int hi, int lo, I64 v) {
  M68MoveImmToD(b, p, r, hi, (U32)(((U64)v >> 32) & 0xFFFFFFFFu));
  M68MoveImmToD(b, p, r, lo, (U32)((U64)v & 0xFFFFFFFFu));
}

/* ── A TYPED ACCESS, WIDENED INTO A PAIR ──────────────────────────────────────────────────
 *
 * The same job as arm32's pair of helpers and three facts make it a different sequence:
 *
 *   - A BYTE OR WORD MOVE INTO A DATA REGISTER LEAVES THE REST OF THAT REGISTER UNTOUCHED.
 *     There is no zero-extending load on this arm at all, so an UNSIGNED narrow load has to
 *     clear the register first (`moveq #0` is one word) and a SIGNED one has to follow the
 *     move with `extb.l` or `ext.l`. arm32 has `ldrb` and `ldrsb` and needs neither.
 *   - THE HIGH HALF IS A SHIFT BY 31, which the immediate shift form cannot express (it holds
 *     1 to 8), so the amount goes through a register — `K_SCR1`, which is free during a load.
 *   - THE HIGH HALF IS AT THE LOWER ADDRESS. This arm is big-endian, so an 8-byte access puts
 *     `hi` at +0 and `lo` at +4 — the opposite of arm32, and the one ordering fact that cannot
 *     be copied between the two pair arms (§3p).
 *
 * A narrow store writes the low half only, which is what truncation means. */
static int KTypedLoad(U8 *b, U8 **p, I64 *r, int lo, int hi, int an, I64 d, U8 pty) {
  U32 wsz; int sgn;
  switch (pty) {
    /* RT_F64 is EIGHT BYTES and nothing else: F64 travels as its raw pattern in integer
     * registers here, so an F64 slot is an I64 slot. x86-64 reaches the same answer through
     * its `default:` -- a silent 64-bit fallback -- which is why THIS kind of explicit
     * refusal is what found the missing row, rather than a wrong answer finding it later. */
    case 0: case RT_I64: case RT_U64: case RT_F64:
      return M68LoadSzFromDisp(b, p, r, K_SZ_L, hi, an, d) ||
             M68LoadSzFromDisp(b, p, r, K_SZ_L, lo, an, d + 4);
    case RT_I8:  wsz = K_SZ_B; sgn = 1; break;
    case RT_U8:  wsz = K_SZ_B; sgn = 0; break;
    case RT_I16: wsz = K_SZ_W; sgn = 1; break;
    case RT_U16: wsz = K_SZ_W; sgn = 0; break;
    case RT_I32: wsz = K_SZ_L; sgn = 1; break;
    case RT_U32: wsz = K_SZ_L; sgn = 0; break;
    default: return 1;
  }
  if (!sgn && wsz != K_SZ_L) M68MoveImmToD(b, p, r, lo, 0);   /* no zero-extending load exists */
  if (M68LoadSzFromDisp(b, p, r, wsz, lo, an, d)) return 1;
  if (sgn && wsz == K_SZ_B) M68ExtbL(b, p, r, lo);
  if (sgn && wsz == K_SZ_W) M68ExtL(b, p, r, lo);
  if (!sgn) { M68MoveImmToD(b, p, r, hi, 0); return 0; }
  M68MoveDD(b, p, r, hi, lo);
  M68MoveImmToD(b, p, r, K_SCR1, 31);
  M68ShiftL(b, p, r, K_SH_AS, 0, 0, K_SCR1, hi);
  return 0;
}
static int KTypedStore(U8 *b, U8 **p, I64 *r, int lo, int hi, int an, I64 d, U8 pty) {
  U32 wsz;
  switch (pty) {
    case 0: case RT_I64: case RT_U64: case RT_F64:  /* see the load above */
      return M68StoreSzToDisp(b, p, r, K_SZ_L, hi, an, d) ||
             M68StoreSzToDisp(b, p, r, K_SZ_L, lo, an, d + 4);
    case RT_I8:  case RT_U8:  wsz = K_SZ_B; break;
    case RT_I16: case RT_U16: wsz = K_SZ_W; break;
    case RT_I32: case RT_U32: wsz = K_SZ_L; break;
    default: return 1;
  }
  (void)hi;
  return M68StoreSzToDisp(b, p, r, wsz, lo, an, d);
}

/* ── M8: A PARAMETER'S WIDTH, AND WHY ONLY THIS ARM NEEDS IT ──────────────────────────────
 *
 * The caller pushes an 8-byte eval slot per argument. The BODY reads a narrow parameter with a
 * typed access at the parameter slot's own address -- and on this arm that address holds the
 * MOST significant byte of the 8 (KTypedLoad's note: hi at +0). So a blind 8-byte copy hands
 * `U8 a` the top byte of the high half, which is 0 for every small positive value: it would
 * pass a corpus made of small positive numbers and fail on real data. arm32 is little-endian,
 * its narrow byte is at +0, and its prologue copies 8 bytes for every width. Two prologues,
 * one convention, and the difference written down at both ends.
 *
 * THE WIDTH COMES FROM THE IC STREAM, because IC_ENTER carries only counts. This walks the
 * body the way O1LoadMapFromFun already does and reads the type off the ICs that address this
 * frame slot. The set of such ICs is CLOSED and listed here: IC_MOV (a load), IC_ASSIGN with
 * ICF_FRAME_SLOT (a store), and IC_LEA (the address). Anything else uses ic_data for something
 * that is not a frame offset -- IC_IMM_I64 keeps a VALUE there -- so matching on ic_data alone
 * would collide with an immediate that happens to equal the offset. The frontend's own
 * predicate for "this IC carries a frame-slot marker" is IC_LEA or an ICF_FRAME_SLOT IC_ASSIGN
 * (`IcHoldsLocalMarker`, host/parser.c), so the set above covers it and adds the one IC that
 * appears later.
 *
 * AND IT READS THE UNFUSED PAIR, WHICH IS NOT AN OPTIMISATION. `IC_MOV` is not emitted by the
 * frontend at all: `IcOptFrameAccess` REWRITES `IC_LEA + IC_DEREF` into it, carrying the type
 * across from the DEREF -- and it does that only when O1 is on AND the offset fits RISC-V's
 * 12-bit `ld` displacement. So a version of this that looked only for `IC_MOV` made THIS ARM'S
 * ENTIRE ARGUMENT LAYOUT depend on an rv64-shaped optimisation: with `HOLYC_NO_OPT=1` -- the
 * codegen-bisect flag AGENTS.md tells people to reach for -- m68k refused every function with
 * parameters, and on a large frame it would have refused anyway. Measured, not reasoned about.
 * Reading the pair the optimiser would have fused removes the dependency entirely.
 *
 * AN IC_LEA IS RESOLVED THROUGH THE ACCESS THAT CONSUMES IT (KLeaConsumerWidth above), which
 * is how `v++` and `v op= x` on a parameter get a width at all: the frontend emits the address
 * and the access as separate ICs with the right-hand side in between.
 *
 * IT REFUSES RATHER THAN GUESSES in the two cases where the stream does not say:
 *   - the address ESCAPES -- stored (`q = &v`), passed to a call, or consumed by an IC that
 *     scan does not classify. The body will then read through a pointer whose pointee width
 *     no IC here carries: correct for an 8-byte parameter, silently wrong for a narrow one,
 *     and nothing here can tell which.
 *   - two accesses disagree about the width.
 * A parameter NOTHING references gets its declared width, or without one the 8-byte copy, which
 * is right because nothing reads it (K_PW_UNREF below). */
#define K_PW_UNKNOWN 0xFF
/* DISTINCT FROM UNKNOWN, AND IT MUST STAY DISTINCT. "Nothing in the body says" is answered by
 * the declared width; "two accesses say DIFFERENT things" is not, and not because the scan is
 * unsure -- because a slot read at one byte AND at eight cannot be stored correctly at either
 * on a big-endian arm. The narrow read wants the value at the slot's own address and the wide
 * read wants it eight bytes wide from that same address, and those overlap. Collapsing this
 * into UNKNOWN let the declared width silently win a question it does not answer, which also
 * silently retired the control that proves the scan is load-bearing. */
#define K_PW_CONFLICT 0xFE
/* "NOTHING IN THE BODY REFERENCES THIS SLOT", also distinct from UNKNOWN. It is not a width and
 * must not be compared against one: the declared width answers it when there is one, and only
 * then does the 8-byte copy stand, which is right because nothing reads it. Returning RT_I64
 * here made every UNUSED narrow parameter "disagree" with its declaration -- an empty
 * `U0 MPInt(U8 num, ...)` refused the whole kernel image. */
#define K_PW_UNREF 0xFD

/* THE WIDTH OF THE ACCESS THAT CONSUMES AN IC_LEA'S ADDRESS.
 *
 * The frontend does not put a parameter's declared type anywhere a backend can read it:
 * `IC_ENTER` carries counts, and `CHashFun` records argument COUNT, variadic-ness and the F64
 * mask but not the widths. So the width is read off the access -- and the access is not always
 * the next IC. `v++` is `IC_LEA` + `IC__PP` with a NOP between them; `v += d` puts the whole
 * right-hand side in between.
 *
 * THE SCAN IS DELIBERATELY SHORT-SIGHTED, BECAUSE THE FAILURE IS SILENT. Matching the wrong
 * access gives a plausible width and a prologue that copies the wrong byte -- no refusal, no
 * crash, a wrong answer on exactly the big-endian arm nobody runs first. So only four things
 * may stand between an address and its consumer, every one of which pushes a value and
 * consumes nothing, and ANYTHING ELSE ENDS THE SCAN AS UNKNOWN:
 *
 *   IC_NOP1        -- what IcOptFrameAccess leaves where it rewrote an IC_LEA
 *   IC_PUSH_ARG    -- the address being pushed, which is not a consumer
 *   IC_IMM_I64     -- a literal operand, EXCEPT with ICF_GLBL_ADDR, which pushes an ADDRESS
 *                     and so would give the next IC_DEREF something else to consume
 *   IC_MOV         -- a local's value, with its IC_DEREF if one FOLLOWS IT IMMEDIATELY: that
 *                     deref consumes the MOV's value, not ours. `v += *p` is the shape --
 *                     skipping the MOV but matching its deref would read `*p`'s width as `v`'s.
 *                     A non-adjacent deref (`v += *(p + 1)`) puts an IC_ADD in between, which
 *                     is not on this list, so it refuses rather than guesses.
 *
 * What this costs is real and stated: `v += a + b` refuses, and so does an assignment to a
 * parameter with `HOLYC_NO_OPT=1`, where the frontend has not fused `IC_LEA` + `IC_ASSIGN`
 * into the frame-slot form. Both are refusals, which is the direction this arm must fail in.
 * The fix for both is to match the consumer by EVAL-STACK DEPTH rather than by pattern, which
 * needs the per-IC stack effect the emit switch knows and a standalone scan does not. */
static U8 KLeaConsumerWidth(CIntermediateCode *lea) {
  int pushed = 0;                          /* has anything been pushed ABOVE our address? */
  for (CIntermediateCode *s = lea->next; s; s = s->next) {
    switch (s->ic_code) {
      case IC_NOP1: case IC_PUSH_ARG:
        continue;
      case IC_IMM_I64:
        if (s->ic_flags == ICF_GLBL_ADDR) return K_PW_UNKNOWN;
        pushed = 1;
        continue;
      case IC_MOV:
        if (s->next && s->next->ic_code == IC_DEREF) s = s->next;
        pushed = 1;
        continue;
      /* The accesses that consume an address AND carry the width they consume it at. */
      case IC_DEREF:
      case IC__PP: case IC__MM: case IC_PP_: case IC_MM_:
      case IC_ADD_EQU: case IC_SUB_EQU: case IC_MUL_EQU:
      case IC_DIV_EQU: case IC_MOD_EQU:
      case IC_AND_EQU: case IC_OR_EQU:  case IC_XOR_EQU:
      case IC_SHL_EQU: case IC_SHR_EQU:
        return s->arg1_type_pointed_to ? s->arg1_type_pointed_to : RT_I64;
      case IC_ASSIGN:
        /* A store THROUGH the address carries its width; a frame-slot store does not consume
         * an address at all, so reaching one means ours was stored -- `q = &v`, an escape. */
        if (s->ic_flags & ICF_FRAME_SLOT) return K_PW_UNKNOWN;
        /* A store pops its VALUE first and its address second, and the address is pushed
         * first. So with nothing pushed since our address, OUR ADDRESS IS THE VALUE being
         * stored (`*qq = &b`), not the place stored to. That is an escape, as above, and the
         * store's width is the POINTER's: reading it as the parameter's refused a U8
         * parameter, or agreed with a wrong declared width and stored it at 8 bytes. */
        if (!pushed) return K_PW_UNKNOWN;
        return s->arg1_type_pointed_to ? s->arg1_type_pointed_to : RT_I64;
      default:
        return K_PW_UNKNOWN;
    }
  }
  return K_PW_UNKNOWN;
}

/* THE WIDTH THE FRONTEND DECLARED, which is the answer when it has one.
 *
 * `IC_ENTER` now carries the function (holyc_compiler.h), and `CHashFun.param_raw_type[]`
 * carries each declared parameter's RT_* with a pointer recorded as RT_I64. That removes all
 * three shapes the IC scan below refuses -- `&param`, `v += a + b`, and an assignment to a
 * parameter under HOLYC_NO_OPT=1 -- because a declaration states a width whether or not any
 * access in the body happens to spell it out.
 *
 * It is NOT recorded for every function: 0 means "not written here", which is the case past
 * sixteen parameters and for a function the runtime registered rather than the parser read.
 * Those still fall back to the scan, so the scan is not dead code. */
static U8 KParamDeclaredWidth(CIntermediateCode *enter, I64 i) {
  CHashFun *f = enter ? (CHashFun *)enter->ic_fun : NULL;
  if (!f || !f->param_typed || i < 0 || i >= 16) return K_PW_UNKNOWN;
  switch (f->param_raw_type[i]) {
    case RT_I8: case RT_U8: case RT_I16: case RT_U16:
    case RT_I32: case RT_U32: case RT_I64: case RT_U64:
      return f->param_raw_type[i];
    case RT_F64:
      /* EIGHT BYTES, like an I64, because F64 travels as its raw pattern in integer
       * registers here. Without this row the declared width says "unknown" and the prologue
       * falls back to the IC scan -- which for `Bits(F64 v)` in x_float.hc sees an address
       * taken and no access carrying a width, so this arm would refuse a parameter whose
       * size it already knows. */
      return RT_I64;
    default:
      return K_PW_UNKNOWN;   /* 0 = not recorded */
  }
}

/* How many BYTES a width code stores. The two derivations below are compared on this and not
 * on the code itself: a `U8` parameter read through an `I8 *` is the same store. */
static int KWidthBytes(U8 w) {
  switch (w) {
    case RT_I8:  case RT_U8:  return 1;
    case RT_I16: case RT_U16: return 2;
    case RT_I32: case RT_U32: return 4;
    default:                  return 8;
  }
}

static U8 KParamWidth(CIntermediateCode *enter, I64 d) {
  U8 seen = 0;
  int any = 0;
  for (CIntermediateCode *q = enter->next; q && q->ic_code != IC_LEAVE; q = q->next) {
    int addresses_slot;
    switch (q->ic_code) {
      case IC_MOV:    addresses_slot = !(q->ic_flags & ICF_REG_LOCAL);      break;
      case IC_ASSIGN: addresses_slot = (q->ic_flags & ICF_FRAME_SLOT) != 0; break;
      case IC_LEA:    addresses_slot = 1;                                   break;
      default: continue;
    }
    if (!addresses_slot || q->ic_data != d) continue;
    if (q->ic_code == IC_LEA) {
      U8 dt = KLeaConsumerWidth(q);
      if (dt == K_PW_UNKNOWN) return K_PW_UNKNOWN;
      if (any && KWidthBytes(dt) != KWidthBytes(seen)) return K_PW_CONFLICT;
      seen = dt; any = 1;
      continue;
    }
    { U8 ty = q->arg1_type_pointed_to ? q->arg1_type_pointed_to : RT_I64;
      if (any && KWidthBytes(ty) != KWidthBytes(seen)) return K_PW_CONFLICT;
      seen = ty; any = 1; }
  }
  return any ? seen : K_PW_UNREF;
}

/* ── 64-BIT DIVISION: THE SAME ALGEBRA AS arm32, FROM A DIFFERENT FLAG ────────────────────
 *
 * `divs.l`/`divu.l` arrived with the 68020 and reach 64/32; a 64/64 divide is a loop here as
 * it is on arm32, and for a reason stated in that backend. What differs is the 128-bit shift
 * that moves one quotient bit per iteration:
 *
 *   arm32  adds/adcs -- DOUBLING a register, with the bit that fell out in C and shifted back
 *          in at the bottom of the next one.
 *   m68k   lsl.l #1 then three roxl.l #1 -- a rotate THROUGH the X flag, which is a real
 *          instruction here and has no left-hand form on ARM at all (`rrx` goes right).
 *
 * Four instructions either way, by rules that have nothing to do with each other. The tell
 * that these were derived and not transliterated is that X, not C, is what chains them: on
 * this arm the two flags are SEPARATE, and `subx`/`addx` further down read X while the loop's
 * branch reads C from the same subtraction.
 *
 * THE RESTORE IS AN ADD-BACK, because this arm cannot predicate. arm32 computes the trial
 * difference into scratch and keeps it with three conditional instructions; m68k subtracts in
 * place and adds the divisor back when the borrow says it should not have. Two branches
 * inside the loop -- their displacements are arithmetic over FIXED-SIZE instructions, and the
 * two `KRefuse`s below check that arithmetic against what was actually emitted rather than
 * trusting it.
 *
 * `x / 0` and INT64_MIN / -1 are undefined here, as on arm32 and for the reason x_div.hc
 * states. */
static int KDivMod(U8 *b, U8 **p, I64 *r, I64 *psd, int want_rem, int is_signed) {
  I64 loop, skip, restore, next;
  KPopPair(b, p, r, psd, K_SCR0HI, K_SCR0LO);    /* divisor  d2:d3                        */
  KPopPair(b, p, r, psd, K_ACCHI,  K_ACCLO);     /* dividend d0:d1, which BECOMES the quotient */

  if (is_signed) {
    /* Parked below a7, not pushed: `psd` accounts for every eval-stack slot, and eight bytes
     * taken and given back between two ICs are invisible to it where a push would not be. */
    if (M68LeaDisp(b, p, r, K_A7, K_A7, -8) ||
        M68StoreDToDisp(b, p, r, K_ACCHI, K_A7, 0))
      return KRefuse("the divide's sign slots are beyond a 16-bit displacement", IC_DIV);
    M68MoveDD(b, p, r, K_SCR1, K_ACCHI);
    M68LogicDD(b, p, r, K_LOG_EOR, K_SCR1, K_SCR0HI);      /* the quotient's sign          */
    if (M68StoreDToDisp(b, p, r, K_SCR1, K_A7, 4))
      return KRefuse("the divide's sign slots are beyond a 16-bit displacement", IC_DIV);
    M68TstL(b, p, r, K_ACCHI);
    skip = *r + 8;                               /* bcc.w is 4 bytes, neg/negx one word each */
    M68Branch(b, p, r, KC_PL, skip);
    M68NegL(b, p, r, K_ACCLO);                   /* neg.l sets X ...                        */
    M68NegXL(b, p, r, K_ACCHI);                  /* ... and negx.l consumes it              */
    if (*r != skip) return KRefuse("internal: the divide's negate is not two words", IC_DIV);
    M68TstL(b, p, r, K_SCR0HI);
    skip = *r + 8;
    M68Branch(b, p, r, KC_PL, skip);
    M68NegL(b, p, r, K_SCR0LO);
    M68NegXL(b, p, r, K_SCR0HI);
    if (*r != skip) return KRefuse("internal: the divide's negate is not two words", IC_DIV);
  }

  M68MoveImmToD(b, p, r, K_SCR3HI, 0);           /* remainder d5:d6, which starts empty   */
  M68MoveImmToD(b, p, r, K_SCR3LO, 0);
  M68MoveImmToD(b, p, r, K_D7, 64);              /* one iteration per bit of the quotient */
  loop = *r;
  M68ShiftL(b, p, r, K_SH_LS,  1, 1, 1, K_ACCLO);   /* lsl.l  #1,d1 : X = the bit leaving  */
  M68ShiftL(b, p, r, K_SH_ROX, 1, 1, 1, K_ACCHI);   /* roxl.l #1,d0 : ... and so on up     */
  M68ShiftL(b, p, r, K_SH_ROX, 1, 1, 1, K_SCR3LO);  /* roxl.l #1,d6                        */
  M68ShiftL(b, p, r, K_SH_ROX, 1, 1, 1, K_SCR3HI);  /* roxl.l #1,d5                        */
  M68AddSubDD(b, p, r, K_SCR3LO, K_SCR0LO, 1);      /* sub.l  d3,d6                        */
  M68AddSubXDD(b, p, r, K_SCR3HI, K_SCR0HI, 1);     /* subx.l d2,d5 : C = borrow           */
  restore = *r + 10;                                /* bcs.w 4 + addq 2 + bra.w 4          */
  M68Branch(b, p, r, KC_CS, restore);
  M68AddSubQL(b, p, r, K_ACCLO, 1, 0);              /* the quotient bit; bit 0 is clear    */
  next = *r + 8;                                    /* bra.w 4 + add 2 + addx 2            */
  M68Branch(b, p, r, KC_T, next);
  if (*r != restore) return KRefuse("internal: the divide loop's restore offset is wrong", IC_DIV);
  M68AddSubDD(b, p, r, K_SCR3LO, K_SCR0LO, 0);      /* add.l  d3,d6 -- put it back         */
  M68AddSubXDD(b, p, r, K_SCR3HI, K_SCR0HI, 0);     /* addx.l d2,d5                        */
  if (*r != next) return KRefuse("internal: the divide loop's join offset is wrong", IC_DIV);
  M68AddSubQL(b, p, r, K_D7, 1, 1);                 /* subq.l #1,d7 -- and it sets Z       */
  M68Branch(b, p, r, KC_NE, loop);

  if (want_rem) {
    M68MoveDD(b, p, r, K_ACCHI, K_SCR3HI);
    M68MoveDD(b, p, r, K_ACCLO, K_SCR3LO);
  }
  if (is_signed) {
    /* `/` takes the XOR of the two signs, `%` the DIVIDEND's -- which is what makes
     * -17 % 5 == -2 and 17 % -5 == 2, the pair x_div.hc checks in both directions. */
    if (M68LoadDFromDisp(b, p, r, K_SCR1, K_A7, want_rem ? 0 : 4) ||
        M68LeaDisp(b, p, r, K_A7, K_A7, 8))
      return KRefuse("the divide's sign slots are beyond a 16-bit displacement", IC_DIV);
    M68TstL(b, p, r, K_SCR1);
    skip = *r + 8;
    M68Branch(b, p, r, KC_PL, skip);
    M68NegL(b, p, r, K_ACCLO);
    M68NegXL(b, p, r, K_ACCHI);
    if (*r != skip) return KRefuse("internal: the divide's negate is not two words", IC_DIV);
  }
  KPushPair(b, p, r, psd, K_ACCHI, K_ACCLO);
  return 0;
}

/* ARGUMENTS 9 AND UP ARE READ WHERE THE CALLER LEFT THEM, as on arm32, plus jsr's 4 bytes of
 * return address: argument i is at fp + 4 + (n-1-i)*8, so the frontend's parameter 8+j at
 * fp + j*8 is at fp + 4 + (n-9)*8 - j*8. A negative offset is a frame slot and passes
 * through. n is the current function's, set at its IC_ENTER. */
static I64 g_k_nparam;
static I64 KFpOff(I64 off) { return off >= 0 ? 4 + (g_k_nparam - 9) * 8 - off : off; }

static I64 KFrame(CIntermediateCode *ic, I64 *n_out) {
  I64 n = ic->ic_data & 0xffffffff, l = ic->ic_data >> 32;
  I64 rp = n > 8 ? 8 : n;
  if (n_out) *n_out = n;
  return 16 + rp * 8 + l;
}

/* ── 64-BIT COMPARISON ON THIS ARM, DERIVED FROM ITS OWN FLAGS ────────────────────────────
 *
 * `sub.l` on the low halves then `subx.l` on the high halves leaves N, V and C describing the
 * WHOLE subtraction, so `lt`/`ge` (N against V) and `cs`/`cc` (the borrow) are exact.
 *
 * AND THE CARRY'S POLARITY IS THE OPPOSITE OF arm32's. ARM's C is a NOT-borrow, so an unsigned
 * less-than is `lo` (C clear); m68k's C is a BORROW, so the same relation is `cs` (C SET). The
 * two arms' sequences look alike and their condition codes are inverted, which is exactly why
 * each is written from its own manual rather than translated from the other.
 *
 * Z IS NOT USABLE HERE EITHER, for a different reason than arm32's: `subx` CLEARS Z on a
 * nonzero result and leaves it ALONE otherwise, so Z after the pair is sticky across both
 * halves and happens to be the right answer for equality. Relying on that would be relying on
 * the sticky rule holding for every operand order and every future instruction in between, so
 * equality uses the flagless eor/eor/or form instead -- `or.l` sets Z from its own result and
 * nothing else does.
 *
 * Returns the condition under which the comparison is TRUE, or -1 if this IC is not one.
 * `sub.l src,dst` computes dst - src, so the operand being swapped is which pair is `dst`. */
static int KPairCmp(U8 *b, U8 **p, I64 *r, I64 *psd, U8 code) {
  int swap = 0, cond;
  switch (code) {
    case IC_LESS:          cond = KC_LT; break;
    case IC_GREATER_EQU:   cond = KC_GE; break;
    case IC_GREATER:       cond = KC_LT; swap = 1; break;
    case IC_LESS_EQU:      cond = KC_GE; swap = 1; break;
    case IC_ULESS:         cond = KC_CS; break;     /* C is a BORROW here, unlike arm32       */
    case IC_UGREATER_EQU:  cond = KC_CC; break;
    case IC_UGREATER:      cond = KC_CS; swap = 1; break;
    case IC_ULESS_EQU:     cond = KC_CC; swap = 1; break;
    case IC_EQU_EQU:       cond = KC_EQ; break;
    case IC_NOT_EQU:       cond = KC_NE; break;
    default:               return -1;
  }
  KPopPair(b, p, r, psd, K_SCR0HI, K_SCR0LO);                /* the RIGHT operand            */
  KPopPair(b, p, r, psd, K_ACCHI,  K_ACCLO);                 /* the LEFT                     */
  if (cond == KC_EQ || cond == KC_NE) {
    M68LogicDD(b, p, r, K_LOG_EOR, K_ACCLO, K_SCR0LO);
    M68LogicDD(b, p, r, K_LOG_EOR, K_ACCHI, K_SCR0HI);
    M68LogicDD(b, p, r, K_LOG_OR,  K_ACCLO, K_ACCHI);        /* or.l sets Z from the pair    */
  } else if (swap) {
    M68AddSubDD(b, p, r, K_SCR0LO, K_ACCLO, 1);              /* sub.l alo,blo                */
    M68AddSubXDD(b, p, r, K_SCR0HI, K_ACCHI, 1);             /* subx.l ahi,bhi               */
  } else {
    M68AddSubDD(b, p, r, K_ACCLO, K_SCR0LO, 1);
    M68AddSubXDD(b, p, r, K_ACCHI, K_SCR0HI, 1);
  }
  return cond;
}

/* I64 <-> F64 ON ONE EVAL-STACK SLOT, IN PLACE -- lifted verbatim out of the IC_TO_F64 /
 * IC_TO_I64 case so that IC_FMOD can use the same two sequences. FMOD is
 * `a - trunc(a/b)*b`, and the reference truncates BY GOING THROUGH A SIGNED 64-BIT INTEGER
 * rather than with an FP round-to-zero. That is not a stylistic difference: FINTRZ keeps the
 * sign of a zero and the integer round trip destroys it, so `-0.0 % 3.0` is -0.0 the
 * reference's way and +0.0 the other, and this arm would be the only one disagreeing. (On a
 * real 68040 FINTRZ also traps to the FPSP, which is a second reason.) So FMOD needs both
 * directions of this, and a second copy of either -- particularly the four-way 16-bit peel
 * below -- would be a place for them to drift apart. Returns nonzero if the slot is beyond a
 * 16-bit displacement, which is the caller's refusal to report.
 *
 * The move is PURE and was checked as one: every F64 case in the corpus compiled to
 * BYTE-IDENTICAL output on all four arms before and after. */
static int KConvertSlot(U8 *b, U8 **p, I64 *r, I64 off, int to_f64) {
  if (off < -32768 || off > 32767) return 1;
  if (to_f64) {
    M68LoadDFromDisp(b, p, r, K_ACCHI, K_A7, off);
    M68LoadDFromDisp(b, p, r, K_ACCLO, K_A7, off + 4);
    M68FpFromEa(b, p, r, K_FMT_L, K_FOP_MOVE, 0, EA_D(K_ACCHI));
    M68FpScale(b, p, r, 0, 32);
    /* the low half as UNSIGNED, in two non-negative 16-bit pieces */
    M68MoveDD(b, p, r, K_SCR0LO, K_ACCLO);
    M68MoveImmToD(b, p, r, K_SCR1, 16);
    M68ShiftL(b, p, r, K_SH_LS, 0, 0, K_SCR1, K_SCR0LO);     /* lsr.l d4,d3 */
    M68FpFromEa(b, p, r, K_FMT_L, K_FOP_MOVE, 1, EA_D(K_SCR0LO));
    M68FpScale(b, p, r, 1, 16);
    M68MoveDD(b, p, r, K_SCR0HI, K_ACCLO);
    M68AndiL(b, p, r, K_SCR0HI, 0xFFFFu);
    M68FpFromEa(b, p, r, K_FMT_L, K_FOP_MOVE, 2, EA_D(K_SCR0HI));
    M68FpRR(b, p, r, K_FOP_ADD, 2, 1);                       /* fp1 = lo, exactly */
    M68FpRR(b, p, r, K_FOP_ADD, 1, 0);                       /* the one rounding */
  } else {
    M68FpMemD(b, p, r, 0, K_A7, off, 0);
    M68LoadDFromDisp(b, p, r, K_SCR0HI, K_A7, off);          /* the sign, BEFORE it is reused */
    M68MoveImmToD(b, p, r, K_SCR1, 31);
    M68ShiftL(b, p, r, K_SH_AS, 0, 0, K_SCR1, K_SCR0HI);     /* asr.l d4,d2 -> mask */
    M68FpRR(b, p, r, K_FOP_ABS, 0, 0);
    M68FpSetRound(b, p, r, K_FPCR_RZ);                       /* truncate toward zero */
    /* PEEL SIXTEEN BITS AT A TIME, FOUR TIMES. The obvious shape -- take the high 32 bits,
     * subtract, take the low 32 -- works until the one in-range value whose HIGH half is
     * 2^31: -2^63. `fmove.l` is SIGNED, so 2^31 does not fit and the arm answered
     * 0x8000000100000000 while the other four were right. Sixteen-bit pieces are each
     * below 2^16, and the top one is at most 2^15 -- EXACTLY 2^15 at |v| = 2^63, the value
     * that forced this rewrite, which is still far inside a SIGNED 32-bit fmove.l. Every
     * scale is a power of two and so exact, and every subtraction is exact, so this is
     * correct across the whole I64 range rather than across the range a test happened to
     * cover. */
    M68FpRR(b, p, r, K_FOP_MOVE, 0, 1);
    M68FpScale(b, p, r, 1, -48);
    M68FpToEa(b, p, r, K_FMT_L, 1, EA_D(K_ACCHI));           /* c3, at most 2^15 */
    M68FpFromEa(b, p, r, K_FMT_L, K_FOP_MOVE, 1, EA_D(K_ACCHI));
    M68FpScale(b, p, r, 1, 48);
    M68FpRR(b, p, r, K_FOP_SUB, 1, 0);
    M68FpRR(b, p, r, K_FOP_MOVE, 0, 1);
    M68FpScale(b, p, r, 1, -32);
    M68FpToEa(b, p, r, K_FMT_L, 1, EA_D(K_SCR0LO));          /* c2 */
    M68FpFromEa(b, p, r, K_FMT_L, K_FOP_MOVE, 1, EA_D(K_SCR0LO));
    M68FpScale(b, p, r, 1, 32);
    M68FpRR(b, p, r, K_FOP_SUB, 1, 0);
    M68MoveImmToD(b, p, r, K_SCR1, 16);
    M68ShiftL(b, p, r, K_SH_LS, 1, 0, K_SCR1, K_ACCHI);      /* lsl.l d4,d0 */
    M68LogicDD(b, p, r, K_LOG_OR, K_ACCHI, K_SCR0LO);        /* hi = c3:c2 */
    M68FpRR(b, p, r, K_FOP_MOVE, 0, 1);
    M68FpScale(b, p, r, 1, -16);
    M68FpToEa(b, p, r, K_FMT_L, 1, EA_D(K_ACCLO));           /* c1 */
    M68FpFromEa(b, p, r, K_FMT_L, K_FOP_MOVE, 1, EA_D(K_ACCLO));
    M68FpScale(b, p, r, 1, 16);
    M68FpRR(b, p, r, K_FOP_SUB, 1, 0);
    M68FpToEa(b, p, r, K_FMT_L, 0, EA_D(K_SCR0LO));          /* c0 */
    M68FpSetRound(b, p, r, K_FPCR_RN);                       /* back to the harness's mode */
    M68ShiftL(b, p, r, K_SH_LS, 1, 0, K_SCR1, K_ACCLO);      /* lsl.l d4,d1 */
    M68LogicDD(b, p, r, K_LOG_OR, K_ACCLO, K_SCR0LO);        /* lo = c1:c0 */
    /* (v ^ m) - m, branchlessly; m is 0 or -1 and is its own high half */
    M68LogicDD(b, p, r, K_LOG_EOR, K_ACCLO, K_SCR0HI);
    M68LogicDD(b, p, r, K_LOG_EOR, K_ACCHI, K_SCR0HI);
    M68AddSubDD(b, p, r, K_ACCLO, K_SCR0HI, 1);
    M68AddSubXDD(b, p, r, K_ACCHI, K_SCR0HI, 1);
  }
  if (to_f64) {
    M68FpMemD(b, p, r, 0, K_A7, off, 1);
  } else {
    M68StoreDToDisp(b, p, r, K_ACCHI, K_A7, off);
    M68StoreDToDisp(b, p, r, K_ACCLO, K_A7, off + 4);
  }
  return 0;
}

static int KEmitOneIC(Compiler *cc, CIntermediateCode *ic, U8 *buf, U8 **pptr, I64 *prip,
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
      I64 n = 0, f = KFrame(ic, &n);
      I64 fa = (f + 1) & ~(I64)1;              /* the ISA wants 2-byte alignment, no more */
      /* ── M8: THE ARGUMENT BLOCK IS THE CALLER'S EVAL STACK ────────────────────────────
       * Nothing travels in a register: the caller's pushed slots ARE this block, and the
       * frame is built BELOW them so they stay addressable for the whole call. `jsr` has
       * already pushed FOUR bytes of return address, so the block starts at [fp + 4] -- on
       * arm32 `bl` pushes nothing and it starts at [fp + 0]. That 4 is written out in each
       * arm rather than shared, because a shared DELTA hides which arm it belongs to.
       * The eval stack pushes argument 0 first and grows down, so argument i is the (n-1-i)th
       * slot up. */
      g_k_nparam = n;
      if (M68LeaDisp(b, p, r, K_A7, K_A7, -fa))
        return KRefuse("frame larger than a 16-bit displacement", ic->ic_code);
      /* No return address to save -- jsr pushed it. Only the caller's frame pointer, at the
       * same +8 the x86-64 backend uses, for the same reason. */
      if (M68StoreAToDisp(b, p, r, K_A6, K_A7, 8))
        return KRefuse("frame-pointer save beyond a 16-bit displacement", ic->ic_code);
      if (M68LeaDisp(b, p, r, K_A6, K_A7, fa))
        return KRefuse("frame larger than a 16-bit displacement", ic->ic_code);
      for (I64 i = 0; i < n; i++) {
        I64 src = 4 + (n - 1 - i) * 8;         /* DELTA 4: jsr pushed the return address */
        /* The frontend's own parameter offset: a frame slot for 0-7, the caller's block for
         * 8 and up. Those are CONVERTED IN PLACE -- the 8-byte slot is loaded and its narrow
         * value stored back at the slot's own address, where the body reads it (big-endian:
         * the slot's top bytes, not its low ones). `fo` is what the body's ICs say, so it is
         * the offset the width scan looks for; `dst` is where the bytes really go. */
        I64 fo = i < 8 ? -(f - 16 - i * 8) : (i - 8) * 8;
        I64 dst = KFpOff(fo);
        /* TWO DERIVATIONS, AND THEY MUST AGREE WHERE BOTH SPEAK. The declared type comes
         * from the parser's symbol table through `CHashFun`; the scan comes from
         * `arg1_type_pointed_to` on each access IC. The parser sets both, so they are not
         * independent evidence about the SOURCE -- but they travel by different routes, and
         * a route that corrupts a width is what this catches. Compared on byte COUNT:
         * signedness does not change the store. */
        U8 wd = KParamDeclaredWidth(ic, i);
        U8 ws = KParamWidth(ic, fo);
        U8 w;
        if (ws == K_PW_UNREF) ws = (wd != K_PW_UNKNOWN) ? K_PW_UNKNOWN : RT_I64;
        if (ws == K_PW_CONFLICT)
          return KRefuse("a parameter the body reads at two DIFFERENT widths: on a big-endian "
                         "arm the narrow read and the wide read want the same address to hold "
                         "different bytes, so no single prologue store satisfies both -- and a "
                         "declared width does not answer this, it only says what one of them "
                         "expected", ic->ic_code);
        if (wd != K_PW_UNKNOWN && ws != K_PW_UNKNOWN &&
            KWidthBytes(wd) != KWidthBytes(ws))
          return KRefuse("a parameter's DECLARED width and the width the body reads it at "
                         "disagree: one of the two routes from the declaration is wrong, and "
                         "guessing between them would store the wrong bytes on a big-endian "
                         "arm with no other symptom", ic->ic_code);
        w = (wd != K_PW_UNKNOWN) ? wd : ws;
        if (w == K_PW_UNKNOWN)
          return KRefuse("a parameter whose width this prologue cannot determine: neither the "
                         "frontend's declared type nor the ICs that address the slot state "
                         "one. This arm is big-endian, so the body reads a narrow parameter "
                         "at the slot's TOP byte and the width is not optional", ic->ic_code);
        if (M68LoadSzFromDisp(b, p, r, K_SZ_L, K_SCR0HI, K_FP, src + 0) ||
            M68LoadSzFromDisp(b, p, r, K_SZ_L, K_SCR0LO, K_FP, src + 4) ||
            KTypedStore(b, p, r, K_SCR0LO, K_SCR0HI, K_FP, dst, w))
          return KRefuse("an argument or parameter slot is beyond a 16-bit displacement from "
                         "fp, or its width is not lowered", ic->ic_code);
      }
      *pcf = fa;
      break;
    }

    case IC_LEAVE: {
      I64 f = KFrame(ic, NULL);
      I64 fa = (f + 1) & ~(I64)1;
      *pcf = -1;
      if (M68LeaDisp(b, p, r, K_A7, K_A6, -fa))
        return KRefuse("frame larger than a 16-bit displacement", ic->ic_code);
      if (M68LoadAFromDisp(b, p, r, K_A6, K_A7, 8))
        return KRefuse("frame-pointer restore beyond a 16-bit displacement", ic->ic_code);
      if (M68LeaDisp(b, p, r, K_A7, K_A7, fa))
        return KRefuse("frame larger than a 16-bit displacement", ic->ic_code);
      M68Rts(b, p, r);
      break;
    }

    case IC_IMM_I64:
    case IC_IMM_F64: {     /* the raw 64-bit pattern; rv64 shares this case label too */
      I64 goff = 0;
      if (ic->ic_flags == ICF_GLBL_ADDR &&
          HolyAotGlobalBlobOff(cc, ic->ic_data, data_base, &goff)) {
        /* The address of a global, PC-relative so the blob stays position-independent:
         * `lea (d16,%pc),%a0` then move it into the pair's LOW half, with the high half
         * zeroed -- an address is 32 bits here, so it is not sign-extended. */
        if (M68LeaPC(b, p, r, K_A0, goff) && b)
          return KRefuseDisp("the data section is further than a 32-bit PC displacement from the "
                             "reference", ic->ic_code);
        M68MoveAToD(b, p, r, K_ACCLO, K_A0);
        M68MoveImmToD(b, p, r, K_ACCHI, 0);
        KPushPair(b, p, r, psd, K_ACCHI, K_ACCLO);
        break;
      }
      KMovImm64(b, p, r, K_ACCHI, K_ACCLO, ic->ic_data);
      KPushPair(b, p, r, psd, K_ACCHI, K_ACCLO);
      break;
    }

    case IC_PUSH_ARG: KPushPair(b, p, r, psd, K_ACCHI, K_ACCLO); break;
    case IC_POP_ARG:  KPopPair(b, p, r, psd, K_ACCHI, K_ACCLO); break;

    case IC_ASSIGN:
      if (ic->ic_flags & ICF_ASSIGN_ZERO)
        return KRefuse("ICF_ASSIGN_ZERO is set by the RISC-V backend only", ic->ic_code);
      /* THE HIGH HALF GOES AT THE LOWER ADDRESS on this arm; that fact now lives in
       * KTypedStore, along with the five narrow widths. */
      if (ic->ic_flags & ICF_FRAME_SLOT) {
        if (*psd) KPopPair(b, p, r, psd, K_ACCHI, K_ACCLO);
        if (KTypedStore(b, p, r, K_ACCLO, K_ACCHI, K_FP, KFpOff(ic->ic_data), pty))
          return KRefuse("frame-slot store width or offset is not lowered", ic->ic_code);
      } else {
        if (*psd < 2) return KRefuse("assignment without [address, value] on the eval stack", ic->ic_code);
        KPopPair(b, p, r, psd, K_ACCHI, K_ACCLO);       /* the value */
        KPopPair(b, p, r, psd, K_SCR0HI, K_SCR0LO);     /* the address: its LOW half */
        M68MoveDToA(b, p, r, K_A0, K_SCR0LO);
        if (KTypedStore(b, p, r, K_ACCLO, K_ACCHI, K_A0, 0, pty))
          return KRefuse("store width through an address is not lowered", ic->ic_code);
      }
      KPushPair(b, p, r, psd, K_ACCHI, K_ACCLO);
      break;

    case IC_MOV:
      if (ic->ic_flags & ICF_REG_LOCAL)
        return KRefuse("promoted register local: lowers_reg_local is 0 for this arm", ic->ic_code);
      if (KTypedLoad(b, p, r, K_ACCLO, K_ACCHI, K_FP, KFpOff(ic->ic_data), pty))
        return KRefuse("local's load width or frame offset is not lowered", ic->ic_code);
      KPushPair(b, p, r, psd, K_ACCHI, K_ACCLO);
      break;

    case IC_JMP: {
      CLabel *lb = (CLabel *)ic->ic_data;
      if (!lb) return KRefuse("jump with no label", ic->ic_code);
      lb->sd = *psd; lb->sd_set = true;
      { int rcb = M68BranchL(b, p, r, KC_T, lb->addr);
        if (b && rcb) return KRefuseDisp("jump beyond a 32-bit displacement", ic->ic_code); }
      break;
    }

    case IC_CALL: {
      CLabel *lb = (CLabel *)ic->ic_data;
      I64 argc = ic->ic_flags;
      if (!lb) return KRefuse("call target is an import or indirect; not wired yet", ic->ic_code);
      { int rcb = M68BranchL(b, p, r, KC_F, lb->addr);
        if (b && rcb) return KRefuseDisp("call beyond a 32-bit displacement", ic->ic_code); }
      /* M8: the pushed arguments WERE the callee's incoming block and it framed below them,
       * so the block is ours to drop. Popping in the CALLER and not the callee is what lets
       * one convention serve a callee whose argument count only the caller knows. `lea` does
       * not touch the condition codes or d0/d1, where the result is. */
      if (argc > 0) {
        if (M68LeaDisp(b, p, r, K_A7, K_A7, argc * g_slot))
          return KRefuse("argument block beyond a 16-bit displacement", ic->ic_code);
        *psd -= argc;
      }
      /* The result is already in (d0 high, d1 low), which IS this arm's ACC pair -- the one
       * place m68k gets for free what AArch64 needs two moves for. */
      KPushPair(b, p, r, psd, K_ACCHI, K_ACCLO);
      break;
    }

    case IC_RETURN_VAL: case IC_RETURN_VAL2:
      if (*psd > 0) KPopPair(b, p, r, psd, K_ACCHI, K_ACCLO);
      /* CONVERT TO THE DECLARED RETURN TYPE. Two jobs on a pair arm: truncate-and-extend the
       * LOW half, then REBUILD the high one, which otherwise still holds the wide value that
       * was computed. See the arm32 case for why a corpus does not notice.
       *
       * AND THIS ARM SPELLS THE TRUNCATION DIFFERENTLY, which is the point of having it. A32
       * has no 16-bit `and` immediate and goes through a shift pair for every width; m68k has
       * `extb.l` and `ext.l`, which truncate and sign-extend in ONE word, and `andi.l` with a
       * full 32-bit immediate for the unsigned widths. Transliterating arm32's shift pair here
       * would work and would be three times the code; writing each arm from its own ISA is
       * what keeps the differential honest about which answers are the ISA's. */
      if (ic->ic_data) {
        int sgn = 1, conv = 1;
        switch (ic->ic_data) {
          case RT_I8:  M68ExtbL(b, p, r, K_ACCLO);            sgn = 1; break;
          case RT_U8:  M68AndiL(b, p, r, K_ACCLO, 0xFFu);     sgn = 0; break;
          case RT_I16: M68ExtL(b, p, r, K_ACCLO);             sgn = 1; break;
          case RT_U16: M68AndiL(b, p, r, K_ACCLO, 0xFFFFu);   sgn = 0; break;
          case RT_I32:                                        sgn = 1; break;
          case RT_U32:                                        sgn = 0; break;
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
            return KRefuse("a return type that is not an integer width this arm converts",
                           ic->ic_code);
        }
        if (conv) {
          if (sgn) {
            /* The sign half is a shift by 31, which the immediate shift form cannot express
             * (it holds 1 to 8), so the count goes through a register -- the same detour
             * KTypedLoad takes, for the same reason. */
            M68MoveDD(b, p, r, K_ACCHI, K_ACCLO);
            M68MoveImmToD(b, p, r, K_SCR1, 31);
            M68ShiftL(b, p, r, K_SH_AS, 0, 0, K_SCR1, K_ACCHI);
          } else {
            M68MoveImmToD(b, p, r, K_ACCHI, 0);
          }
        }
      }
      /* ACC IS ALREADY (d0, d1) = the ABI's return pair, so there is nothing to move. Stated
       * rather than left silent: it is the coincidence this arm has and arm32 does not. */
      *psd = 0;
      break;

    case IC_CALL_INDIRECT: {
      /* THE TARGET IS ON TOP OF THE ARGUMENTS (host/parser.c:2168), so popping it first leaves
       * a7 on the argument block -- the state IC_CALL branches in. Under M8 the two calls
       * differ by one instruction.
       *
       * AND THAT ONE INSTRUCTION NEEDS A DIFFERENT KIND OF REGISTER. `jsr` takes an effective
       * address, so the target has to be moved out of the data register it was popped into and
       * into an ADDRESS register first. arm32 branches through the register it popped. This is
       * the split-register-class gap (M15) showing up in a lowering rather than in a role map:
       * `ROLE_SCR0` names a number, and the number alone does not say which file it is in. */
      I64 argc = ic->ic_flags;
      if (*psd < 1) return KRefuse("indirect call with no target on the eval stack", ic->ic_code);
      KPopPair(b, p, r, psd, K_SCR0HI, K_SCR0LO);   /* an address is 32 bits: the LOW half */
      M68MoveDToA(b, p, r, K_SCR2, K_SCR0LO);
      M68JsrInd(b, p, r, K_SCR2);
      if (argc > 0) {
        if (M68LeaDisp(b, p, r, K_A7, K_A7, argc * g_slot))
          return KRefuse("argument block beyond a 16-bit displacement", ic->ic_code);
        *psd -= argc;
      }
      KPushPair(b, p, r, psd, K_ACCHI, K_ACCLO);
      break;
    }

    /* ── CALL THROUGH AN IMPORT SLOT ─────────────────────────────────────────────────────
     * IC_CALL_INDIRECT with one step changed: the target is LOADED FROM A GLOBAL rather than
     * popped off the eval stack. The slot is an ordinary global named __imp_<Fn>, created
     * beside the function by host/parser.c:1092-1104; be_arm64.c carries the full reasoning,
     * including why the `&fn->exe_addr` producer is refused.
     *
     * THE SLOT IS EIGHT BYTES AND AN ADDRESS HERE IS FOUR, AND THIS ARM IS BIG-ENDIAN, so the
     * half that holds the target is at **+4** -- arm32 reads the very same slot at +0. That
     * is the third time this increment and the last have met the same disagreement (IC_THROW's
     * record, KPushPair's pair order, and now an import slot), and it is the whole argument
     * for carrying two 32-bit arms instead of letting one stand in for the other.
     *
     * AND `jsr` TAKES AN EFFECTIVE ADDRESS, so the loaded target moves from a data register
     * into an ADDRESS register before the call -- the split-register-class gap (M15) that
     * IC_CALL_INDIRECT already pays, here in a lowering rather than a role map.
     *
     * NOTHING WAS PUSHED FOR THE TARGET, so *psd is untouched before the argument block --
     * and getting that wrong is caught LOUDLY by the eval-stack depth guards, not silently;
     * see the arm64 twin, where the control that proves it lives. */
    case IC_CALL_INDIRECT2: {
      CHashGlblVar *g = (CHashGlblVar *)ic->ic_class;
      I64 argc = ic->ic_flags;
      I64 goff = 0;
      if (!g) return KRefuse("call through exe_addr, not an import slot", ic->ic_code);
      if (!HolyAotGlobalBlobOff(cc, (I64)g->data_addr, data_base, &goff))
        return KRefuse("import slot is not an addressable global", ic->ic_code);
      if (M68LeaPC(b, p, r, K_SCR2, goff) && b)
        return KRefuseDisp("import slot is beyond a 32-bit PC displacement", ic->ic_code);
      if (M68LoadDFromDisp(b, p, r, K_SCR0LO, K_SCR2, 4))   /* LOW half at +4: BIG-endian */
        return KRefuse("import slot load", ic->ic_code);
      M68MoveDToA(b, p, r, K_SCR2, K_SCR0LO);
      M68JsrInd(b, p, r, K_SCR2);
      if (argc > 0) {
        if (M68LeaDisp(b, p, r, K_A7, K_A7, argc * g_slot))
          return KRefuse("argument block beyond a 16-bit displacement", ic->ic_code);
        *psd -= argc;
      }
      KPushPair(b, p, r, psd, K_ACCHI, K_ACCLO);
      break;
    }

    case IC_END_EXP:
      if (*psd > 0) {
        M68LoadDFromDisp(b, p, r, K_ACCHI, K_A7, 0);
        M68LoadDFromDisp(b, p, r, K_ACCLO, K_A7, 4);
        if (*pcf >= 0) M68LeaDisp(b, p, r, K_A7, K_A6, -(*pcf));
        else           M68LeaDisp(b, p, r, K_A7, K_A7, *psd * g_slot);
      }
      *psd = 0;
      break;

    /* ── THE SYSTEM-OP GROUP ─────────────────────────────────────────────────────────────
     * Encoders, and why CLI/STI are field writes rather than flag writes, are at
     * M68MoveSrToD above. The park is ONE g_slot and does not touch *psd. The 16-bit SR
     * travels in the LOW 32 bits of K_SCR0LO and the slot's 32-bit half is at +4, the same
     * big-endian convention KPushPair states for the eval stack -- this slot is private to
     * the pair, so the offset is a CONVENTION rather than a requirement, and it follows the
     * arm's own so that nobody has to work out a second one. A function that parks flags has
     * IC_END_EXP's frame-pointer unwind disabled by FnParksFlags in the neutral walk. */
    /* IC_GET_TSC: GetTSC's body, and a DIVERGENCE. The 68040 has no counter, and a board timer
     * would put a board's MMIO address in the backend. So this reads, increments and writes back a
     * 64-bit word at stmt_lock_addr + 8: one word per MACHINE, as target.h argues for the lock.
     * It is monotonic and advances per read, which is all a `GetTSC > stamp + delta` caller needs
     * to make progress, but it is NOT time, and x_tsc.hc passes on this arm for that reason. Big
     * endian: hi at +0, lo at +4. Not interrupt-atomic: a handler's GetTSC between this load and
     * store returns and stores v+1, and this one then stores v+1 too, so the two reads REPEAT a
     * value; neither goes backwards. The open item is a board timer. */
    case IC_GET_TSC: {
      I64 w = (I64)cc->tgt->stmt_lock_addr + 8;
      M68MoveImmToA(b, p, r, K_SCR2, (U32)w);
      if (M68LoadDFromDisp(b, p, r, K_ACCHI, K_SCR2, 0) || M68LoadDFromDisp(b, p, r, K_ACCLO, K_SCR2, 4))
        return KRefuse("time counter: load", ic->ic_code);
      KMovImm64(b, p, r, K_SCR0HI, K_SCR0LO, 1);
      M68AddSubDD(b, p, r, K_ACCLO, K_SCR0LO, 0);          /* add.l  : sets X */
      M68AddSubXDD(b, p, r, K_ACCHI, K_SCR0HI, 0);         /* addx.l : consumes it */
      if (M68StoreDToDisp(b, p, r, K_ACCHI, K_SCR2, 0) || M68StoreDToDisp(b, p, r, K_ACCLO, K_SCR2, 4))
        return KRefuse("time counter: store", ic->ic_code);
      KPushPair(b, p, r, psd, K_ACCHI, K_ACCLO);
      break;
    }
    /* IC_INVLPG: InvlPg's body. pflush takes an ADDRESS register, so the low half moves to
     * K_SCR2 (a1) first, as the indirect call does. It flushes one function code's entries (the
     * one in DFC), so it runs twice, supervisor data (5) then user data (1), and DFC is put
     * back: that is what makes this the every-address-space form the other arms use. */
    case IC_INVLPG:
      if (*psd < 1) return KRefuse("TLB flush with an empty eval stack", ic->ic_code);
      KPopPair(b, p, r, psd, K_SCR0HI, K_SCR0LO);
      M68MoveDToA(b, p, r, K_SCR2, K_SCR0LO);
      M68MovecDfcToD(b, p, r, K_SCR0HI);
      M68MoveImmToD(b, p, r, K_SCR0LO, 5);
      M68MovecDToDfc(b, p, r, K_SCR0LO);
      M68PflushInd(b, p, r, K_SCR2);
      M68MoveImmToD(b, p, r, K_SCR0LO, 1);
      M68MovecDToDfc(b, p, r, K_SCR0LO);
      M68PflushInd(b, p, r, K_SCR2);
      M68MovecDToDfc(b, p, r, K_SCR0HI);
      KMovImm64(b, p, r, K_ACCHI, K_ACCLO, 0);
      KPushPair(b, p, r, psd, K_ACCHI, K_ACCLO);
      break;
    /* IC_GET_FLAGS / IC_SET_FLAGS: SR, the word PUSHFD/POPFD park. `move sr,dn` writes the
     * low WORD only, so the pair is cleared first and the pushed value is SR zero-extended. */
    case IC_GET_FLAGS:
      KMovImm64(b, p, r, K_ACCHI, K_ACCLO, 0);
      M68MoveSrToD(b, p, r, K_ACCLO);
      KPushPair(b, p, r, psd, K_ACCHI, K_ACCLO);
      break;
    case IC_SET_FLAGS:
      if (*psd < 1) return KRefuse("flag write with an empty eval stack", ic->ic_code);
      KPopPair(b, p, r, psd, K_SCR0HI, K_SCR0LO);
      M68MoveDToSr(b, p, r, K_SCR0LO);
      KMovImm64(b, p, r, K_ACCHI, K_ACCLO, 0);
      KPushPair(b, p, r, psd, K_ACCHI, K_ACCLO);
      break;
    case IC_PUSHFD:
      M68MoveSrToD(b, p, r, K_SCR0LO);
      if (M68LeaDisp(b, p, r, K_A7, K_A7, -g_slot))
        return KRefuse("flag park: sp adjust", ic->ic_code);
      if (M68StoreDToDisp(b, p, r, K_SCR0LO, K_A7, 4))
        return KRefuse("flag park: store", ic->ic_code);
      break;
    case IC_POPFD:
      if (M68LoadDFromDisp(b, p, r, K_SCR0LO, K_A7, 4))
        return KRefuse("flag unpark: load", ic->ic_code);
      if (M68LeaDisp(b, p, r, K_A7, K_A7, g_slot))
        return KRefuse("flag unpark: sp adjust", ic->ic_code);
      M68MoveDToSr(b, p, r, K_SCR0LO);
      break;
    case IC_CLI:   M68OriSr(b, p, r, 0x0700); break;   /* IPL <- 7 (mask) <- csrci mstatus,8 */
    case IC_STI:   M68AndiSr(b, p, r, 0xF8FF); break;  /* IPL <- 0        <- csrsi mstatus,8 */
    case IC_PAUSE: M68Nop(b, p, r); break;             /* the reference spells this `nop` too */
    case IC_HLT:   M68Stop(b, p, r, 0x2000); break;    /* see M68Stop: NOT wfi's semantics */
    /* `INT n` is debugger entry and the reference emits a bare `ebreak`, ignoring n. The
     * 68000's resumable software trap is `trap #n`, but its vector table is the harness's,
     * not this compiler's, and a `trap` into an uninstalled vector is a double fault rather
     * than a debugger entry. ILLEGAL is the honest choice until a port owns the vectors --
     * and like arm32, that makes INT and the no-handler trap the same instruction here. */
    case IC_INT:   M68Illegal(b, p, r); break;
    case IC_LOCK_ENTER:
      if (M68LockEnter(b, p, r, (I64)cc->tgt->stmt_lock_addr)) return KRefuse("lock acquire: TAS spin branch out of range", ic->ic_code);
      break;
    case IC_LOCK_LEAVE:
      M68LockLeave(b, p, r, (I64)cc->tgt->stmt_lock_addr);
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
    /* ── ATOMIC EXCHANGE (IC_XCHG_I64, LXchgI64's body) ─────────────────────────────────
     * The 68040 has a genuine two-location compare-and-swap, `cas2.l`, so the 64-bit exchange
     * is atomic here and not IRQ-masked: read the pair, then cas2 it against what was read, and
     * if another writer got there first cas2 has already reloaded d0:d1 with the current value,
     * so the loop simply tries again. BIG-ENDIAN: the HIGH long is at +0 (a1) and the low at +4
     * (a2). The dst pointer arrives in a data pair whose LOW half is the address, and no m68k
     * instruction can use a data register as a base, hence the movea. Words checked against
     * m68k-elf-as -m68040: 0efc 9080 a0c1 = cas2.l d0:d1,d2:d3,(a1):(a2). (68060 traps cas2;
     * the harness and the plan's boards are 68040-class.) */
    case IC_XCHG_I64: {
      I64 loop;
      if (*psd < 2) return KRefuse("exchange with fewer than 2 eval-stack operands", ic->ic_code);
      KPopPair(b, p, r, psd, K_SCR0HI, K_SCR0LO);      /* d   -> d2:d3                        */
      KPopPair(b, p, r, psd, K_SCR3HI, K_SCR3LO);      /* dst -> d5:d6, address in d6         */
      M68MoveDToA(b, p, r, K_A1, K_SCR3LO);            /* movea.l d6,a1   (high long)         */
      if (M68LeaDisp(b, p, r, K_A2, K_A1, 4))          /* lea 4(a1),a2    (low long)          */
        return KRefuse("exchange: lea displacement", ic->ic_code);
      M68MoveL(b, p, r, 0, K_ACCHI, EA_AIND(K_A1));    /* move.l (a1),d0                      */
      M68MoveL(b, p, r, 0, K_ACCLO, EA_AIND(K_A2));    /* move.l (a2),d1                      */
      loop = *r;
      M68Cas2L(b, p, r, K_ACCHI, K_ACCLO, K_SCR0HI, K_SCR0LO, K_A1, K_A2);   /* cas2.l d0:d1,d2:d3,(a1):(a2) */
      if (M68Branch(b, p, r, KC_NE, loop))             /* lost the race -- d0:d1 reloaded     */
        return KRefuse("exchange: retry branch out of range", ic->ic_code);
      KPushPair(b, p, r, psd, K_ACCHI, K_ACCLO);       /* the old value                       */
      break;
    }
    /* IC_LOCK_BTS/BTR/BTC: LBts/LBtr/LBtc's bodies, as a cas.b loop on the ONE BYTE
     * field+(bit>>3). Byte-wide, so big-endian never enters into it: bit (bit&7) of that byte is
     * the same bit on every arm. The byte offset is the low long of the 64-bit `bit >> 3`, i.e.
     * (lo >> 3) | (hi << 29) -- `ror.l #3` + `andi.l #$E0000000` is hi << 29 without a count
     * register -- because shifting the low long alone is wrong for a negative bit.
     * cas.b reloads d0 when it loses, so the loop recomputes the new byte from d0 each pass.
     * Registers: d2:d3 bit (then d2 mask, d3 bit&7), d5:d6 field (d5 then ~mask for BTR),
     * a1 the byte's address, d0 old byte, d1 new byte. */
    case IC_LOCK_BTS: case IC_LOCK_BTR: case IC_LOCK_BTC: {
      I64 loop;
      if (*psd < 2) return KRefuse("locked bit op with fewer than 2 eval-stack operands", ic->ic_code);
      KPopPair(b, p, r, psd, K_SCR0HI, K_SCR0LO);      /* bit   -> d2:d3                      */
      KPopPair(b, p, r, psd, K_SCR3HI, K_SCR3LO);      /* field -> d5:d6, address in d6       */
      M68MoveDD(b, p, r, K_ACCHI, K_SCR0LO);           /* move.l d3,d0                        */
      M68ShiftL(b, p, r, K_SH_LS, 0, 1, 3, K_ACCHI);   /* lsr.l #3,d0                         */
      M68MoveDD(b, p, r, K_ACCLO, K_SCR0HI);           /* move.l d2,d1                        */
      M68ShiftL(b, p, r, K_SH_RO, 0, 1, 3, K_ACCLO);   /* ror.l #3,d1                         */
      M68AndiL(b, p, r, K_ACCLO, 0xE0000000u);         /* d1 = hi << 29                       */
      M68LogicDD(b, p, r, K_LOG_OR, K_ACCHI, K_ACCLO); /* d0 = low long of bit >> 3           */
      M68AddSubDD(b, p, r, K_SCR3LO, K_ACCHI, 0);      /* add.l d0,d6                         */
      M68MoveDToA(b, p, r, K_A1, K_SCR3LO);            /* movea.l d6,a1   the byte            */
      M68AndiL(b, p, r, K_SCR0LO, 7);                  /* d3 = bit & 7                        */
      M68MoveImmToD(b, p, r, K_SCR0HI, 1);
      M68ShiftL(b, p, r, K_SH_LS, 1, 0, K_SCR0LO, K_SCR0HI);   /* d2 = mask                  */
      if (ic->ic_code == IC_LOCK_BTR) {
        M68MoveDD(b, p, r, K_SCR3HI, K_SCR0HI);
        M68NotL(b, p, r, K_SCR3HI);                    /* d5 = ~mask                          */
      }
      M68MoveSz(b, p, r, K_SZ_B, 0, K_ACCHI, EA_AIND(K_A1));   /* move.b (a1),d0  old byte    */
      loop = *r;
      M68MoveDD(b, p, r, K_ACCLO, K_ACCHI);            /* d1 = old                            */
      if (ic->ic_code == IC_LOCK_BTS)      M68LogicDD(b, p, r, K_LOG_OR,  K_ACCLO, K_SCR0HI);
      else if (ic->ic_code == IC_LOCK_BTC) M68LogicDD(b, p, r, K_LOG_EOR, K_ACCLO, K_SCR0HI);
      else                                 M68LogicDD(b, p, r, K_LOG_AND, K_ACCLO, K_SCR3HI);
      M68CasB(b, p, r, K_ACCHI, K_ACCLO, K_A1);        /* cas.b d0,d1,(a1)                    */
      if (M68Branch(b, p, r, KC_NE, loop))             /* lost -- d0 holds the byte now there */
        return KRefuse("locked bit op: retry branch out of range", ic->ic_code);
      M68LogicDD(b, p, r, K_LOG_AND, K_ACCHI, K_SCR0HI);   /* d0 = old & mask                 */
      M68ShiftL(b, p, r, K_SH_LS, 0, 0, K_SCR0LO, K_ACCHI);   /* lsr.l d3,d0 -> exactly 0/1   */
      M68MoveDD(b, p, r, K_ACCLO, K_ACCHI);
      M68MoveImmToD(b, p, r, K_ACCHI, 0);
      KPushPair(b, p, r, psd, K_ACCHI, K_ACCLO);       /* hi 0 : lo old bit                   */
      break;
    }

    case IC_PORT_IN_U8: case IC_PORT_IN_U16: case IC_PORT_IN_U32:
    case IC_PORT_OUT_U8: case IC_PORT_OUT_U16: case IC_PORT_OUT_U32: {
      int argc = (ic->ic_code == IC_PORT_OUT_U8 || ic->ic_code == IC_PORT_OUT_U16 ||
                  ic->ic_code == IC_PORT_OUT_U32) ? 2 : 1;
      int i;
      if (*psd < argc) return KRefuse("port op with fewer eval-stack operands than its arity", ic->ic_code);
      for (i = 0; i < argc; i++) KPopPair(b, p, r, psd, K_SCR0HI, K_SCR0LO);
      KMovImm64(b, p, r, K_ACCHI, K_ACCLO, 0);
      KPushPair(b, p, r, psd, K_ACCHI, K_ACCLO);
      break;
    }

    /* ── UNWINDING ──────────────────────────────────────────────────────────────────
     * Four 8-byte fields {prev, sp, fp, catch_pc} in a frame local whose address IC_LEA left
     * in the accumulator's LOW half.
     *
     * THIS ARM IS BIG-ENDIAN, SO EVERY ONE OF THOSE OFFSETS MOVES. A 32-bit pointer in an
     * 8-byte field lives at +4 here, with the zero at +0 -- the exact opposite of arm32, where
     * the address is at +0. KPushPair says so for the eval stack ("big-endian: the HIGH half is
     * at +0") and the same rule governs these fields and the 8-byte __try_top global. So the
     * two pair arms read the SAME record layout at DIFFERENT byte offsets, which is why both
     * are in this differential: a lowering that used +0 on both would pass on arm32 and fail
     * here, and one that hardcoded +4 would do the reverse.
     *
     * The code itself is a full I64 and goes out as a pair, high half first, because HolyC
     * reads it back through `Fs->except_ch` -- hence x_try.hc reading an eight-character
     * code's two halves separately.
     *
     * TWO ADDRESS REGISTERS ARE LIVE AT ONCE (a0 = the record, a1 = &__try_top) and a third
     * carries the catch address, because nothing can be stored through a data register on this
     * ISA. K_SCR4 (a2) exists for that; see regs.h. */
    case IC_TRY_ENTER: {
      CLabel *lb = (CLabel *)ic->ic_data;
      if (!lb) return KRefuse("try with no catch label", ic->ic_code);
      if (!cc->try_top_var) return KRefuse("try with no __try_top global", ic->ic_code);
      { I64 goff = 0;
        if (!HolyAotGlobalBlobOff(cc, (I64)cc->try_top_var->data_addr, data_base, &goff))
          return KRefuse("__try_top is not an addressable global", ic->ic_code);
        if (M68LeaPC(b, p, r, K_SCR2, goff) && b)
          return KRefuseDisp("__try_top is beyond a 32-bit PC displacement", ic->ic_code); }
      M68MoveDToA(b, p, r, K_A0, K_ACCLO);                   /* a0 = ctx                      */
      M68MoveImmToD(b, p, r, K_SCR1, 0);                     /* d4 = the zero high halves     */
      if (M68LoadDFromDisp(b, p, r, K_SCR0LO, K_SCR2, 4))    /* prev, at +4: BIG-ENDIAN       */
        return KRefuse("__try_top load (enter)", ic->ic_code);
      if (M68StoreDToDisp(b, p, r, K_SCR1,   K_A0, 0) ||
          M68StoreDToDisp(b, p, r, K_SCR0LO, K_A0, 4))  return KRefuse("ctx->prev store", ic->ic_code);
      M68MoveAToD(b, p, r, K_SCR0LO, K_SP);
      if (M68StoreDToDisp(b, p, r, K_SCR1,   K_A0, 8) ||
          M68StoreDToDisp(b, p, r, K_SCR0LO, K_A0, 12)) return KRefuse("ctx->sp store", ic->ic_code);
      M68MoveAToD(b, p, r, K_SCR0LO, K_FP);
      if (M68StoreDToDisp(b, p, r, K_SCR1,   K_A0, 16) ||
          M68StoreDToDisp(b, p, r, K_SCR0LO, K_A0, 20)) return KRefuse("ctx->fp store", ic->ic_code);
      if (M68LeaPC(b, p, r, K_SCR4, lb->addr) && b)
        return KRefuseDisp("catch target beyond a 32-bit PC displacement", ic->ic_code);
      M68MoveAToD(b, p, r, K_SCR0LO, K_SCR4);
      if (M68StoreDToDisp(b, p, r, K_SCR1,   K_A0, 24) ||
          M68StoreDToDisp(b, p, r, K_SCR0LO, K_A0, 28)) return KRefuse("ctx->pc store", ic->ic_code);
      M68MoveAToD(b, p, r, K_SCR0LO, K_A0);                  /* __try_top = ctx               */
      if (M68StoreDToDisp(b, p, r, K_SCR1,   K_SCR2, 0) ||
          M68StoreDToDisp(b, p, r, K_SCR0LO, K_SCR2, 4)) return KRefuse("__try_top store (enter)", ic->ic_code);
      break;
    }

    case IC_TRY_LEAVE: {
      if (!cc->try_top_var) return KRefuse("try-leave with no __try_top global", ic->ic_code);
      { I64 goff = 0;
        if (!HolyAotGlobalBlobOff(cc, (I64)cc->try_top_var->data_addr, data_base, &goff))
          return KRefuse("__try_top is not an addressable global", ic->ic_code);
        if (M68LeaPC(b, p, r, K_SCR2, goff) && b)
          return KRefuseDisp("__try_top is beyond a 32-bit PC displacement", ic->ic_code); }
      M68MoveImmToD(b, p, r, K_SCR1, 0);
      if (M68LoadDFromDisp(b, p, r, K_SCR0LO, K_SCR2, 4)) return KRefuse("__try_top load (leave)", ic->ic_code);
      M68MoveDToA(b, p, r, K_A0, K_SCR0LO);                  /* a0 = ctx                      */
      if (M68LoadDFromDisp(b, p, r, K_SCR0LO, K_A0, 4))   return KRefuse("ctx->prev load (leave)", ic->ic_code);
      if (M68StoreDToDisp(b, p, r, K_SCR1,   K_SCR2, 0) ||
          M68StoreDToDisp(b, p, r, K_SCR0LO, K_SCR2, 4)) return KRefuse("__try_top store (leave)", ic->ic_code);
      break;
    }

    case IC_THROW: {
      if (!cc->try_top_var || !cc->except_ch_var)
        return KRefuse("throw with no __try_top / __task global", ic->ic_code);
      if (*psd > 0) KPopPair(b, p, r, psd, K_ACCHI, K_ACCLO);   /* the code, if pushed        */
      { I64 goff = 0;
        if (!HolyAotGlobalBlobOff(cc, (I64)cc->except_ch_var->data_addr, data_base, &goff))
          return KRefuse("__task is not an addressable global", ic->ic_code);
        if (M68LeaPC(b, p, r, K_SCR2, goff) && b)
          return KRefuseDisp("__task is beyond a 32-bit PC displacement", ic->ic_code); }
      if (M68StoreDToDisp(b, p, r, K_ACCHI, K_SCR2, 0) ||     /* high half FIRST: big-endian  */
          M68StoreDToDisp(b, p, r, K_ACCLO, K_SCR2, 4)) return KRefuse("except_ch store", ic->ic_code);
      /* And Fs->except_ch, the cell HolyC catchers read. Kernel-free it is the SAME cell as
       * above, so only x_try.hc's last row separates the two stores -- it keeps a handle on
       * __task before repointing Fs at a local, and reads back through BOTH pointers. */
      {
        CHashClass *tcls = (CHashClass *)HashFind("CTask", cc->hash_table, HTT_CLASS);
        CMemberLst *m = NULL;
        I64 goff = 0;
        for (CHashClass *c = tcls; c && !m; c = c->base_class)
          for (CMemberLst *mm = c->member_lst; mm; mm = mm->next)
            if (mm->str && strcmp(mm->str, "except_ch") == 0) { m = mm; break; }
        if (m && cc->fs_var && m->offset >= 0 && m->offset < 2048 &&
            HolyAotGlobalBlobOff(cc, (I64)cc->fs_var->data_addr, data_base, &goff)) {
          if (M68LeaPC(b, p, r, K_SCR2, goff) && b)
            return KRefuseDisp("Fs is beyond a 32-bit PC displacement", ic->ic_code);
          if (M68LoadDFromDisp(b, p, r, K_SCR1, K_SCR2, 4)) return KRefuse("Fs load", ic->ic_code);
          M68TstL(b, p, r, K_SCR1);
          /* Over both halves when Fs is null. The two stores are 4 bytes each here (a
           * displacement word on each), and the branch's own displacement is measured from
           * the extension word, which M68Branch's `*r + 2` already accounts for. */
          { I64 sz = 0;
            M68StoreDToDisp(NULL, NULL, &sz, K_ACCHI, K_A0, m->offset);
            M68StoreDToDisp(NULL, NULL, &sz, K_ACCLO, K_A0, m->offset + 4);
            if (M68Branch(b, p, r, KC_EQ, *r + 4 + sz) && b)
              return KRefuse("Fs null skip beyond +-32 KiB", ic->ic_code); }
          M68MoveDToA(b, p, r, K_A0, K_SCR1);                 /* a0 = Fs                      */
          if (M68StoreDToDisp(b, p, r, K_ACCHI, K_A0, m->offset) ||
              M68StoreDToDisp(b, p, r, K_ACCLO, K_A0, m->offset + 4))
            return KRefuse("Fs->except_ch store", ic->ic_code);
        }
      }
      { I64 goff = 0;
        if (!HolyAotGlobalBlobOff(cc, (I64)cc->try_top_var->data_addr, data_base, &goff))
          return KRefuse("__try_top is not an addressable global", ic->ic_code);
        if (M68LeaPC(b, p, r, K_SCR2, goff) && b)
          return KRefuseDisp("__try_top is beyond a 32-bit PC displacement", ic->ic_code); }
      if (M68LoadDFromDisp(b, p, r, K_SCR1, K_SCR2, 4)) return KRefuse("__try_top load (throw)", ic->ic_code);
      M68TstL(b, p, r, K_SCR1);
      if (M68Branch(b, p, r, KC_NE, *r + 4 + 2) && b)        /* over the 2-byte ILLEGAL       */
        return KRefuse("no-handler skip beyond +-32 KiB", ic->ic_code);
      M68Illegal(b, p, r);
      M68MoveDToA(b, p, r, K_A0, K_SCR1);                    /* a0 = ctx                      */
      M68MoveImmToD(b, p, r, K_SCR1, 0);
      if (M68LoadDFromDisp(b, p, r, K_SCR0LO, K_A0, 4))  return KRefuse("ctx->prev load (throw)", ic->ic_code);
      if (M68StoreDToDisp(b, p, r, K_SCR1,   K_SCR2, 0) ||
          M68StoreDToDisp(b, p, r, K_SCR0LO, K_SCR2, 4)) return KRefuse("__try_top store (throw)", ic->ic_code);
      /* sp LAST: the two loads below still read the record, which lives in the frame sp is
       * about to be re-aimed at. */
      if (M68LoadDFromDisp(b, p, r, K_SCR0LO, K_A0, 28)) return KRefuse("ctx->pc load", ic->ic_code);
      M68MoveDToA(b, p, r, K_SCR4, K_SCR0LO);                /* a2 = catch pc                 */
      if (M68LoadDFromDisp(b, p, r, K_SCR0LO, K_A0, 20)) return KRefuse("ctx->fp load", ic->ic_code);
      M68MoveDToA(b, p, r, K_FP, K_SCR0LO);
      if (M68LoadDFromDisp(b, p, r, K_SCR0LO, K_A0, 12)) return KRefuse("ctx->sp load", ic->ic_code);
      M68MoveDToA(b, p, r, K_SP, K_SCR0LO);
      M68JmpInd(b, p, r, K_SCR4);
      break;
    }

    case IC_EVAL_DROP: {
      I64 slots = ic->ic_data / 8;
      if (ic->ic_data % 8)
        return KRefuse("IC_EVAL_DROP's byte count is not a whole number of slots", ic->ic_code);
      if (slots) {
        if (M68LeaDisp(b, p, r, K_A7, K_A7, slots * g_slot))
          return KRefuse("eval-stack adjustment beyond a 16-bit displacement", ic->ic_code);
        *psd -= slots;
      }
      break;
    }

    case IC_ADD: case IC_SUB:
      /* The low half first, to set the carry (`add.l`/`sub.l`), then the high half with
       * `addx.l`/`subx.l`. The ORDER is forced: the X flag is what carries between them. */
      if (*psd == 1) KPushPair(b, p, r, psd, K_ACCHI, K_ACCLO);
      if (*psd < 2) return KRefuse("binary op with fewer than 2 eval-stack operands", ic->ic_code);
      KPopPair(b, p, r, psd, K_SCR0HI, K_SCR0LO);     /* right */
      KPopPair(b, p, r, psd, K_ACCHI, K_ACCLO);       /* left  */
      M68AddSubDD(b, p, r, K_ACCLO, K_SCR0LO, ic->ic_code == IC_SUB);
      M68AddSubXDD(b, p, r, K_ACCHI, K_SCR0HI, ic->ic_code == IC_SUB);
      KPushPair(b, p, r, psd, K_ACCHI, K_ACCLO);
      break;

      /* IC_FNEG: FLIP BIT 63. F64 travels as its raw 64-bit pattern in integer registers and
       * eval slots, so a sign change needs no FP unit -- which is why it lands in the same
       * increment as IC_IMM_F64 and before any arithmetic.
       *
       * IT DOES NOT PUSH, and that is not an oversight. The integer unary ops below pop, work
       * and push; rv64's EmitF64Op pops and leaves the result in ACC only (host/compiler.c),
       * as its binary F64 ops do, and the eval depth has to agree arm for arm or every later
       * slot address is off by one. The reference is the contract here, not the local
       * convention.
       *
       * A flip, not a SET and not an integer negate: x_float.hc has a row for each. -0.0
       * catches `0 - x`, and a double negation catches `orr bit63`. */
      /* ON A PAIR ARM BIT 63 IS BIT 31 OF THE HIGH HALF -- here d0, the OPPOSITE register
       * from arm32's r5 (regs.h says why). Two pair arms that disagree about pair order is
       * what makes a half-swap fail on exactly one of them. */
    case IC_FNEG:
      if (*psd > 0) KPopPair(b, p, r, psd, K_ACCHI, K_ACCLO);
      M68MoveImmToD(b, p, r, K_SCR1, 0x80000000u);
      M68LogicDD(b, p, r, K_LOG_EOR, K_ACCHI, K_SCR1);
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
      KPushPair(b, p, r, psd, K_ACCHI, K_ACCLO);
      break;

    /* I64 <-> F64. See the FPU note near the encoders for why this arm needs a SEQUENCE and
     * why it needs a longer one than arm32: every fmove integer format is SIGNED, so the low
     * half goes through two 16-bit pieces. Each piece is exact and only the last add rounds,
     * which is what the one-instruction arms do.
     *
     * The double itself never travels through data registers here: the eval slot IS memory and
     * `fmove.d` reads and writes it directly. Big-endian puts the high half at +0, which is
     * exactly the order a double wants, so the slot is already an IEEE pattern. */
    case IC_TO_F64: case IC_TO_I64: {
      I64 off = ic->ic_data * g_slot;
      if (KConvertSlot(b, p, r, off, ic->ic_code == IC_TO_F64))
        return KRefuse("eval slot out of reach for a conversion", ic->ic_code);
      /* ACC mirrors the TOP of the eval stack either way: slot 0 is the result when that is
       * what was converted, and the untouched top otherwise. One reload covers both. */
      M68LoadDFromDisp(b, p, r, K_ACCHI, K_A7, 0);
      M68LoadDFromDisp(b, p, r, K_ACCLO, K_A7, 4);
      break;
    }
    case IC_FADD: case IC_FSUB: case IC_FMUL: case IC_FDIV: {
      /* fp0 = LEFT (the deeper slot), fp1 = RIGHT (the top), and every opmode here computes
       * DESTINATION op SOURCE -- so `M68FpRR(op, 1, 0)` is left op right, which is the order
       * FSUB and FDIV depend on and FADD and FMUL cannot see. */
      U32 fop = ic->ic_code == IC_FADD ? K_FOP_ADD : ic->ic_code == IC_FSUB ? K_FOP_SUB
              : ic->ic_code == IC_FMUL ? K_FOP_MUL : K_FOP_DIV;
      if (*psd == 1) KPushPair(b, p, r, psd, K_ACCHI, K_ACCLO);
      if (*psd < 2) return KRefuse("F64 binary op with fewer than 2 eval-stack operands", ic->ic_code);
      /* Read both operands as doubles straight out of their slots -- there is no register
       * path for a double on this arm -- then collapse the two slots into one. */
      M68FpMemD(b, p, r, 1, K_A7, 0, 0);
      M68FpMemD(b, p, r, 0, K_A7, g_slot, 0);
      M68FpRR(b, p, r, fop, 1, 0);
      M68LeaDisp(b, p, r, K_A7, K_A7, g_slot);
      (*psd)--;
      M68FpMemD(b, p, r, 0, K_A7, 0, 1);
      M68LoadDFromDisp(b, p, r, K_ACCHI, K_A7, 0);
      M68LoadDFromDisp(b, p, r, K_ACCLO, K_A7, 4);
      break;
    }

    case IC_FMOD: {
      /* `a % b` = `a - trunc(a/b)*b`, five steps, three of them rounded. THIS ARM HAS AN
       * FMOD OPMODE (0x21) AND MUST NOT USE IT: it computes the EXACT remainder, which is a
       * different number -- `1e17 % 3.0` is exactly 1.0 and three rounded steps give 0.0 --
       * and on a real 68040 it traps to the FPSP's `smod` anyway. FINTRZ is the other
       * tempting shortcut and is also wrong: it keeps the sign of a zero where the
       * reference's trip through a signed 64-bit integer destroys it, so `-0.0 % 3.0` would
       * be +0.0 here and -0.0 on the other four arms.
       *
       * SO IT CALLS KConvertSlot TWICE. That helper is a four-way 16-bit peel with its own
       * FPCR mode change and it clobbers ACC, SCR0, SCR1, fp0 and fp1 -- so BOTH OPERANDS
       * STAY IN THEIR SLOTS across it and a THIRD slot carries the quotient. fp2 holds the
       * quotient only until it is stored. */
      if (*psd == 1) KPushPair(b, p, r, psd, K_ACCHI, K_ACCLO);
      if (*psd < 2) return KRefuse("F64 modulo with fewer than 2 eval-stack operands", ic->ic_code);
      if (M68FpMemD(b, p, r, 0, K_A7, g_slot, 0) ||        /* fp0 = left                   */
          M68FpMemD(b, p, r, 1, K_A7, 0, 0))               /* fp1 = right                  */
        return KRefuse("F64 modulo: an operand slot is beyond a 16-bit displacement", ic->ic_code);
      M68FpRR(b, p, r, K_FOP_MOVE, 0, 2);                  /* fp2 = left                   */
      M68FpRR(b, p, r, K_FOP_DIV, 1, 2);                   /* fp2 = left / right           */
      /* push the quotient as a slot, then convert that slot in place, twice */
      if (M68LeaDisp(b, p, r, K_A7, K_A7, -g_slot))
        return KRefuse("F64 modulo: the quotient slot has no displacement form", ic->ic_code);
      (*psd)++;
      if (M68FpMemD(b, p, r, 2, K_A7, 0, 1))
        return KRefuse("F64 modulo: the quotient slot is beyond a 16-bit displacement", ic->ic_code);
      if (KConvertSlot(b, p, r, 0, 0) ||                   /* q -> trunc(q) as a signed i64 */
          KConvertSlot(b, p, r, 0, 1))                     /* ... and back to a double      */
        return KRefuse("F64 modulo: the quotient slot is beyond a 16-bit displacement", ic->ic_code);
      /* [left, right, t] -- rebuild left - t*right from the slots */
      if (M68FpMemD(b, p, r, 0, K_A7, 2 * g_slot, 0) ||    /* fp0 = left                   */
          M68FpMemD(b, p, r, 1, K_A7, g_slot, 0) ||        /* fp1 = right                  */
          M68FpMemD(b, p, r, 2, K_A7, 0, 0))               /* fp2 = t                      */
        return KRefuse("F64 modulo: a slot is beyond a 16-bit displacement", ic->ic_code);
      M68FpRR(b, p, r, K_FOP_MUL, 1, 2);                   /* fp2 = t*right                */
      M68FpRR(b, p, r, K_FOP_SUB, 2, 0);                   /* fp0 = left - t*right         */
      /* Drop the quotient slot and the right operand and KEEP LEFT'S, which the result is
       * written into -- rather than dropping all three and pushing, which would store the
       * accumulator's stale contents and then immediately overwrite them. */
      if (M68LeaDisp(b, p, r, K_A7, K_A7, 2 * g_slot))
        return KRefuse("F64 modulo: two slots have no displacement form", ic->ic_code);
      *psd -= 2;
      if (M68FpMemD(b, p, r, 0, K_A7, 0, 1))
        return KRefuse("F64 modulo: the result slot is beyond a 16-bit displacement", ic->ic_code);
      M68LoadDFromDisp(b, p, r, K_ACCHI, K_A7, 0);         /* ACC mirrors the top          */
      M68LoadDFromDisp(b, p, r, K_ACCLO, K_A7, 4);
      break;
    }

    case IC_FLESS: case IC_FLESS_EQU: case IC_FGREATER: case IC_FGREATER_EQU:
    case IC_FEQU_EQU: case IC_FNOT_EQU: {
      /* Same slot dance as the binary ops -- read both doubles out of their slots, collapse the
       * two slots into one -- but what goes back is an INTEGER PAIR, not a double. */
      U32 cc = ic->ic_code == IC_FLESS        ? K_FPCC_OLT : ic->ic_code == IC_FLESS_EQU    ? K_FPCC_OLE
             : ic->ic_code == IC_FGREATER     ? K_FPCC_OGT : ic->ic_code == IC_FGREATER_EQU ? K_FPCC_OGE
             : ic->ic_code == IC_FEQU_EQU     ? K_FPCC_EQ  : K_FPCC_NE;
      if (*psd == 1) KPushPair(b, p, r, psd, K_ACCHI, K_ACCLO);
      if (*psd < 2) return KRefuse("F64 compare with fewer than 2 eval-stack operands", ic->ic_code);
      M68FpMemD(b, p, r, 1, K_A7, 0, 0);               /* fp1 = right (the top slot) */
      M68FpMemD(b, p, r, 0, K_A7, g_slot, 0);          /* fp0 = left                 */
      M68FpRR(b, p, r, K_FOP_CMP, 1, 0);               /* fp0 ? fp1, in that order   */
      M68LeaDisp(b, p, r, K_A7, K_A7, g_slot);
      (*psd)--;
      /* FScc writes only the low BYTE, leaving the other 24 bits alone -- but `andi.l #1`
       * has to run anyway to turn 0xFF into 1, and it clears those 24 bits as a side effect,
       * so a separate clear before the FScc would be dead work. Both halves of that are
       * controlled: k-fscc-no-andi drops the narrowing. */
      M68FScc(b, p, r, K_ACCLO, cc);
      M68AndiL(b, p, r, K_ACCLO, 1);                   /* 0xFF -> 1, and the stale high bits go */
      M68MoveImmToD(b, p, r, K_ACCHI, 0);
      if (M68StoreDToDisp(b, p, r, K_ACCHI, K_A7, 0) ||
          M68StoreDToDisp(b, p, r, K_ACCLO, K_A7, 4))
        return KRefuse("F64 compare: result slot is out of displacement range", ic->ic_code);
      break;
    }

    case IC_UNARY_MINUS: case IC_COM:
      if (*psd > 0) KPopPair(b, p, r, psd, K_ACCHI, K_ACCLO);
      if (ic->ic_code == IC_UNARY_MINUS) {
        M68NegL(b, p, r, K_ACCLO);        /* the low half first: it sets X */
        M68NegXL(b, p, r, K_ACCHI);
      } else {
        M68NotL(b, p, r, K_ACCHI);
        M68NotL(b, p, r, K_ACCLO);
      }
      KPushPair(b, p, r, psd, K_ACCHI, K_ACCLO);
      break;

    case IC_NOT:
      /* `!x` is true when the WHOLE pair is zero; reading the low half alone makes
       * `!0x100000000` true. `or.l` into a scratch sets Z without destroying either half --
       * there is no `tst` of a pair. */
      if (*psd > 0) KPopPair(b, p, r, psd, K_ACCHI, K_ACCLO);
      M68MoveDD(b, p, r, K_SCR1, K_ACCHI);
      M68LogicDD(b, p, r, K_LOG_OR, K_SCR1, K_ACCLO);
      M68Scc(b, p, r, KC_EQ, K_ACCLO);
      M68AndiL(b, p, r, K_ACCLO, 1);              /* Scc writes one BYTE; this is the value   */
      M68MoveImmToD(b, p, r, K_ACCHI, 0);         /* a boolean's high half is ZERO            */
      KPushPair(b, p, r, psd, K_ACCHI, K_ACCLO);
      break;

    case IC_AND: case IC_OR: case IC_XOR: {
      int op = ic->ic_code == IC_AND ? K_LOG_AND : (ic->ic_code == IC_OR ? K_LOG_OR : K_LOG_EOR);
      if (*psd == 1) KPushPair(b, p, r, psd, K_ACCHI, K_ACCLO);
      if (*psd < 2) return KRefuse("binary op with fewer than 2 eval-stack operands", ic->ic_code);
      KPopPair(b, p, r, psd, K_SCR0HI, K_SCR0LO);
      KPopPair(b, p, r, psd, K_ACCHI, K_ACCLO);
      M68LogicDD(b, p, r, op, K_ACCLO, K_SCR0LO);
      M68LogicDD(b, p, r, op, K_ACCHI, K_SCR0HI);
      KPushPair(b, p, r, psd, K_ACCHI, K_ACCLO);
      break;
    }

    case IC_MUL:
      /* THE LOW 64 BITS OF A 64x64 PRODUCT, IN FIVE INSTRUCTIONS AND FIVE REGISTERS. The two
       * CROSS terms are computed FIRST, because the wide multiply overwrites its own Dl with
       * the low half of the product and `xlo` is needed by two of the three terms. The fourth
       * term (xhi * yhi) lands entirely above bit 63 and is not computed at all.
       *
       * This is the one place where having only d0-d4 available is visible: the order is
       * forced by register pressure, not chosen. */
      if (*psd == 1) KPushPair(b, p, r, psd, K_ACCHI, K_ACCLO);
      if (*psd < 2) return KRefuse("multiply with fewer than 2 eval-stack operands", ic->ic_code);
      KPopPair(b, p, r, psd, K_SCR0HI, K_SCR0LO);                /* y = (yhi, ylo)            */
      KPopPair(b, p, r, psd, K_ACCHI, K_ACCLO);                  /* x = (xhi, xlo)            */
      M68MulL(b, p, r, K_ACCLO, K_SCR0HI, 0, 0, 0);              /* yhi = xlo * yhi           */
      M68MulL(b, p, r, K_SCR0LO, K_ACCHI, 0, 0, 0);              /* xhi = ylo * xhi           */
      M68AddSubDD(b, p, r, K_SCR0HI, K_ACCHI, 0);                /* yhi = both cross terms    */
      M68MulL(b, p, r, K_SCR0LO, K_ACCLO, K_SCR1, 0, 1);         /* SCR1:xlo = xlo * ylo      */
      M68AddSubDD(b, p, r, K_SCR1, K_SCR0HI, 0);                 /* SCR1 += the cross terms   */
      M68MoveDD(b, p, r, K_ACCHI, K_SCR1);                       /* acc = (SCR1, xlo)         */
      KPushPair(b, p, r, psd, K_ACCHI, K_ACCLO);
      break;


    case IC_LEA:
      /* acc = fp + offset, in the LOW half, WITH THE HIGH HALF ZEROED (see arm32's note: the
       * deref still works without it and every pointer comparison does not).
       *
       * And the address is computed in an ADDRESS register, because `lea` has no data-register
       * form -- then moved across to the data pair, because the eval stack is data. M15 is
       * unavoidable in this IC: the two register classes are not interchangeable and the move
       * between them is a third opcode again (`move.l %a0,%d1`, not `movea.l`). */
      if (M68LeaDisp(b, p, r, K_A0, K_FP, KFpOff(ic->ic_data)))
        return KRefuse("a local's frame offset beyond a 16-bit displacement", ic->ic_code);
      M68MoveAToD(b, p, r, K_ACCLO, K_A0);
      M68MoveImmToD(b, p, r, K_ACCHI, 0);
      break;

    case IC_DEREF:
      /* The address arrives in the accumulator's low half and has to be in an ADDRESS register
       * to be dereferenced at all -- which also moves it clear of the result, the hazard
       * arm32 has to avoid by hand. */
      M68MoveDToA(b, p, r, K_A0, K_ACCLO);
      if (KTypedLoad(b, p, r, K_ACCLO, K_ACCHI, K_A0, 0, pty))
        return KRefuse("load of this pointed-to type is not lowered yet", ic->ic_code);
      KPushPair(b, p, r, psd, K_ACCHI, K_ACCLO);
      break;

    case IC_STR_CONST: {
      /* PC-relative so the blob stays position-independent. `sl->offset` is a blob offset. */
      StringLiteral *sl = (StringLiteral *)ic->ic_data;
      if (!sl) return KRefuse("string constant with no literal", ic->ic_code);
      if (M68LeaPC(b, p, r, K_A0, sl->offset) && b)
        return KRefuseDisp("string literal beyond a 32-bit PC displacement", ic->ic_code);
      M68MoveAToD(b, p, r, K_ACCLO, K_A0);
      M68MoveImmToD(b, p, r, K_ACCHI, 0);
      KPushPair(b, p, r, psd, K_ACCHI, K_ACCLO);
      break;
    }

    case IC_FN_ADDR: {
      /* `lb->addr` is filled in by the two-pass convergence, so the range check waits for the
       * final pass. */
      CLabel *lb = (CLabel *)ic->ic_data;
      if (!lb) return KRefuse("function address with no label", ic->ic_code);
      if (M68LeaPC(b, p, r, K_A0, lb->addr) && b)
        return KRefuseDisp("function beyond a 32-bit PC displacement", ic->ic_code);
      M68MoveAToD(b, p, r, K_ACCLO, K_A0);
      M68MoveImmToD(b, p, r, K_ACCHI, 0);
      KPushPair(b, p, r, psd, K_ACCHI, K_ACCLO);
      break;
    }

    case IC_DIV:  case IC_UDIV:
    case IC_MOD:  case IC_UMOD:
      if (*psd == 1) KPushPair(b, p, r, psd, K_ACCHI, K_ACCLO);
      if (*psd < 2) return KRefuse("divide with fewer than 2 eval-stack operands", ic->ic_code);
      if (KDivMod(b, p, r, psd,
                  ic->ic_code == IC_MOD || ic->ic_code == IC_UMOD,
                  ic->ic_code == IC_DIV || ic->ic_code == IC_MOD))
        return 1;
      break;

    case IC_SHL: case IC_SHR: case IC_USHR: {
      /* THE SAME BRANCHLESS PAIR SHIFT AS arm32, PAID FOR DIFFERENTLY. The algebra is in
       * host/backend/arm32/be_arm32.c; what changes here is that this arm has no shifted
       * operand, so every term is its own instruction and needs its own temporary, and the
       * only registers available are d0-d4. That is what forces the order below: `lo` is
       * copied to SCR1 before anything, because three of the four terms read it and the first
       * shift destroys it.
       *
       * The amount register arrives as a PAIR whose high half is dead, which is where the
       * two intermediate counts (32 - n and n - 32) live -- no fifth register is needed.
       *
       * The select mask is the one sequence that is the SAME on both arms -- `n >> 5` and then
       * a negate -- and it is the same for a reason worth recording: the immediate shift form
       * here holds a count of 1 to 8 only, so the obvious "shift bit 5 up to bit 31 and shift
       * it back arithmetically" is not encodable on m68k at all, and arm32 is written the
       * portable way rather than its own. */
      int lft = ic->ic_code == IC_SHL, arith = ic->ic_code == IC_SHR;
      if (*psd == 1) KPushPair(b, p, r, psd, K_ACCHI, K_ACCLO);
      if (*psd < 2) return KRefuse("shift with fewer than 2 eval-stack operands", ic->ic_code);
      KPopPair(b, p, r, psd, K_SCR0HI, K_SCR0LO);     /* the AMOUNT: d3 = n, d2 is free      */
      KPopPair(b, p, r, psd, K_ACCHI, K_ACCLO);       /* the value: (d0, d1)                 */
      M68AndiL(b, p, r, K_SCR0LO, 63);                                   /* n &= 63          */
      M68MoveDD(b, p, r, K_SCR1, lft ? K_ACCLO : K_ACCHI);               /* the half read 3x */
      M68MoveImmToD(b, p, r, K_SCR0HI, 32);
      M68AddSubDD(b, p, r, K_SCR0HI, K_SCR0LO, 1);                       /* SCR0HI = 32 - n  */
      if (lft) {
        M68ShiftL(b, p, r, K_SH_LS, 1, 0, K_SCR0LO, K_ACCHI);            /* hi <<= n         */
        M68ShiftL(b, p, r, K_SH_LS, 0, 0, K_SCR0HI, K_ACCLO);            /* lo >>= 32-n      */
        M68LogicDD(b, p, r, K_LOG_OR, K_ACCHI, K_ACCLO);
        M68MoveDD(b, p, r, K_SCR0HI, K_SCR0LO);
        M68SubiL(b, p, r, K_SCR0HI, 32);                                 /* SCR0HI = n - 32  */
        M68MoveDD(b, p, r, K_ACCLO, K_SCR1);
        M68ShiftL(b, p, r, K_SH_LS, 1, 0, K_SCR0HI, K_ACCLO);            /* lo <<= n-32      */
        M68LogicDD(b, p, r, K_LOG_OR, K_ACCHI, K_ACCLO);                 /* hi' complete     */
        M68MoveDD(b, p, r, K_ACCLO, K_SCR1);
        M68ShiftL(b, p, r, K_SH_LS, 1, 0, K_SCR0LO, K_ACCLO);            /* lo' = lo << n    */
      } else {
        M68ShiftL(b, p, r, K_SH_LS, 0, 0, K_SCR0LO, K_ACCLO);            /* lo >>= n         */
        M68ShiftL(b, p, r, K_SH_LS, 1, 0, K_SCR0HI, K_ACCHI);            /* hi <<= 32-n      */
        M68LogicDD(b, p, r, K_LOG_OR, K_ACCLO, K_ACCHI);                 /* ACCLO = A        */
        M68MoveDD(b, p, r, K_SCR0HI, K_SCR0LO);
        M68SubiL(b, p, r, K_SCR0HI, 32);                                 /* SCR0HI = n - 32  */
        M68MoveDD(b, p, r, K_ACCHI, K_SCR1);                             /* hi again         */
        if (arith) {
          M68ShiftL(b, p, r, K_SH_AS, 0, 0, K_SCR0HI, K_ACCHI);          /* B = hi >>a n-32  */
          M68LogicDD(b, p, r, K_LOG_EOR, K_ACCHI, K_ACCLO);              /* A ^ B            */
          M68MoveDD(b, p, r, K_SCR0HI, K_SCR0LO);
          M68ShiftL(b, p, r, K_SH_LS, 0, 1, 5, K_SCR0HI);                /* n >> 5           */
          M68NegL(b, p, r, K_SCR0HI);                                    /* sel = 0 or -1    */
          M68LogicDD(b, p, r, K_LOG_AND, K_ACCHI, K_SCR0HI);
          M68LogicDD(b, p, r, K_LOG_EOR, K_ACCLO, K_ACCHI);              /* lo'              */
          M68MoveDD(b, p, r, K_ACCHI, K_SCR1);
          M68ShiftL(b, p, r, K_SH_AS, 0, 0, K_SCR0LO, K_ACCHI);          /* hi' = hi >>a n   */
        } else {
          M68ShiftL(b, p, r, K_SH_LS, 0, 0, K_SCR0HI, K_ACCHI);          /* hi >>= n-32      */
          M68LogicDD(b, p, r, K_LOG_OR, K_ACCLO, K_ACCHI);               /* lo' complete     */
          M68MoveDD(b, p, r, K_ACCHI, K_SCR1);
          M68ShiftL(b, p, r, K_SH_LS, 0, 0, K_SCR0LO, K_ACCHI);          /* hi' = hi >> n    */
        }
      }
      KPushPair(b, p, r, psd, K_ACCHI, K_ACCLO);
      break;
    }

    case IC_EQU_EQU: case IC_NOT_EQU:
    case IC_LESS: case IC_GREATER: case IC_LESS_EQU: case IC_GREATER_EQU:
    case IC_ULESS: case IC_UGREATER: case IC_ULESS_EQU: case IC_UGREATER_EQU: {
      if (*psd == 1) KPushPair(b, p, r, psd, K_ACCHI, K_ACCLO);
      if (*psd < 2) return KRefuse("comparison with fewer than 2 eval-stack operands", ic->ic_code);
      int cond = KPairCmp(b, p, r, psd, ic->ic_code);
      M68Scc(b, p, r, cond, K_ACCLO);
      M68AndiL(b, p, r, K_ACCLO, 1);
      M68MoveImmToD(b, p, r, K_ACCHI, 0);
      KPushPair(b, p, r, psd, K_ACCHI, K_ACCLO);
      break;
    }

    case IC_ADD_EQU: case IC_SUB_EQU: case IC_MUL_EQU:
    case IC_DIV_EQU: case IC_MOD_EQU:
    case IC_AND_EQU: case IC_OR_EQU:  case IC_XOR_EQU:
    case IC_SHL_EQU: case IC_SHR_EQU:
    case IC_FADD_EQU: case IC_FSUB_EQU: case IC_FMUL_EQU: case IC_FDIV_EQU: {
      /* The same shape as arm32's, and for the same two reasons: the arithmetic is RE-ENTERED
       * through the plain binary IC so that `x op= y` and `x = x op y` cannot drift apart, and
       * the lvalue address is PEEKED from the eval stack twice rather than held, because the
       * software divide between the two uses every data register this arm has.
       *
       * WHAT DIFFERS IS WHERE THE ADDRESS IS IN ITS SLOT. The slot is big-endian {hi@+0,
       * lo@+4} and an address is 32 bits, so the pointer is at the slot's +4 -- arm32 reads it
       * at +0. Reading the slot's base here would hand `jsr`/`move` the HIGH half, which is
       * zero, and every compound assignment would write through address 0. */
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
        /* The four F64 forms re-enter the SAME WAY -- the re-entered IC is the plain
         * IC_FADD/FSUB/FMUL/FDIV already in this file, so `f op= g` and `f = f op g` emit
         * the identical fpu sequence by construction. RT_F64 takes KTypedLoad's 64-bit row,
         * the explicit one this arm added rather than falling through a default. */
        case IC_FADD_EQU: bin.ic_code = IC_FADD; break;
        case IC_FSUB_EQU: bin.ic_code = IC_FSUB; break;
        case IC_FMUL_EQU: bin.ic_code = IC_FMUL; break;
        case IC_FDIV_EQU: bin.ic_code = IC_FDIV; break;
        default:         bin.ic_code = IC_SHR; break;   /* `>>=` is ARITHMETIC, as rv64 has it */
      }
      if (*psd == 1) KPushPair(b, p, r, psd, K_ACCHI, K_ACCLO);
      if (*psd < 2)
        return KRefuse("compound assignment without [address, value] on the eval stack",
                       ic->ic_code);
      if (M68LoadDFromDisp(b, p, r, K_SCR1, K_A7, g_slot + 4))
        return KRefuse("the compound assignment's lvalue slot is beyond a 16-bit displacement",
                       ic->ic_code);
      M68MoveDToA(b, p, r, K_SCR2, K_SCR1);               /* ... and into the ADDRESS file */
      if (KTypedLoad(b, p, r, K_ACCLO, K_ACCHI, K_SCR2, 0, pty))
        return KRefuse("compound assignment's load width is not lowered", ic->ic_code);
      KPushPair(b, p, r, psd, K_ACCHI, K_ACCLO);          /* [addr, rhs, value]            */
      if (M68LoadDFromDisp(b, p, r, K_SCR0HI, K_A7, g_slot) ||
          M68LoadDFromDisp(b, p, r, K_SCR0LO, K_A7, g_slot + 4))
        return KRefuse("the compound assignment's rhs slot is beyond a 16-bit displacement",
                       ic->ic_code);
      KPushPair(b, p, r, psd, K_SCR0HI, K_SCR0LO);        /* [addr, rhs, value, rhs]       */
      if (KEmitOneIC(cc, &bin, buf, pptr, prip, psd, pcf, data_base, is_function, has_call))
        return 1;                                         /* it printed its own reason     */
      KPopPair(b, p, r, psd, K_ACCHI, K_ACCLO);           /* [addr, rhs], result in ACC    */
      if (M68LoadDFromDisp(b, p, r, K_SCR1, K_A7, g_slot + 4))
        return KRefuse("the compound assignment's lvalue slot is beyond a 16-bit displacement",
                       ic->ic_code);
      M68MoveDToA(b, p, r, K_SCR2, K_SCR1);
      if (KTypedStore(b, p, r, K_ACCLO, K_ACCHI, K_SCR2, 0, pty))
        return KRefuse("compound assignment's store width is not lowered", ic->ic_code);
      if (M68LeaDisp(b, p, r, K_A7, K_A7, 2 * g_slot))
        return KRefuse("the compound assignment's two slots are beyond a 16-bit displacement",
                       ic->ic_code);
      *psd -= 2;
      KPushPair(b, p, r, psd, K_ACCHI, K_ACCLO);          /* an assignment IS a value      */
      break;
    }

    case IC_PP_: case IC_MM_: case IC__PP: case IC__MM: {
      /* The address arrives in the accumulator UNPUSHED, and on this arm that means the
       * accumulator's LOW half -- then it has to cross into the address file before anything
       * can be loaded through it. `step` is a POINTER step, added as a PAIR so that a ++ which
       * crosses 2^32 carries. */
      I64 step = ic->ic_data ? ic->ic_data : 1;
      I64 delta = (ic->ic_code == IC_MM_ || ic->ic_code == IC__MM) ? -step : step;
      int post = (ic->ic_code == IC__PP || ic->ic_code == IC__MM);
      M68MoveDToA(b, p, r, K_SCR2, K_ACCLO);
      if (KTypedLoad(b, p, r, K_SCR0LO, K_SCR0HI, K_SCR2, 0, pty))
        return KRefuse("++/--: the target's load width is not lowered", ic->ic_code);
      M68MoveDD(b, p, r, K_ACCHI, K_SCR0HI);
      M68MoveDD(b, p, r, K_ACCLO, K_SCR0LO);
      KMovImm64(b, p, r, K_SCR3HI, K_SCR3LO, delta);
      M68AddSubDD(b, p, r, K_ACCLO, K_SCR3LO, 0);         /* add.l  : sets X               */
      M68AddSubXDD(b, p, r, K_ACCHI, K_SCR3HI, 0);        /* addx.l : consumes it          */
      if (KTypedStore(b, p, r, K_ACCLO, K_ACCHI, K_SCR2, 0, pty))
        return KRefuse("++/--: the target's store width is not lowered", ic->ic_code);
      if (post) {                                         /* ... and yield the OLD value   */
        M68MoveDD(b, p, r, K_ACCHI, K_SCR0HI);
        M68MoveDD(b, p, r, K_ACCLO, K_SCR0LO);
      }
      KPushPair(b, p, r, psd, K_ACCHI, K_ACCLO);
      break;
    }

    case IC_PC:
      /* `$$` -- this instruction's run-time address. `lea d(pc),an` measures from the
       * extension word, so the displacement for `*r` is not zero and M68LeaPC works it out;
       * the result then has to cross from the ADDRESS file to the data file, which is the
       * split-class detour again. */
      if (M68LeaPC(b, p, r, K_A0, *r) && b)
        return KRefuseDisp("`$$` beyond a 32-bit PC displacement", ic->ic_code);
      M68MoveAToD(b, p, r, K_ACCLO, K_A0);
      M68MoveImmToD(b, p, r, K_ACCHI, 0);
      KPushPair(b, p, r, psd, K_ACCHI, K_ACCLO);
      break;

    case IC_CHAIN_CMP: {
      /* One link of HolyC's `a < b < c` == (a<b) && (b<c). The link's boolean AND `b` are left
       * on the eval stack, because `b` is the next link's left operand.
       *
       * `b` IS COPIED OUT BEFORE THE COMPARISON, for the same reason as on arm32 and with a
       * second one here: KPairCmp computes the 64-bit relation by SUBTRACTING in place, so it
       * destroys one of its operands outright, and which one depends on whether the relation
       * is a swapped form. d5:d6 are the two data registers no role claims -- this arm has
       * eight of them, where arm32's spare pair had to come out of the argument registers. */
      if (*psd == 1) KPushPair(b, p, r, psd, K_ACCHI, K_ACCLO);
      if (*psd < 2)
        return KRefuse("chained comparison with fewer than 2 eval-stack operands", ic->ic_code);
      if (M68LoadDFromDisp(b, p, r, K_SCR3HI, K_A7, 0) ||
          M68LoadDFromDisp(b, p, r, K_SCR3LO, K_A7, 4))
        return KRefuse("chained comparison's middle operand is beyond a 16-bit displacement",
                       ic->ic_code);
      { int cond = KPairCmp(b, p, r, psd, (U8)ic->ic_data);
        if (cond < 0)
          return KRefuse("chained comparison whose relation is not a comparison", ic->ic_code);
        M68Scc(b, p, r, cond, K_ACCLO);               /* 0x00 or 0xFF in the LOW BYTE only */
        M68AndiL(b, p, r, K_ACCLO, 1);                /* ... so the rest is cleared here   */
        M68MoveImmToD(b, p, r, K_ACCHI, 0); }
      KPushPair(b, p, r, psd, K_ACCHI, K_ACCLO);      /* the link's result            */
      M68MoveDD(b, p, r, K_ACCHI, K_SCR3HI);
      M68MoveDD(b, p, r, K_ACCLO, K_SCR3LO);
      KPushPair(b, p, r, psd, K_ACCHI, K_ACCLO);      /* ... and b, for the next link */
      break;
    }

    case IC_BR_ZERO: case IC_BR_NOT_ZERO: {
      CLabel *lb = (CLabel *)ic->ic_data;
      if (!lb) return KRefuse("branch with no label", ic->ic_code);
      if (*psd > 0) KPopPair(b, p, r, psd, K_ACCHI, K_ACCLO);
      lb->sd = *psd; lb->sd_set = true;
      M68MoveDD(b, p, r, K_SCR1, K_ACCHI);
      M68LogicDD(b, p, r, K_LOG_OR, K_SCR1, K_ACCLO);
      { int rcb = M68BranchL(b, p, r, ic->ic_code == IC_BR_ZERO ? KC_EQ : KC_NE, lb->addr);
        if (b && rcb) return KRefuseDisp("branch beyond a 32-bit displacement", ic->ic_code); }
      break;
    }

    case IC_BR_EQU_EQU: case IC_BR_NOT_EQU:
    case IC_BR_LESS: case IC_BR_GREATER_EQU:
    case IC_BR_GREATER: case IC_BR_LESS_EQU: {
      /* The same pair comparison, with the condition spent on the branch. */
      CLabel *lb = (CLabel *)ic->ic_data;
      if (!lb) return KRefuse("compare-and-branch with no label", ic->ic_code);
      if (ic->ic_flags & ICF_CMP_IMM) {
        if (*psd >= 1) KPopPair(b, p, r, psd, K_ACCHI, K_ACCLO);
        KMovImm64(b, p, r, K_SCR0HI, K_SCR0LO, ic->arg2.disp);
        KPushPair(b, p, r, psd, K_ACCHI, K_ACCLO);
        KPushPair(b, p, r, psd, K_SCR0HI, K_SCR0LO);
      } else if (*psd == 1) {
        M68MoveDD(b, p, r, K_SCR0HI, K_ACCHI);
        M68MoveDD(b, p, r, K_SCR0LO, K_ACCLO);
        KPopPair(b, p, r, psd, K_ACCHI, K_ACCLO);
        KPushPair(b, p, r, psd, K_ACCHI, K_ACCLO);
        KPushPair(b, p, r, psd, K_SCR0HI, K_SCR0LO);
      } else if (*psd < 2) {
        return KRefuse("compare-and-branch with an empty eval stack", ic->ic_code);
      }
      U8 as_cmp = ic->ic_code == IC_BR_EQU_EQU    ? IC_EQU_EQU
                : ic->ic_code == IC_BR_NOT_EQU    ? IC_NOT_EQU
                : ic->ic_code == IC_BR_LESS       ? IC_LESS
                : ic->ic_code == IC_BR_GREATER    ? IC_GREATER
                : ic->ic_code == IC_BR_LESS_EQU   ? IC_LESS_EQU
                                                  : IC_GREATER_EQU;
      int cond = KPairCmp(b, p, r, psd, as_cmp);
      lb->sd = *psd; lb->sd_set = true;
      { int rcb = M68BranchL(b, p, r, cond, lb->addr);
        if (b && rcb) return KRefuseDisp("branch beyond a 32-bit displacement", ic->ic_code); }
      break;
    }

    default:
      return KRefuse("no lowering yet for", ic->ic_code);
  }
  return 0;
}

/* ── THE asm{} TEXT ASSEMBLER (docs/SELF_HOST_PER_ISA.md section 9, T2) ─────────────────────
 *
 * One GNU-syntax (MIT: source first) 68040 statement in, its bytes out: the families with a
 * general effective address through M68AsmEaForms, the rest through the encoders above. Both have
 * catalog rows `make encoder-check` holds against m68k-elf-as, and `make m68k-ea-check` compares
 * the first with it over every size and mode.
 * Registers may be written with or without `%`. A branch MUST name its size (.s, .w or .l):
 * GNU relaxes an unsized one, and a body whose bytes depend on a relaxation choice the
 * assembler made silently is the m68k reach bug (m68k-pc-displacement-reach) waiting to recur.
 * `make isa-table-check` runs every row of tests/isa/m68k.tsv through this. */
/* THE KIND IS THE EA MODE'S BIT NUMBER, in the encoding's own order: kinds 0..6 are the mode field
 * itself and 7..11 are mode 7's register field plus 7, so an EA class is a mask over kinds
 * (M68C_*) and the 6-bit field is computed, not looked up. */
enum { M68E_D, M68E_A, M68E_AIND, M68E_POST, M68E_PRE, M68E_DISP, M68E_IDX, M68E_ABSW, M68E_ABSL,
       M68E_PCD, M68E_PCX, M68E_IMM, M68E_FP, M68E_OTHER };
typedef struct {
  int kind, reg;
  I64 v;            /* displacement, absolute address or immediate */
  U32 xw;           /* IDX, PCX: the brief extension word without its displacement */
  char pc[96];      /* PCD, PCX: the target's text, empty when v is a literal displacement */
} M68Op;
static int M68AsmRegName(const char *s, int *kind, int *reg) {
  if (*s == '%') s++;
  if (AsmTextEq(s, "sp")) { *kind = M68E_A; *reg = 7; return 1; }
  if (AsmTextEq(s, "fp")) { *kind = M68E_A; *reg = 6; return 1; }   /* GNU: fp is a6 */
  char c = (char)tolower((unsigned char)s[0]);
  if ((c == 'd' || c == 'a') && s[1] >= '0' && s[1] <= '7' && !s[2]) {
    *kind = c == 'd' ? M68E_D : M68E_A; *reg = s[1] - '0'; return 1;
  }
  if (c == 'f' && (s[1] == 'p' || s[1] == 'P') && s[2] >= '0' && s[2] <= '7' && !s[3]) {
    *kind = M68E_FP; *reg = s[2] - '0'; return 1;
  }
  return 0;
}
static int M68AsmAReg(const char *s, int *reg) { int k; return M68AsmRegName(s, &k, reg) && k == M68E_A; }
/* `Xn`, `Xn.w`, `Xn.l`, each with an optional `*1|2|4|8`: the brief extension word's top byte.
 * Unsized is .l, as GNU reads it. */
static int M68AsmIndex(char *s, U32 *xw) {
  int k, n;
  U32 scale = 0, lng = 1;
  char *q = strchr(s, '*');
  if (q) {
    if (q[1] == '1') scale = 0; else if (q[1] == '2') scale = 1;
    else if (q[1] == '4') scale = 2; else if (q[1] == '8') scale = 3; else return 0;
    if (q[2]) return 0;
    *q = 0;
  }
  q = strchr(s, '.');
  if (q) {
    if (AsmTextEq(q, ".w")) lng = 0; else if (!AsmTextEq(q, ".l")) return 0;
    *q = 0;
  }
  if (!M68AsmRegName(s, &k, &n) || k > M68E_A) return 0;
  *xw = ((U32)k << 15) | ((U32)n << 12) | (lng << 11) | (scale << 9);
  return 1;
}
/* An absolute address: `.w` or `.l` as written, else the short form when its sign extension is
 * the address, as GNU picks. A `.w` that does not reach is refused. */
static int M68AsmAbs(const char *num, const char *suf, M68Op *o) {
  if (!AsmTextNum(num, &o->v) || o->v < -0x80000000LL || o->v > 0xFFFFFFFFLL) return 0;
  I64 a = o->v & 0xFFFFFFFFLL;
  int fits = a < 0x8000 || a >= 0xFFFF8000LL;
  o->v = a;
  if (!*suf) o->kind = fits ? M68E_ABSW : M68E_ABSL;
  else if (AsmTextEq(suf, ".l")) o->kind = M68E_ABSL;
  else if (AsmTextEq(suf, ".w") && fits) o->kind = M68E_ABSW;
  else return 0;
  return 1;
}
static int M68AsmOp(const char *s0, M68Op *o) {
  char s[96], *part[3], *par, *q;
  int np = 0, i = 0, pc;
  memset(o, 0, sizeof *o);
  if (strlen(s0) >= sizeof s) return 0;
  snprintf(s, sizeof s, "%s", s0);
  size_t L = strlen(s);
  if (M68AsmRegName(s, &o->kind, &o->reg)) return 1;
  if (s[0] == '#') { o->kind = M68E_IMM; return AsmTextNum(s + 1, &o->v); }
  par = strchr(s, '(');
  if (!par) {                                     /* 0x1000, 0x1000.w, 0x1000.l; else a name */
    q = strchr(s, '.');
    if (s[0] >= '0' && s[0] <= '9') {
      char num[96];
      snprintf(num, sizeof num, "%s", s);
      if (q) num[q - s] = 0;
      return M68AsmAbs(num, q ? q : "", o);
    }
    o->kind = M68E_OTHER;
    return 1;
  }
  if (s[0] == '-' && par == s + 1 && s[L - 1] == ')') {            /* -(%aN) */
    s[L - 1] = 0; o->kind = M68E_PRE; return M68AsmAReg(s + 2, &o->reg);
  }
  if (par == s && L > 3 && s[L - 1] == '+' && s[L - 2] == ')') {   /* (%aN)+ */
    s[L - 2] = 0; o->kind = M68E_POST; return M68AsmAReg(s + 1, &o->reg);
  }
  q = strchr(par, ')');
  if (q && par == s && q[1] == '.') {                              /* (0x1000).w */
    *q = 0;
    return M68AsmAbs(s + 1, q + 1, o);
  }
  if (!q || q[1]) { o->kind = M68E_OTHER; return 1; }              /* (%a1):(%a2) and the like */
  /* d(%aN), (d,%aN), and either with an index; %pc for %aN */
  *q = 0;
  *par = 0;
  if (par != s) part[np++] = s;
  for (q = par + 1; q;) {
    if (np == 3) return 0;
    while (*q == ' ') q++;
    part[np++] = q;
    q = strchr(q, ',');
    if (q) *q++ = 0;
  }
  if (np == 1) {
    if (M68AsmAReg(part[0], &o->reg)) { o->kind = M68E_AIND; return 1; }
    return M68AsmAbs(part[0], "", o);                              /* (0x1000) */
  }
  if (!M68AsmAReg(part[0], &o->reg) && !AsmTextEq(part[0], "%pc") && !AsmTextEq(part[0], "pc")) {
    i = 1;                                                         /* a displacement comes first */
    if (!AsmTextNum(part[0], &o->v)) snprintf(o->pc, sizeof o->pc, "%s", part[0]);
  }
  pc = AsmTextEq(part[i], "%pc") || AsmTextEq(part[i], "pc");
  if (!pc && (!M68AsmAReg(part[i], &o->reg) || o->pc[0])) return 0;
  if (np > i + 2) return 0;
  if (np == i + 2) {
    if (!M68AsmIndex(part[i + 1], &o->xw)) return 0;
    o->kind = pc ? M68E_PCX : M68E_IDX;
    return 1;
  }
  o->kind = pc ? M68E_PCD : M68E_DISP;
  if (pc && (q = strrchr(o->pc, '.')) && AsmTextEq(q, ".l")) o->kind = M68E_OTHER;  /* lea (t.l,%pc) */
  if (!pc && !o->v) o->kind = M68E_AIND;          /* 0(%aN) is (%aN), as GNU encodes it */
  return 1;
}
/* The 6-bit EA field of an operand with NO extension word, or -1. */
static int M68AsmEaNoExt(const M68Op *o) {
  switch (o->kind) {
    case M68E_D: return EA_D(o->reg);
    case M68E_A: return EA_A(o->reg);
    case M68E_AIND: return EA_AIND(o->reg);
    case M68E_POST: return 0x18 | o->reg;
    case M68E_PRE: return 0x20 | o->reg;
    default: return -1;
  }
}
static int M68AsmCond(const char *s, int *cond) {
  static const char *const cc[] = { "t", "f", "hi", "ls", "cc", "cs", "ne", "eq",
                                    "vc", "vs", "pl", "mi", "ge", "lt", "gt", "le" };
  for (int i = 0; i < 16; i++) if (AsmTextEq(s, cc[i])) { *cond = i; return 1; }
  if (AsmTextEq(s, "hs")) { *cond = KC_CC; return 1; }
  if (AsmTextEq(s, "lo")) { *cond = KC_CS; return 1; }
  return 0;
}
static int M68AsmCtrlReg(const char *s) {
  if (*s == '%') s++;
  if (AsmTextEq(s, "dfc")) return (int)K_CR_DFC;
  if (AsmTextEq(s, "cacr")) return (int)K_CR_CACR;
  if (AsmTextEq(s, "vbr")) return (int)K_CR_VBR;
  return -1;
}
#define M68_ASM_FAIL(...) do { snprintf(err, errcap, __VA_ARGS__); return -1; } while (0)

/* EA classes: masks over the kinds above. */
enum { M68C_ALL = 0xFFF, M68C_DATA = 0xFFD, M68C_ALT = 0x1FF, M68C_DALT = 0x1FD, M68C_MALT = 0x1FC,
       M68C_CTL = 0x7E4, M68C_CALT = 0x1E4, M68C_DN = 0x001, M68C_AN = 0x002 };
static int M68AsmIs(const M68Op *o, int cls) { return o->kind <= M68E_IMM && ((cls >> o->kind) & 1); }
static U32 M68AsmEa(const M68Op *o) {
  return o->kind <= M68E_IDX ? ((U32)o->kind << 3) | (U32)o->reg : 0x38u | (U32)(o->kind - M68E_ABSW);
}

/* One instruction being collected: up to 11 words (the 68040's longest here is 5). */
typedef struct { AsmText *a; U32 w[12]; int n; char sz; char *err; int errcap; } M68Ins;
static void M68InsW(M68Ins *g, I64 w) { if (g->n < 12) g->w[g->n++] = (U32)(w & 0xFFFF); }
/* An immediate of the instruction's size. A byte's word is the value's low 16 bits, as GNU
 * writes it (#-1 is ffff, #255 is 00ff); the CPU reads the low byte. */
static int M68InsImm(M68Ins *g, I64 v) {
  char *err = g->err; int errcap = g->errcap;
  if (g->sz == 'b' ? v < -128 || v > 255 : g->sz == 'w' ? v < -32768 || v > 65535
                   : v < -0x80000000LL || v > 0xFFFFFFFFLL)
    M68_ASM_FAIL("the immediate does not fit .%c", g->sz);
  if (g->sz == 'l') M68InsW(g, v >> 16);
  M68InsW(g, v);
  return 0;
}
/* The operand's own extension words. A %pc displacement counts from ITS extension word. */
static int M68InsExt(M68Ins *g, const M68Op *o) {
  char *err = g->err; int errcap = g->errcap;
  I64 d = o->v, t;
  if (o->kind == M68E_IMM) return M68InsImm(g, d);
  if (o->pc[0]) {
    if (AsmTextTarget(g->a, o->pc, &t, err, errcap)) return -1;
    d = t - (AsmTextPc(g->a) + 2 * g->n);
  }
  if (o->kind == M68E_DISP || o->kind == M68E_PCD) {
    if (d < -32768 || d > 32767) M68_ASM_FAIL("the displacement does not fit 16 bits");
    M68InsW(g, d);
  } else if (o->kind == M68E_IDX || o->kind == M68E_PCX) {
    if (d < -128 || d > 127) M68_ASM_FAIL("a displacement with an index is -128..127");
    M68InsW(g, o->xw | (U32)(d & 0xFF));
  } else if (o->kind == M68E_ABSW) M68InsW(g, d);
  else if (o->kind == M68E_ABSL) { M68InsW(g, d >> 16); M68InsW(g, d); }
  return 0;
}
/* A movem register list, %d0-%d3/%a0/%a6, as the mask with d0 at bit 0. 0 if it is not one. */
static U32 M68AsmRegList(const char *s0) {
  char s[96], *p = s, *q, *dash;
  U32 m = 0;
  int k, r, k2, r2, last;
  if (strlen(s0) >= sizeof s) return 0;
  snprintf(s, sizeof s, "%s", s0);
  while (p) {
    q = strchr(p, '/');
    if (q) *q++ = 0;
    dash = strchr(p, '-');
    if (dash) *dash++ = 0;
    if (!M68AsmRegName(p, &k, &r) || k > M68E_A) return 0;
    r += 8 * k;
    last = r;
    if (dash) {
      if (!M68AsmRegName(dash, &k2, &r2) || k2 > M68E_A) return 0;
      last = r2 + 8 * k2;
      if (last < r) return 0;
    }
    for (; r <= last; r++) m |= 1u << r;
    p = q;
  }
  return m;
}
/* "Dh:Dl" or "Dl" (then *hi = *lo). 2 or 1 registers read, 0 if neither. */
static int M68AsmDPair(const char *s0, int *hi, int *lo) {
  char s[48], *c;
  int k;
  if (strlen(s0) >= sizeof s) return 0;
  snprintf(s, sizeof s, "%s", s0);
  c = strchr(s, ':');
  if (!c) { if (!M68AsmRegName(s, &k, lo) || k != M68E_D) return 0; *hi = *lo; return 1; }
  *c++ = 0;
  if (!M68AsmRegName(s, &k, hi) || k != M68E_D || !M68AsmRegName(c, &k, lo) || k != M68E_D) return 0;
  return 2;
}

/* The families with a general effective address: every size and mode the 68040 has for them,
 * collected into g. 1: encoded. 0: not one of these mnemonics, or not these operands (the caller
 * goes on). -1: refused, err set. GNU's own choices are followed (add #1..8 is addq, add #n is
 * addi, move.l #n,Dn is moveq when it fits, cmp #n is cmpi, 0(An) is (An)), because
 * tests/scripts/check_m68k_ea.py holds every accepted form to m68k-elf-as's bytes. NOT followed: a
 * mnemonic without its size, which GNU reads as .w -- here it is refused, by name. */
static int M68AsmEaForms(M68Ins *g, const char *mn, const char *b, int n, char **op, M68Op *s, M68Op *d) {
#define IS(m) (!strcmp(b, m))
#define X(o) do { if (M68InsExt(g, (o))) return -1; } while (0)
#define SIZED(want) do { if (!g->sz) M68_ASM_FAIL("%s must name its size: %s", mn, want); \
    if (!strchr(want, g->sz)) M68_ASM_FAIL("%s has only these sizes: %s", b, want); } while (0)
#define NOBYTE(o) do { if (g->sz == 'b' && (o)->kind == M68E_A) \
    M68_ASM_FAIL("an address register has no byte size"); } while (0)
  char *err = g->err; int errcap = g->errcap;
  char sz = g->sz;
  U32 zf = sz == 'b' ? 0 : sz == 'w' ? 0x40 : 0x80, m, w;
  int hi, lo, k, two = n == 2, sub = b[0] == 's';
  I64 t;
  /* the status register, whole (supervisor) or its low byte */
  if (IS("move") && two && sz == 'w') {
    int from = AsmTextEq(op[0], "%sr") ? 0x40C0 : AsmTextEq(op[0], "%ccr") ? 0x42C0 : 0;
    int to = AsmTextEq(op[1], "%sr") ? 0x46C0 : AsmTextEq(op[1], "%ccr") ? 0x44C0 : 0;
    if (from && M68AsmIs(d, M68C_DALT)) { M68InsW(g, from | M68AsmEa(d)); X(d); return 1; }
    if (to && M68AsmIs(s, M68C_DATA)) { M68InsW(g, to | M68AsmEa(s)); X(s); return 1; }
  }
  if (IS("move") || IS("movea")) {
    if (!two || s->kind > M68E_IMM || d->kind > M68E_IMM) return 0;
    SIZED("bwl"); NOBYTE(s); NOBYTE(d);
    if (IS("movea") && d->kind != M68E_A) M68_ASM_FAIL("movea needs an address register destination");
    if (!M68AsmIs(d, M68C_ALT)) M68_ASM_FAIL("%s cannot write its second operand", mn);
    if (sz == 'l' && s->kind == M68E_IMM && d->kind == M68E_D && (I32)s->v >= -128 && (I32)s->v <= 127 &&
        s->v >= -128 && s->v <= 0xFFFFFFFFLL) {                      /* 0xffffffff is -1 */
      M68InsW(g, 0x7000 | (d->reg << 9) | (s->v & 0xFF));
      return 1;
    }
    w = M68AsmEa(d);
    M68InsW(g, (sz == 'b' ? K_SZ_B : sz == 'w' ? K_SZ_W : K_SZ_L) | ((w & 7) << 9) | ((w >> 3) << 6) | M68AsmEa(s));
    X(s); X(d);
    return 1;
  }
  if (IS("add") || IS("sub") || IS("adda") || IS("suba")) {
    if (!two || s->kind > M68E_IMM || d->kind > M68E_IMM) return 0;
    SIZED("bwl"); NOBYTE(s); NOBYTE(d);
    w = sub ? 0x9000 : 0xD000;
    if (b[3] && d->kind != M68E_A) M68_ASM_FAIL("%s needs an address register destination", b);
    if (!b[3] && s->kind == M68E_IMM && s->v >= 1 && s->v <= 8 && M68AsmIs(d, M68C_ALT)) {
      M68InsW(g, 0x5000 | ((s->v & 7) << 9) | (sub << 8) | zf | M68AsmEa(d)); X(d);
    } else if (d->kind == M68E_A) {
      M68InsW(g, w | (d->reg << 9) | (sz == 'l' ? 0x1C0 : 0xC0) | M68AsmEa(s)); X(s);
    } else if (s->kind == M68E_IMM && M68AsmIs(d, M68C_DALT)) {
      M68InsW(g, (sub ? 0x0400 : 0x0600) | zf | M68AsmEa(d)); X(s); X(d);
    } else if (d->kind == M68E_D) { M68InsW(g, w | (d->reg << 9) | zf | M68AsmEa(s)); X(s); }
    else if (s->kind == M68E_D && M68AsmIs(d, M68C_MALT)) {
      M68InsW(g, w | (s->reg << 9) | 0x100 | zf | M68AsmEa(d)); X(d);
    } else M68_ASM_FAIL("one operand of %s must be a register or #immediate", mn);
    return 1;
  }
  if (IS("addi") || IS("subi")) {
    if (!two || s->kind != M68E_IMM || d->kind > M68E_IMM) return 0;
    SIZED("bwl");
    if (!M68AsmIs(d, M68C_DALT)) M68_ASM_FAIL("%s cannot write its second operand", mn);
    M68InsW(g, (sub ? 0x0400 : 0x0600) | zf | M68AsmEa(d)); X(s); X(d);
    return 1;
  }
  if (IS("addq") || IS("subq")) {
    if (!two || s->kind != M68E_IMM) return 0;
    SIZED("bwl"); NOBYTE(d);
    if (s->v < 1 || s->v > 8) M68_ASM_FAIL("%s takes #1..8", mn);
    if (!M68AsmIs(d, M68C_ALT)) M68_ASM_FAIL("%s cannot write its second operand", mn);
    M68InsW(g, 0x5000 | ((s->v & 7) << 9) | (sub << 8) | zf | M68AsmEa(d)); X(d);
    return 1;
  }
  if (IS("addx") || IS("subx")) {
    if (!two || s->kind != d->kind || (s->kind != M68E_D && s->kind != M68E_PRE)) return 0;
    SIZED("bwl");
    M68InsW(g, (sub ? 0x9100 : 0xD100) | (d->reg << 9) | zf | (s->kind == M68E_PRE ? 8 : 0) | s->reg);
    return 1;
  }
  k = IS("and") || IS("andi") ? 0x0200 : IS("or") || IS("ori") ? 0 : IS("eor") || IS("eori") ? 0x0A00 : -1;
  if (k >= 0) {
    int imm = b[strlen(b) - 1] == 'i';
    if (!two) return 0;
    if (s->kind == M68E_IMM && d->kind == M68E_OTHER && (AsmTextEq(op[1], "%ccr") || AsmTextEq(op[1], "%sr"))) {
      SIZED(AsmTextEq(op[1], "%sr") ? "w" : "b");
      M68InsW(g, k | 0x3C | zf); X(s);
      return 1;
    }
    if (s->kind > M68E_IMM || d->kind > M68E_IMM) return 0;
    SIZED("bwl");
    if (s->kind == M68E_IMM && M68AsmIs(d, M68C_DALT)) { M68InsW(g, k | zf | M68AsmEa(d)); X(s); X(d); return 1; }
    if (imm) M68_ASM_FAIL("%s takes #immediate and a data register or memory", mn);
    w = k == 0x0200 ? 0xC000 : k ? 0xB000 : 0x8000;
    if (k == 0x0A00) {        /* eor exists only as eor Dn,<ea> */
      if (s->kind != M68E_D || !M68AsmIs(d, M68C_DALT)) M68_ASM_FAIL("eor takes a data register or #immediate first");
      M68InsW(g, w | (s->reg << 9) | 0x100 | zf | M68AsmEa(d)); X(d);
    } else if (d->kind == M68E_D && M68AsmIs(s, M68C_DATA)) { M68InsW(g, w | (d->reg << 9) | zf | M68AsmEa(s)); X(s); }
    else if (s->kind == M68E_D && M68AsmIs(d, M68C_MALT)) { M68InsW(g, w | (s->reg << 9) | 0x100 | zf | M68AsmEa(d)); X(d); }
    else M68_ASM_FAIL("%s works on data registers, memory and #immediate, one of them not memory", mn);
    return 1;
  }
  if (IS("cmp") || IS("cmpa") || IS("cmpi") || IS("cmpm")) {
    if (!two || s->kind > M68E_IMM || d->kind > M68E_IMM) return 0;
    SIZED("bwl"); NOBYTE(s); NOBYTE(d);
    if (b[3] != 'i' && b[3] != 'm' && d->kind == M68E_A) {
      M68InsW(g, 0xB000 | (d->reg << 9) | (sz == 'l' ? 0x1C0 : 0xC0) | M68AsmEa(s)); X(s);
    } else if (b[3] != 'a' && b[3] != 'm' && s->kind == M68E_IMM && M68AsmIs(d, M68C_DATA) && d->kind != M68E_IMM) {
      M68InsW(g, 0x0C00 | zf | M68AsmEa(d)); X(s); X(d);
    } else if (b[3] != 'a' && b[3] != 'i' && s->kind == M68E_POST && d->kind == M68E_POST)
      M68InsW(g, 0xB108 | (d->reg << 9) | zf | s->reg);
    else if (!b[3] && d->kind == M68E_D) { M68InsW(g, 0xB000 | (d->reg << 9) | zf | M68AsmEa(s)); X(s); }
    else M68_ASM_FAIL("%s compares its SECOND operand, a register (or memory with #immediate)", mn);
    return 1;
  }
  k = IS("neg") ? 0x4400 : IS("negx") ? 0x4000 : IS("not") ? 0x4600 : IS("clr") ? 0x4200 : IS("tst") ? 0x4A00 : 0;
  if (k) {
    if (n != 1 || s->kind > M68E_IMM) return 0;
    SIZED("bwl"); NOBYTE(s);
    if (!M68AsmIs(s, k == 0x4A00 ? M68C_ALL : M68C_DALT)) M68_ASM_FAIL("%s cannot take that operand", mn);
    M68InsW(g, k | zf | M68AsmEa(s)); X(s);
    return 1;
  }
  k = IS("mulu") ? 0xC0C0 : IS("muls") ? 0xC1C0 : IS("divu") || IS("divul") ? 0x80C0 : IS("divs") || IS("divsl") ? 0x81C0 : 0;
  if (k) {
    int div = b[0] == 'd';
    if (!two || !M68AsmIs(s, M68C_DATA)) return 0;
    SIZED(b[4] ? "l" : "wl");
    two = M68AsmDPair(op[1], &hi, &lo);
    if (!two || (two == 2 && sz == 'w'))
      M68_ASM_FAIL("%s takes a data register%s", mn, sz == 'w' ? "" : div ? " or Dr:Dq" : " or Dh:Dl");
    if (sz == 'w') M68InsW(g, k | (lo << 9) | M68AsmEa(s));
    else {
      M68InsW(g, (div ? 0x4C40 : 0x4C00) | M68AsmEa(s));
      M68InsW(g, (lo << 12) | (k & 0x100 ? 0x800 : 0) | (two == 2 && !b[4] ? 0x400 : 0) | (div || two == 2 ? hi : 0));
    }
    X(s);
    return 1;
  }
  k = IS("asl") || IS("asr") ? 0 : IS("lsl") || IS("lsr") ? 1 : IS("roxl") || IS("roxr") ? 2 : IS("rol") || IS("ror") ? 3 : -1;
  if (k >= 0) {
    U32 left = b[strlen(b) - 1] == 'l' ? 0x100 : 0;
    if (n == 1 && M68AsmIs(s, M68C_MALT)) {        /* memory: one bit, a word */
      SIZED("w");
      M68InsW(g, 0xE0C0 | (k << 9) | left | M68AsmEa(s)); X(s);
      return 1;
    }
    if (!two || d->kind != M68E_D || (s->kind != M68E_IMM && s->kind != M68E_D))
      M68_ASM_FAIL("%s takes #1..8 or a data register, then a data register (or one memory word)", mn);
    SIZED("bwl");
    if (s->kind == M68E_IMM && (s->v < 1 || s->v > 8)) M68_ASM_FAIL("an immediate shift is #1..8");
    M68InsW(g, 0xE000 | ((s->kind == M68E_IMM ? s->v & 7 : s->reg) << 9) | left | zf | (s->kind == M68E_D ? 0x20 : 0) | (k << 3) | d->reg);
    return 1;
  }
  k = IS("btst") ? 0 : IS("bchg") ? 0x40 : IS("bclr") ? 0x80 : IS("bset") ? 0xC0 : -1;
  if (k >= 0) {
    if (!two || (s->kind != M68E_IMM && s->kind != M68E_D) || d->kind > M68E_IMM) return 0;
    if (!M68AsmIs(d, k ? M68C_DALT : M68C_DATA) || (s->kind == M68E_IMM && d->kind == M68E_IMM)) M68_ASM_FAIL("%s cannot take that operand", mn);
    if (sz && sz != (d->kind == M68E_D ? 'l' : 'b')) M68_ASM_FAIL("%s is .l on a data register and .b on memory", b);
    if (s->kind == M68E_IMM) {
      if (s->v < 0 || s->v > (d->kind == M68E_D ? 31 : 7)) M68_ASM_FAIL("the bit number is 0..31 in a data register, 0..7 in memory");
      M68InsW(g, 0x0800 | k | M68AsmEa(d)); M68InsW(g, s->v);
    } else M68InsW(g, 0x0100 | (s->reg << 9) | k | M68AsmEa(d));
    g->sz = 'b';
    X(d);
    return 1;
  }
  if (IS("lea") && two && d->kind == M68E_A && M68AsmIs(s, M68C_CTL) && (!sz || sz == 'l')) {
    M68InsW(g, 0x41C0 | (d->reg << 9) | M68AsmEa(s)); X(s);
    return 1;
  }
  k = IS("jsr") ? 0x4E80 : IS("jmp") ? 0x4EC0 : IS("pea") ? 0x4840 : 0;
  if (k && n == 1 && M68AsmIs(s, M68C_CTL) && (!sz || (sz == 'l' && k == 0x4840))) {
    M68InsW(g, k | M68AsmEa(s)); X(s);
    return 1;
  }
  if (IS("tas") && n == 1 && M68AsmIs(s, M68C_DALT) && (!sz || sz == 'b')) { M68InsW(g, 0x4AC0 | M68AsmEa(s)); X(s); return 1; }
  if (b[0] == 's' && n == 1 && (!sz || sz == 'b') && M68AsmIs(s, M68C_DALT) &&
      !IS("shs") && !IS("slo") && M68AsmCond(b + 1, &k)) {     /* GNU spells those two scc and scs */
    M68InsW(g, 0x50C0 | (k << 8) | M68AsmEa(s)); X(s);
    return 1;
  }
  if (b[0] == 'd' && b[1] == 'b' && two && !IS("dblo") && (IS("dbra") || M68AsmCond(b + 2, &k))) {
    if (IS("dbra")) k = KC_F;
    if (s->kind != M68E_D || (sz && sz != 'w')) M68_ASM_FAIL("%s takes a data register and a target", mn);
    if (AsmTextTarget(g->a, op[1], &t, err, errcap)) return -1;
    t -= AsmTextPc(g->a) + 2;
    if (t < -32768 || t > 32767) M68_ASM_FAIL("the target does not reach");
    M68InsW(g, 0x50C8 | (k << 8) | s->reg); M68InsW(g, t);
    return 1;
  }
  if (IS("swap") && n == 1 && s->kind == M68E_D && (!sz || sz == 'w')) { M68InsW(g, 0x4840 | s->reg); return 1; }
  if (IS("ext") && n == 1 && s->kind == M68E_D && (sz == 'w' || sz == 'l')) { M68InsW(g, (sz == 'w' ? 0x4880 : 0x48C0) | s->reg); return 1; }
  if (IS("exg") && two && !sz && s->kind <= M68E_A && d->kind <= M68E_A) {
    if (s->kind == d->kind) M68InsW(g, 0xC140 | (s->reg << 9) | (s->kind == M68E_A ? 8 : 0) | d->reg);
    else if (s->kind == M68E_D) M68InsW(g, 0xC188 | (s->reg << 9) | d->reg);   /* the data register's field is first */
    else M68InsW(g, 0xC188 | (d->reg << 9) | s->reg);
    return 1;
  }
  if (IS("link") && two && s->kind == M68E_A && d->kind == M68E_IMM && sz != 'b') {
    if (!sz) g->sz = d->v < -32768 || d->v > 32767 ? 'l' : 'w';
    if (g->sz == 'w' && (d->v < -32768 || d->v > 32767)) M68_ASM_FAIL("link.w takes -32768..32767");
    M68InsW(g, (g->sz == 'w' ? 0x4E50 : 0x4808) | s->reg); X(d);
    return 1;
  }
  if (IS("unlk") && n == 1 && s->kind == M68E_A && !sz) { M68InsW(g, 0x4E58 | s->reg); return 1; }
  if (IS("trap") && n == 1 && s->kind == M68E_IMM && !sz) {
    if (s->v < 0 || s->v > 15) M68_ASM_FAIL("trap takes #0..15");
    M68InsW(g, 0x4E40 | s->v);
    return 1;
  }
  if (IS("trapv") && !n && !sz) { M68InsW(g, 0x4E76); return 1; }
  if (IS("movem") && two) {
    SIZED("wl");
    zf = sz == 'l' ? 0x40 : 0;
    if ((m = M68AsmRegList(op[0])) && (M68AsmIs(d, M68C_CALT) || d->kind == M68E_PRE)) {
      if (d->kind == M68E_PRE) {                   /* -(An) reads the mask from the other end */
        for (w = 0, k = 0; k < 16; k++) if (m >> k & 1) w |= 0x8000u >> k;
        m = w;
      }
      M68InsW(g, 0x4880 | zf | M68AsmEa(d)); M68InsW(g, m); X(d);
      return 1;
    }
    if ((m = M68AsmRegList(op[1])) && (M68AsmIs(s, M68C_CTL) || s->kind == M68E_POST)) {
      M68InsW(g, 0x4C80 | zf | M68AsmEa(s)); M68InsW(g, m); X(s);
      return 1;
    }
    M68_ASM_FAIL("movem takes a register list and -(%%aN), or (%%aN)+ and a list, or other memory");
  }
  return 0;
#undef IS
#undef X
#undef SIZED
#undef NOBYTE
}
/* Encode through M68AsmEaForms: its return value, and the words to the buffer. The one place
 * that packs what those families collected; M68Catalog runs a row of each family through here. */
static int M68AsmGen(U8 *b, U8 **p, I64 *r, AsmText *a, const char *mn, const char *base, char sz,
                     int n, char **op, M68Op *s, M68Op *d, char *err, int errcap) {
  M68Ins g = { a, { 0 }, 0, sz, err, errcap };
  int rc = M68AsmEaForms(&g, mn, base, n, op, s, d);
  if (rc == 1) for (int i = 0; i < g.n; i++) M68W(b, p, r, g.w[i]);
  return rc;
}
/* mnemonic and size suffix: base in lower case, *sz 0 when none is written */
static int M68AsmMnemonic(const char *mn, char *base, char *sz) {
  snprintf(base, 16, "%s", mn);
  for (char *q = base; *q; q++) *q = (char)tolower((unsigned char)*q);
  char *dot = strchr(base, '.');
  *sz = 0;
  if (dot) { *sz = dot[1]; if (!dot[1] || dot[2]) return 0; *dot = 0; }
  return 1;
}
static int M68AsmGenText(U8 *b, U8 **p, I64 *r, const char *text) {
  char st[96], why[200], base[16], sz, *mn, *op[4];
  M68Op o0 = { 0 }, o1 = { 0 };
  snprintf(st, sizeof st, "%s", text);
  int n = AsmTextSplit(st, &mn, op, 4);
  if (n < 0 || n > 2 || !M68AsmMnemonic(mn, base, &sz)) return 1;
  if ((n > 0 && !M68AsmOp(op[0], &o0)) || (n > 1 && !M68AsmOp(op[1], &o1))) return 1;
  return M68AsmGen(b, p, r, NULL, mn, base, sz, n, op, &o0, &o1, why, sizeof why) != 1;
}
static int M68AsmStmt(AsmText *a, char *stmt, U8 *out, char *err, int errcap) {
  char *mn, *op[4];
  int n = AsmTextSplit(stmt, &mn, op, 4);
  if (n < 0) M68_ASM_FAIL("too many operands");
  U8 *p = out;
  I64 r = AsmTextPc(a), t = 0;
  int rc = 0, cond;
  M68Op o0 = { 0 }, o1 = { 0 };
  if (n >= 1 && !M68AsmOp(op[0], &o0)) M68_ASM_FAIL("bad operand '%s'", op[0]);
  if (n >= 2 && !M68AsmOp(op[1], &o1)) M68_ASM_FAIL("bad operand '%s'", op[1]);
  char base[16], sz;
  if (!M68AsmMnemonic(mn, base, &sz)) M68_ASM_FAIL("bad size suffix in '%s'", mn);
#define B out, &p, &r
#define IS(m, k) (!strcmp(base, m) && n == (k))
#define D0 (o0.kind == M68E_D)
#define D1 (o1.kind == M68E_D)
  rc = M68AsmGen(B, a, mn, base, sz, n, op, &o0, &o1, err, errcap);
  if (rc < 0) return -1;
  if (rc) return (int)(p - out);
  if (IS("rts", 0) && !sz) M68Rts(B);
  else if (IS("nop", 0) && !sz) M68Nop(B);
  else if (IS("illegal", 0) && !sz) M68Illegal(B);
  else if (IS("stop", 1) && o0.kind == M68E_IMM && !sz) M68Stop(B, (U32)o0.v);
  else if (IS("pflush", 1) && o0.kind == M68E_AIND && !sz) M68PflushInd(B, o0.reg);
  else if (IS("cpusha", 1) && !sz && o0.kind == M68E_OTHER && M68AsmCaches(op[0]) >= 0)
    M68CpushA(B, (U32)M68AsmCaches(op[0]));
  else if (n == 1 && (base[0] == 'b') && (sz == 's' || sz == 'w' || sz == 'l') &&
           (!strcmp(base, "bra") || !strcmp(base, "bsr") || M68AsmCond(base + 1, &cond))) {
    if (!strcmp(base, "bra")) cond = KC_T;
    else if (!strcmp(base, "bsr")) cond = KC_F;   /* the F slot of Bcc is BSR */
    else if (cond == KC_T || cond == KC_F) M68_ASM_FAIL("bt/bf are not branches (bra, bsr)");
    if (AsmTextTarget(a, op[0], &t, err, errcap)) return -1;
    rc = sz == 's' ? M68BranchS(B, cond, t) : sz == 'w' ? M68Branch(B, cond, t) : M68BranchL(B, cond, t);
  } else if (n == 1 && !sz && base[0] == 'b') M68_ASM_FAIL("a branch must name its size: %s.s, %s.w or %s.l", mn, mn, mn);
  else if (n == 1 && D0 && !sz && !strncmp(base, "fs", 2) &&
           (!strcmp(base + 2, "olt") || !strcmp(base + 2, "ne") || !strcmp(base + 2, "eq") ||
            !strcmp(base + 2, "ogt") || !strcmp(base + 2, "oge") || !strcmp(base + 2, "ole"))) {
    const char *c = base + 2;
    rc = M68FScc(B, o0.reg, !strcmp(c, "olt") ? K_FPCC_OLT : !strcmp(c, "ne") ? K_FPCC_NE :
                            !strcmp(c, "eq") ? K_FPCC_EQ : !strcmp(c, "ogt") ? K_FPCC_OGT :
                            !strcmp(c, "oge") ? K_FPCC_OGE : K_FPCC_OLE);
  }
  else if (IS("extb", 1) && D0 && sz == 'l') M68ExtbL(B, o0.reg);
  else if (IS("moveq", 2) && !sz && o0.kind == M68E_IMM && D1) {
    if (o0.v < -128 || o0.v > 127) M68_ASM_FAIL("moveq takes -128..127");
    M68MoveImmToD(B, o1.reg, (U32)o0.v);
  }
  else if (IS("movec", 2) && !sz && o0.kind == M68E_OTHER && M68AsmCtrlReg(op[0]) >= 0 && D1)
    M68MovecToD(B, (U32)M68AsmCtrlReg(op[0]), o1.reg);
  else if (IS("movec", 2) && !sz && D0 && o1.kind == M68E_OTHER && M68AsmCtrlReg(op[1]) >= 0)
    M68MovecFromD(B, o0.reg, (U32)M68AsmCtrlReg(op[1]));
  else if (IS("cas", 3) && sz == 'b' && D0 && D1) {
    M68Op o2; if (!M68AsmOp(op[2], &o2) || o2.kind != M68E_AIND) M68_ASM_FAIL("cas.b Dc,Du,(An)");
    M68CasB(B, o0.reg, o1.reg, o2.reg);
  } else if (IS("cas2", 3) && sz == 'l') {
    int dc1, dc2, du1, du2, a1, a2, k1, k2, k3, k4;
    char x[3][48]; for (int i = 0; i < 3; i++) snprintf(x[i], sizeof x[i], "%s", op[i]);
    char *c0 = strchr(x[0], ':'), *c1 = strchr(x[1], ':'), *c2 = strchr(x[2], ':');
    if (!c0 || !c1 || !c2) M68_ASM_FAIL("cas2.l Dc1:Dc2,Du1:Du2,(Rn1):(Rn2)");
    *c0 = *c1 = *c2 = 0;
    M68Op p1, p2;
    if (!M68AsmRegName(x[0], &k1, &dc1) || !M68AsmRegName(c0 + 1, &k2, &dc2) || !M68AsmRegName(x[1], &k3, &du1) ||
        !M68AsmRegName(c1 + 1, &k4, &du2) || k1 || k2 || k3 || k4 || !M68AsmOp(x[2], &p1) || !M68AsmOp(c2 + 1, &p2) ||
        p1.kind != M68E_AIND || p2.kind != M68E_AIND)
      M68_ASM_FAIL("cas2.l takes data registers and (An):(An)");
    a1 = p1.reg; a2 = p2.reg;
    M68Cas2L(B, dc1, dc2, du1, du2, a1, a2);
  } else if (IS("lea", 2) && o1.kind == M68E_A) {
      /* (target.l,%pc): the full-format PC form, always 32-bit (M68LeaPC) */
      char x[96]; snprintf(x, sizeof x, "%s", op[0]);
      size_t L = strlen(x);
      const char *suf = ".l,%pc)";
      size_t sl = strlen(suf);
      if (L <= sl + 1 || x[0] != '(' || strcasecmp(x + L - sl, suf)) M68_ASM_FAIL("lea takes a memory address, not a register, #immediate, (%%aN)+ or -(%%aN)");
      x[L - sl] = 0;
      if (AsmTextTarget(a, x + 1, &t, err, errcap)) return -1;
      rc = M68LeaPC(B, o1.reg, t);
  }
  /* floating point */
  else if (IS("fmove", 2) && sz == 'l' && D0 && o1.kind == M68E_FP) M68FpFromEa(B, K_FMT_L, K_FOP_MOVE, o1.reg, EA_D(o0.reg));
  else if (IS("fmove", 2) && sz == 'l' && o0.kind == M68E_FP && D1) M68FpToEa(B, K_FMT_L, o0.reg, EA_D(o1.reg));
  else if (IS("fmove", 2) && sz == 'l' && o0.kind == M68E_IMM && AsmTextEq(op[1], "%fpcr")) M68FpSetRound(B, (U32)o0.v);
  else if (IS("fmove", 2) && sz == 'l' && AsmTextEq(op[0], "%fpcr") && D1) M68FpCtl(B, 1, EA_D(o1.reg));
  else if (IS("fmove", 2) && sz == 'd' && o0.kind == M68E_DISP && o1.kind == M68E_FP) rc = M68FpMemD(B, o1.reg, o0.reg, o0.v, 0);
  else if (IS("fmove", 2) && sz == 'd' && o0.kind == M68E_FP && o1.kind == M68E_DISP) rc = M68FpMemD(B, o0.reg, o1.reg, o1.v, 1);
  else if (IS("fmove", 2) && sz == 'd' && o0.kind == M68E_FP && M68AsmEaNoExt(&o1) >= 0 && o1.kind >= M68E_AIND)
    M68FpToEa(B, K_FMT_D, o0.reg, M68AsmEaNoExt(&o1));
  else if (IS("fmove", 2) && sz == 'd' && o1.kind == M68E_FP && M68AsmEaNoExt(&o0) >= 0 && o0.kind >= M68E_AIND)
    M68FpFromEa(B, K_FMT_D, K_FOP_MOVE, o1.reg, M68AsmEaNoExt(&o0));
  else if (IS("fscale", 2) && sz == 'l' && o0.kind == M68E_IMM && o1.kind == M68E_FP) M68FpScale(B, o1.reg, o0.v);
  else if (n == 2 && sz == 'x' && o0.kind == M68E_FP && o1.kind == M68E_FP) {
    static const struct { const char *mn; int op; } f[] = {
      { "fadd", K_FOP_ADD }, { "fsub", K_FOP_SUB }, { "fmul", K_FOP_MUL }, { "fdiv", K_FOP_DIV },
      { "fmod", K_FOP_FMOD }, { "fabs", K_FOP_ABS }, { "fintrz", K_FOP_INTRZ }, { "fcmp", K_FOP_CMP },
      { "fsqrt", K_FOP_SQRT }, { "fmove", K_FOP_MOVE },
    };
    int k = -1;
    for (unsigned i = 0; i < sizeof f / sizeof f[0]; i++) if (!strcmp(base, f[i].mn)) k = f[i].op;
    if (k < 0) M68_ASM_FAIL("no m68k FP encoder for %s", mn);
    M68FpRR(B, k, o0.reg, o1.reg);
  }
  else M68_ASM_FAIL("no m68k encoder for this form (%s with %d operand(s))", mn, n);
#undef D0
#undef D1
#undef IS
#undef B
  if (rc) M68_ASM_FAIL("the operand is out of range for %s", mn);
  return (int)(p - out);
}

const TargetBackend m68k_backend = {
  /*name*/              "m68k",
  /*begin_compile*/     KBeginCompile,
  /*begin_pass*/        KBeginPass,
  /*emit_expr_prologue*/KEmitExprPrologue,
  /*emit_helpers*/      KEmitHelpers,
  /*emit_one_ic*/       KEmitOneIC,
  /*emit_catalog*/      M68Catalog,
  /*asm_stmt*/          M68AsmStmt,
};
