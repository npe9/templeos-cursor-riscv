// BackStk_arm64.HC -- AArch64's primitives for the neutral guest back end Compiler/BackStk.HC
// (include this file first). Each primitive appends 32-bit instruction words to tmpi->ic_body.
// Every word form used here was checked against GNU aarch64-elf-as when it was written.
//
// REGISTERS. A = x9, B = x10, P = x11, x12 scratch (immediates, displacements, the MOD
// quotient); none of them is a logical register. Logical registers (StkRegs.HH):
//   r0 -> x0   r1 -> x1   r2 -> x2   r3 -> x3   r5 (RBP) -> x29   r8 -> x8   r9 -> x19
// r9 is the temporary the front end keeps across a call, so it is the callee-saved x19, saved
// by BSAEnter and restored by BSALeave. The host back end keeps nothing in x19..x28.
//
// THE EVAL STACK. A slot is 16 bytes (sp stays 16-aligned, as the host back end keeps it):
// push = str Xn, [sp, #-16]!, pop = ldr Xn, [sp], #16. The front end counts 8 bytes a slot, so
// BSAAddSp doubles. Argument i of a call is at [sp + 16i].
//
// CONVENTION (SELF_HOST_PER_ISA.md, "K5 design"). Arguments arrive in x0..x7, the 9th and up
// as 8-byte words from the sp at the call, and the caller pops. BSAEnter stores x29, x30 and the register arguments in a block of its own so that
// [x29 + 16 + 8i] is argument i, as the front end expects. BSACall loads x0..x7 from the
// pushed slots. A varargs callee gets argv = the address of its values, which BSACall first
// packs from 16-byte slots into the 8-byte array the host expects.
//
// FIXED SIZE: a form's length depends only on operand kinds and on displacements and
// immediates (constant across passes), never on a label: b, b.cond and adr are one word.
#define BS_ARCH		"arm64"
#define BS_SLOT		16
#define A64_A		9
#define A64_B		10
#define A64_P		11
#define A64_T		12
#define A64_IP0		16
#define A64_FP		29
#define A64_LR		30
#define A64_SP		31
#define A64_ZR		31
extern U0 BSRefuse(CIntermediateCode *tmpi, U8 *why);
extern U0 BSB(CIntermediateCode *tmpi, I64 b);
extern U0 BSW32(CIntermediateCode *tmpi, I64 w);
extern U0 BSW64(CIntermediateCode *tmpi, I64 w);
#include "/Compiler/AsmText.HC"
I64 A64Phys(CIntermediateCode *tmpi, I64 which)
{
  switch (which) {
    case 0 :
    return A64_A;
    case 1 :
    return A64_B;
    case 2 :
    return A64_P;
  }
  BSRefuse(tmpi, "bad machine register");
  return 0;
}

I64 A64Logical(CIntermediateCode *tmpi, I64 lreg)
{
  switch (lreg & 0x3F) {
    case REG_RAX :
    return 0;
    case REG_RCX :
    return 1;
    case REG_RDX :
    return 2;
    case REG_RBX :
    return 3;
    case REG_RBP :
    return A64_FP;
    case REG_R8 :
    return 8;
    case 9 :
    return 19;
  }
  BSRefuse(tmpi, "a logical register with no arm64 mapping");
  return 0;
}

U0 A64W(CIntermediateCode *tmpi, I64 w)
{
  BSW32(tmpi, w);
}

U0 A64Imm(CIntermediateCode *tmpi, I64 rd, I64 v)
{
  //rd = v: movz, or movn for a small negative, else movz + three movk.
  if (v >= 0 && v < 0x10000)
    A64W(tmpi, 0xD2800000 | (v << 5) | rd);
  else if (v < 0 && v >= -0x10000)
    A64W(tmpi, 0x92800000 | ((~v & 0xFFFF) << 5) | rd);
  else {
    A64W(tmpi, 0xD2800000 | ((v & 0xFFFF) << 5) | rd);
    A64W(tmpi, 0xF2800000 | (1 << 21) | (((v >> 16) & 0xFFFF) << 5) | rd);
    A64W(tmpi, 0xF2800000 | (2 << 21) | (((v >> 32) & 0xFFFF) << 5) | rd);
    A64W(tmpi, 0xF2800000 | (3 << 21) | (((v >> 48) & 0xFFFF) << 5) | rd);
  }
}

U0 A64Mov(CIntermediateCode *tmpi, I64 d, I64 m)
{
  //mov Xd, Xm (orr Xd, xzr, Xm); neither may be sp
  A64W(tmpi, 0xAA0003E0 | (m << 16) | d);
}

U0 A64Rrr(CIntermediateCode *tmpi, I64 opc, I64 d, I64 n, I64 m)
{
  //The three-register forms: add/sub/and/orr/eor/mul/sdiv/udiv/lslv/lsrv/asrv.
  A64W(tmpi, opc | (m << 16) | (n << 5) | d);
}

U0 A64Mem(CIntermediateCode *tmpi, I64 opc, I64 rt, I64 base, I64 disp)
{
  //[base + disp] by the register-offset form: x12 = disp, or xzr when disp is 0.
  I64 m = A64_ZR;
  if (disp) {
    A64Imm(tmpi, A64_T, disp);
    m = A64_T;
  }
  A64W(tmpi, opc | (m << 16) | (base << 5) | rt);
}

U0 A64Load(CIntermediateCode *tmpi, I64 rt, I64 raw, I64 base, I64 disp)
{
  switch (raw) {
    case RT_I8 :
    A64Mem(tmpi, 0x38A06800, rt, base, disp);
    break;
    case RT_U8 :
    A64Mem(tmpi, 0x38606800, rt, base, disp);
    break;
    case RT_I16 :
    A64Mem(tmpi, 0x78A06800, rt, base, disp);
    break;
    case RT_U16 :
    A64Mem(tmpi, 0x78606800, rt, base, disp);
    break;
    case RT_I32 :
    A64Mem(tmpi, 0xB8A06800, rt, base, disp);
    break;
    case RT_U32 :
    A64Mem(tmpi, 0xB8606800, rt, base, disp);
    break;
    default:
    A64Mem(tmpi, 0xF8606800, rt, base, disp);
  }
}

U0 A64Store(CIntermediateCode *tmpi, I64 rt, I64 raw, I64 base, I64 disp)
{
  switch (raw) {
    case RT_I8 :
    case RT_U8 :
    A64Mem(tmpi, 0x38206800, rt, base, disp);
    break;
    case RT_I16 :
    case RT_U16 :
    A64Mem(tmpi, 0x78206800, rt, base, disp);
    break;
    case RT_I32 :
    case RT_U32 :
    A64Mem(tmpi, 0xB8206800, rt, base, disp);
    break;
    default:
    A64Mem(tmpi, 0xF8206800, rt, base, disp);
  }
}

U0 A64Push(CIntermediateCode *tmpi, I64 r)
{
  //str Xr, [sp, #-16]!
  A64W(tmpi, 0xF81F0FE0 | r);
}

U0 A64Pop(CIntermediateCode *tmpi, I64 r)
{
  //ldr Xr, [sp], #16
  A64W(tmpi, 0xF84107E0 | r);
}

U0 A64SpImm(CIntermediateCode *tmpi, I64 bytes)
{
  //add sp, sp, #bytes (sub for a negative count); one word, so 0..4095.
  if (bytes < -4095 || bytes > 4095)
    BSRefuse(tmpi, "a stack adjustment past 4095 bytes");
  if (bytes >= 0)
    A64W(tmpi, 0x910003FF | (bytes << 10));
  else
    A64W(tmpi, 0xD10003FF | (-bytes << 10));
}

U0 A64SpStr(CIntermediateCode *tmpi, I64 rt, I64 off)
{
  //str Xt, [sp, #off] (unsigned, scaled by 8)
  A64W(tmpi, 0xF9000000 | ((off >> 3) << 10) | (A64_SP << 5) | rt);
}

U0 A64SpLdr(CIntermediateCode *tmpi, I64 rt, I64 off)
{
  A64W(tmpi, 0xF9400000 | ((off >> 3) << 10) | (A64_SP << 5) | rt);
}

U0 BSALoad(CIntermediateCode *tmpi, I64 which, I64 type, I64 lreg, I64 disp)
{
  I64 dst = A64Phys(tmpi, which);
  switch (type & MDG_MASK) {
    case MDF_IMM :
    A64Imm(tmpi, dst, disp);
    break;
    case MDF_REG :
    A64Mov(tmpi, dst, A64Logical(tmpi, lreg));
    break;
    case MDF_DISP :
    A64Load(tmpi, dst, type & 0xFF, A64Logical(tmpi, lreg), disp);
    break;
    case MDF_STK :
    A64Pop(tmpi, dst);
    break;
    case MDF_RIP_DISP32 :
    //A global: disp is its ABSOLUTE address (JIT; OptPass4 folds ABS_ADDR into it). x12 is the
    //base; a zero displacement leaves it untouched (A64Mem).
    A64Imm(tmpi, A64_T, disp);
    A64Load(tmpi, dst, type & 0xFF, A64_T, 0);
    break;
    default:
    BSRefuse(tmpi, "an operand mode with no arm64 load (SIB)");
  }
}

U0 BSAStore(CIntermediateCode *tmpi, I64 which, I64 type, I64 lreg, I64 disp)
{
  I64 src = A64Phys(tmpi, which);
  switch (type & MDG_MASK) {
    case MDF_REG :
    A64Mov(tmpi, A64Logical(tmpi, lreg), src);
    break;
    case MDF_DISP :
    A64Store(tmpi, src, type & 0xFF, A64Logical(tmpi, lreg), disp);
    break;
    case MDF_STK :
    A64Push(tmpi, src);
    break;
    case MDF_RIP_DISP32 :
    A64Imm(tmpi, A64_T, disp);
    A64Store(tmpi, src, type & 0xFF, A64_T, 0);
    break;
    default:
    BSRefuse(tmpi, "a result mode with no arm64 store (SIB)");
  }
}

U0 BSALoadThru(CIntermediateCode *tmpi, I64 which, I64 ptr, I64 raw)
{
  A64Load(tmpi, A64Phys(tmpi, which), raw, A64Phys(tmpi, ptr), 0);
}

U0 BSAStoreThru(CIntermediateCode *tmpi, I64 ptr, I64 which, I64 raw)
{
  A64Store(tmpi, A64Phys(tmpi, which), raw, A64Phys(tmpi, ptr), 0);
}

U0 BSALea(CIntermediateCode *tmpi, I64 which, I64 lreg, I64 disp)
{
  //dst = logical register + disp
  A64Imm(tmpi, A64_T, disp);
  A64Rrr(tmpi, 0x8B000000, A64Phys(tmpi, which), A64Logical(tmpi, lreg), A64_T);
}

U0 BSAPushLogical(CIntermediateCode *tmpi, I64 lreg)
{
  A64Push(tmpi, A64Logical(tmpi, lreg));
}

U0 BSAPopLogical(CIntermediateCode *tmpi, I64 lreg)
{
  A64Pop(tmpi, A64Logical(tmpi, lreg));
}

U0 BSAImm(CIntermediateCode *tmpi, I64 which, I64 imm)
{
  A64Imm(tmpi, A64Phys(tmpi, which), imm);
}

// PORT I/O: this arm has no port space. A read is 0 and a write is dropped, as the host back
// end lowers IC_PORT_* here (the operands were loaded by the neutral BSPortIn/BSPortOut).
U0 BSAPortIn(CIntermediateCode *tmpi, I64 bits)
{
  no_warn bits;
  BSAImm(tmpi, BS_A, 0);
}

U0 BSAPortOut(CIntermediateCode *tmpi, I64 bits)
{
  no_warn tmpi, bits;
}

// ATOMIC EXCHANGE: the host's exclusive pair (no LSE swpal on an ARMv8.0 core). x12 takes the
// old value; the store status is w16 (IP0), which must differ from the data and base registers,
// and is not x13 (the hold). Words from aarch64-elf-as:
//   ldaxr x12,[x9]; stlxr w16,x10,[x9]; cbnz w16,<ldaxr>; mov x9,x12
U0 BSAXchg(CIntermediateCode *tmpi)
{
  A64W(tmpi, 0xC85FFC00 | (A64_A << 5) | A64_T);
  A64W(tmpi, 0xC800FC00 | (A64_IP0 << 16) | (A64_A << 5) | A64_B);
  A64W(tmpi, 0x35000000 | ((-2 & 0x7FFFF) << 5) | A64_IP0);
  A64Mov(tmpi, A64_A, A64_T);
}

// LOCKED BIT OP: the host's ldaxrb/stlxrb loop on the ONE BYTE x9 + (x10 >> 3). x10 becomes
// the mask, x12 the old byte, w17 the new byte, w16 the store status (x13 is the hold). Words
// from aarch64-elf-as:
//   asr x12,x10,#3; add x9,x9,x12; and x10,x10,#7; mov x12,#1; lsl x10,x12,x10
//   L: ldaxrb w12,[x9]; orr|bic|eor w17,w12,w10; stlxrb w16,w17,[x9]; cbnz w16,L
//   and w12,w12,w10; cmp w12,#0; cset x9,ne
U0 BSALockBit(CIntermediateCode *tmpi, I64 op)
{
  A64W(tmpi, 0x9343FD4C);
  A64W(tmpi, 0x8B0C0129);
  A64W(tmpi, 0x9240094A);
  A64W(tmpi, 0xD280002C);
  A64W(tmpi, 0x9ACA218A);
  A64W(tmpi, 0x085FFD2C);
  if (op == 0)
    A64W(tmpi, 0x2A0A0191);
  else if (op == 1)
    A64W(tmpi, 0x0A2A0191);
  else
    A64W(tmpi, 0x4A0A0191);
  A64W(tmpi, 0x0810FD31);
  A64W(tmpi, 0x35FFFFB0);
  A64W(tmpi, 0x0A0A018C);
  A64W(tmpi, 0x7100019F);
  A64W(tmpi, 0x9A9F07E9);
}

// SYSTEM OPS (BSSysOp): DAIF is the interrupt-status word. INVLPG is the host's all-ASID form:
// ubfx x9,x9,#12,#44; dsb ishst; tlbi vaae1is,x9; dsb ish; isb. Words from aarch64-elf-as.
U0 BSAGetFlags(CIntermediateCode *tmpi)
{
  A64W(tmpi, 0xD53B4220 | A64_A); //mrs x9,daif
}

U0 BSASetFlags(CIntermediateCode *tmpi)
{
  A64W(tmpi, 0xD51B4220 | A64_A); //msr daif,x9
}

U0 BSAInvlPg(CIntermediateCode *tmpi)
{
  A64W(tmpi, 0xD34CDD29);
  A64W(tmpi, 0xD5033A9F);
  A64W(tmpi, 0xD5088369);
  A64W(tmpi, 0xD5033B9F);
  A64W(tmpi, 0xD5033FDF);
}

U0 BSATrap(CIntermediateCode *tmpi)
{
  A64W(tmpi, 0xD4200000); //brk #0
}

U0 BSAHlt(CIntermediateCode *tmpi)
{
  A64W(tmpi, 0xD503207F); //wfi
}

U0 BSAGetTsc(CIntermediateCode *tmpi)
{
  A64W(tmpi, 0xD53BE040 | A64_A); //mrs A, cntvct_el0
}

U0 BSAPause(CIntermediateCode *tmpi)
{
  A64W(tmpi, 0xD503203F); //yield
}

// THE STACK POINTER, for try/throw only (BackStk.HC BSTry). The ADD-IMMEDIATE form: register 31
// is sp there, while in a register-form mov it is xzr.
U0 BSAGetSp(CIntermediateCode *tmpi)
{
  A64W(tmpi, 0x91000000 | (31 << 5) | A64_A); //add A, sp, #0
}

U0 BSASetSp(CIntermediateCode *tmpi)
{
  A64W(tmpi, 0x91000000 | (A64_A << 5) | 31); //add sp, A, #0
}

U0 BSASetFp(CIntermediateCode *tmpi)
{
  A64W(tmpi, 0xAA0003E0 | (A64_A << 16) | A64_FP); //mov fp, A
}

U0 BSAIrq(CIntermediateCode *tmpi, Bool on)
{
  if (on)
    A64W(tmpi, 0xD50342FF); //msr daifclr, #2
  else
    A64W(tmpi, 0xD50342DF); //msr daifset, #2
}

U0 BSASwapAB(CIntermediateCode *tmpi)
{
  A64Mov(tmpi, A64_T, A64_A);
  A64Mov(tmpi, A64_A, A64_B);
  A64Mov(tmpi, A64_B, A64_T);
}

// THE HOLD (BSLogical: a chained compare's parked word, lifted off the stack across one IC).
// x13: no logical register; only BSAEnterVa uses it, at a function's entry.
U0 BSAHoldPop(CIntermediateCode *tmpi)
{
  A64Pop(tmpi, 13);
}

U0 BSAHoldPush(CIntermediateCode *tmpi)
{
  A64Push(tmpi, 13);
}

U0 BSAOp(CIntermediateCode *tmpi, I64 op)
{
  switch (op) {
    case BS_ADD :
    A64Rrr(tmpi, 0x8B000000, A64_A, A64_A, A64_B);
    break;
    case BS_SUB :
    A64Rrr(tmpi, 0xCB000000, A64_A, A64_A, A64_B);
    break;
    case BS_AND :
    A64Rrr(tmpi, 0x8A000000, A64_A, A64_A, A64_B);
    break;
    case BS_OR :
    A64Rrr(tmpi, 0xAA000000, A64_A, A64_A, A64_B);
    break;
    case BS_XOR :
    A64Rrr(tmpi, 0xCA000000, A64_A, A64_A, A64_B);
    break;
    case BS_MUL :
    A64Rrr(tmpi, 0x9B007C00, A64_A, A64_A, A64_B);
    break;
    case BS_SHL :
    A64Rrr(tmpi, 0x9AC02000, A64_A, A64_A, A64_B);
    break;
    case BS_SHR :
    A64Rrr(tmpi, 0x9AC02400, A64_A, A64_A, A64_B);
    break;
    case BS_SAR :
    A64Rrr(tmpi, 0x9AC02800, A64_A, A64_A, A64_B);
    break;
    case BS_DIV :
    A64Rrr(tmpi, 0x9AC00C00, A64_A, A64_A, A64_B);
    break;
    case BS_UDIV :
    A64Rrr(tmpi, 0x9AC00800, A64_A, A64_A, A64_B);
    break;
    case BS_MOD :
    case BS_UMOD :
    // x12 = A / B; A = A - x12 * B (msub)
    if (op == BS_MOD)
      A64Rrr(tmpi, 0x9AC00C00, A64_T, A64_A, A64_B);
    else
      A64Rrr(tmpi, 0x9AC00800, A64_T, A64_A, A64_B);
    A64W(tmpi, 0x9B008000 | (A64_B << 16) | (A64_A << 10) | (A64_T << 5) | A64_A);
    break;
    default:
    BSRefuse(tmpi, "bad BSAOp");
  }
}

I64 A64Cc(CIntermediateCode *tmpi, I64 cond)
{
  switch (cond) {
    case BS_EQ :
    case BS_EQ + BS_UNS :
    case BS_Z :
    case BS_ANDZ :
    return 0;
    case BS_NE :
    case BS_NE + BS_UNS :
    case BS_NZ :
    case BS_ANDNZ :
    return 1;
    case BS_LT :
    return 11;
    case BS_GT :
    return 12;
    case BS_LE :
    return 13;
    case BS_GE :
    return 10;
    case BS_LT + BS_UNS :
    return 3;
    case BS_GT + BS_UNS :
    return 8;
    case BS_LE + BS_UNS :
    return 9;
    case BS_GE + BS_UNS :
    return 2;
  }
  BSRefuse(tmpi, "bad condition");
  return 0;
}

U0 A64Flags(CIntermediateCode *tmpi, I64 cond)
{
  //Set NZCV for a condition: cmp A, B; tst A, A; or tst A, B.
  if (cond == BS_Z || cond == BS_NZ)
    A64W(tmpi, 0xEA00001F | (A64_A << 16) | (A64_A << 5));
  else if (cond == BS_ANDZ || cond == BS_ANDNZ)
    A64W(tmpi, 0xEA00001F | (A64_B << 16) | (A64_A << 5));
  else
    A64W(tmpi, 0xEB00001F | (A64_B << 16) | (A64_A << 5));
}

U0 A64CsetA(CIntermediateCode *tmpi, I64 cc)
{
  //cset x9, cc
  A64W(tmpi, 0x9A9F07E0 | ((cc ^ 1) << 12) | A64_A);
}

U0 BSACmpSet(CIntermediateCode *tmpi, I64 cond)
{
  A64Flags(tmpi, cond);
  A64CsetA(tmpi, A64Cc(tmpi, cond));
}

U0 BSAUnary(CIntermediateCode *tmpi, I64 op)
{
  switch (op) {
    case BS_NEG :
    A64W(tmpi, 0xCB0003E0 | (A64_A << 16) | A64_A);
    break;
    case BS_COM :
    A64W(tmpi, 0xAA2003E0 | (A64_A << 16) | A64_A);
    break;
    case BS_NOT :
    A64Flags(tmpi, BS_Z);
    A64CsetA(tmpi, 0);
    break;
    case BS_BOOL :
    A64Flags(tmpi, BS_Z);
    A64CsetA(tmpi, 1);
    break;
    default:
    BSRefuse(tmpi, "bad BSAUnary");
  }
}
// FLOATING POINT. A and B hold F64 bit patterns; d0 = A, d1 = B, d2 a scratch. No logical
// register lives in an FP register (the host back end passes F64 in x registers too).
// Encodings checked with aarch64-elf-as.
U0 BSAFOp(CIntermediateCode *tmpi, I64 op)
{
  //fmov d0, x9; fmov d1, x10
  A64W(tmpi, 0x9E670000 | (A64_A << 5));
  A64W(tmpi, 0x9E670001 | (A64_B << 5));
  switch (op) {
    case BS_FADD :
    A64W(tmpi, 0x1E612800);
    break;
    case BS_FSUB :
    A64W(tmpi, 0x1E613800);
    break;
    case BS_FMUL :
    A64W(tmpi, 0x1E610800);
    break;
    case BS_FDIV :
    A64W(tmpi, 0x1E611800);
    break;
    case BS_FMOD :
    // d2 = a/b; through a SIGNED i64 (x12), never frintz, which keeps a zero's sign; *b; a - it
    A64W(tmpi, 0x1E611802);
    A64W(tmpi, 0x9E780040 | A64_T);
    A64W(tmpi, 0x9E620002 | (A64_T << 5));
    A64W(tmpi, 0x1E610842);
    A64W(tmpi, 0x1E623800);
    break;
    default:
    BSRefuse(tmpi, "bad BSAFOp");
  }
  //fmov x9, d0
  A64W(tmpi, 0x9E660000 | A64_A);
}

U0 BSAFCmpSet(CIntermediateCode *tmpi, I64 cond)
{
  //A = (A cond B) as 0/1. After fcmp an unordered pair sets C and V, so mi/ls/gt/ge/eq are
  //false on a NaN and ne is true: the IEEE relations.
  I64 cc;
  switch (cond) {
    case BS_LT :
    cc = 4;
    break;
    case BS_LE :
    cc = 9;
    break;
    case BS_GT :
    cc = 12;
    break;
    case BS_GE :
    cc = 10;
    break;
    case BS_EQ :
    cc = 0;
    break;
    case BS_NE :
    cc = 1;
    break;
    default:
    BSRefuse(tmpi, "bad F64 condition");
  }
  A64W(tmpi, 0x9E670000 | (A64_A << 5));
  A64W(tmpi, 0x9E670001 | (A64_B << 5));
  //fcmp d0, d1
  A64W(tmpi, 0x1E612000);
  A64CsetA(tmpi, cc);
}

U0 BSACvt(CIntermediateCode *tmpi, I64 which, Bool to_f64)
{
  //which = ToF64(which) (scvtf, signed) or ToI64(which) (fcvtzs, toward zero), in place.
  I64 r = A64Phys(tmpi, which);
  if (to_f64) {
    A64W(tmpi, 0x9E620000 | (r << 5));
    A64W(tmpi, 0x9E660000 | r);
  } else {
    A64W(tmpi, 0x9E670000 | (r << 5));
    A64W(tmpi, 0x9E780000 | r);
  }
}

U0 BSABr(CIntermediateCode *tmpi, I64 cond, I64 rip, I64 target)
{
  //b.cond: imm19 words from this instruction (+/-1 MiB).
  I64 off;
  A64Flags(tmpi, cond);
  off = target - (rip + tmpi->ic_cnt);
  A64W(tmpi, 0x54000000 | (((off >> 2) & 0x7FFFF) << 5) | A64Cc(tmpi, cond));
}

U0 BSAJmp(CIntermediateCode *tmpi, I64 rip, I64 target)
{
  I64 off = target - (rip + tmpi->ic_cnt);
  A64W(tmpi, 0x14000000 | ((off >> 2) & 0x3FFFFFF));
}

U0 BSAJmpA(CIntermediateCode *tmpi)
{
  //br A
  A64W(tmpi, 0xD61F0000 | (A64_A << 5));
}

U0 BSALeaPc(CIntermediateCode *tmpi, I64 which, I64 rip, I64 target)
{
  //adr Xd, off
  I64 off = target - (rip + tmpi->ic_cnt);
  A64W(tmpi, 0x10000000 | ((off & 3) << 29) | (((off >> 2) & 0x7FFFF) << 5) | A64Phys(tmpi, which));
}

U0 BSAAddSp(CIntermediateCode *tmpi, I64 bytes)
{
  //The front end counts 8 bytes a slot; an arm64 slot is 16.
  A64SpImm(tmpi, bytes * 2);
}

U0 BSACall(CIntermediateCode *tmpi, I64 target, I64 n, I64 va_slot, I64 how)
{
  //Slot i ([sp + 16i]) is argument i. The target goes to x16 (IP0: no argument register,
  //not A/B/P/T) first: BS_CALL_SLOT reads slot n before anything moves sp or packs varargs.
  I64 i, regs = n, nva;
  if (how == BS_CALL_SLOT)
    A64SpLdr(tmpi, A64_IP0, n * 16);
  else {
    A64Imm(tmpi, A64_IP0, target);
    if (how == BS_CALL_MEM)
      A64Load(tmpi, A64_IP0, RT_I64, A64_IP0, 0);
  }
  if (va_slot >= 0) {
    regs = va_slot + 1;
    nva = n - regs;
    // Pack the varargs values into an 8-byte array in place (each store lands at or below
    // the slot it reads, which is already consumed), then argv = its address. Past three
    // values a loop is shorter (an IC body has 131 bytes; Print's shape has many values).
    if (nva > 3) {
      // add x13, sp, #16regs; mov x14, x13; movz x15, #nva
      A64W(tmpi, 0x91000000 | ((regs * 16) << 10) | (A64_SP << 5) | 13);
      A64Mov(tmpi, 14, 13);
      A64W(tmpi, 0xD2800000 | (nva << 5) | 15);
      // L: ldr x12, [x13], #16; str x12, [x14], #8; subs x15, x15, #1; b.ne L
      A64W(tmpi, 0xF8410400 | (13 << 5) | A64_T);
      A64W(tmpi, 0xF8008400 | (14 << 5) | A64_T);
      A64W(tmpi, 0xF1000400 | (15 << 5) | 15);
      A64W(tmpi, 0x54FFFFA1);
    } else
      for (i = 0; i < nva; i++) {
        A64SpLdr(tmpi, A64_T, (regs + i) * 16);
        A64SpStr(tmpi, A64_T, regs * 16 + i * 8);
      }
    if (regs + 1 > 8) {
      // More wire arguments (the fixed ones, argc, argv) than registers: as the wide call
      // below, argument 8+j goes to [sp + 8j], argv last. Every store lands below what is
      // still to be read: the words end at 8(regs-7), the packed values start at 16 regs.
      for (i = 0; i < 8; i++)
        A64SpLdr(tmpi, i, i * 16);
      for (i = 8; i < regs; i++) {
        A64SpLdr(tmpi, A64_T, i * 16);
        A64SpStr(tmpi, A64_T, (i - 8) * 8);
      }
      // add x12, sp, #regs*16
      A64W(tmpi, 0x91000000 | ((regs * 16) << 10) | (A64_SP << 5) | A64_T);
      A64SpStr(tmpi, A64_T, (regs - 8) * 8);
      A64SpStr(tmpi, A64_LR, (regs - 7) * 8);
      A64W(tmpi, 0xD63F0000 | (A64_IP0 << 5));
      A64SpLdr(tmpi, A64_LR, (regs - 7) * 8);
      return;
    }
  } else if (regs > 8) {
    // Arguments 9 and up go on the stack as the host passes them: 8-byte words from the sp at
    // the blr. Load x0..x7 (slots 0..7, 128 bytes, are then free) and pack argument 8+j from
    // slot 8+j to [sp + 8j]: each store lands below the slot it reads, which is already
    // consumed. x30 is kept ABOVE the packed words: everything below the blr's sp is the
    // callee's (a guest callee's 80-byte block took a word kept at [sp-16] and returned to it).
    for (i = 0; i < 8; i++)
      A64SpLdr(tmpi, i, i * 16);
    for (i = 8; i < n; i++) {
      A64SpLdr(tmpi, A64_T, i * 16);
      A64SpStr(tmpi, A64_T, (i - 8) * 8);
    }
    A64SpStr(tmpi, A64_LR, (n - 8) * 8);
    A64W(tmpi, 0xD63F0000 | (A64_IP0 << 5));
    A64SpLdr(tmpi, A64_LR, (n - 8) * 8);
    return;
  }
  for (i = 0; i < regs; i++)
    A64SpLdr(tmpi, i, i * 16);
  if (va_slot >= 0) {
    // add x<regs>, sp, #regs*16
    A64W(tmpi, 0x91000000 | ((regs * 16) << 10) | (A64_SP << 5) | regs);
  }
  if (regs)
    A64SpImm(tmpi, regs * 16);
  // blr overwrites x30. Code with no ENTER (a statement, called by ExePutS) still needs its
  // own return address in x30 for its final ret, so it is kept across the call.
  A64Push(tmpi, A64_LR);
  A64W(tmpi, 0xD63F0000 | (A64_IP0 << 5));
  A64Pop(tmpi, A64_LR);
  if (regs)
    A64SpImm(tmpi, -regs * 16);
}

I64 A64ArgBlock(I64 nargs)
{
  //x29/x30 then the register arguments, rounded to 16.
  return 16 + ((nargs * 8 + 15) & ~15);
}

I64 A64Frame(I64 frame)
{
  //Locals, rounded to 16, plus 16 for the saved x19.
  return ((frame + 15) & ~15) + 16;
}

U0 BSAEnter(CIntermediateCode *tmpi, I64 nargs, I64 frame)
{
  //Parameters 9 and up arrive above the entry sp, 8 bytes apart (the host convention), so a
  //block for eight register arguments (80 bytes) puts them right where [x29 + 16 + 8i]
  //continues: nothing to copy, and the caller pops them.
  I64 i, s, f = A64Frame(frame), regs = nargs;
  if (regs > 8)
    regs = 8;
  s = A64ArgBlock(regs);
  A64SpImm(tmpi, -s);
  A64SpStr(tmpi, A64_FP, 0);
  A64SpStr(tmpi, A64_LR, 8);
  for (i = 0; i < regs; i++)
    A64SpStr(tmpi, i, 16 + i * 8);
  // mov x29, sp (add x29, sp, #0)
  A64W(tmpi, 0x910003FD);
  // sp = x29 - f (sub sp, x29, x12, the extended-register form)
  A64Imm(tmpi, A64_T, f);
  A64W(tmpi, 0xCB2063A0 | (A64_T << 16) | A64_SP);
  A64SpStr(tmpi, 19, 0);
}

U0 BSALeave(CIntermediateCode *tmpi, I64 nargs, I64 frame)
{
  I64 s, f = A64Frame(frame);
  if (nargs > 8)
    nargs = 8;
  s = A64ArgBlock(nargs);
  A64Imm(tmpi, A64_T, f);
  A64W(tmpi, 0xCB2063A0 | (A64_T << 16) | A64_SP);
  A64SpLdr(tmpi, 19, 0);
  // mov sp, x29 (add sp, x29, #0)
  A64W(tmpi, 0x910003BF);
  A64SpLdr(tmpi, A64_FP, 0);
  A64SpLdr(tmpi, A64_LR, 8);
  A64SpImm(tmpi, s);
  A64W(tmpi, 0xD65F03C0);
}

U0 BSAEnterVa(CIntermediateCode *tmpi, I64 n, I64 frame)
{
  //A varargs definition: n fixed arguments, then argc in x<n> and argv (a pointer) in
  //x<n+1>. The block is x29/x30, the fixed arguments, argc, then the argc values copied from
  //argv, rounded to 16: [x29 + 16 + 8i] as the front end expects. Its size is known only at
  //run time, so the entry sp (x17) is kept at [sp+8], the free half of x19's 16 bytes.
  //With more than 6 fixed, argc (if n >= 8) and argv are wire arguments 8 and up, at
  //[x17 + 8(i-8)] (the host's stack words, the caller pops them): argc goes to x14 (the loop
  //counts it down, so its block word is copied from the stack again) and argv to x16 (IP0,
  //dead at entry); the fixed ones from 8 are copied through x15.
  I64 i, f = A64Frame(frame), k = 16 + 8 * (n + 1), rc = n, rv = n + 1;
  // mov x17, sp
  A64W(tmpi, 0x910003F1);
  if (n >= 8) {
    // ldr x14, [x17, #8(n-8)]
    A64W(tmpi, 0xF9400000 | ((n - 8) << 10) | (17 << 5) | 14);
    rc = 14;
  }
  if (n + 1 >= 8) {
    A64W(tmpi, 0xF9400000 | ((n + 1 - 8) << 10) | (17 << 5) | A64_IP0);
    rv = A64_IP0;
  }
  // x11 = (argc*8 + k + 15) & ~15: lsl x11, x<rc>, #3; add x11, x11, #k+15; and x11, x11, #~15
  A64W(tmpi, 0xD37DF000 | (rc << 5) | A64_P);
  A64W(tmpi, 0x91000000 | ((k + 15) << 10) | (A64_P << 5) | A64_P);
  A64W(tmpi, 0x927CEC00 | (A64_P << 5) | A64_P);
  // sub sp, sp, x11
  A64W(tmpi, 0xCB2063FF | (A64_P << 16));
  // x13 = sp + k; x14 = argc
  A64W(tmpi, 0x91000000 | (k << 10) | (A64_SP << 5) | 13);
  if (rc != 14)
    A64Mov(tmpi, 14, rc);
  // L: cbz x14, D; ldr x15, [argv], #8; str x15, [x13], #8; sub x14, x14, #1; b L; D:
  A64W(tmpi, 0xB4000000 | (5 << 5) | 14);
  A64W(tmpi, 0xF8408400 | (rv << 5) | 15);
  A64W(tmpi, 0xF8008400 | (13 << 5) | 15);
  A64W(tmpi, 0xD1000400 | (14 << 5) | 14);
  A64W(tmpi, 0x17FFFFFC);
  // stp x29, x30, [sp]; then the register arguments in pairs (an IC body has 131 bytes)
  A64W(tmpi, 0xA9000000 | (A64_LR << 10) | (A64_SP << 5) | A64_FP);
  for (i = 0; i <= n; i++) {
    if (i < 8 && i + 1 <= n && i + 1 < 8) {
      // stp x<i>, x<i+1>, [sp, #16+8i]
      A64W(tmpi, 0xA9000000 | ((2 + i) << 15) | ((i + 1) << 10) | (A64_SP << 5) | i);
      i++;
    } else if (i < 8)
      A64SpStr(tmpi, i, 16 + i * 8);
    else {
      // ldr x15, [x17, #8(i-8)]
      A64W(tmpi, 0xF9400000 | ((i - 8) << 10) | (17 << 5) | 15);
      A64SpStr(tmpi, 15, 16 + i * 8);
    }
  }
  // mov x29, sp; sp = x29 - f
  A64W(tmpi, 0x910003FD);
  A64Imm(tmpi, A64_T, f);
  A64W(tmpi, 0xCB2063A0 | (A64_T << 16) | A64_SP);
  A64SpStr(tmpi, 19, 0);
  A64SpStr(tmpi, 17, 8);
}

U0 BSALeaveVa(CIntermediateCode *tmpi, I64 frame)
{
  I64 f = A64Frame(frame);
  A64Imm(tmpi, A64_T, f);
  A64W(tmpi, 0xCB2063A0 | (A64_T << 16) | A64_SP);
  A64SpLdr(tmpi, 19, 0);
  A64SpLdr(tmpi, 17, 8);
  // mov sp, x29
  A64W(tmpi, 0x910003BF);
  A64SpLdr(tmpi, A64_FP, 0);
  A64SpLdr(tmpi, A64_LR, 8);
  // mov sp, x17
  A64W(tmpi, 0x9100023F);
  A64W(tmpi, 0xD65F03C0);
}

U0 BSARet(CIntermediateCode *tmpi)
{
  A64W(tmpi, 0xD65F03C0);
}

U0 BSASubCall(CIntermediateCode *tmpi, I64 rip, I64 target)
{
  //IC_SUB_CALL (a switch's start: block, which IC_RET returns from): bl target. The block's
  //own calls keep x30 (BSACall saves it around blr), so its ret finds this return address.
  I64 off = target - (rip + tmpi->ic_cnt);
  A64W(tmpi, 0x94000000 | ((off >> 2) & 0x3FFFFFF));
}

U0 BSARetFromA(CIntermediateCode *tmpi)
{
  A64Mov(tmpi, 0, A64_A);
}

U0 BSAFromRet(CIntermediateCode *tmpi)
{
  A64Mov(tmpi, A64_A, 0);
}

U0 BSATrapFill(U8 *buf, I64 size)
{
  //brk #0 everywhere: a synchronous exception.
  I64 i;
  for (i = 0; i + 3 < size; i += 4)
    *(buf + i)(U32 *) = 0xD4200000;
}

U0 BSACodeDone(U8 *buf, I64 size)
{
  //Clean the data side and invalidate the instruction side over the emitted code.
  I64 lo = buf(I64) & ~63, hi = (buf(I64) + size + 63) & ~63;
  ArmSyncCode(lo, hi - lo);
}
#include "/Compiler/AsmStk_arm64.HC"
