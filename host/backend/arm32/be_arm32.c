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
#include <stdio.h>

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
static void A32MovImm(U8 *b, U8 **p, I64 *r, int rd, U32 v) {
  int f = A32Imm12(v);
  if (f >= 0) { A32W(b, p, r, 0xE3A00000u | ((U32)rd << 12) | (U32)f); return; }
  int fn = A32Imm12(~v);
  if (fn >= 0) { A32W(b, p, r, 0xE3E00000u | ((U32)rd << 12) | (U32)fn); return; }  /* mvn */
  A32W(b, p, r, 0xE3000000u | (((v >> 12) & 0xF) << 16) | ((U32)rd << 12) | (v & 0xFFF));
  if (v >> 16)
    A32W(b, p, r, 0xE3400000u | (((v >> 28) & 0xF) << 16) | ((U32)rd << 12) | ((v >> 16) & 0xFFF));
}

static void A32MovAddr(U8 *b, U8 **p, I64 *r, int rd, U32 v) {
  A32W(b, p, r, 0xE3000000u | (((v >> 12) & 0xF) << 16) | ((U32)rd << 12) | (v & 0xFFF));
  A32W(b, p, r, 0xE3400000u | (((v >> 28) & 0xF) << 16) | ((U32)rd << 12) | ((v >> 16) & 0xFFF));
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
static void A32PushMask(U8 *b, U8 **p, I64 *r, U32 mask) { A32W(b, p, r, 0xE92D0000u | mask); }
static void A32PopMask(U8 *b, U8 **p, I64 *r, U32 mask)  { A32W(b, p, r, 0xE8BD0000u | mask); }

static void A32BxLr(U8 *b, U8 **p, I64 *r) { A32W(b, p, r, 0xE12FFF1Eu); }
static void A32Blx(U8 *b, U8 **p, I64 *r, int rm) { A32W(b, p, r, 0xE12FFF30u | (U32)rm); }

/* b / bl: the offset field counts words from PC, and PC is this instruction + 8. */
static int A32Branch(U8 *b, U8 **p, I64 *r, I64 target, int link) {
  I64 d = target - (*r + 8);
  if (d & 3) return 1;
  d >>= 2;
  if (d < -(1 << 23) || d > (1 << 23) - 1) return 1;
  A32W(b, p, r, (link ? 0xEB000000u : 0xEA000000u) | ((U32)d & 0xFFFFFFu));
  return 0;
}

/* add Rd, pc, #imm — a PC-relative address, same +8 bias. */
static int A32AdrAdd(U8 *b, U8 **p, I64 *r, int rd, I64 target) {
  I64 d = target - (*r + 8);
  if (d < 0) return 1;
  int f = A32Imm12((U32)d);
  if (f < 0) return 1;
  A32W(b, p, r, 0xE28F0000u | ((U32)rd << 12) | (U32)f);
  return 0;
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
  CatBegin(); rc |= CatEnd("b . + 16", A32Branch(CB, 16, 0));
  CatBegin(); rc |= CatEnd("bl . - 8", A32Branch(CB, -8, 1));
  CatBegin(); A32Blx(CB, M_SCR2);  rc |= CatEnd("blx r12", 0);
  CatBegin(); A32BxLr(CB);         rc |= CatEnd("bx lr", 0);
  CatBegin(); rc |= CatEnd("add r4, pc, #16", A32AdrAdd(CB, M_ACC, 24));
  /* the 64-bit negate's two halves */
  CatBegin(); rc |= CatEnd("rsbs r4, r4, #0", A32RsbImm(CB, M_ACC, M_ACC, 0, 1, 0));
  CatBegin(); rc |= CatEnd("rsc r5, r5, #0",  A32RsbImm(CB, M_ACCHI, M_ACCHI, 0, 0, 1));
  /* add rd, pc, rm -- the register form the global-address sequence ends with */
  CatBegin(); A32AddSubReg(CB, M_ACC, M_PC, M_ACC, 0, 0, 0); rc |= CatEnd("add r4, pc, r4", 0);
  CatBegin(); A32MvnReg(CB, M_ACC, M_SCR0); rc |= CatEnd("mvn r4, r6", 0);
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

static I64 A32Frame(CIntermediateCode *ic, I64 *n_out) {
  I64 n = ic->ic_data & 0xffffffff, l = ic->ic_data >> 32;
  I64 rp = n > 8 ? 8 : n;
  if (n_out) *n_out = n;
  return 16 + rp * 8 + l;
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
      /* THE ARGUMENT REGISTERS CANNOT CARRY THE FRONTEND'S ARGUMENT COUNT. The frontend gives
       * every argument one 8-byte slot and assumes argument i arrives in register i; here an
       * I64 argument IS A PAIR, so argument 1 is already (r0,r1) and there is room for two.
       * Refused by name rather than guessed at: the right answer is a pair-aware argument
       * layout shared with m68k (M8), and inventing one here would make this arm agree with
       * rv64 for the wrong reason. */
      if (n > 0)
        return A32Refuse("a function with parameters: an I64 argument is a register PAIR on "
                         "this arm, so the frontend's one-register-per-argument layout does "
                         "not map yet (M8, docs/MULTIARCH.md)", ic->ic_code);
      if (A32AddSubImm(b, p, r, M_SP, M_SP, fa, 1))
        return A32Refuse("frame size has no A32 immediate form", ic->ic_code);
      A32MemImm(b, p, r, M_LR, M_SP, 0, 0);    /* [sp+0] = return address        */
      A32MemImm(b, p, r, M_FP, M_SP, 4, 0);    /* [sp+4] = caller's frame        */
      if (A32AddSubImm(b, p, r, M_FP, M_SP, fa, 0))
        return A32Refuse("frame size has no A32 immediate form", ic->ic_code);
      *pcf = fa;
      break;
    }

    case IC_LEAVE: {
      I64 f = A32Frame(ic, NULL);
      I64 fa = (f + 7) & ~(I64)7;
      *pcf = -1;
      if (A32AddSubImm(b, p, r, M_SP, M_FP, fa, 1))
        return A32Refuse("frame size has no A32 immediate form", ic->ic_code);
      A32MemImm(b, p, r, M_LR, M_SP, 0, 1);
      A32MemImm(b, p, r, M_FP, M_SP, 4, 1);
      A32AddSubImm(b, p, r, M_SP, M_SP, fa, 0);
      A32BxLr(b, p, r);
      break;
    }

    case IC_IMM_I64: {
      I64 goff = 0;
      if (ic->ic_flags == ICF_GLBL_ADDR &&
          HolyAotGlobalBlobOff(cc, ic->ic_data, data_base, &goff)) {
        /* THE ADDRESS OF A GLOBAL, PC-RELATIVE, SO THE BLOB STAYS POSITION-INDEPENDENT. A32
         * has no wide PC-relative add, so it is movw/movt of the DISPLACEMENT followed by
         * `add r4, pc, r4` -- three words, a fixed size whatever the distance, which the
         * sizing pass requires. The displacement is measured from the ADD's PC, which is the
         * add's own address + 8: two instructions ahead of *r plus the usual bias. An address
         * is 32 bits on this arm, so the pair's HIGH half is zero, not sign-extended. */
        I64 d = goff - (*r + 16);
        A32MovAddr(b, p, r, M_ACC, (U32)d);
        A32AddSubReg(b, p, r, M_ACC, M_PC, M_ACC, 0, 0, 0);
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
      if (pty != RT_I64 && pty != RT_U64)
        return A32Refuse("narrow store width not lowered yet (only I64/U64)", ic->ic_code);
      if (ic->ic_flags & ICF_FRAME_SLOT) {
        if (*psd) A32PopPair(b, p, r, psd, M_ACC, M_ACCHI);
        if (A32MemImm(b, p, r, M_ACC, M_FP, ic->ic_data, 0) ||
            A32MemImm(b, p, r, M_ACCHI, M_FP, ic->ic_data + 4, 0))
          return A32Refuse("frame-slot offset beyond +-4095", ic->ic_code);
      } else {
        if (*psd < 2) return A32Refuse("assignment without [address, value] on the eval stack", ic->ic_code);
        A32PopPair(b, p, r, psd, M_ACC, M_ACCHI);
        A32PopPair(b, p, r, psd, M_SCR0, M_SCR1);   /* the address: only the LOW half is one */
        A32MemImm(b, p, r, M_ACC, M_SCR0, 0, 0);
        A32MemImm(b, p, r, M_ACCHI, M_SCR0, 4, 0);
      }
      A32PushPair(b, p, r, psd, M_ACC, M_ACCHI);
      break;

    case IC_MOV:
      if (ic->ic_flags & ICF_REG_LOCAL)
        return A32Refuse("promoted register local: lowers_reg_local is 0 for this arm", ic->ic_code);
      if (pty != RT_I64 && pty != RT_U64)
        return A32Refuse("narrow load width not lowered yet (only I64/U64)", ic->ic_code);
      if (A32MemImm(b, p, r, M_ACC, M_FP, ic->ic_data, 1) ||
          A32MemImm(b, p, r, M_ACCHI, M_FP, ic->ic_data + 4, 1))
        return A32Refuse("local's frame offset beyond +-4095", ic->ic_code);
      A32PushPair(b, p, r, psd, M_ACC, M_ACCHI);
      break;

    case IC_JMP: {
      CLabel *lb = (CLabel *)ic->ic_data;
      if (!lb) return A32Refuse("jump with no label", ic->ic_code);
      lb->sd = *psd; lb->sd_set = true;
      { int rcb = A32Branch(b, p, r, lb->addr, 0);
        if (b && rcb) return A32Refuse("branch out of range (+-32 MiB) or misaligned", ic->ic_code); }
      break;
    }

    case IC_CALL: {
      CLabel *lb = (CLabel *)ic->ic_data;
      I64 argc = ic->ic_flags;
      if (!lb) return A32Refuse("call target is an import or indirect; not wired yet", ic->ic_code);
      if (argc > 0)
        return A32Refuse("passing arguments needs the pair-aware layout IC_ENTER refuses "
                         "(M8)", ic->ic_code);
      { int rcb = A32Branch(b, p, r, lb->addr, 1);
        if (b && rcb) return A32Refuse("call out of range (+-32 MiB) or misaligned", ic->ic_code); }
      /* THE RESULT ARRIVES IN (r0 low, r1 high) AND ACC IS (r4, r5). Two moves, in an order
       * that cannot clobber: r0/r1 and r4/r5 do not overlap. */
      A32MovReg(b, p, r, M_ACC, M_R0);
      A32MovReg(b, p, r, M_ACCHI, M_R1);
      A32PushPair(b, p, r, psd, M_ACC, M_ACCHI);
      break;
    }

    case IC_RETURN_VAL: case IC_RETURN_VAL2:
      if (*psd > 0) A32PopPair(b, p, r, psd, M_ACC, M_ACCHI);
      if (ic->ic_data && ic->ic_data != RT_I64 && ic->ic_data != RT_U64 &&
          ic->ic_data != RT_I0 && ic->ic_data != RT_U0)
        return A32Refuse("narrowing a return value to its declared type needs the pair's high "
                         "half recomputed from the sign of the low one; not lowered yet", ic->ic_code);
      /* INTO (r0, r1), LOW FIRST. m68k's pair is the other way round, which is the one fact
       * this arm and that one disagree about and the reason both are in the differential. */
      A32MovReg(b, p, r, M_R0, M_ACC);
      A32MovReg(b, p, r, M_R1, M_ACCHI);
      *psd = 0;
      break;

    case IC_END_EXP:
      if (*psd > 0) {
        A32MemImm(b, p, r, M_ACC, M_SP, 0, 1);
        A32MemImm(b, p, r, M_ACCHI, M_SP, 4, 1);
        if (*pcf >= 0) A32AddSubImm(b, p, r, M_SP, M_FP, *pcf, 1);
        else           A32AddSubImm(b, p, r, M_SP, M_SP, *psd * g_slot, 0);
      }
      *psd = 0;
      break;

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

    default:
      return A32Refuse("no lowering yet for", ic->ic_code);
  }
  return 0;
}

const TargetBackend arm32_backend = {
  /*name*/              "arm32",
  /*begin_compile*/     A32BeginCompile,
  /*begin_pass*/        A32BeginPass,
  /*emit_expr_prologue*/A32EmitExprPrologue,
  /*emit_helpers*/      A32EmitHelpers,
  /*emit_one_ic*/       A32EmitOneIC,
  /*emit_catalog*/      A32Catalog,
};
