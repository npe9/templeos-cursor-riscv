// BackStk_m68k.HC -- the 68040's primitives for the neutral guest back end Compiler/BackStk.HC
// (include this file first). Each primitive appends BIG-ENDIAN 16-bit words to tmpi->ic_body:
// an opcode word, then its extension words in order. Every form was checked against GNU
// m68k-elf-as -m68040 when it was written.
//
// A 64-BIT VALUE IS A PAIR. The 68040 has 32-bit registers, so every I64 the front end handles
// is (hi, lo), BIG-endian in memory: hi at +0, lo at +4. A pointer is the lo word.
//   A = d0:d1 (hi:lo; also the host's return pair), B = d2:d3, P = a0 (a pointer: lo only).
//   a1 is the scratch base address of one primitive (a logical register's pointer, a global's
//   address, a call's target). Logical registers (StkRegs.HH: KernelA's numbers):
//   r0 -> d4:d5   r8 -> d6:d7   r9 -> a3:a4   r5 (RBP) -> a6
// r9 is the temporary the front end keeps across a call: a3/a4, which the host m68k back end
// never touches (regs.h), saved by BSAEnter and restored by BSALeave. r0 and r8 are saved
// around a call by CALL_START's mask, as on the other arms. Others refuse by name.
//
// THE EVAL STACK. A slot is 8 bytes, as the front end counts: push = move.l lo,-(sp); move.l
// hi,-(sp), so the slot reads back as a big-endian I64 at (sp).
//
// CONVENTION. The host m68k convention (be_m68k.c IC_ENTER) passes EVERY argument on the stack,
// argument 0 pushed FIRST, so it is the DEEPEST: at the callee's entry argument i of n is the
// pair at sp+4+8(n-1-i), above the return address. The front end wants upstream's layout, the
// mirror image ([fp+16+8i] = argument i, the first nearest). BSACall therefore pushes a copy of
// the arguments in the host's order (and pops it after the call, so ADD_RSP still pops exactly
// what the front end pushed); BSAEnter pushes a copy in the front end's order below the return
// address (and BSALeave drops it). A varargs callee takes the fixed arguments, argc, then argv
// = a POINTER to the values (measured from --target m68k: host callers build the array in their
// frame); a guest caller passes the address of its own inline values.
//
// BIG-ENDIAN PARAMETERS. A parameter is an 8-byte slot, and the front end reads a narrow one
// (U8 a) at the slot's address. On a big-endian arm the low byte is at +7, so the prologue
// copies each narrow parameter to its slot's HEAD at its own width (M68NarrowParamsToHead), as
// the host's does (be_m68k.c, M8). Every access -- load, store and `&a` -- is then at the
// slot's address. Redirecting loads and stores to the tail instead, as this file first did,
// could not follow `&a`: a read through the pointer got the top byte, 0 for a small value
// (K6: x_params_addr and x_redef_params disagreed with the host, silently).
//
// 64-BIT WORK THE 68040 DOES NOT HAVE. Add/sub/compare are add+addx / sub+subx (Z after subx is
// the whole 64-bit result's); multiply is three mulu.l; shifts loop one bit per step. Divide,
// modulo and the integer<->F64 conversions call the out-of-line helpers at the bottom
// (M68BsDivMod, M68BsI2F, M68BsF2I: the host back end's own sequences, KDivMod and
// KConvertSlot), which save every register they use except A, so B and P survive them. The
// IEEE operations go through the FPU: the harness runs FPCR in DOUBLE precision, round to
// nearest, so each rounds once, to double, as on the other arms.
//
// WHAT A PRIMITIVE MAY CLOBBER. BSAOp keeps P always and B for ADD/SUB (BSIncDec's post form
// reads B after them); MUL and the shifts consume B. BSABr keeps A and B (BSSwitch and the *2
// branches read them after it). BSACvt keeps whichever of A/B it does not convert, and P.
//
// FIXED SIZE: branches are bcc.l/bra.l/bsr.l and PC-relative addresses lea (bd.l,pc): a form's
// length never depends on a label. A displacement past 16 bits refuses.
#define BS_ARCH		"m68k"
#define BS_SLOT		8
// This arm writes AOT modules (BackStk.HC, AOT). An import is the 32-bit immediate of a movea.l.
#define BS_AOT		1
#define BS_IMPORT_IET	IET_IMM_U32
#define M68_D0		0
#define M68_D1		1
#define M68_D2		2
#define M68_D3		3
#define M68_D4		4
#define M68_D5		5
#define M68_D6		6
#define M68_D7		7
#define M68_A0		8
#define M68_A1		9
#define M68_A2		10
#define M68_A3		11
#define M68_A4		12
#define M68_A6		14
#define M68_SP		15
// move sizes (the move opcode's size field)
#define M68_SZB		1
#define M68_SZL		2
#define M68_SZW		3
// effective-address modes
#define M68_MD		0
#define M68_MA		1
#define M68_MIND	2
#define M68_MPOST	3
#define M68_MPRE	4
#define M68_MDISP	5
#define M68_MEXT	7
// mode 7 registers: absolute long, immediate
#define M68_XABSL	1
#define M68_XIMM	4
// M68BsDivMod's mode word: bit 0 = the remainder, bit 1 = signed
#define M68_DM_REM	1
#define M68_DM_SGN	2
extern U0 BSRefuse(CIntermediateCode *tmpi, U8 *why);
extern U0 BSB(CIntermediateCode *tmpi, I64 b);
extern U0 BSRtFix(CIntermediateCode *tmpi, U8 *name, I64 at);
extern U0 BSRtName(U8 *name, U8 *addr);
#include "/Compiler/AsmText.HC"
_extern M68BsDivMod U0 M68BsDivMod();
_extern M68BsI2F U0 M68BsI2F();
_extern M68BsF2I U0 M68BsF2I();
U0 M68W(CIntermediateCode *tmpi, I64 w)
{
  //ONE 16-bit word, high byte first.
  BSB(tmpi, (w >> 8) & 0xFF);
  BSB(tmpi, w & 0xFF);
}

U0 M68L(CIntermediateCode *tmpi, I64 v)
{
  M68W(tmpi, (v >> 16) & 0xFFFF);
  M68W(tmpi, v & 0xFFFF);
}

U0 M68D16(CIntermediateCode *tmpi, I64 d)
{
  if (d < -32768 || d > 32767)
    BSRefuse(tmpi, "a displacement past 16 bits");
  M68W(tmpi, d & 0xFFFF);
}

I64 M68Mode(I64 r)
{
  //A register's own mode: Dn or An.
  if (r >= 8)
    return M68_MA;
  return M68_MD;
}

U0 M68Ext(CIntermediateCode *tmpi, I64 sz, I64 m, I64 r, I64 d)
{
  //The extension words of one operand.
  if (m == M68_MDISP)
    M68D16(tmpi, d);
  else if (m == M68_MEXT && r == M68_XABSL)
    M68L(tmpi, d);
  else if (m == M68_MEXT && r == M68_XIMM) {
    if (sz == M68_SZL)
      M68L(tmpi, d);
    else if (sz == M68_SZW)
      M68W(tmpi, d & 0xFFFF);
    else
      M68W(tmpi, d & 0xFF);
  }
}

U0 M68Mv(CIntermediateCode *tmpi, I64 sz, I64 dm, I64 dr, I64 dd, I64 sm, I64 sr, I64 sd)
{
  //move.<sz> <src>,<dst>; (0,An) is written (An), as GNU as does. A destination An is movea.
  if (sm == M68_MDISP && !sd)
    sm = M68_MIND;
  if (dm == M68_MDISP && !dd)
    dm = M68_MIND;
  M68W(tmpi, (sz << 12) | ((dr & 7) << 9) | (dm << 6) | (sm << 3) | (sr & 7));
  M68Ext(tmpi, sz, sm, sr, sd);
  M68Ext(tmpi, sz, dm, dr, dd);
}

U0 M68MvRR(CIntermediateCode *tmpi, I64 dst, I64 src)
{
  //move.l Rs,Rd between any two registers (movea for an address register).
  M68Mv(tmpi, M68_SZL, M68Mode(dst), dst, 0, M68Mode(src), src, 0);
}

U0 M68Lea(CIntermediateCode *tmpi, I64 an, I64 base, I64 d)
{
  //lea (d,An),Am
  if (!d)
    M68W(tmpi, 0x41C0 | ((an & 7) << 9) | (M68_MIND << 3) | (base & 7));
  else {
    M68W(tmpi, 0x41C0 | ((an & 7) << 9) | (M68_MDISP << 3) | (base & 7));
    M68D16(tmpi, d);
  }
}

U0 M68PushR(CIntermediateCode *tmpi, I64 r)
{
  //move.l Rn,-(sp)
  M68Mv(tmpi, M68_SZL, M68_MPRE, 7, 0, M68Mode(r), r, 0);
}

U0 M68PopR(CIntermediateCode *tmpi, I64 r)
{
  //move.l (sp)+,Rn
  M68Mv(tmpi, M68_SZL, M68Mode(r), r, 0, M68_MPOST, 7, 0);
}

U0 M68PushZero(CIntermediateCode *tmpi)
{
  //clr.l -(sp)
  M68W(tmpi, 0x42A7);
}

U0 M68Moveq(CIntermediateCode *tmpi, I64 dn, I64 v)
{
  M68W(tmpi, 0x7000 | (dn << 9) | (v & 0xFF));
}

U0 M68ImmD(CIntermediateCode *tmpi, I64 dn, I64 v)
{
  //dn = the 32-bit v: moveq when it fits, else move.l #v.
  I64 s = v & 0xFFFFFFFF;
  if (s & 0x80000000)
    s |= ~0xFFFFFFFF;
  if (s >= -128 && s <= 127)
    M68Moveq(tmpi, dn, s);
  else
    M68Mv(tmpi, M68_SZL, M68_MD, dn, 0, M68_MEXT, M68_XIMM, v & 0xFFFFFFFF);
}

U0 M68ImmA(CIntermediateCode *tmpi, I64 an, I64 v)
{
  //movea.l #v,An
  M68Mv(tmpi, M68_SZL, M68_MA, an, 0, M68_MEXT, M68_XIMM, v & 0xFFFFFFFF);
}

U0 M68RtA(CIntermediateCode *tmpi, I64 an, U8 *name, U8 *addr)
{
  //An = the image's run-time <name>: its address under JIT, an import Load fills in a module.
  //BS_CTRL_AOT_RT is the AOT smoke's control: the compiling image's address in the module.
#ifndef BS_CTRL_AOT_RT
  if (bs_aot_rip >= 0) {
    BSRtFix(tmpi, name, tmpi->ic_cnt + 2);
    addr = 0;
  }
#endif
  no_warn name;
  M68ImmA(tmpi, an, addr);
}

U0 M68LeaPcA(CIntermediateCode *tmpi, I64 an, I64 d)
{
  //lea (bd.l,pc),An, the full-format extension, always 8 bytes. d counts from that extension word.
  M68W(tmpi, 0x41FB | ((an & 7) << 9));
  M68W(tmpi, 0x0170);
  M68L(tmpi, d);
}

U0 M68GlblA(CIntermediateCode *tmpi, I64 an, I64 addr)
{
  //An = a global's address: absolute under JIT, a module offset in an AOT compile.
  //BS_CTRL_AOT_ABS is the AOT smoke's control: the module offset used as if it were an address.
#ifdef BS_CTRL_AOT_ABS
  M68ImmA(tmpi, an, addr);
#else
  if (bs_aot_rip >= 0)
    M68LeaPcA(tmpi, an, addr - (bs_aot_rip + bs_ic_rip + tmpi->ic_cnt + 2));
  else
    M68ImmA(tmpi, an, addr);
#endif
}

U0 M68ExtbL(CIntermediateCode *tmpi, I64 dn)
{
  M68W(tmpi, 0x49C0 | dn);
}

U0 M68SignFill(CIntermediateCode *tmpi, I64 hi, I64 lo)
{
  //hi = lo's sign, all 32 bits: move.l lo,hi; smi hi; extb.l hi
  M68MvRR(tmpi, hi, lo);
  M68W(tmpi, 0x5BC0 | hi);
  M68ExtbL(tmpi, hi);
}

I64 M68Width(I64 raw)
{
  switch (raw) {
    case RT_I8 :
    case RT_U8 :
    return 1;
    case RT_I16 :
    case RT_U16 :
    return 2;
    case RT_I32 :
    case RT_U32 :
    return 4;
  }
  return 8;
}

U0 M68LoadRaw(CIntermediateCode *tmpi, I64 hi, I64 lo, I64 raw, I64 an, I64 d)
{
  //The pair hi:lo = the raw-typed value at (d,An), sign- or zero-extended.
  switch (raw) {
    case RT_I8 :
    M68Mv(tmpi, M68_SZB, M68_MD, lo, 0, M68_MDISP, an, d);
    M68ExtbL(tmpi, lo);
    M68SignFill(tmpi, hi, lo);
    break;
    case RT_U8 :
    M68Moveq(tmpi, lo, 0);
    M68Mv(tmpi, M68_SZB, M68_MD, lo, 0, M68_MDISP, an, d);
    M68Moveq(tmpi, hi, 0);
    break;
    case RT_I16 :
    M68Mv(tmpi, M68_SZW, M68_MD, lo, 0, M68_MDISP, an, d);
    M68W(tmpi, 0x48C0 | lo);
    M68SignFill(tmpi, hi, lo);
    break;
    case RT_U16 :
    M68Moveq(tmpi, lo, 0);
    M68Mv(tmpi, M68_SZW, M68_MD, lo, 0, M68_MDISP, an, d);
    M68Moveq(tmpi, hi, 0);
    break;
    case RT_I32 :
    M68Mv(tmpi, M68_SZL, M68_MD, lo, 0, M68_MDISP, an, d);
    M68SignFill(tmpi, hi, lo);
    break;
    case RT_U32 :
    M68Mv(tmpi, M68_SZL, M68_MD, lo, 0, M68_MDISP, an, d);
    M68Moveq(tmpi, hi, 0);
    break;
    default:
    M68Mv(tmpi, M68_SZL, M68_MD, hi, 0, M68_MDISP, an, d);
    M68Mv(tmpi, M68_SZL, M68_MD, lo, 0, M68_MDISP, an, d + 4);
  }
}

U0 M68StoreRaw(CIntermediateCode *tmpi, I64 hi, I64 lo, I64 raw, I64 an, I64 d)
{
  //A narrow store writes lo's low bytes; an I64/F64 writes both words.
  switch (M68Width(raw)) {
    case 1 :
    M68Mv(tmpi, M68_SZB, M68_MDISP, an, d, M68_MD, lo, 0);
    break;
    case 2 :
    M68Mv(tmpi, M68_SZW, M68_MDISP, an, d, M68_MD, lo, 0);
    break;
    case 4 :
    M68Mv(tmpi, M68_SZL, M68_MDISP, an, d, M68_MD, lo, 0);
    break;
    default:
    M68Mv(tmpi, M68_SZL, M68_MDISP, an, d, M68_MD, hi, 0);
    M68Mv(tmpi, M68_SZL, M68_MDISP, an, d + 4, M68_MD, lo, 0);
  }
}

I64 M68Hi(CIntermediateCode *tmpi, I64 which)
{
  switch (which) {
    case BS_A :
    return M68_D0;
    case BS_B :
    return M68_D2;
  }
  BSRefuse(tmpi, "a pair that is not A or B");
  return 0;
}

I64 M68Lo(CIntermediateCode *tmpi, I64 which)
{
  return M68Hi(tmpi, which) + 1;
}

I64 M68LogHi(CIntermediateCode *tmpi, I64 lreg)
{
  //The logical register's high register (its low one is the next number).
  switch (lreg & 0x3F) {
    case REG_RAX :
    return M68_D4;
    case REG_R8 :
    return M68_D6;
    case 9 :
    return M68_A3;
  }
  BSRefuse(tmpi, "a logical register with no m68k mapping");
  return 0;
}

I64 M68Base(CIntermediateCode *tmpi, I64 lreg)
{
  //An address register holding the logical register's pointer value: a6 for the frame, a4 for
  //r9 (its lo), else its lo copied to a1.
  I64 h;
  if ((lreg & 0x3F) == REG_RBP)
    return M68_A6;
  h = M68LogHi(tmpi, lreg);
  if (h >= 8)
    return h + 1;
  M68MvRR(tmpi, M68_A1, h + 1);
  return M68_A1;
}

U0 BSALoad(CIntermediateCode *tmpi, I64 which, I64 type, I64 lreg, I64 disp)
{
  I64 hi, lo, an, lh, raw = type & 0xFF;
  if (which == BS_P) {
    switch (type & MDG_MASK) {
      case MDF_IMM :
      M68ImmA(tmpi, M68_A0, disp);
      break;
      case MDF_REG :
      if ((lreg & 0x3F) == REG_RBP)
        M68MvRR(tmpi, M68_A0, M68_A6);
      else
        M68MvRR(tmpi, M68_A0, M68LogHi(tmpi, lreg) + 1);
      break;
      case MDF_DISP :
      if (M68Width(raw) != 8)
        BSRefuse(tmpi, "a narrow pointer operand");
      an = M68Base(tmpi, lreg);
      M68Mv(tmpi, M68_SZL, M68_MA, M68_A0, 0, M68_MDISP, an, disp + 4);
      break;
      case MDF_STK :
      M68Mv(tmpi, M68_SZL, M68_MA, M68_A0, 0, M68_MDISP, 7, 4);
      M68Lea(tmpi, M68_SP, M68_SP, 8);
      break;
      case MDF_RIP_DISP32 :
      if (M68Width(raw) != 8)
        BSRefuse(tmpi, "a narrow pointer operand");
      M68GlblA(tmpi, M68_A1, disp);
      M68Mv(tmpi, M68_SZL, M68_MA, M68_A0, 0, M68_MDISP, M68_A1, 4);
      break;
      default:
      BSRefuse(tmpi, "an operand mode with no m68k pointer load (SIB)");
    }
    return;
  }
  hi = M68Hi(tmpi, which);
  lo = hi + 1;
  switch (type & MDG_MASK) {
    case MDF_IMM :
    M68ImmD(tmpi, hi, (disp >> 32) & 0xFFFFFFFF);
    M68ImmD(tmpi, lo, disp & 0xFFFFFFFF);
    break;
    case MDF_REG :
    if ((lreg & 0x3F) == REG_RBP) {
      M68MvRR(tmpi, lo, M68_A6);
      M68Moveq(tmpi, hi, 0);
    } else {
      lh = M68LogHi(tmpi, lreg);
      M68MvRR(tmpi, hi, lh);
      M68MvRR(tmpi, lo, lh + 1);
    }
    break;
    case MDF_DISP :
    an = M68Base(tmpi, lreg);
    M68LoadRaw(tmpi, hi, lo, raw, an, disp);
    break;
    case MDF_STK :
    M68PopR(tmpi, hi);
    M68PopR(tmpi, lo);
    break;
    case MDF_RIP_DISP32 :
    M68GlblA(tmpi, M68_A1, disp);
    M68LoadRaw(tmpi, hi, lo, raw, M68_A1, 0);
    break;
    default:
    BSRefuse(tmpi, "an operand mode with no m68k load (SIB)");
  }
}

U0 BSAStore(CIntermediateCode *tmpi, I64 which, I64 type, I64 lreg, I64 disp)
{
  I64 hi = M68Hi(tmpi, which), lo = hi + 1, an, lh, raw = type & 0xFF;
  switch (type & MDG_MASK) {
    case MDF_REG :
    if ((lreg & 0x3F) == REG_RBP)
      BSRefuse(tmpi, "a store to the frame register");
    lh = M68LogHi(tmpi, lreg);
    M68MvRR(tmpi, lh, hi);
    M68MvRR(tmpi, lh + 1, lo);
    break;
    case MDF_DISP :
    an = M68Base(tmpi, lreg);
    M68StoreRaw(tmpi, hi, lo, raw, an, disp);
    break;
    case MDF_STK :
    M68PushR(tmpi, lo);
    M68PushR(tmpi, hi);
    break;
    case MDF_RIP_DISP32 :
    M68GlblA(tmpi, M68_A1, disp);
    M68StoreRaw(tmpi, hi, lo, raw, M68_A1, 0);
    break;
    default:
    BSRefuse(tmpi, "a result mode with no m68k store (SIB)");
  }
}

I64 M68PtrBase(CIntermediateCode *tmpi, I64 ptr)
{
  //The address register a pointer in P, A or B is used through.
  if (ptr == BS_P)
    return M68_A0;
  M68MvRR(tmpi, M68_A1, M68Lo(tmpi, ptr));
  return M68_A1;
}

U0 BSALoadThru(CIntermediateCode *tmpi, I64 which, I64 ptr, I64 raw)
{
  I64 an = M68PtrBase(tmpi, ptr), hi;
  if (which == BS_P) {
    if (M68Width(raw) != 8)
      BSRefuse(tmpi, "a narrow pointer load");
    M68Mv(tmpi, M68_SZL, M68_MA, M68_A0, 0, M68_MDISP, an, 4);
    return;
  }
  hi = M68Hi(tmpi, which);
  M68LoadRaw(tmpi, hi, hi + 1, raw, an, 0);
}

U0 BSAStoreThru(CIntermediateCode *tmpi, I64 ptr, I64 which, I64 raw)
{
  I64 an = M68PtrBase(tmpi, ptr), hi = M68Hi(tmpi, which);
  M68StoreRaw(tmpi, hi, hi + 1, raw, an, 0);
}

U0 BSALea(CIntermediateCode *tmpi, I64 which, I64 lreg, I64 disp)
{
  //dst = logical register + disp (an address: hi is 0)
  I64 an = M68Base(tmpi, lreg), hi;
  if (which == BS_P) {
    M68Lea(tmpi, M68_A0, an, disp);
    return;
  }
  hi = M68Hi(tmpi, which);
  M68Lea(tmpi, M68_A1, an, disp);
  M68MvRR(tmpi, hi + 1, M68_A1);
  M68Moveq(tmpi, hi, 0);
}

U0 BSAPushLogical(CIntermediateCode *tmpi, I64 lreg)
{
  I64 lh;
  if ((lreg & 0x3F) == REG_RBP) {
    M68PushR(tmpi, M68_A6);
    M68PushZero(tmpi);
    return;
  }
  lh = M68LogHi(tmpi, lreg);
  M68PushR(tmpi, lh + 1);
  M68PushR(tmpi, lh);
}

U0 BSAPopLogical(CIntermediateCode *tmpi, I64 lreg)
{
  I64 lh;
  if ((lreg & 0x3F) == REG_RBP)
    BSRefuse(tmpi, "a pop into the frame register");
  lh = M68LogHi(tmpi, lreg);
  M68PopR(tmpi, lh);
  M68PopR(tmpi, lh + 1);
}

U0 BSAImm(CIntermediateCode *tmpi, I64 which, I64 imm)
{
  I64 hi;
  if (which == BS_P) {
    M68ImmA(tmpi, M68_A0, imm);
    return;
  }
  hi = M68Hi(tmpi, which);
  M68ImmD(tmpi, hi, (imm >> 32) & 0xFFFFFFFF);
  M68ImmD(tmpi, hi + 1, imm & 0xFFFFFFFF);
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

// ATOMIC EXCHANGE: the host's cas2.l loop. A's lo (d1) is the address: a1 the high long, a2 the
// low (+4, big-endian). a2 is the hold's high word, so it is saved around the sequence. cas2
// reloads d0:d1 when it loses, and the loop retries; d0:d1 = A ends as the old value. Words
// from m68k-elf-as -m68040:
//   movea.l d1,a1; move.l a2,-(sp); lea 4(a1),a2; move.l (a1),d0; move.l (a2),d1;
//   L: cas2.l d0:d1,d2:d3,(a1):(a2); bne.s L; movea.l (sp)+,a2
U0 BSAXchg(CIntermediateCode *tmpi)
{
  M68W(tmpi, 0x2241);
  M68W(tmpi, 0x2F0A);
  M68W(tmpi, 0x45E9);
  M68W(tmpi, 0x0004);
  M68W(tmpi, 0x2011);
  M68W(tmpi, 0x2212);
  M68W(tmpi, 0x0EFC);
  M68W(tmpi, 0x9080);
  M68W(tmpi, 0xA0C1);
  M68W(tmpi, 0x66F8);
  M68W(tmpi, 0x245F);
}

// LOCKED BIT OP: the host's cas.b loop on the ONE BYTE field + (bit >> 3). a1 = the byte
// (d1 + the low long of the 64-bit bit >> 3, which is (lo >> 3) | (hi << 29)), d3 = bit & 7,
// d2 = the mask, d0 the old byte, d1 the new one. RESET is (old | mask) ^ mask: no data
// register is free for ~mask. cas.b reloads d0 when it loses. A ends as 0:old bit. Words from
// m68k-elf-as -m68040:
//   movea.l d1,a1; move.l d3,d0; lsr.l #3,d0; move.l d2,d1; ror.l #3,d1;
//   andi.l #$E0000000,d1; or.l d1,d0; adda.l d0,a1; andi.l #7,d3; moveq #1,d2; lsl.l d3,d2
//   move.b (a1),d0; L: move.l d0,d1; or.l d2,d1 | or.l d2,d1 + eor.l d2,d1 | eor.l d2,d1
//   cas.b d0,d1,(a1); bne.s L; and.l d2,d0; lsr.l d3,d0; move.l d0,d1; moveq #0,d0
U0 BSALockBit(CIntermediateCode *tmpi, I64 op)
{
  M68W(tmpi, 0x2241);
  M68W(tmpi, 0x2003);
  M68W(tmpi, 0xE688);
  M68W(tmpi, 0x2202);
  M68W(tmpi, 0xE699);
  M68W(tmpi, 0x0281);
  M68L(tmpi, 0xE0000000);
  M68W(tmpi, 0x8081);
  M68W(tmpi, 0xD3C0);
  M68W(tmpi, 0x0283);
  M68L(tmpi, 7);
  M68W(tmpi, 0x7401);
  M68W(tmpi, 0xE7AA);
  M68W(tmpi, 0x1011);
  M68W(tmpi, 0x2200);
  if (op != 2)
    M68W(tmpi, 0x8282);
  if (op != 0)
    M68W(tmpi, 0xB581);
  M68W(tmpi, 0x0AD1);
  M68W(tmpi, 0x0040);
  if (op == 1)
    M68W(tmpi, 0x66F4);
  else
    M68W(tmpi, 0x66F6);
  M68W(tmpi, 0xC082);
  M68W(tmpi, 0xE6A8);
  M68W(tmpi, 0x2200);
  M68W(tmpi, 0x7000);
}

// SYSTEM OPS (BSSysOp): SR is the interrupt-status word; `move sr,dn` writes the low WORD only,
// so A is cleared first. INVLPG is the host's: pflush (a1) under DFC 5 then 1, DFC put back (B,
// d2:d3, is dead here). HLT is stop #$2000, which LOADS SR (not wfi's semantics; host M68Stop).
// Words from m68k-elf-as -m68040.
U0 BSAGetFlags(CIntermediateCode *tmpi)
{
  M68W(tmpi, 0x7000); //moveq #0,d0
  M68W(tmpi, 0x7200); //moveq #0,d1
  M68W(tmpi, 0x40C1); //move.w sr,d1
}

U0 BSASetFlags(CIntermediateCode *tmpi)
{
  M68W(tmpi, 0x46C1); //move.w d1,sr
}

U0 BSAInvlPg(CIntermediateCode *tmpi)
{
  //movea.l d1,a1; movec dfc,d2; moveq #5,d3; movec d3,dfc; pflush (a1);
  //moveq #1,d3; movec d3,dfc; pflush (a1); movec d2,dfc
  M68W(tmpi, 0x2241);
  M68W(tmpi, 0x4E7A);
  M68W(tmpi, 0x2001);
  M68W(tmpi, 0x7605);
  M68W(tmpi, 0x4E7B);
  M68W(tmpi, 0x3001);
  M68W(tmpi, 0xF509);
  M68W(tmpi, 0x7601);
  M68W(tmpi, 0x4E7B);
  M68W(tmpi, 0x3001);
  M68W(tmpi, 0xF509);
  M68W(tmpi, 0x4E7B);
  M68W(tmpi, 0x2001);
}

U0 BSAHlt(CIntermediateCode *tmpi)
{
  M68W(tmpi, 0x4E72); //stop #$2000
  M68W(tmpi, 0x2000);
}

// The 68040 has no counter. As the host back end (be_m68k.c IC_GET_TSC), a 64-bit word that
// advances by one per read: monotonic, which a `GetTSC > stamp + delta` caller needs, but NOT
// time. The host keeps it at stmt_lock_addr + 8; the guest compiler keeps its own word, one per
// image. Not interrupt-atomic: a read that interrupts this one can repeat a value, never go back.
I64 bs_m68k_tsc = 0;

U0 BSAGetTsc(CIntermediateCode *tmpi)
{
  //movea.l #&bs_m68k_tsc,a1; move.l (a1),d0; move.l 4(a1),d1; moveq #1,d3; moveq #0,d2;
  //add.l d3,d1; addx.l d2,d0; move.l d0,(a1); move.l d1,4(a1)  (B is free here)
  M68RtA(tmpi, M68_A1, "bs_m68k_tsc", &bs_m68k_tsc);
  M68W(tmpi, 0x2011);
  M68W(tmpi, 0x2229);
  M68W(tmpi, 0x0004);
  M68W(tmpi, 0x7601);
  M68W(tmpi, 0x7400);
  M68W(tmpi, 0xD283);
  M68W(tmpi, 0xD182);
  M68W(tmpi, 0x2280);
  M68W(tmpi, 0x2341);
  M68W(tmpi, 0x0004);
}

U0 BSATrap(CIntermediateCode *tmpi)
{
  M68W(tmpi, 0x4AFC); //illegal
}

U0 BSAPause(CIntermediateCode *tmpi)
{
  M68W(tmpi, 0x4E71); //nop
}

// THE STACK POINTER, for try/throw only (BackStk.HC BSTry). A is the pair d0:d1; an address
// has a zero high half.
U0 BSAGetSp(CIntermediateCode *tmpi)
{
  M68MvRR(tmpi, M68_D1, M68_SP);
  M68Moveq(tmpi, M68_D0, 0);
}

U0 BSASetSp(CIntermediateCode *tmpi)
{
  M68MvRR(tmpi, M68_SP, M68_D1);
}

U0 BSASetFp(CIntermediateCode *tmpi)
{
  //BSAStore refuses a store to a6 (no IC writes the frame register but a throw)
  M68MvRR(tmpi, M68_A6, M68_D1);
}

U0 BSAIrq(CIntermediateCode *tmpi, Bool on)
{
  if (on) {
    M68W(tmpi, 0x027C); //andi.w #$F8FF,sr (IPL 0)
    M68W(tmpi, 0xF8FF);
  } else {
    M68W(tmpi, 0x007C); //ori.w #$0700,sr (IPL 7)
    M68W(tmpi, 0x0700);
  }
}

U0 BSASwapAB(CIntermediateCode *tmpi)
{
  //exg d0,d2; exg d1,d3
  M68W(tmpi, 0xC142);
  M68W(tmpi, 0xC343);
}

// THE HOLD (BSLogical: a chained compare's parked word, lifted off the stack across one IC).
// a2:a5 (hi:lo): no logical register; a2 is used only by BSAEnterVa at a function's entry and
// a5 by nothing. The host back end never keeps a value in either (regs.h: a2 is its unwind
// scratch, a3-a5 untouched), and the helpers save what they use.
U0 BSAHoldPop(CIntermediateCode *tmpi)
{
  //movea.l (sp)+,a2; movea.l (sp)+,a5
  M68W(tmpi, 0x245F);
  M68W(tmpi, 0x2A5F);
}

U0 BSAHoldPush(CIntermediateCode *tmpi)
{
  //move.l a5,-(sp); move.l a2,-(sp)
  M68W(tmpi, 0x2F0D);
  M68W(tmpi, 0x2F0A);
}

U0 BSARtNames()
{
  //This arm's run-time names, for the image that Loads a module (StkPubs.HC BSRtNames).
  BSRtName("M68BsDivMod", &M68BsDivMod);
  BSRtName("M68BsI2F", &M68BsI2F);
  BSRtName("M68BsF2I", &M68BsF2I);
  BSRtName("bs_m68k_tsc", &bs_m68k_tsc);
}

U0 M68Helper(CIntermediateCode *tmpi, U8 *name, U8 *fn)
{
  //movea.l #fn,a1; jsr (a1)
  M68RtA(tmpi, M68_A1, name, fn);
  M68W(tmpi, 0x4E91);
}

U0 M68Shift(CIntermediateCode *tmpi, I64 op)
{
  //A <<= / >>= B's low six bits, one bit a step: andi.l #63,d3; bra.s T; L: two shifts;
  //T: dbra d3,L. The count consumes B.
  M68W(tmpi, 0x0283);
  M68L(tmpi, 63);
  M68W(tmpi, 0x6004);
  switch (op) {
    case BS_SHL :
    //lsl.l #1,d1; roxl.l #1,d0
    M68W(tmpi, 0xE389);
    M68W(tmpi, 0xE390);
    break;
    case BS_SHR :
    //lsr.l #1,d0; roxr.l #1,d1
    M68W(tmpi, 0xE288);
    M68W(tmpi, 0xE291);
    break;
    default:
    //asr.l #1,d0; roxr.l #1,d1
    M68W(tmpi, 0xE280);
    M68W(tmpi, 0xE291);
  }
  M68W(tmpi, 0x51CB);
  M68W(tmpi, 0xFFFA);
}

U0 M68DivMod(CIntermediateCode *tmpi, I64 mode)
{
  //pea mode.w; the helper; lea 4(sp),sp. The helper keeps every register but A.
  M68W(tmpi, 0x4878);
  M68W(tmpi, mode);
  M68Helper(tmpi, "M68BsDivMod", &M68BsDivMod);
  M68Lea(tmpi, M68_SP, M68_SP, 4);
}

U0 BSAOp(CIntermediateCode *tmpi, I64 op)
{
  switch (op) {
    case BS_ADD :
    //add.l d3,d1; addx.l d2,d0
    M68W(tmpi, 0xD283);
    M68W(tmpi, 0xD182);
    break;
    case BS_SUB :
    //sub.l d3,d1; subx.l d2,d0
    M68W(tmpi, 0x9283);
    M68W(tmpi, 0x9182);
    break;
    case BS_AND :
    M68W(tmpi, 0xC283);
    M68W(tmpi, 0xC082);
    break;
    case BS_OR :
    M68W(tmpi, 0x8283);
    M68W(tmpi, 0x8082);
    break;
    case BS_XOR :
    //eor.l d3,d1; eor.l d2,d0
    M68W(tmpi, 0xB781);
    M68W(tmpi, 0xB580);
    break;
    case BS_MUL :
    //The low 64 bits of (ah:al)*(bh:bl): mulu.l d1,d2 (al*bh); mulu.l d3,d0 (ah*bl);
    //add.l d2,d0; mulu.l d3,d2:d1 (al*bl, 64 bits); add.l d2,d0
    M68W(tmpi, 0x4C01);
    M68W(tmpi, 0x2000);
    M68W(tmpi, 0x4C03);
    M68W(tmpi, 0x0000);
    M68W(tmpi, 0xD082);
    M68W(tmpi, 0x4C03);
    M68W(tmpi, 0x1402);
    M68W(tmpi, 0xD082);
    break;
    case BS_SHL :
    case BS_SHR :
    case BS_SAR :
    M68Shift(tmpi, op);
    break;
    case BS_DIV :
    M68DivMod(tmpi, M68_DM_SGN);
    break;
    case BS_UDIV :
    M68DivMod(tmpi, 0);
    break;
    case BS_MOD :
    M68DivMod(tmpi, M68_DM_SGN | M68_DM_REM);
    break;
    case BS_UMOD :
    M68DivMod(tmpi, M68_DM_REM);
    break;
    default:
    BSRefuse(tmpi, "bad BSAOp");
  }
}

I64 M68Cc(CIntermediateCode *tmpi, I64 cond)
{
  //The 68000 condition for a BS_ condition after a 64-bit sub/subx (C is a BORROW).
  switch (cond) {
    case BS_EQ :
    case BS_EQ + BS_UNS :
    case BS_Z :
    case BS_ANDZ :
    return 7;
    case BS_NE :
    case BS_NE + BS_UNS :
    case BS_NZ :
    case BS_ANDNZ :
    return 6;
    case BS_LT :
    return 13;
    case BS_GT :
    return 14;
    case BS_LE :
    return 15;
    case BS_GE :
    return 12;
    case BS_LT + BS_UNS :
    return 5;
    case BS_GT + BS_UNS :
    return 2;
    case BS_LE + BS_UNS :
    return 3;
    case BS_GE + BS_UNS :
    return 4;
  }
  BSRefuse(tmpi, "bad condition");
  return 0;
}

U0 M68Flags(CIntermediateCode *tmpi, I64 cond)
{
  //Set the condition codes for cond, CONSUMING A: or.l d1,d0 (zero test); and both halves,
  //then or (and-test); else sub.l d3,d1; subx.l d2,d0 (subx leaves Z set only if it was, so
  //Z is the whole 64-bit result's).
  if (cond == BS_Z || cond == BS_NZ)
    M68W(tmpi, 0x8081);
  else if (cond == BS_ANDZ || cond == BS_ANDNZ) {
    M68W(tmpi, 0xC283);
    M68W(tmpi, 0xC082);
    M68W(tmpi, 0x8081);
  } else {
    M68W(tmpi, 0x9283);
    M68W(tmpi, 0x9182);
  }
}

U0 M68SetA(CIntermediateCode *tmpi, I64 cc)
{
  //A = 0/1 from cc: scc d1; extb.l d1; neg.l d1; moveq #0,d0
  M68W(tmpi, 0x50C1 | (cc << 8));
  M68ExtbL(tmpi, M68_D1);
  M68W(tmpi, 0x4481);
  M68Moveq(tmpi, M68_D0, 0);
}

U0 BSACmpSet(CIntermediateCode *tmpi, I64 cond)
{
  M68Flags(tmpi, cond);
  M68SetA(tmpi, M68Cc(tmpi, cond));
}

U0 BSAUnary(CIntermediateCode *tmpi, I64 op)
{
  switch (op) {
    case BS_NEG :
    //neg.l d1; negx.l d0
    M68W(tmpi, 0x4481);
    M68W(tmpi, 0x4080);
    break;
    case BS_COM :
    M68W(tmpi, 0x4681);
    M68W(tmpi, 0x4680);
    break;
    case BS_NOT :
    M68Flags(tmpi, BS_Z);
    M68SetA(tmpi, 7);
    break;
    case BS_BOOL :
    M68Flags(tmpi, BS_Z);
    M68SetA(tmpi, 6);
    break;
    default:
    BSRefuse(tmpi, "bad BSAUnary");
  }
}
// FLOATING POINT. A and B hold F64 bit patterns; each goes to the FPU through the stack
// (fmove.d (sp)+,fpN), fp0 = A, fp1 = B, fp2 a scratch. Nothing lives in an FP register
// between ICs.
U0 M68ToFp(CIntermediateCode *tmpi, I64 which, I64 fp)
{
  I64 hi = M68Hi(tmpi, which);
  M68PushR(tmpi, hi + 1);
  M68PushR(tmpi, hi);
  //fmove.d (sp)+,fpN
  M68W(tmpi, 0xF21F);
  M68W(tmpi, 0x5400 | (fp << 7));
}

U0 M68FromFp(CIntermediateCode *tmpi, I64 fp)
{
  //A = fpN as a double: fmove.d fpN,-(sp); move.l (sp)+,d0; move.l (sp)+,d1
  M68W(tmpi, 0xF227);
  M68W(tmpi, 0x7400 | (fp << 7));
  M68PopR(tmpi, M68_D0);
  M68PopR(tmpi, M68_D1);
}

U0 M68FpRR(CIntermediateCode *tmpi, I64 opmode, I64 src, I64 dst)
{
  //f<op>.x fpS,fpD
  M68W(tmpi, 0xF200);
  M68W(tmpi, (src << 10) | (dst << 7) | opmode);
}

U0 M68FpLdSp(CIntermediateCode *tmpi, I64 fp, I64 d)
{
  //fmove.d (d,sp),fpN
  if (!d) {
    M68W(tmpi, 0xF217);
    M68W(tmpi, 0x5400 | (fp << 7));
  } else {
    M68W(tmpi, 0xF22F);
    M68W(tmpi, 0x5400 | (fp << 7));
    M68D16(tmpi, d);
  }
}

U0 BSAFOp(CIntermediateCode *tmpi, I64 op)
{
  M68ToFp(tmpi, BS_B, 1);
  M68ToFp(tmpi, BS_A, 0);
  switch (op) {
    case BS_FADD :
    M68FpRR(tmpi, 0x22, 1, 0);
    break;
    case BS_FSUB :
    M68FpRR(tmpi, 0x28, 1, 0);
    break;
    case BS_FMUL :
    M68FpRR(tmpi, 0x23, 1, 0);
    break;
    case BS_FDIV :
    M68FpRR(tmpi, 0x20, 1, 0);
    break;
    case BS_FMOD :
    // upstream's a - ToF64(ToI64(a/b))*b, the truncation through a SIGNED i64 (not fmod.x,
    // the exact remainder, nor fintrz, which keeps a zero's sign). a and b are kept in two
    // slots across the helpers: [sp] = a, [sp+8] = b.
    M68PushR(tmpi, M68_D3);
    M68PushR(tmpi, M68_D2);
    M68PushR(tmpi, M68_D1);
    M68PushR(tmpi, M68_D0);
    //fp2 = a/b; A = it; A = ToF64(ToI64(A))
    M68FpRR(tmpi, 0x00, 0, 2);
    M68FpRR(tmpi, 0x20, 1, 2);
    M68FromFp(tmpi, 2);
    M68Helper(tmpi, "M68BsF2I", &M68BsF2I);
    M68Helper(tmpi, "M68BsI2F", &M68BsI2F);
    M68ToFp(tmpi, BS_A, 2);
    M68FpLdSp(tmpi, 1, 8);
    M68FpRR(tmpi, 0x23, 1, 2);
    M68FpLdSp(tmpi, 0, 0);
    M68FpRR(tmpi, 0x28, 2, 0);
    M68Lea(tmpi, M68_SP, M68_SP, 16);
    break;
    default:
    BSRefuse(tmpi, "bad BSAFOp");
  }
  M68FromFp(tmpi, 0);
}

U0 BSAFCmpSet(CIntermediateCode *tmpi, I64 cond)
{
  //A = (A cond B) as 0/1, by the IEEE-aware predicates (false on a NaN, NE true).
  I64 pr;
  switch (cond) {
    case BS_LT :
    pr = 0x04;
    break;
    case BS_LE :
    pr = 0x05;
    break;
    case BS_GT :
    pr = 0x02;
    break;
    case BS_GE :
    pr = 0x03;
    break;
    case BS_EQ :
    pr = 0x01;
    break;
    case BS_NE :
    pr = 0x0E;
    break;
    default:
    BSRefuse(tmpi, "bad F64 condition");
  }
  M68ToFp(tmpi, BS_B, 1);
  M68ToFp(tmpi, BS_A, 0);
  //fcmp.x fp1,fp0; fs<pr> d1
  M68FpRR(tmpi, 0x38, 1, 0);
  M68W(tmpi, 0xF241);
  M68W(tmpi, pr);
  M68ExtbL(tmpi, M68_D1);
  M68W(tmpi, 0x4481);
  M68Moveq(tmpi, M68_D0, 0);
}

U0 BSACvt(CIntermediateCode *tmpi, I64 which, Bool to_f64)
{
  //which = ToF64(which) (signed) or ToI64(which) (toward zero), in place, by the helpers,
  //which work on A: B is swapped in and out (exg).
  if (which == BS_B)
    BSASwapAB(tmpi);
  else if (which != BS_A)
    BSRefuse(tmpi, "a conversion of P");
  if (to_f64)
    M68Helper(tmpi, "M68BsI2F", &M68BsI2F);
  else
    M68Helper(tmpi, "M68BsF2I", &M68BsF2I);
  if (which == BS_B)
    BSASwapAB(tmpi);
}

I64 M68Rel(CIntermediateCode *tmpi, I64 rip, I64 target)
{
  //A 32-bit displacement from the extension word that follows the opcode about to be emitted.
  return target - (rip + tmpi->ic_cnt + 2);
}

U0 BSABr(CIntermediateCode *tmpi, I64 cond, I64 rip, I64 target)
{
  //A (and B) are kept: movem.l d0-d1,-(sp); the flags; movem.l (sp)+,d0-d1 (movem leaves the
  //condition codes alone); b<cc>.l
  I64 cc = M68Cc(tmpi, cond);
  M68W(tmpi, 0x48E7);
  M68W(tmpi, 0xC000);
  M68Flags(tmpi, cond);
  M68W(tmpi, 0x4CDF);
  M68W(tmpi, 0x0003);
  M68W(tmpi, 0x60FF | (cc << 8));
  M68L(tmpi, M68Rel(tmpi, rip, target) + 2);
}

U0 BSAJmp(CIntermediateCode *tmpi, I64 rip, I64 target)
{
  //bra.l
  M68W(tmpi, 0x60FF);
  M68L(tmpi, M68Rel(tmpi, rip, target) + 2);
}

U0 BSAJmpA(CIntermediateCode *tmpi)
{
  //movea.l d1,a1; jmp (a1)
  M68MvRR(tmpi, M68_A1, M68_D1);
  M68W(tmpi, 0x4ED1);
}

U0 BSALeaPc(CIntermediateCode *tmpi, I64 which, I64 rip, I64 target)
{
  //lea (bd.l,pc),An (the full-format extension, always 32 bits), then into the pair.
  I64 an = M68_A1, hi;
  if (which == BS_P)
    an = M68_A0;
  M68LeaPcA(tmpi, an, M68Rel(tmpi, rip, target));
  if (which != BS_P) {
    hi = M68Hi(tmpi, which);
    M68MvRR(tmpi, hi + 1, M68_A1);
    M68Moveq(tmpi, hi, 0);
  }
}

U0 BSAAddSp(CIntermediateCode *tmpi, I64 bytes)
{
  M68Lea(tmpi, M68_SP, M68_SP, bytes);
}

U0 M68CopyPair(CIntermediateCode *tmpi, I64 off)
{
  //Push a copy of the pair at (off,sp): move.l (off+4,sp),-(sp) twice (each push moves the
  //source 4 nearer, so the second reads the hi word at the same displacement).
  M68Mv(tmpi, M68_SZL, M68_MPRE, 7, 0, M68_MDISP, 7, off + 4);
  M68Mv(tmpi, M68_SZL, M68_MPRE, 7, 0, M68_MDISP, 7, off + 4);
}

U0 BSAImportAddr(CIntermediateCode *tmpi, I64 which)
{
  //movea.l #0,An (Load fills the immediate), then into the pair unless it is P.
  I64 hi;
  bs_fix_at = tmpi->ic_cnt + 2;
  if (which == BS_P) {
    M68ImmA(tmpi, M68_A0, 0);
    return;
  }
  hi = M68Hi(tmpi, which);
  M68ImmA(tmpi, M68_A1, 0);
  M68MvRR(tmpi, hi + 1, M68_A1);
  M68Moveq(tmpi, hi, 0);
}

U0 BSACallPatch(CCmpCtrl *cc, I64 rip, I64 target)
{
  //rip: the module offset of the `lea (bd.l,pc),a1` of a BS_CALL_EXT. bd counts from its extension
  //word; big-endian, by shifts (.u8[] of an I64 is in value order).
  I64 d = target - (rip + 2);
  AOTStoreCodeU8At(cc, rip + 4, (d >> 24) & 0xFF, (d >> 16) & 0xFF, (d >> 8) & 0xFF, d & 0xFF);
}

U0 BSACall(CIntermediateCode *tmpi, I64 target, I64 n, I64 va_slot, I64 how)
{
  //Slot i ([sp+8i]) is argument i. The target goes to a1 first (BS_CALL_SLOT reads slot n
  //before sp moves); then a copy of the arguments in the HOST's order (argument 0 deepest),
  //the call, and the copy dropped. A varargs callee gets the fixed arguments and argc, then
  //argv = the address of the inline values that follow argc's slot.
  I64 i, regs = n, pushed = 0;
  if (how == BS_CALL_SLOT)
    M68Mv(tmpi, M68_SZL, M68_MA, M68_A1, 0, M68_MDISP, 7, n * 8 + 4);
  else if (how == BS_CALL_MOD)
    M68LeaPcA(tmpi, M68_A1, target - (bs_aot_rip + bs_ic_rip + tmpi->ic_cnt + 2));
  else if (how == BS_CALL_EXT) {
    bs_fix_at = tmpi->ic_cnt;
    M68LeaPcA(tmpi, M68_A1, 0);
  } else if (how == BS_CALL_IMPORT) {
    bs_fix_at = tmpi->ic_cnt + 2;
    M68ImmA(tmpi, M68_A1, 0);
  } else {
    M68ImmA(tmpi, M68_A1, target);
    if (how == BS_CALL_MEM)
      M68Mv(tmpi, M68_SZL, M68_MA, M68_A1, 0, M68_MDISP, M68_A1, 4);
  }
  if (va_slot >= 0)
    regs = va_slot + 1;
  for (i = 0; i < regs; i++) {
    M68CopyPair(tmpi, pushed + i * 8);
    pushed += 8;
  }
  if (va_slot >= 0) {
    //pea (d,sp); clr.l -(sp)
    M68W(tmpi, 0x486F);
    M68D16(tmpi, pushed + regs * 8);
    M68PushZero(tmpi);
    pushed += 8;
  }
  M68W(tmpi, 0x4E91);
  if (pushed)
    M68Lea(tmpi, M68_SP, M68_SP, pushed);
}

I64 M68Frame(I64 frame, I64 extra)
{
  //Locals, rounded to 8, plus the saved r9 pair (and, for varargs, the entry sp).
  return ((frame + 7) & ~7) + extra;
}

U0 M68FrameTail(CIntermediateCode *tmpi, I64 f)
{
  //The upstream frame over what is already pushed: the return-address slot, the saved fp
  //slot (fp at [fp+4], the return address at [fp+12]), fp = sp, the locals, r9 saved at the
  //bottom.
  M68PushR(tmpi, M68_A1);
  M68PushZero(tmpi);
  M68PushR(tmpi, M68_A6);
  M68PushZero(tmpi);
  M68MvRR(tmpi, M68_A6, M68_SP);
  M68Lea(tmpi, M68_SP, M68_SP, -f);
  M68Mv(tmpi, M68_SZL, M68_MDISP, 7, 0, M68_MA, M68_A3, 0);
  M68Mv(tmpi, M68_SZL, M68_MDISP, 7, 4, M68_MA, M68_A4, 0);
}

U0 M68NarrowParamsToHead(CIntermediateCode *tmpi, I64 nargs)
{
  //After the frame is up: move.<w> (16+8i+8-w,a6),(16+8i,a6) for each parameter narrower
  //than its slot, so the value is where the front end addresses it.
  CMemberLst *tmpm;
  I64 i = 0, w, sz;
  if (!bs_enter_fun)
    return;
  tmpm = bs_enter_fun->member_lst_and_root;
  while (tmpm && i < nargs) {
    w = 8;
    //Through OptClassFwd: a typed union (`U16i union U16 {...}`, as the kernel and x_subelem
    //redeclare the integers) has its scalar type only on its fwd_class, so its own raw_type
    //said nothing, the copy was skipped and every such U16/U32 parameter read 0.
    if (tmpm->member_class && !tmpm->dim.next)
      w = M68Width(OptClassFwd(tmpm->member_class)->raw_type);
    if (w < 8) {
      if (w == 1)
        sz = M68_SZB;
      else if (w == 2)
        sz = M68_SZW;
      else
        sz = M68_SZL;
      M68Mv(tmpi, sz, M68_MDISP, M68_A6, 16 + 8 * i, M68_MDISP, M68_A6, 16 + 8 * i + 8 - w);
    }
    tmpm = tmpm->next;
    i++;
  }
}

U0 BSAEnter(CIntermediateCode *tmpi, I64 nargs, I64 frame)
{
  //movea.l (sp)+,a1 (the return address); then argument i of n, at sp+8(n-1-i), copied in
  //the front end's order (the last first, so argument 0 ends nearest).
  //Past 4 arguments the unrolled copy (8 bytes each) is a loop, or a 12-argument function's
  //ENTER outgrows IC_BODY_SIZE. a2 walks the entry area from the last argument up; d6 counts.
  //Both are free at an entry (BSAEnterVa says why).
  I64 i, pushed = 0;
  M68PopR(tmpi, M68_A1);
  if (nargs > 4) {
    //movea.l sp,a2; moveq #n-1,d6; L: move.l 4(a2),-(sp); move.l (a2),-(sp); addq.l #8,a2;
    //dbra d6,L
    M68MvRR(tmpi, M68_A2, M68_SP);
    M68Moveq(tmpi, M68_D6, nargs - 1);
    M68W(tmpi, 0x2F2A);
    M68W(tmpi, 0x0004);
    M68W(tmpi, 0x2F12);
    M68W(tmpi, 0x508A);
    M68W(tmpi, 0x51CE);
    M68W(tmpi, 0xFFF6);
  } else
    for (i = nargs - 1; i >= 0; i--) {
      M68CopyPair(tmpi, pushed + (nargs - 1 - i) * 8);
      pushed += 8;
    }
  M68FrameTail(tmpi, M68Frame(frame, 8));
  M68NarrowParamsToHead(tmpi, nargs);
}

U0 BSALeave(CIntermediateCode *tmpi, I64 nargs, I64 frame)
{
  I64 f = M68Frame(frame, 8);
  M68Mv(tmpi, M68_SZL, M68_MA, M68_A3, 0, M68_MDISP, M68_A6, -f);
  M68Mv(tmpi, M68_SZL, M68_MA, M68_A4, 0, M68_MDISP, M68_A6, 4 - f);
  M68MvRR(tmpi, M68_SP, M68_A6);
  M68Mv(tmpi, M68_SZL, M68_MA, M68_A1, 0, M68_MDISP, 7, 12);
  M68Mv(tmpi, M68_SZL, M68_MA, M68_A6, 0, M68_MDISP, 7, 4);
  M68Lea(tmpi, M68_SP, M68_SP, 16 + nargs * 8);
  M68W(tmpi, 0x4ED1);
}

U0 BSAEnterVa(CIntermediateCode *tmpi, I64 n, I64 frame)
{
  //A varargs definition: on entry, above the return address, argv (a pointer), argc, then the
  //n fixed arguments (the last nearest). The copy is argv[argc-1]..argv[0], argc, then the
  //fixed arguments, so [fp+16+8i] reads as the front end expects. Its size is known only at
  //run time, so the entry sp is kept beside the saved r9. d4..d6 and a2 are free here: no
  //logical register is live at an entry.
  I64 i, pushed = 0;
  M68PopR(tmpi, M68_A1);
  //movea.l 4(sp),a2 (argv); move.l 12(sp),d4 (argc); move.l sp,d5
  M68Mv(tmpi, M68_SZL, M68_MA, M68_A2, 0, M68_MDISP, 7, 4);
  M68Mv(tmpi, M68_SZL, M68_MD, M68_D4, 0, M68_MDISP, 7, 12);
  M68MvRR(tmpi, M68_D5, M68_SP);
  //a2 += argc*8: move.l d4,d6; lsl.l #3,d6; adda.l d6,a2
  M68MvRR(tmpi, M68_D6, M68_D4);
  M68W(tmpi, 0xE78E);
  M68W(tmpi, 0xD5C6);
  //move.l d4,d6; bra.s T; L: move.l -(a2),-(sp) twice; T: dbra d6,L
  M68MvRR(tmpi, M68_D6, M68_D4);
  M68W(tmpi, 0x6004);
  M68W(tmpi, 0x2F22);
  M68W(tmpi, 0x2F22);
  M68W(tmpi, 0x51CE);
  M68W(tmpi, 0xFFFA);
  //argc: move.l d4,-(sp); clr.l -(sp)
  M68PushR(tmpi, M68_D4);
  M68PushZero(tmpi);
  //the fixed arguments, from the entry area: movea.l d5,a2
  M68MvRR(tmpi, M68_A2, M68_D5);
  if (n > 4) {
    //As BSAEnter's loop, from the last fixed argument at 16(a2): lea 16(a2),a2; moveq #n-1,d6;
    //L: move.l 4(a2),-(sp); move.l (a2),-(sp); addq.l #8,a2; dbra d6,L
    M68Lea(tmpi, M68_A2, M68_A2, 16);
    M68Moveq(tmpi, M68_D6, n - 1);
    M68W(tmpi, 0x2F2A);
    M68W(tmpi, 0x0004);
    M68W(tmpi, 0x2F12);
    M68W(tmpi, 0x508A);
    M68W(tmpi, 0x51CE);
    M68W(tmpi, 0xFFF6);
  } else
    for (i = n - 1; i >= 0; i--) {
      M68Mv(tmpi, M68_SZL, M68_MPRE, 7, 0, M68_MDISP, M68_A2, 16 + (n - 1 - i) * 8 + 4);
      M68Mv(tmpi, M68_SZL, M68_MPRE, 7, 0, M68_MDISP, M68_A2, 16 + (n - 1 - i) * 8);
      pushed += 8;
    }
  M68FrameTail(tmpi, M68Frame(frame, 16));
  //move.l d5,8(sp)
  M68Mv(tmpi, M68_SZL, M68_MDISP, 7, 8, M68_MD, M68_D5, 0);
  M68NarrowParamsToHead(tmpi, n);
}

U0 BSALeaveVa(CIntermediateCode *tmpi, I64 frame)
{
  I64 f = M68Frame(frame, 16);
  M68Mv(tmpi, M68_SZL, M68_MA, M68_A3, 0, M68_MDISP, M68_A6, -f);
  M68Mv(tmpi, M68_SZL, M68_MA, M68_A4, 0, M68_MDISP, M68_A6, 4 - f);
  M68Mv(tmpi, M68_SZL, M68_MA, M68_A2, 0, M68_MDISP, M68_A6, 8 - f);
  M68Mv(tmpi, M68_SZL, M68_MA, M68_A1, 0, M68_MDISP, M68_A6, 12);
  M68Mv(tmpi, M68_SZL, M68_MA, M68_A6, 0, M68_MDISP, M68_A6, 4);
  M68MvRR(tmpi, M68_SP, M68_A2);
  M68W(tmpi, 0x4ED1);
}

U0 BSARet(CIntermediateCode *tmpi)
{
  M68W(tmpi, 0x4E75);
}

U0 BSASubCall(CIntermediateCode *tmpi, I64 rip, I64 target)
{
  //bsr.l: the return address is pushed, so the block's own IC_RET (rts) returns here.
  M68W(tmpi, 0x61FF);
  M68L(tmpi, M68Rel(tmpi, rip, target) + 2);
}

U0 BSARetFromA(CIntermediateCode *tmpi)
{
  //A is d0:d1, the host's return pair already.
  no_warn tmpi;
}

U0 BSAFromRet(CIntermediateCode *tmpi)
{
  no_warn tmpi;
}

U0 BSATrapFill(U8 *buf, I64 size)
{
  //illegal (0x4AFC) everywhere: vector 4.
  I64 i;
  for (i = 0; i + 1 < size; i += 2) {
    buf[i] = 0x4A;
    buf[i + 1] = 0xFC;
  }
}

U0 BSACodeDone(U8 *buf, I64 size)
{
  //Push the copyback data cache and invalidate the instruction cache (cpusha bc, whole caches:
  //Kernel/Arch/m68k/ArchTrap.HC). QEMU models neither cache, so only the bytes are checked.
  no_warn buf;
  no_warn size;
  M68kSyncCode;
}
// THE HELPERS. Each keeps every register except A (d0:d1) and the FP registers. The host
// back end's sequences (be_m68k.c KDivMod, KConvertSlot), as text for host/asm_text.c.
//
// M68BsDivMod: A = A / B or A % B, 64-bit, by restoring division (one quotient bit per step).
// Its mode is the word pushed before the call, at 4(sp): bit 0 the remainder, bit 1 signed.
// Signed: both operands made non-negative first; `/` takes the XOR of the signs, `%` the
// DIVIDEND's (-17 % 5 = -2, 17 % -5 = 2).
asm {
	M68BsDivMod::
	ISA m68k;
	move.l d2,-(sp)
	move.l d3,-(sp)
	move.l d4,-(sp)
	move.l d5,-(sp)
	move.l d6,-(sp)
	move.l d7,-(sp)
	move.l 28(sp),d4
	move.l d0,d6
	eor.l d2,d6
	move.l d6,-(sp)
	move.l d0,-(sp)
	move.l d4,d7
	andi.l #2,d7
	beq.s nosign
	tst.l d0
	bpl.s apos
	neg.l d1
	negx.l d0
	apos:
	tst.l d2
	bpl.s nosign
	neg.l d3
	negx.l d2
	nosign:
	moveq #0,d5
	moveq #0,d6
	moveq #64,d7
	loop:
	lsl.l #1,d1
	roxl.l #1,d0
	roxl.l #1,d6
	roxl.l #1,d5
	sub.l d3,d6
	subx.l d2,d5
	bcs.s restore
	addq.l #1,d1
	bra.s next
	restore:
	add.l d3,d6
	addx.l d2,d5
	next:
	subq.l #1,d7
	bne.s loop
	move.l d4,d7
	andi.l #1,d7
	beq.s quo
	move.l d5,d0
	move.l d6,d1
	move.l (sp),d7
	bra.s fix
	quo:
	move.l 4(sp),d7
	fix:
	andi.l #2,d4
	beq.s done
	tst.l d7
	bpl.s done
	neg.l d1
	negx.l d0
	done:
	lea 8(sp),sp
	move.l (sp)+,d7
	move.l (sp)+,d6
	move.l (sp)+,d5
	move.l (sp)+,d4
	move.l (sp)+,d3
	move.l (sp)+,d2
	rts
}
// M68BsI2F: A = ToF64(A), signed. The high word converts exactly and is scaled by 2^32; the
// low word, UNSIGNED, in two 16-bit pieces (fmove.l is signed); one rounding, the last add.
asm {
	M68BsI2F::
	ISA m68k;
	move.l d2,-(sp)
	move.l d3,-(sp)
	move.l d4,-(sp)
	fmove.l d0,fp0
	fscale.l #32,fp0
	move.l d1,d3
	moveq #16,d4
	lsr.l d4,d3
	fmove.l d3,fp1
	fscale.l #16,fp1
	move.l d1,d2
	andi.l #0xffff,d2
	fmove.l d2,fp2
	fadd.x fp2,fp1
	fadd.x fp1,fp0
	fmove.d fp0,-(sp)
	move.l (sp)+,d0
	move.l (sp)+,d1
	move.l (sp)+,d4
	move.l (sp)+,d3
	move.l (sp)+,d2
	rts
}
// M68BsF2I: A = ToI64(A), toward zero. |A| is peeled sixteen bits at a time under round-toward-
// zero, four times (each piece fits a SIGNED fmove.l, even at |A| = 2^63), then the sign is put
// back with (v ^ m) - m. FPCR goes back to the harness's double precision, round to nearest.
asm {
	M68BsF2I::
	ISA m68k;
	move.l d2,-(sp)
	move.l d3,-(sp)
	move.l d4,-(sp)
	move.l d1,-(sp)
	move.l d0,-(sp)
	fmove.d (sp)+,fp0
	move.l d0,d2
	moveq #31,d4
	asr.l d4,d2
	fabs.x fp0,fp0
	fmove.l #0x90,%fpcr
	fmove.x fp0,fp1
	fscale.l #-48,fp1
	fmove.l fp1,d0
	fmove.l d0,fp1
	fscale.l #48,fp1
	fsub.x fp1,fp0
	fmove.x fp0,fp1
	fscale.l #-32,fp1
	fmove.l fp1,d3
	fmove.l d3,fp1
	fscale.l #32,fp1
	fsub.x fp1,fp0
	moveq #16,d4
	lsl.l d4,d0
	or.l d3,d0
	fmove.x fp0,fp1
	fscale.l #-16,fp1
	fmove.l fp1,d1
	fmove.l d1,fp1
	fscale.l #16,fp1
	fsub.x fp1,fp0
	fmove.l fp0,d3
	fmove.l #0x80,%fpcr
	lsl.l d4,d1
	or.l d3,d1
	eor.l d2,d1
	eor.l d2,d0
	sub.l d2,d1
	subx.l d2,d0
	move.l (sp)+,d4
	move.l (sp)+,d3
	move.l (sp)+,d2
	rts
}
#include "/Compiler/AsmStk_m68k.HC"
