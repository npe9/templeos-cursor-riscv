/* host/backend/x86/be_x86.c — the x86-64 TargetBackend (host/backend/target_backend.h).
 *
 * WHAT THIS IS AT THIS MILESTONE. The x86-64 side of the M4c vtable, lowering integer
 * ARITHMETIC and the machinery around it -- frame, eval stack, add/sub/mul/div/mod signed and
 * unsigned, signed and unsigned comparisons, shifts, compound assignment, ++/--, branches,
 * direct calls and returns -- and refusing everything else BY NAME. That is not "the integer
 * set is done": IC_FN_ADDR, IC_CHAIN_CMP, IC_PC and IC_BLOCK_COPY are integer ICs and are
 * still refused.
 *
 * Also function pointers (IC_FN_ADDR / IC_CALL_INDIRECT), HolyC's chained comparison and `$$`.
 * Still refused: IC_CHAIN_AND and IC_BLOCK_COPY among the integer ICs.
 *
 * The subset is chosen by measurement, not taste. `HOLYC_IC_SURVEY=1` (in the neutral
 * driver, so every arm shares it) reports the ICs a unit needs with a COUNT for each: across the 113-unit exec corpus 13 ICs appear in ~110 units
 * while the tail is long and mostly F64, and on the unit `make hc-repl` actually builds
 * (tests/exec/cases/kernel_repl_exepubs_demo.hc) the demand is 104 distinct ICs, of which 71
 * lower here. What is left is F64, the system/`asm{}` intrinsics, try/throw and import calls
 * -- grouped with their counts in docs/MULTIARCH.md 3k and 3l. The largest single item is
 * IC_RAW_RV at 984 occurrences: pre-assembled RISC-V instruction words, which no x86 lowering
 * can express.
 *
 * WHY REFUSE RATHER THAN EMIT NOTHING. An unimplemented IC that silently emitted zero
 * bytes would produce a blob that assembles, links, boots and is wrong — and this tree has
 * paid for that exact shape twice: a declared-but-undefined call that `jalr`s through an
 * import slot left at 0 (absent from the import trailer, so no gate saw it), and a
 * swallowed compiler failure that staged a stale artifact and was then mistaken for a
 * relocation bug. So an incomplete backend fails the compile, and names the IC it could
 * not lower. As lowering lands, codes move out of the refusal one at a time, and the
 * refusal itself is the TODO list.
 *
 * The encoder (x86_enc.c / x86_asm.c, generated from Compiler/OpCodes.DD) is deliberately
 * NOT linked in yet: nothing here needs it until the first IC is lowered, and keeping it
 * out keeps this slice's blast radius at zero. It is exercised standalone by
 * `make x86-asm-stress` and on QEMU by `make x86-p0-smoke`.
 */
#include "holyc_compiler.h"
#include "backend/target_backend.h"
#include "backend/emit.h"   /* emit_bytes: the portable byte stream */
#include "asm_text.h"
#include <stdio.h>
#include <stdlib.h>   /* getenv */
#include <ctype.h>
#include <string.h>
#include <strings.h>

/* IC code -> name, generated from the header that defines them. A refusal that printed
 * only `0x92` would send the reader to count defines; see tools/ic/gen_ic_names.py. */
#include "ic_names.inc"

/* ── x86-64 encoding primitives ───────────────────────────────────────────────────────────
 *
 * Hand-packed, like upstream TempleOS's own codegen (Compiler/BackLib.HC packs bytes through
 * ICU8/ICRex rather than consulting Compiler/OpCodes.DD -- the table serves `asm{}`).
 *
 * HOW THESE BYTES ARE VERIFIED, exactly: by EXECUTION under `make x86-exec-oracle`, and by
 * nothing else. The generated table encoder (x86_enc.c, gated by `make x86-asm-stress`) is a
 * SEPARATE encoder that these emitters do not consult and are not compared against -- so an
 * encoding reached by no oracle case is unverified, and the oracle's coverage does not
 * transfer here by itself. Known gaps today: the R12/R13-base forms of MemRM (no lowering
 * picks those bases yet) and every refusal below. A differential that re-encodes each form
 * emitted here through the table and compares bytes would close that, and is DEBT, not a
 * gate that exists -- do not cite one that does not run.
 *
 * REGISTER ROLES (host/backend/target_backend.h). The eval-stack machine keeps its working
 * value in ACC; the RISC-V backend uses a0 with t0/t1 scratch, and this mirrors it:
 *   ACC = RAX     SCR0 = R10   SCR1 = R11     FP = RBP   SP = RSP   RET0 = RAX
 *   args = RDI, RSI, RDX, RCX, R8, R9   -- SysV order, deliberately
 * SysV order is chosen over inventing an order because self-hosting will need HolyC-compiled
 * code to call and be called by C (the harness, the PSP/OSAL seam). RDX and RCX are argument
 * registers AND division needs RDX, so scratch is R10/R11 -- which are caller-saved and not
 * argument registers, so no lowering has to spill them.
 *
 * RISC-V passes 8 arguments in registers; SysV passes 6. Functions with 7+ arguments are
 * REFUSED rather than silently truncated -- see X86EmitOneIC.
 */
#define X_AX 0
#define X_CX 1
#define X_DX 2
#define X_SP 4
#define X_BP 5
#define X_SI 6
#define X_DI 7
#define X_R8 8
#define X_R9 9
#define X_R10 10
#define X_R11 11

/* ModRM /r selector for the shift group (opcodes C1 and D3). SHR is the LOGICAL shift and
 * SAR the ARITHMETIC one -- IC_SHR is arithmetic in HolyC (RISC-V emits sra) and IC_USHR is
 * the logical one, so the mapping is deliberately not alphabetical. */
#define X_SHL 4
#define X_SHR 5
#define X_SAR 7

/* ModRM /r selector for group 3 (opcode F7). Named because the two division forms are ONE
 * BIT apart -- /6 is DIV (unsigned), /7 is IDIV (signed) -- so a typo there is a working
 * instruction with the wrong signedness, which no operand with a clear top bit can see. */
#define X_F7_NOT  2
#define X_F7_NEG  3
#define X_F7_DIV  6
#define X_F7_IDIV 7

#define X_ACC  X_AX
#define X_SCR0 X_R10
#define X_SCR1 X_R11

/* SysV integer argument registers, in order. X86_NARG is why arguments 7 and 8 travel on
 * the STACK on this arm alone, and why nothing past 8 is lowered at all. */
#define X86_NARG 6
static const int kArg[X86_NARG] = { X_DI, X_SI, X_DX, X_CX, X_R8, X_R9 };

static void Eb(U8 *b, U8 **p, I64 *r, const U8 *bytes, int n) { emit_bytes(b, p, r, bytes, n); }

/* REX prefix. w=64-bit operand, r=extension of the ModRM.reg field, b=of ModRM.rm/base. */
static U8 Rex(int w, int reg, int rm) {
  return (U8)(0x40 | (w ? 8 : 0) | ((reg & 8) ? 4 : 0) | ((rm & 8) ? 1 : 0));
}
static int RexNeeded(int w, int reg, int rm) { return w || (reg & 8) || (rm & 8); }

/* Encode ModRM (+SIB, +displacement) for `reg, [base+disp]`. Returns bytes written.
 *
 * Two x86 encoding traps are handled here, both of which produce a WRONG instruction rather
 * than a refusal if missed:
 *   - mod=00 with rm=101 does not mean [RBP], it means RIP-relative. So a zero displacement
 *     on RBP/R13 must still be encoded as disp8.
 *   - rm=100 (RSP/R12) does not mean [RSP], it means "a SIB byte follows". So a base of
 *     RSP/R12 needs SIB 0x24 (base=rsp/r12, no index, scale 1). */
static int MemRM(U8 *o, int reg, int base, I64 disp) {
  int n = 0, mod;
  if (disp == 0 && (base & 7) != X_BP) mod = 0;
  else if (disp >= -128 && disp <= 127)  mod = 1;
  else                                   mod = 2;
  o[n++] = (U8)((mod << 6) | ((reg & 7) << 3) | (base & 7));
  if ((base & 7) == X_SP) o[n++] = 0x24;
  if (mod == 1) o[n++] = (U8)(disp & 0xFF);
  else if (mod == 2) for (int i = 0; i < 4; i++) o[n++] = (U8)((disp >> (8 * i)) & 0xFF);
  return n;
}

/* mov r64, imm64 -- always the 10-byte form. A shorter form exists for small immediates; the
 * fixed width keeps the compiler's size-convergence loop from having to re-run. */
/* ── ENCODERS THE asm{} ASSEMBLER NEEDS (T2) ─────────────────────────────────────────────────
 * Each with catalog rows. Where GNU `as` CHOOSES between encodings (imm8 vs imm32 vs the
 * accumulator short form, rel8 vs rel32), these choose the way it does, because an asm{} body
 * is held to `as`'s bytes (raw-bytes-check); the code generator keeps its own fixed forms. */
static void AluRR(U8 *b, U8 **p, I64 *r, int w, U8 op, int dst, int src) {
  U8 o[3]; int n = 0;
  if (RexNeeded(w, src, dst)) o[n++] = Rex(w, src, dst);
  o[n++] = op;
  o[n++] = (U8)(0xC0 | ((src & 7) << 3) | (dst & 7));
  Eb(b, p, r, o, n);
}
/* op r/m, imm with `ext` the /digit (0 add, 1 or, 4 and, 5 sub, 6 xor, 7 cmp), as GNU picks:
 * imm8 if it sign-extends, else the rax short form, else 81 /ext id. 1 if imm does not fit. */
static int AluImm(U8 *b, U8 **p, I64 *r, int w, int ext, int rd, I64 imm) {
  U8 o[7]; int n = 0;
  if (!w) imm = (I64)(I32)(U32)imm;
  if (imm < -2147483648LL || imm > 2147483647LL) return 1;
  int i8 = imm >= -128 && imm <= 127;
  if (!i8 && rd == X_AX) { if (w) o[n++] = Rex(1, 0, 0); o[n++] = (U8)((ext << 3) | 5); }
  else {
    if (RexNeeded(w, 0, rd)) o[n++] = Rex(w, 0, rd);
    o[n++] = i8 ? 0x83 : 0x81;
    o[n++] = (U8)(0xC0 | (ext << 3) | (rd & 7));
  }
  for (int i = 0; i < (i8 ? 1 : 4); i++) o[n++] = (U8)((imm >> (8 * i)) & 0xFF);
  Eb(b, p, r, o, n);
  return 0;
}
static void ShiftImmW(U8 *b, U8 **p, I64 *r, int w, int which, int rd, U8 imm) {
  U8 o[4]; int n = 0;
  if (RexNeeded(w, 0, rd)) o[n++] = Rex(w, 0, rd);
  o[n++] = 0xC1;
  o[n++] = (U8)(0xC0 | (which << 3) | (rd & 7));
  o[n++] = imm;
  Eb(b, p, r, o, n);
}
/* setcc r8 for al/cl/dl/bl (4..7 would need REX to mean spl..dil, and mean ah..bh without). */
static void Setcc8(U8 *b, U8 **p, I64 *r, U8 cc, int rd) {
  U8 o[3] = { 0x0F, (U8)(0x90 | cc), (U8)(0xC0 | (rd & 3)) };
  Eb(b, p, r, o, 3);
}
/* movzx r32/r64, r8 (al..bl) or r16 */
static void MovzxRR(U8 *b, U8 **p, I64 *r, int w, int dst, int src, int bits) {
  U8 o[4]; int n = 0;
  if (RexNeeded(w, dst, src)) o[n++] = Rex(w, dst, src);
  o[n++] = 0x0F; o[n++] = bits == 8 ? 0xB6 : 0xB7;
  o[n++] = (U8)(0xC0 | ((dst & 7) << 3) | (src & 7));
  Eb(b, p, r, o, n);
}
static int Jmp8(U8 *b, U8 **p, I64 *r, I64 target) {
  I64 d = target - (*r + 2);
  U8 o[2] = { 0xEB, (U8)(d & 0xFF) };
  Eb(b, p, r, o, 2);
  return d < -128 || d > 127;
}
static int Jcc8(U8 *b, U8 **p, I64 *r, U8 cc, I64 target) {
  I64 d = target - (*r + 2);
  U8 o[2] = { (U8)(0x70 | cc), (U8)(d & 0xFF) };
  Eb(b, p, r, o, 2);
  return d < -128 || d > 127;
}
/* in al/ax/eax, dx alone (PortInDx also zero-extends, which is the IC's job, not the insn's) */
static void PortIn(U8 *b, U8 **p, I64 *r, int bits) {
  U8 o[2]; int n = 0;
  if (bits == 16) o[n++] = 0x66;
  o[n++] = (bits == 8) ? 0xEC : 0xED;
  Eb(b, p, r, o, n);
}
/* lock bt{s,r,c} dword [base], r32 -- `op` AB bts, B3 btr, BB btc */
static void LockBt(U8 *b, U8 **p, I64 *r, U8 op, int base, int src) {
  U8 o[10]; int n = 0;
  o[n++] = 0xF0;
  if (RexNeeded(0, src, base)) o[n++] = Rex(0, src, base);
  o[n++] = 0x0F; o[n++] = op;
  n += MemRM(o + n, src, base, 0);
  Eb(b, p, r, o, n);
}
/* bt/bts/btr/btc r, imm8 -- ext 4 bt, 5 bts, 6 btr, 7 btc */
static void BtImm(U8 *b, U8 **p, I64 *r, int w, int ext, int rd, U8 imm) {
  U8 o[5]; int n = 0;
  if (RexNeeded(w, 0, rd)) o[n++] = Rex(w, 0, rd);
  o[n++] = 0x0F; o[n++] = 0xBA;
  o[n++] = (U8)(0xC0 | (ext << 3) | (rd & 7));
  o[n++] = imm;
  Eb(b, p, r, o, n);
}

static void MovRegImm(U8 *b, U8 **p, I64 *r, int rd, I64 imm) {
  U8 o[10]; int n = 0;
  o[n++] = Rex(1, 0, rd);
  o[n++] = (U8)(0xB8 + (rd & 7));
  for (int i = 0; i < 8; i++) o[n++] = (U8)((imm >> (8 * i)) & 0xFF);
  Eb(b, p, r, o, n);
}

/* push/pop r64 -- these ARE the eval-stack slot ops: push decrements RSP by 8 and stores,
 * which is exactly what the RISC-V backend spells as `addi sp,sp,-8; sd a0,0(sp)`. */
static void PushReg(U8 *b, U8 **p, I64 *r, int rd) {
  U8 o[2]; int n = 0;
  if (rd & 8) o[n++] = 0x41;
  o[n++] = (U8)(0x50 + (rd & 7));
  Eb(b, p, r, o, n);
}
static void PopReg(U8 *b, U8 **p, I64 *r, int rd) {
  U8 o[2]; int n = 0;
  if (rd & 8) o[n++] = 0x41;
  o[n++] = (U8)(0x58 + (rd & 7));
  Eb(b, p, r, o, n);
}

/* mov dst, src (64-bit, register to register) */
static void MovRegReg(U8 *b, U8 **p, I64 *r, int dst, int src) {
  U8 o[3]; int n = 0;
  o[n++] = Rex(1, src, dst);
  o[n++] = 0x89;                                  /* mov rm64, r64 */
  o[n++] = (U8)(0xC0 | ((src & 7) << 3) | (dst & 7));
  Eb(b, p, r, o, n);
}

/* lea dst, [base+disp] */
static void LeaReg(U8 *b, U8 **p, I64 *r, int dst, int base, I64 disp) {
  U8 o[10]; int n = 0;
  o[n++] = Rex(1, dst, base);
  o[n++] = 0x8D;
  n += MemRM(o + n, dst, base, disp);
  Eb(b, p, r, o, n);
}

/* lea dst, [rip + disp32] -- x86's position-independent address form, and the direct
 * counterpart of RISC-V's auipc+addi pair. `target` is an offset within THIS blob (a string
 * literal's offset, or a global's place in the data section), exactly as the RISC-V side
 * treats it, so the emitted code does not care where the blob is loaded.
 *
 * During the sizing pass (buf == NULL) the displacement is left 0, as the RISC-V emitters do:
 * the instruction is fixed-width either way, so sizes converge while addresses are still
 * being placed. Fixed 7 bytes: REX.W + 8D + modrm(00,reg,101) + disp32. */
static void LeaRip(U8 *b, U8 **p, I64 *r, int dst, I64 target) {
  I64 disp = b ? target - (*r + 7) : 0;
  U8 o[7]; int n = 0;
  o[n++] = Rex(1, dst, 0);
  o[n++] = 0x8D;
  o[n++] = (U8)(0x00 | ((dst & 7) << 3) | 5);     /* mod=00, rm=101 => RIP-relative */
  for (int i = 0; i < 4; i++) o[n++] = (U8)((disp >> (8 * i)) & 0xFF);
  Eb(b, p, r, o, n);
}

/* Typed store of src through [base+disp]. Mirrors StoreRs2ToRs1 in be_riscv.c: the WIDTH
 * comes from the pointed-to type, and getting it wrong writes over the neighbouring object
 * rather than failing. */
static void StoreMem(U8 *b, U8 **p, I64 *r, int base, I64 disp, int src, U8 pointed_to) {
  U8 o[12]; int n = 0;
  switch (pointed_to) {
    case RT_I8: case RT_U8:
      /* 8-bit: REX is emitted only when a register needs it. Without REX, encodings 4..7 are
       * AH/CH/DH/BH; with REX they are SPL/BPL/SIL/DIL. src is ACC (AL) in every current
       * caller, so this is safe, and the x86 oracle refuses the ambiguous AH-under-REX case. */
      if (RexNeeded(0, src, base)) o[n++] = Rex(0, src, base);
      o[n++] = 0x88; break;
    case RT_I16: case RT_U16:
      o[n++] = 0x66;
      if (RexNeeded(0, src, base)) o[n++] = Rex(0, src, base);
      o[n++] = 0x89; break;
    case RT_I32: case RT_U32:
      if (RexNeeded(0, src, base)) o[n++] = Rex(0, src, base);
      o[n++] = 0x89; break;
    default:
      o[n++] = Rex(1, src, base);
      o[n++] = 0x89; break;
  }
  n += MemRM(o + n, src, base, disp);
  Eb(b, p, r, o, n);
}

/* Typed load into dst from [base+disp]; sign- or zero-extends to 64 bits per the type,
 * mirroring LoadRdFromRs1. */
static void LoadMem(U8 *b, U8 **p, I64 *r, int dst, int base, I64 disp, U8 pointed_to) {
  U8 o[12]; int n = 0;
  switch (pointed_to) {
    case RT_I8:  o[n++] = Rex(1, dst, base); o[n++] = 0x0F; o[n++] = 0xBE; break; /* movsx  r64,m8  */
    case RT_U8:  o[n++] = Rex(1, dst, base); o[n++] = 0x0F; o[n++] = 0xB6; break; /* movzx  r64,m8  */
    case RT_I16: o[n++] = Rex(1, dst, base); o[n++] = 0x0F; o[n++] = 0xBF; break; /* movsx  r64,m16 */
    case RT_U16: o[n++] = Rex(1, dst, base); o[n++] = 0x0F; o[n++] = 0xB7; break; /* movzx  r64,m16 */
    case RT_I32: o[n++] = Rex(1, dst, base); o[n++] = 0x63; break;                /* movsxd r64,m32 */
    case RT_U32: if (RexNeeded(0, dst, base)) o[n++] = Rex(0, dst, base);
                 o[n++] = 0x8B; break;                    /* mov r32,m32 -- zero-extends      */
    default:     o[n++] = Rex(1, dst, base); o[n++] = 0x8B; break;                /* mov    r64,m64 */
  }
  n += MemRM(o + n, dst, base, disp);
  Eb(b, p, r, o, n);
}

/* add/sub/and/or/xor dst, src (64-bit, reg/reg) by opcode; and imul separately (0F AF). */
static void AluRegReg(U8 *b, U8 **p, I64 *r, U8 op, int dst, int src) {
  AluRR(b, p, r, 1, op, dst, src);   /* REX.W always: RexNeeded(1, ..) is true */
}
/* FLOATING POINT (SSE2), the first FP this backend emits. x86-64 is the other arm that
 * converts a 64-BIT integer in one instruction, provided REX.W is set -- without it the same
 * opcode converts a 32-bit integer, which agrees with the reference on every value that fits
 * in 32 bits. The harness enables SSE in CR0/CR4 (see 3ad); nothing here checks that, because
 * a disabled unit faults and the IDT prints the fault.
 *
 * The mandatory prefix (66 or F2) comes BEFORE REX -- an ordering the assembler would catch,
 * but there is no encoder catalog for x86, so these five rows are checked only by RUNNING. */
static void SseRegReg(U8 *b, U8 **p, I64 *r, U8 pfx, U8 op, int w, int reg, int rm) {
  U8 o[5]; int n = 0;
  o[n++] = pfx;
  if (w || (reg & 8) || (rm & 8)) o[n++] = Rex(w, reg, rm);
  o[n++] = 0x0F;
  o[n++] = op;
  o[n++] = (U8)(0xC0 | ((reg & 7) << 3) | (rm & 7));
  Eb(b, p, r, o, n);
}
#define X_XMM0 0
#define X_XMM1 1
#define X_XMM2 2   /* the quotient, which must survive the convert round trip */
/* movq xmm, r64 */
static void MovqToXmm(U8 *b, U8 **p, I64 *r, int x, int g)  { SseRegReg(b, p, r, 0x66, 0x6E, 1, x, g); }
/* movq r64, xmm */
static void MovqFromXmm(U8 *b, U8 **p, I64 *r, int g, int x){ SseRegReg(b, p, r, 0x66, 0x7E, 1, x, g); }
/* cvtsi2sd xmm, r64 -- signed i64 -> double */
static void Cvtsi2sd(U8 *b, U8 **p, I64 *r, int x, int g)   { SseRegReg(b, p, r, 0xF2, 0x2A, 1, x, g); }
/* cvttsd2si r64, xmm -- double -> i64, TRUNCATING (cvtsd2si rounds; only the extra t truncates) */
static void Cvttsd2si(U8 *b, U8 **p, I64 *r, int g, int x)  { SseRegReg(b, p, r, 0xF2, 0x2C, 1, g, x); }
/* addsd xmm, xmm */
static void Addsd(U8 *b, U8 **p, I64 *r, int xd, int xs)    { SseRegReg(b, p, r, 0xF2, 0x58, 0, xd, xs); }
/* The SSE2 scalar-double group is one opcode byte apart: 58 add, 59 mul, 5C sub, 5E div. This
 * arm has NO encoder catalog, so these four bytes are checked only by x_f64_arith.hc running --
 * which is why that file tests both operand orders rather than one row per operator. */
static void Subsd(U8 *b, U8 **p, I64 *r, int xd, int xs)    { SseRegReg(b, p, r, 0xF2, 0x5C, 0, xd, xs); }
static void Mulsd(U8 *b, U8 **p, I64 *r, int xd, int xs)    { SseRegReg(b, p, r, 0xF2, 0x59, 0, xd, xs); }
static void Divsd(U8 *b, U8 **p, I64 *r, int xd, int xs)    { SseRegReg(b, p, r, 0xF2, 0x5E, 0, xd, xs); }

/* CMPSD xmm, xmm, imm8 -- F2 0F C2 /r ib. All six comparisons go through this one instruction
 * rather than `ucomisd` + setcc, because ucomisd reports UNORDERED as ZF=PF=CF=1: `setb` and
 * `sete` are then both TRUE for a NaN, and getting the five false-on-NaN comparisons right
 * would need a second setcc and an AND on each. The cmpsd predicates are ORDERED (false when
 * unordered) for 0..2, and 4 is NEQ_UQ, which is TRUE when unordered -- exactly the reference's
 * split. The result is a MASK of all ones or all zeros, so `and rax, 1` makes it a 0/1. */
#define X_CMP_EQ_OQ   0   /* == , false if unordered */
#define X_CMP_LT_OS   1   /* <  , false if unordered */
#define X_CMP_LE_OS   2   /* <= , false if unordered */
#define X_CMP_NEQ_UQ  4   /* != , TRUE  if unordered */
static void Cmpsd(U8 *b, U8 **p, I64 *r, int xd, int xs, U8 imm) {
  U8 o[6]; int n = 0;
  o[n++] = 0xF2;
  if ((xd & 8) || (xs & 8)) o[n++] = Rex(0, xd, xs);
  o[n++] = 0x0F; o[n++] = 0xC2;
  o[n++] = (U8)(0xC0 | ((xd & 7) << 3) | (xs & 7));
  o[n++] = imm;
  Eb(b, p, r, o, n);
}
/* and rax, 1 -- turns cmpsd's all-ones mask into the integer 1. */
static void AndAccOne(U8 *b, U8 **p, I64 *r) {
  U8 o[4] = { 0x48, 0x83, 0xE0, 0x01 };
  Eb(b, p, r, o, 4);
}

static void ImulRegReg(U8 *b, U8 **p, I64 *r, int dst, int src) {
  U8 o[4]; int n = 0;
  o[n++] = Rex(1, dst, src);
  o[n++] = 0x0F; o[n++] = 0xAF;
  o[n++] = (U8)(0xC0 | ((dst & 7) << 3) | (src & 7));
  Eb(b, p, r, o, n);
}

/* Group 0xF7 selected by ModRM /r: /2 = not, /3 = neg, /6 = div, /7 = idiv.
 *
 * The division forms name only ONE of their three operands. The dividend is RDX:RAX
 * implicitly, the quotient lands in RAX and the remainder in RDX -- three fixed registers
 * the IC stream never mentions. That is why RDX is not a scratch register in this backend
 * even though RISC-V's t0/t1/t2 are interchangeable: SCR0/SCR1 are R10/R11 so that a divide
 * cannot destroy the value it is dividing by. */
static void Grp3Reg(U8 *b, U8 **p, I64 *r, int which, int rd) {
  U8 o[3]; int n = 0;
  o[n++] = Rex(1, 0, rd);
  o[n++] = 0xF7;
  o[n++] = (U8)(0xC0 | (which << 3) | (rd & 7));
  Eb(b, p, r, o, n);
}

/* cqo -- sign-extend RAX into RDX:RAX, the mandatory setup for idiv. Omitting it leaves
 * whatever RDX last held as the dividend's high half, which is right only when that value
 * happens to be the correct sign extension; with non-negative dividends and a freshly
 * zeroed RDX it is right by accident, so a case with no negative dividend cannot see it. */
static void Cqo(U8 *b, U8 **p, I64 *r) { U8 o[2] = { 0x48, 0x99 }; Eb(b, p, r, o, 2); }

/* Divide ACC by `rs`, leaving the quotient (or with want_rem the remainder) in ACC.
 *
 * x86 AND RISC-V DISAGREE AT TWO INPUTS, and this follows the x86 hardware deliberately.
 * RISC-V defines x/0 as -1 with remainder x, and INT64_MIN/-1 as INT64_MIN, both without
 * trapping; x86 raises #DE for both. TempleOS was an x86 operating system whose division
 * compiled to this instruction, so matching the hardware is matching the original -- and
 * emitting RISC-V's answers would mean a guard branch on every divide.
 *
 * The consequence for the cross-ISA oracle is a REAL LIMIT, not a detail: those two inputs
 * cannot appear in a case. The x86 side would fault, print no ORACLE line, and the harness
 * would report it as a disagreement rather than as the divergence it is. Recorded in
 * docs/MULTIARCH.md so the next reader does not add `1/0` to a case and conclude the
 * backend is broken. */
static void DivideAcc(U8 *b, U8 **p, I64 *r, int rs, Bool sgn, Bool want_rem) {
  if (sgn) {
    Cqo(b, p, r);
    Grp3Reg(b, p, r, X_F7_IDIV, rs);
  } else {
    AluRegReg(b, p, r, 0x31, X_DX, X_DX);          /* xor rdx, rdx: zero the high half */
    Grp3Reg(b, p, r, X_F7_DIV, rs);
  }
  if (want_rem) MovRegReg(b, p, r, X_ACC, X_DX);
}

/* Shift group 0xD3 by CL: /4 = shl, /5 = shr (logical), /7 = sar (arithmetic).
 * x86 takes the shift count only in CL, where RISC-V takes it in any register -- so the
 * count has to be popped into RCX specifically. */
/* shl/shr/sar rd, imm8 -- `C1 /which ib`. The same /which values as ShiftRegCl's D3 form.
 * Deliberately ONE new encoding instead of six movsx/movzx forms: nothing cross-checks these
 * bytes except a case that executes them (see the file header), so fewer new forms means less
 * unverified encoding for the same lowering, and every narrow return exercises this one. */
static void ShiftRegImm(U8 *b, U8 **p, I64 *r, int which, int rd, U8 imm) {
  ShiftImmW(b, p, r, 1, which, rd, imm);
}
static void ShiftRegCl(U8 *b, U8 **p, I64 *r, int which, int rd) {
  U8 o[3]; int n = 0;
  o[n++] = Rex(1, 0, rd);
  o[n++] = 0xD3;
  o[n++] = (U8)(0xC0 | (which << 3) | (rd & 7));
  Eb(b, p, r, o, n);
}

/* cmp rd, imm32 (group 0x81 /7). */
static void CmpRegImm(U8 *b, U8 **p, I64 *r, int rd, I64 imm) {
  U8 o[7]; int n = 0;
  o[n++] = Rex(1, 0, rd);
  o[n++] = 0x81;
  o[n++] = (U8)(0xC0 | (7 << 3) | (rd & 7));
  for (int i = 0; i < 4; i++) o[n++] = (U8)((imm >> (8 * i)) & 0xFF);
  Eb(b, p, r, o, n);
}

/* add/sub r64, imm32 (group 0x81: /0 = add, /5 = sub). Fixed 7 bytes -- see MovRegImm. */
static void AddRegImm(U8 *b, U8 **p, I64 *r, int rd, I64 imm, int sub) {
  U8 o[7]; int n = 0;
  o[n++] = Rex(1, 0, rd);
  o[n++] = 0x81;
  o[n++] = (U8)(0xC0 | ((sub ? 5 : 0) << 3) | (rd & 7));
  for (int i = 0; i < 4; i++) o[n++] = (U8)((imm >> (8 * i)) & 0xFF);
  Eb(b, p, r, o, n);
}

/* cmp a, b  then  setcc al / movzx rax, al -- the eval-stack machine wants 0/1 in ACC. */
static void CmpRegReg(U8 *b, U8 **p, I64 *r, int a, int bb) { AluRegReg(b, p, r, 0x39, a, bb); }
static void SetccAcc(U8 *b, U8 **p, I64 *r, U8 cc) {
  Setcc8(b, p, r, cc, X_AX);                        /* setcc al        */
  MovzxRR(b, p, r, 1, X_AX, X_AX, 8);               /* movzx rax, al   */
}
static void TestRegReg(U8 *b, U8 **p, I64 *r, int a, int bb) { AluRegReg(b, p, r, 0x85, a, bb); }

/* Control flow. Branches are ALWAYS the rel32 form, never the short rel8 one: the compiler's
 * own size-convergence loop re-emits until byte sizes stop moving, and a branch whose width
 * depends on a distance that the loop is still changing is how that loop fails to settle. The
 * RISC-V backend makes the same choice ("Fixed-size jmp/br encodings (always long)"), and
 * host/backend/relax.c exists for the asm{} path, which has no such outer loop. */
static void Jmp32(U8 *b, U8 **p, I64 *r, I64 target) {
  I64 disp = target - (*r + 5);
  U8 o[5]; o[0] = 0xE9;
  for (int i = 0; i < 4; i++) o[1 + i] = (U8)((disp >> (8 * i)) & 0xFF);
  Eb(b, p, r, o, 5);
}
static void Jcc32(U8 *b, U8 **p, I64 *r, U8 cc, I64 target) {
  I64 disp = target - (*r + 6);
  U8 o[6]; o[0] = 0x0F; o[1] = (U8)(0x80 | cc);
  for (int i = 0; i < 4; i++) o[2 + i] = (U8)((disp >> (8 * i)) & 0xFF);
  Eb(b, p, r, o, 6);
}
static void Call32(U8 *b, U8 **p, I64 *r, I64 target) {
  I64 disp = target - (*r + 5);
  U8 o[5]; o[0] = 0xE8;
  for (int i = 0; i < 4; i++) o[1 + i] = (U8)((disp >> (8 * i)) & 0xFF);
  Eb(b, p, r, o, 5);
}
static void Ret(U8 *b, U8 **p, I64 *r) { U8 o = 0xC3; Eb(b, p, r, &o, 1); }

/* call r64 -- `FF /2`. No REX.W: in long mode the near-call operand is 64-bit by default and
 * REX.W is not merely redundant but absent from the encoding space, which is the opposite of
 * the rule for the ALU forms above. REX.B is still needed to reach r8-r15, and SCR0 is R10,
 * so this emitter is never exercised without it. */
static void CallReg(U8 *b, U8 **p, I64 *r, int rd) {
  U8 o[3]; int n = 0;
  if (rd & 8) o[n++] = 0x41;
  o[n++] = 0xFF;
  o[n++] = (U8)(0xC0 | (2 << 3) | (rd & 7));
  Eb(b, p, r, o, n);
}

/* jmp r64 -- `FF /4`, one reg field away from the `FF /2` call above and the whole difference
 * between returning to a discarded frame and not. Same no-REX.W rule as CallReg.
 *
 * THIS ARM HAS NO ENCODER CATALOG, so neither this nor Ud2 below is checked by GNU as; the
 * only thing that says these bytes are right is x_try.hc running. The /2 vs /4 pair is
 * exactly the kind of single-field slip the catalog exists to catch on the other arms, so
 * tests/scripts/run_backend_controls.sh mutates this field deliberately -- the control is
 * named x86-unw-jmp-is-call, and it is the ONLY gate on these two bytes. */
static void JmpReg(U8 *b, U8 **p, I64 *r, int rd) {
  U8 o[3]; int n = 0;
  if (rd & 8) o[n++] = 0x41;
  o[n++] = 0xFF;
  o[n++] = (U8)(0xC0 | (4 << 3) | (rd & 7));
  Eb(b, p, r, o, n);
}

/* ud2 -- the no-handler trap. rv64 spells it `ebreak` and arm64 `brk #0`. `int3` would need an
 * IDT the exec harness does not install, and would be SILENTLY SWALLOWED if one existed with a
 * handler that returns; an invalid opcode faults unconditionally. Unreachable from the oracle
 * by construction: the reference traps too, so there is no agreed answer to compare. */
static void Ud2(U8 *b, U8 **p, I64 *r) { U8 o[2]; o[0] = 0x0F; o[1] = 0x0B; Eb(b, p, r, o, 2); }

/* ── THE SYSTEM-OP GROUP ────────────────────────────────────────────────────────────────────
 *
 * These seven statements are SPELLED as x86 opcodes in HolyC source (`PUSHFD CLI ... POPFD`,
 * `PAUSE`, `HLT`, `INT n`) because TempleOS was an x86 operating system, and on this arm
 * alone the spelling and the instruction are the same thing. That makes these the cheapest
 * lowerings in the backend and the WORST CHECKED, for two compounding reasons:
 *
 *   1. x86 HAD NO ENCODER CATALOG until X1 (2026-11-24). These bytes were compared against
 *      nothing while arm64/arm32/m68k had every byte checked by GNU `as`. Now X86Catalog (end
 *      of this file) has a row for each of them, and `make encoder-check` assembles them with
 *      x86_64-elf-as. What the catalog cannot see is still point 2.
 *   2. A POPFD that pops its slot without loading RFLAGS passes every gate, and so do a
 *      dead PAUSE and an HLT/INT swap (neither has a value row). The
 *      parked VALUE is read -- x_sysops.hc compares a window above SpProbe's return across
 *      four snapshots, which catches a CLI/STI swap and a CLI lowered to nothing (the
 *      fourth snapshot re-masks from UNMASKED; the first three cannot, because entering
 *      masked makes CLI idempotent) -- but detecting a missing RESTORE
 *      needs snapshots from different code paths, and RFLAGS carries ZF/CF in the same word
 *      as IF, so the isolating mask is per-arm (IF is bit 9 here, bit 7 on arm32).
 *
 * What IS checked is the pair's BALANCE, which tests/x86/exec/x_sysops.hc reads with SpProbe
 * on all five arms. Written out here rather than in the doc alone, because the one-byte
 * opcodes below look too obvious to be worth checking and that is exactly the trap. */
static void Pushfq(U8 *b, U8 **p, I64 *r) { U8 o[1]; o[0] = 0x9C; Eb(b, p, r, o, 1); }
static void Popfq(U8 *b, U8 **p, I64 *r)  { U8 o[1]; o[0] = 0x9D; Eb(b, p, r, o, 1); }
static void Cli(U8 *b, U8 **p, I64 *r)    { U8 o[1]; o[0] = 0xFA; Eb(b, p, r, o, 1); }
static void Sti(U8 *b, U8 **p, I64 *r)    { U8 o[1]; o[0] = 0xFB; Eb(b, p, r, o, 1); }
static void Pause(U8 *b, U8 **p, I64 *r)  { U8 o[2]; o[0] = 0xF3; o[1] = 0x90; Eb(b, p, r, o, 2); }
static void Iretq(U8 *b, U8 **p, I64 *r)  { U8 o[2]; o[0] = 0x48; o[1] = 0xCF; Eb(b, p, r, o, 2); }
static void Hlt(U8 *b, U8 **p, I64 *r)    { U8 o[1]; o[0] = 0xF4; Eb(b, p, r, o, 1); }
static void Int3(U8 *b, U8 **p, I64 *r)   { U8 o[1]; o[0] = 0xCC; Eb(b, p, r, o, 1); }
/* rdtsc: 0F 31, edx:eax. IC_GET_TSC joins the halves into rax (shl rdx,32; or rax,rdx); rdx is a
 * free temporary at every IC boundary here (the port and exchange cases pop into it). */
static void Rdtsc(U8 *b, U8 **p, I64 *r) { U8 o[2]; o[0] = 0x0F; o[1] = 0x31; Eb(b, p, r, o, 2); }
/* cpuid: 0F A2. Leaf in eax (subleaf ecx); writes eax/ebx/ecx/edx. Only Kernel/Arch/x86_64/ArchUtils.HC
 * CPUId uses it, and saves rbx itself. */
static void Cpuid(U8 *b, U8 **p, I64 *r) { U8 o[2]; o[0] = 0x0F; o[1] = 0xA2; Eb(b, p, r, o, 2); }
/* invlpg (%rax): 0F 01 /7, mod=00 rm=000. IC_INVLPG pops its address into X_ACC (rax). */
static void InvlpgRax(U8 *b, U8 **p, I64 *r) { U8 o[3]; o[0] = 0x0F; o[1] = 0x01; o[2] = 0x38; Eb(b, p, r, o, 3); }
/* The descriptor-table and control/segment-register reads Kernel/Arch/x86_64/ArchTrap.HC needs
 * (K3: the kernel's own IDT). No code generator path emits these.
 * push imm8: 6A ib, sign-extended to 64 bits. Wider immediates (68 id) are refused, not narrowed. */
static void PushImm8(U8 *b, U8 **p, I64 *r, I64 v) { U8 o[2]; o[0] = 0x6A; o[1] = (U8)(v & 0xFF); Eb(b, p, r, o, 2); }
/* lidt / sidt [base+disp]: 0F 01 /3 and 0F 01 /1. MemRM handles the rsp/r12 SIB and rbp/r13 disp8. */
static void DescTab(U8 *b, U8 **p, I64 *r, int ext, int base, I64 disp) {
  U8 o[12]; int n = 0;
  if (base & 8) o[n++] = Rex(0, 0, base);
  o[n++] = 0x0F; o[n++] = 0x01;
  n += MemRM(o + n, ext, base, disp);
  Eb(b, p, r, o, n);
}
/* mov r64, crN (0F 20 /r) and mov crN, r64 (0F 22 /r), mod=11 reg=crN rm=gpr. The operand size is
 * fixed at 64 bits in long mode, so no REX.W; REX.B reaches r8..r15. cr0/cr2/cr3/cr4 only (cr8
 * needs REX.R). */
static void MovCr(U8 *b, U8 **p, I64 *r, int to_cr, int cr, int gpr) {
  U8 o[4]; int n = 0;
  if (gpr & 8) o[n++] = Rex(0, 0, gpr);
  o[n++] = 0x0F; o[n++] = (U8)(to_cr ? 0x22 : 0x20);
  o[n++] = (U8)(0xC0 | ((cr & 7) << 3) | (gpr & 7));
  Eb(b, p, r, o, n);
}
/* mov r32, sreg: 8C /r, mod=11 reg=sreg (es cs ss ds fs gs = 0..5) rm=gpr. The selector is
 * written zero-extended into the 64-bit register. */
static void MovR32Sreg(U8 *b, U8 **p, I64 *r, int rd, int sreg) {
  U8 o[3]; int n = 0;
  if (rd & 8) o[n++] = Rex(0, 0, rd);
  o[n++] = 0x8C;
  o[n++] = (U8)(0xC0 | ((sreg & 7) << 3) | (rd & 7));
  Eb(b, p, r, o, n);
}

/* in al/ax/eax, dx -- then ZERO-EXTEND, AND IT IS NOT DECORATION. `in al,dx` and `in ax,dx`
 * leave the rest of RAX UNCHANGED, while an eval slot is 8 bytes, so without the movzx the
 * caller reads whatever ACC held above the byte -- which on the IC_PORT_IN path is the PORT
 * NUMBER, popped into dx from a copy that IC_IMM_I64 also left in ACC. The 32-bit form needs
 * nothing: writing eax zeroes the top half of rax. (Moved out of X86EmitOneIC so the encoder
 * catalog can call it; bytes unchanged.) */
static void PortInDx(U8 *b, U8 **p, I64 *r, int bits) {
  U8 o[5]; int n = 0;
  if (bits == 16) o[n++] = 0x66;                  /* operand-size override             */
  o[n++] = (bits == 8) ? 0xEC : 0xED;
  if (bits == 8)  { o[n++] = 0x0F; o[n++] = 0xB6; o[n++] = 0xC0; }   /* movzx eax, al  */
  if (bits == 16) { o[n++] = 0x0F; o[n++] = 0xB7; o[n++] = 0xC0; }   /* movzx eax, ax  */
  Eb(b, p, r, o, n);
}
/* out dx, al/ax/eax. */
static void PortOutDx(U8 *b, U8 **p, I64 *r, int bits) {
  U8 o[2]; int n = 0;
  if (bits == 16) o[n++] = 0x66;
  o[n++] = (bits == 8) ? 0xEE : 0xEF;
  Eb(b, p, r, o, n);
}
/* xchg [rdx], rax -- IC_XCHG_I64's whole primitive (a memory xchg is locked without a prefix). */
static void XchgMemRdxRax(U8 *b, U8 **p, I64 *r) { U8 o[3] = {0x48, 0x87, 0x02}; Eb(b, p, r, o, 3); }
/* IC_LOCK_BTS/BTR/BTC's body: field in rdx, bit in rax, old bit back in eax (see the IC's note).
 * `op` is the 0F-page opcode: AB bts, B3 btr, BB btc. */
static void LockBitOpDword(U8 *b, U8 **p, I64 *r, U8 op) {
  U8 o[] = {
    0x48, 0x89, 0xC1,                               /* mov rcx, rax                    */
    0x48, 0xC1, 0xF9, 0x03,                         /* sar rcx, 3                      */
    0x48, 0x01, 0xCA,                               /* add rdx, rcx       byte address */
    0x83, 0xE0, 0x07,                               /* and eax, 7                      */
    0x89, 0xD1,                                     /* mov ecx, edx                    */
    0x83, 0xE1, 0x03,                               /* and ecx, 3                      */
    0xC1, 0xE1, 0x03,                               /* shl ecx, 3                      */
    0x01, 0xC8,                                     /* add eax, ecx       bit in dword */
    0x48, 0x83, 0xE2, 0xFC,                         /* and rdx, -4        dword        */
    0xF0, 0x0F, op, 0x02,                           /* lock bt{s,r,c} dword [rdx], eax */
    0x0F, 0x92, 0xC0,                               /* setc al                         */
    0x0F, 0xB6, 0xC0,                               /* movzx eax, al                   */
  };
  Eb(b, p, r, o, (int)sizeof o);
}

/* Address of a planted global (__try_top, __task, Fs) into rd, PC-relative into the data
 * section. Refuses rather than falling back on the reference's absolute host pointer, which is
 * meaningless on a cross target -- see the arm64 twin for the full reasoning. 0 ok, 2 none. */
static int X86GlblAddr(U8 *b, U8 **p, I64 *r, Compiler *cc, int rd, CHashGlblVar *g, I64 data_base) {
  I64 goff = 0;
  if (!g || !HolyAotGlobalBlobOff(cc, (I64)g->data_addr, data_base, &goff)) return 2;
  LeaRip(b, p, r, rd, goff);
  return 0;
}

/* Condition codes (the low nibble of Jcc/SETcc). The B/AE/BE/A set is the UNSIGNED family
 * and the L/GE/LE/G set the signed one; x86 spells the distinction in the condition while
 * RISC-V spells it in the instruction (sltu vs slt). Picking a signed code for an unsigned
 * IC agrees for every value whose top bit is clear. */
#define XCC_B  0x2
#define XCC_AE 0x3
#define XCC_E  0x4
#define XCC_NE 0x5
#define XCC_BE 0x6
#define XCC_A  0x7
#define XCC_L  0xC
#define XCC_GE 0xD
#define XCC_LE 0xE
#define XCC_G  0xF

/* ── THE `lock` STATEMENT ────────────────────────────────────────────────────────────────────
 *
 * `lock xchg` is the one place in this backend where the x86 instruction and the HolyC
 * keyword share a NAME but not a MEANING. TempleOS's own compiler implements `lock {…}` by
 * applying the LOCK PREFIX to the read-modify-write instructions inside the block -- the
 * guest compiler in this tree still does, Compiler/PrsLib.HC setting ICF_LOCK and
 * Compiler/BackA.HC consuming it -- so there, `lock` makes each access atomic and excludes
 * nothing. The host compiler instead spins on ONE word (tgt->stmt_lock_addr), which is
 * strictly more exclusion and also the only shape available to an arm with no such prefix.
 * Keeping x86 on the same word as the other four is the point: five arms, one semantics.
 *
 * XCHG with a memory operand is atomic on x86 whether or not the prefix is present. The F0
 * is emitted anyway, because an encoder whose bytes say what they mean is worth one byte. */
static void LockXchgMem(U8 *b, U8 **p, I64 *r, int src, int base) {
  U8 o[8]; int n = 0;
  o[n++] = 0xF0;                       /* LOCK                                             */
  o[n++] = Rex(1, src, base);
  o[n++] = 0x87;                       /* XCHG r/m64, r64                                  */
  n += MemRM(o + n, src, base, 0);
  Eb(b, p, r, o, n);
}

/* Acquire: exchange 1 into the word until the value that comes BACK is 0. R10/R11 are the
 * declared scratch pair, so ACC survives -- not that anything needs it to here, since the
 * frontend emits IC_LOCK_ENTER between statements. */
static void X86LockEnter(U8 *b, U8 **p, I64 *r, I64 addr) {
  MovRegImm(b, p, r, X_SCR0, addr);
  I64 loop = *r;
  MovRegImm(b, p, r, X_SCR1, 1);       /* re-made every spin: xchg overwrites it           */
  LockXchgMem(b, p, r, X_SCR1, X_SCR0);
  TestRegReg(b, p, r, X_SCR1, X_SCR1);
  Jcc32(b, p, r, XCC_NE, loop);
}

/* Release: a plain store. x86 stores have release semantics already (TSO), so no fence --
 * the reference needs amoswap.d.rl because RISC-V does not. */
static void X86LockLeave(U8 *b, U8 **p, I64 *r, I64 addr) {
  MovRegImm(b, p, r, X_SCR0, addr);
  MovRegImm(b, p, r, X_SCR1, 0);
  StoreMem(b, p, r, X_SCR0, 0, X_SCR1, RT_I64);
}


/* COUNTS, not flags. "IC_RAW_RV appears" and "IC_RAW_RV appears 141 times" are different
 * facts about how much work a target is, and the second is the one that orders it. */
/* No per-compile or per-pass state yet — there is no lowering to reset. These are not
 * optional: the driver calls every hook unconditionally, and a NULL hook would be a crash
 * rather than a diagnostic. */
static void X86BeginCompile(Compiler *cc) { (void)cc; }
static void X86BeginPass(Compiler *cc) { (void)cc; }

/* Runs BEFORE the IC walk, for a frameless expression that makes a call -- the REPL/JIT
 * shape, where the whole IC stream is one expression and there is no IC_ENTER.
 *
 * This is IC_ENTER with n=0 and l=0, i.e. f=16, deliberately: the same three instructions and
 * the same slot assignment, so the expression path and the function path have ONE frame shape
 * to reason about. [FP-16] is RISC-V's return-address slot and stays unused here too, because
 * x86's CALL pushes the return address itself -- which is also why nothing in this prologue
 * saves it. RISC-V MUST (`sd ra, 8(sp)`), and it stores ra and s0 in the opposite order from
 * its own IC_ENTER; copying that order would have given x86 two frame layouts for no reason.
 *
 * WHAT IS NOT CLAIMED: this is UNEXERCISED. `CompileAOT` computes is_function over the WHOLE
 * IC stream, so any file containing a function -- and a file's own top-level statements are
 * wrapped in a module-entry function that has IC_ENTER -- never takes this path. The only
 * caller that would is `CompileExpression`, which NOTHING in the host reaches (its callers are
 * all under bootstrap/archive/ and tests/c/, neither of which any make target builds). So no
 * oracle case can reach these bytes, and the differential cannot cover them. They are here
 * because the refusal they replace would fire the moment a caller appears, and because the
 * REPL's real JIT is the GUEST compiler (the Compiler/ HolyC tree) with its own backend -- this hook is
 * the host's half of that story, not the REPL's. See docs/MULTIARCH.md 3l.
 *
 * `*pcf` is NOT set, because the hook is not given it: the IC walk starts with cur_frame = -1,
 * so IC_END_EXP takes its counter-based fallback. RISC-V behaves identically and its comment
 * names this exact case ("frameless JIT fragments ... where s0 still belongs to the caller"). */
static int X86EmitExprPrologue(Compiler *cc, U8 *buf, U8 **pptr, I64 *prip) {
  (void)cc;
  U8 *b = buf; U8 **p = pptr; I64 *r = prip;
  AddRegImm(b, p, r, X_SP, 16, 1);                        /* sub rsp, 16                  */
  StoreMem(b, p, r, X_SP, 8, X_BP, RT_I64);               /* mov [rsp+8], rbp             */
  LeaReg(b, p, r, X_BP, X_SP, 16);                        /* lea rbp, [rsp+16]            */
  return 0;
}

static int X86EmitHelpers(Compiler *cc, U8 *buf, U8 **pptr, I64 *prip) {
  (void)cc; (void)buf; (void)pptr; (void)prip;   /* no out-of-line helpers on x86-64 yet */
  return 0;
}

/* Refuse with a reason naming the IC. `why` distinguishes "not written yet" from "cannot be
 * done on this target", which are different kinds of TODO. */
static int X86Refuse(CIntermediateCode *ic, const char *why) {
  fprintf(stderr, "holyc: --target x86-64: %s -- %s (%#04x)\n",
          why, IcName(ic->ic_code), (unsigned)ic->ic_code);
  return 1;
}

/* Pop the eval-stack top into `rd`. The counterpart of PushReg; mirrors the RISC-V
 * `ld rd,0(sp); addi sp,sp,8` pair. */
static void PopVal(U8 *b, U8 **p, I64 *r, I64 *psd, int rd) {
  PopReg(b, p, r, rd);
  (*psd)--;
}
static void PushVal(U8 *b, U8 **p, I64 *r, I64 *psd, int rd) {
  PushReg(b, p, r, rd);
  (*psd)++;
}

/* Compound assignment (`x op= v`). The eval stack holds [..., lvalue ADDRESS, rhs] -- the
 * parser pushes the address, see EnsureLvalueAddressPushed -- so: load through the address,
 * apply, store back, and leave the new value in ACC and pushed, because an assignment is an
 * expression. Mirrors EmitCompoundAssign.
 *
 * `pty` is the WIDTH OF THE DESTINATION and is not decoration. The RISC-V version was
 * width-blind at first, and a `+=` on a narrow struct field became a 64-bit
 * read-modify-write that wrote over the NEIGHBOURING field (host/parser.c's
 * CompoundStoreType records how that was found). The arithmetic stays 64-bit; only the load
 * and the store narrow. */
static void X86CompoundAssign(U8 *b, U8 **p, I64 *r, I64 *psd, U8 ic_code, U8 pty) {
  if (!pty) pty = RT_I64;
  if (*psd >= 2) PopVal(b, p, r, psd, X_SCR1);        /* rhs                               */
  else           MovRegReg(b, p, r, X_SCR1, X_ACC);   /* rhs never pushed: it is in acc    */
  PopReg(b, p, r, X_SCR0);                            /* lvalue address                    */
  if (*psd > 0) (*psd)--;                             /* RV decrements only if nonzero     */
  LoadMem(b, p, r, X_ACC, X_SCR0, 0, pty);
  switch (ic_code) {
    case IC_ADD_EQU: AluRegReg(b, p, r, 0x01, X_ACC, X_SCR1); break;
    case IC_SUB_EQU: AluRegReg(b, p, r, 0x29, X_ACC, X_SCR1); break;
    case IC_AND_EQU: AluRegReg(b, p, r, 0x21, X_ACC, X_SCR1); break;
    case IC_OR_EQU:  AluRegReg(b, p, r, 0x09, X_ACC, X_SCR1); break;
    case IC_XOR_EQU: AluRegReg(b, p, r, 0x31, X_ACC, X_SCR1); break;
    case IC_MUL_EQU: ImulRegReg(b, p, r, X_ACC, X_SCR1);      break;
    case IC_DIV_EQU: DivideAcc(b, p, r, X_SCR1, TRUE, FALSE); break;
    case IC_MOD_EQU: DivideAcc(b, p, r, X_SCR1, TRUE, TRUE);  break;
    /* The four F64 compound assignments. EVERYTHING AROUND THE OPERATION IS THE INTEGER
     * PATH'S -- the same address popped into SCR0, the same typed load and store (an F64 is
     * eight bytes and takes LoadMem's 64-bit row), the same push at the end -- and only the
     * four instructions in the middle differ. `x op= y` and `x = x op y` then agree by
     * construction, not by review.
     *
     * THE OPERAND ORDER IS THE WHOLE RISK HERE and it is not symmetric: subsd and divsd
     * compute xmm0 OP xmm1 and write xmm0, so the OLD VALUE has to be the one in xmm0. Get
     * it backwards and `+=` and `*=` still pass -- x_f64_equ.hc runs `-=` and `/=` in both
     * directions for exactly that reason. */
    case IC_FADD_EQU: case IC_FSUB_EQU: case IC_FMUL_EQU: case IC_FDIV_EQU:
      MovqToXmm(b, p, r, X_XMM0, X_ACC);                  /* the OLD value, just loaded     */
      MovqToXmm(b, p, r, X_XMM1, X_SCR1);                 /* the rhs                        */
      if      (ic_code == IC_FADD_EQU) Addsd(b, p, r, X_XMM0, X_XMM1);
      else if (ic_code == IC_FSUB_EQU) Subsd(b, p, r, X_XMM0, X_XMM1);
      else if (ic_code == IC_FMUL_EQU) Mulsd(b, p, r, X_XMM0, X_XMM1);
      else                             Divsd(b, p, r, X_XMM0, X_XMM1);
      MovqFromXmm(b, p, r, X_ACC, X_XMM0);
      break;
    default:
      /* IC_SHL_EQU / IC_SHR_EQU. The count goes in CL and nowhere else. RV uses RV_R_SRA
       * for SHR_EQU, so this is the ARITHMETIC shift -- the same reasoning as IC_SHR, and
       * the same blind spot: shr and sar differ only on a negative destination. */
      MovRegReg(b, p, r, X_CX, X_SCR1);
      ShiftRegCl(b, p, r, ic_code == IC_SHL_EQU ? X_SHL : X_SAR, X_ACC);
      break;
  }
  StoreMem(b, p, r, X_SCR0, 0, X_ACC, pty);
  PushVal(b, p, r, psd, X_ACC);
}

/* ++ and -- : IC_PP_/IC_MM_ are the PRE forms and IC__PP/IC__MM the POST ones. The underscore
 * is the OPERAND's position, so the spelling does say which is which -- `++_` is pre and `_++`
 * is post (host/holyc_compiler.h:72-75 names them). The operand ADDRESS arrives in
 * ACC unpushed -- IC_LEA leaves it there and the parser retracts the auto-deref -- and the
 * result goes to ACC and onto the eval stack like IC_DEREF.
 *
 * Typed load and store, for the reason EmitIncDec records: CDoc has a U32 `cur_bin_num`
 * next to an I64 `max_entries`, and a 64-bit read-modify-write on `member++` corrupts the
 * neighbour. `delta` is a POINTER STEP for a pointer, so it can be a whole struct's size --
 * larger than an imm32 for a big enough struct, hence the second path. */
static void X86IncDec(U8 *b, U8 **p, I64 *r, I64 *psd, I64 delta, Bool post, U8 pty) {
  if (!pty) pty = RT_I64;
  MovRegReg(b, p, r, X_SCR0, X_ACC);                  /* address                           */
  LoadMem(b, p, r, X_SCR1, X_SCR0, 0, pty);           /* old value                         */
  MovRegReg(b, p, r, X_ACC, X_SCR1);
  if (delta >= -0x7fffffffLL && delta <= 0x7fffffffLL)
    AddRegImm(b, p, r, X_ACC, delta < 0 ? -delta : delta, delta < 0);
  else {
    MovRegImm(b, p, r, X_CX, delta);
    AluRegReg(b, p, r, 0x01, X_ACC, X_CX);
  }
  StoreMem(b, p, r, X_SCR0, 0, X_ACC, pty);           /* store the NEW value ...           */
  if (post) MovRegReg(b, p, r, X_ACC, X_SCR1);        /* ... but yield the OLD one         */
  PushVal(b, p, r, psd, X_ACC);
}

/* HolyC's CHAINED comparison, `a < b < c`, which means (a<b) && (b<c) and not C's ((a<b)<c).
 *
 * The trick in the IC stream is that `b` is used TWICE, so this IC leaves BOTH its result and
 * `b` behind: pop b and a, compute a?b, push the result, push b again, and leave b in ACC for
 * the comparison that follows. Net depth change is zero. The AND is NOT done here -- an
 * ordinary IC_AND follows the second comparison and combines the two results (measured on the
 * rv64 stream; `IC_CHAIN_AND` exists for a different shape and nothing in the REPL image emits
 * it, so it stays refused rather than becoming an untested lowering).
 *
 * `which` is the comparison IC the chain link carries in its data. RISC-V has to SWAP the
 * operands for `>` and `<=` because it only has slt; x86 says all four directly, so this is
 * the same relation expressed, not a transliteration. */
static void X86ChainCmp(U8 *b, U8 **p, I64 *r, I64 *psd, int which) {
  /* The caller has already promoted a lone acc and refused depth 0 -- RISC-V returns SILENTLY
   * there, and emitting nothing is the one thing this file's header says not to do. */
  PopVal(b, p, r, psd, X_SCR1);                                   /* b                       */
  PopVal(b, p, r, psd, X_SCR0);                                   /* a                       */
  CmpRegReg(b, p, r, X_SCR0, X_SCR1);
  U8 ccc;
  switch (which) {
    case IC_LESS:     ccc = XCC_L;  break;
    case IC_GREATER:  ccc = XCC_G;  break;
    case IC_LESS_EQU: ccc = XCC_LE; break;
    default:          ccc = XCC_GE; break;                        /* IC_GREATER_EQU          */
  }
  SetccAcc(b, p, r, ccc);                                         /* acc = (a ? b)           */
  PushVal(b, p, r, psd, X_ACC);                                   /* the link's result       */
  PushVal(b, p, r, psd, X_SCR1);                                  /* ... and b, used again   */
  MovRegReg(b, p, r, X_ACC, X_SCR1);                              /* acc = b for the next op */
}

/* The frame, mirroring EmitIC_ENTER exactly so the parser's frame-relative offsets land
 * where the compiler already decided they would:
 *
 *   f = 16 + rp*8 + l      rp = register params spilled, l = locals bytes
 *   [FP-f +0]  would hold the return address on RISC-V. On x86 the CALL already pushed it
 *              ABOVE the frame (it sits at [FP]), so this slot is deliberately UNUSED --
 *              keeping it preserves the layout the offsets were computed against.
 *   [FP-f +8]  saved caller FP        (RISC-V: sd s0, 8(sp))
 *   [FP-f +16 + i*8]  spilled arg i
 *   [FP-l .. FP)      locals -- which is why IC_LEA offsets are negative
 *
 * FP ends up equal to RSP at function entry, i.e. pointing AT the return address, which is
 * the same relationship RISC-V's s0 has to its caller's stack.
 */
/* THE FRAME IS THE FRONTEND'S, AND THE FRONTEND RESERVES EIGHT PARAMETER SLOTS, NOT SIX.
 * host/parser.c computes every local's offset as `16 + min(n,8)*8 + position`, because it was
 * written against RISC-V's eight argument registers. This used `min(n, X86_NARG)` -- six --
 * which agrees for every n up to six and is one slot short at seven, two at eight: the frame
 * would end before the locals the frontend had already placed in it. It was unreachable only
 * because IC_ENTER refused seven arguments, so the mismatch was a latent bug waiting behind a
 * refusal rather than a decision. How many arguments arrive in REGISTERS is this arm's
 * business; where the frontend put the slots is not. */
static I64 X86Frame(CIntermediateCode *ic, I64 *n_out) {
  I64 n = ic->ic_data & 0xffffffff, l = ic->ic_data >> 32;
  I64 rp = n > 8 ? 8 : n;
  if (n_out) *n_out = n;
  return 16 + rp * 8 + l;
}

/* ── SETTING UP A CALL'S ARGUMENTS, INCLUDING THE TWO THAT DO NOT FIT IN REGISTERS ────────
 *
 * The eval stack holds the arguments with argument 0 at the TOP ADDRESS and argument argc-1 at
 * `rsp` -- it was pushed in order and grows down. SysV takes the first six in registers and
 * the rest on the stack, with argument 7 at [rsp] AT THE CALL and argument 8 above it.
 *
 * SO THE LAST TWO ARE IN THE WRONG ORDER AND IN THE WRONG PLACE. The eval stack has argument 8
 * below argument 7; SysV wants it above. And the six register arguments occupy the slots ABOVE
 * them, which have to go -- `add rsp, 48` would drop the stack arguments instead, because the
 * block that must be freed is the one at the HIGH addresses. So each stack argument is copied
 * up into the six slots being freed, and only then is rsp raised. The source and destination
 * windows cannot overlap while argc <= 8: at most two slots move from [rsp, rsp+16) to
 * [rsp+48, rsp+64).
 *
 * THE CALLER POPS THEM AFTER THE BRANCH, which is the same rule the two pair arms follow for
 * their whole argument block (3w): an argument count only the caller knows is the one thing a
 * varargs callee cannot pop for itself.
 *
 * Returns the number of slots left on the stack for the caller to drop after the call, or -1
 * if the count is beyond what this lowering covers. */
static I64 X86CallArgs(U8 *b, U8 **p, I64 *r, I64 *psd, I64 argc) {
  I64 nstack = argc > X86_NARG ? argc - X86_NARG : 0, nreg = argc - nstack, j;
  if (argc > 64) return -1;
  if (argc == 1) { PopVal(b, p, r, psd, X_DI); return 0; }
  if (argc < 2) return 0;
  for (j = 0; j < nreg; j++)
    LoadMem(b, p, r, kArg[j], X_SP, (argc - 1 - j) * 8, RT_I64);
  if (nstack <= nreg) {
    /* The windows [0, nstack) and [nreg, nreg + nstack) are disjoint up to twelve arguments,
     * so each stack argument is copied straight to its place. */
    for (j = 0; j < nstack; j++) {
      LoadMem(b, p, r, X_SCR0, X_SP, (argc - 1 - (nreg + j)) * 8, RT_I64);
      StoreMem(b, p, r, X_SP, nreg * 8 + j * 8, X_SCR0, RT_I64);
    }
  } else {
    /* THIRTEEN OR MORE: THE WINDOWS OVERLAP, so a direct copy would overwrite a source before
     * it is read (at fourteen, slot 6 is both argument 8's destination and argument 9's
     * source). Reverse the stack block in place first -- argument 7 to the lowest slot, as
     * SysV wants -- then raise it nreg slots, copying from the TOP down so every slot is read
     * before anything lands on it. ACC is free here: every argument is still on the eval
     * stack, and the call's result comes back in it. */
    for (j = 0; j < nstack / 2; j++) {
      LoadMem(b, p, r, X_SCR0, X_SP, j * 8, RT_I64);
      LoadMem(b, p, r, X_ACC, X_SP, (nstack - 1 - j) * 8, RT_I64);
      StoreMem(b, p, r, X_SP, j * 8, X_ACC, RT_I64);
      StoreMem(b, p, r, X_SP, (nstack - 1 - j) * 8, X_SCR0, RT_I64);
    }
    for (j = nstack - 1; j >= 0; j--) {
      LoadMem(b, p, r, X_SCR0, X_SP, j * 8, RT_I64);
      StoreMem(b, p, r, X_SP, (nreg + j) * 8, X_SCR0, RT_I64);
    }
  }
  /* THE SLOTS FREED ARE THE REGISTER ARGUMENTS' OWN, `nreg` OF THEM -- not six. Writing the
   * constant here was right for every call of six arguments or more and dropped the wrong
   * number for every smaller one, which the corpus reported as SEVEN cases crashing silently
   * while the eight-argument case it was written for passed. */
  AddRegImm(b, p, r, X_SP, nreg * 8, 0);
  *psd -= argc;                                  /* ... and the stack ones are the callee's */
  return nstack;
}

/* THE SECOND PARAMETER BLOCK. The frontend gives parameters 0-7 one frame slot each and
 * addresses parameter 9 onward at POSITIVE fp offsets: fp+0 is argument 9, fp+8 argument 10,
 * which on rv64 is exactly where its caller left them (s0 is the entry sp). Here rbp is the
 * entry rsp too, but it points AT the return address, and SysV's caller put arguments 7 and 8
 * above that, at [rbp+8] and [rbp+16] -- so argument 9 is at [rbp+24]. A positive offset is
 * an index into that block, not an address, and this is the one place it becomes one. Every
 * frame-slot access below (IC_LEA, IC_MOV, the frame-slot IC_ASSIGN) goes through it; a local
 * (negative offset) is unchanged. */
static I64 X86FpOff(I64 off) { return off >= 0 ? off + 8 + 2 * 8 : off; }

static int X86EmitOneIC(Compiler *cc, CIntermediateCode *ic, U8 *buf, U8 **pptr,
                        I64 *prip, I64 *psd, I64 *pcf, I64 data_base,
                        Bool is_function, Bool has_call) {
  U8 *b = buf; U8 **p = pptr; I64 *r = prip;



  U8 pty = ic->arg1_type_pointed_to ? ic->arg1_type_pointed_to : RT_I64;

  switch (ic->ic_code) {
    /* ── markers and no-ops ─────────────────────────────────────────────────────────── */
    case IC_NOP1: case IC_NOP2:
    case IC_PUSH_RES:            /* marker: does NOT change depth (see the RISC-V case) */
    case IC_CALL_START: case IC_CALL_END:
      break;

    case IC_LABEL: {
      CLabel *lb = (CLabel *)ic->ic_data;
      if (lb) lb->addr = *r;                 /* two-pass convergence resolves forward refs */
      if (lb && lb->sd_set) *psd = lb->sd;    /* depth at the branch that reaches here      */
      break;
    }

    /* ── frame ──────────────────────────────────────────────────────────────────────── */
    case IC_ENTER: {
      I64 n = 0, f = X86Frame(ic, &n);
      AddRegImm(b, p, r, X_SP, f, 1);                       /* sub rsp, f                  */
      StoreMem(b, p, r, X_SP, 8, X_BP, RT_I64);             /* mov [rsp+8], rbp            */
      LeaReg(b, p, r, X_BP, X_SP, f);                       /* lea rbp, [rsp+f]            */
      /* Parameters 9 and up get no frame slot: the frontend addresses them at fp+0, +8, ...,
       * which X86FpOff maps to where the caller left them. Only 7 and 8 are copied. */
      for (I64 i = 0; i < n && i < 8; i++) {
        if (i < X86_NARG) {
          StoreMem(b, p, r, X_SP, 16 + i * 8, kArg[i], RT_I64);
          continue;
        }
        /* ARGUMENTS SEVEN AND EIGHT ARRIVE ON THE STACK, because SysV has six integer
         * argument registers where RISC-V and AArch64 have eight. `rbp` points AT the return
         * address (see the frame diagram above), so the caller's block starts one slot past
         * it: arg7 at [rbp+8], arg8 at [rbp+16]. They are COPIED into the frontend's own
         * parameter slots rather than addressed where they lie, so that every IC_LEA and
         * IC_MOV in the body sees one layout and not two.
         *
         * A NARROW parameter needs no conversion here, unlike m68k's prologue (3w): this arm
         * is little-endian, so the value's low byte is at the slot's own address either way,
         * and the eight bytes are copied whole. */
        LoadMem(b, p, r, X_SCR0, X_BP, 8 + (i - X86_NARG) * 8, RT_I64);
        StoreMem(b, p, r, X_SP, 16 + i * 8, X_SCR0, RT_I64);
      }
      *pcf = f;
      break;
    }

    case IC_LEAVE: {
      I64 f = X86Frame(ic, NULL);
      *pcf = -1;                        /* a stale frame size would aim the next LEA wrong */
      LeaReg(b, p, r, X_SP, X_BP, -f);                      /* rsp = frame base            */
      LoadMem(b, p, r, X_BP, X_SP, 8, RT_I64);              /* restore caller rbp          */
      AddRegImm(b, p, r, X_SP, f, 0);                       /* rsp = entry rsp (at retaddr)*/
      Ret(b, p, r);
      break;
    }

    case IC_RBP:
      if (*psd > 0) PushReg(b, p, r, X_ACC);
      MovRegReg(b, p, r, X_ACC, X_BP);
      (*psd)++;
      break;

    /* ── values ─────────────────────────────────────────────────────────────────────── */
    case IC_IMM_I64:
    case IC_IMM_F64:       /* the raw 64-bit pattern; rv64 shares this case label too */
      /* Mirror the RISC-V condition exactly, INCLUDING aot_data_layout: the flag alone does
       * not mean "needs the data section". Without a layout the address is already absolute
       * and loads as an ordinary immediate, which is the path rv64 takes. */
      {
        I64 goff = 0;
        if (ic->ic_flags == ICF_GLBL_ADDR &&
            HolyAotGlobalBlobOff(cc, ic->ic_data, data_base, &goff))
          LeaRip(b, p, r, X_ACC, goff);          /* address of a global in the data section */
        else
          MovRegImm(b, p, r, X_ACC, ic->ic_data);
      }
      PushVal(b, p, r, psd, X_ACC);
      break;

    case IC_STR_CONST: {
      /* The literal's bytes are appended after the code; its address is PC-relative, so the
       * blob stays position-independent. sl->offset is already a blob offset. */
      StringLiteral *sl = (StringLiteral *)ic->ic_data;
      if (!sl) return X86Refuse(ic, "string constant with no literal");
      LeaRip(b, p, r, X_ACC, sl->offset);
      PushVal(b, p, r, psd, X_ACC);
      break;
    }

    case IC_FN_ADDR: {
      /* The address of a function, pushed like an immediate. `lb->addr` is a BLOB OFFSET that
       * the two-pass convergence fills in, so this is RIP-relative for the same reason
       * IC_STR_CONST is: the blob must not care where it is loaded. RISC-V spells it
       * auipc+addi (EmitLabelAddr) and does not check for a null label; this does, because a
       * null here would silently take the address of the blob's own base. */
      CLabel *lb = (CLabel *)ic->ic_data;
      if (!lb) return X86Refuse(ic, "function address with no label");
      LeaRip(b, p, r, X_ACC, lb->addr);
      PushVal(b, p, r, psd, X_ACC);
      break;
    }

    case IC_PC:
      /* `$$` -- the address of THIS instruction. RISC-V's `auipc a0, 0` says it in one word;
       * x86 has no "current PC" register, so it is a RIP-relative lea whose target is the
       * instruction's own address: RIP is already past the 7 bytes, so the displacement is
       * -7 and the result is where the instruction began. Passing *r as the target is what
       * makes LeaRip compute that, in both passes. */
      LeaRip(b, p, r, X_ACC, *r);
      PushVal(b, p, r, psd, X_ACC);
      break;

    case IC_PUSH_ARG:
      /* Publish acc onto the eval stack. Not specific to calls despite the name: IC_LEA and
       * friends deliberately leave their result UNPUSHED and this is what pushes it. */
      PushVal(b, p, r, psd, X_ACC);
      break;

    case IC_POP_ARG:
      PopVal(b, p, r, psd, X_ACC);
      break;

    case IC_ADDR:
      /* The address is already in acc (the parser retracted the auto-deref after IC_LEA). */
      PushVal(b, p, r, psd, X_ACC);
      break;

    case IC_LEA:
      /* acc = FP + offset. Deliberately does NOT push -- IC_PUSH_ARG or IC_DEREF does. */
      LeaReg(b, p, r, X_ACC, X_BP, X86FpOff(ic->ic_data));
      break;

    case IC_MOV:
      if (ic->ic_flags & ICF_REG_LOCAL)
        return X86Refuse(ic, "promoted register local (an rv64 O1 optimisation) has no x86 map");
      LoadMem(b, p, r, X_ACC, X_BP, X86FpOff(ic->ic_data), pty);
      PushVal(b, p, r, psd, X_ACC);
      break;

    case IC_DEREF:
      LoadMem(b, p, r, X_ACC, X_ACC, 0, pty);     /* load through the address in acc       */
      PushVal(b, p, r, psd, X_ACC);
      break;

    case IC_ASSIGN:
      /* ICF_ASSIGN_ZERO is set by the RISC-V backend itself, inside its IC_IMM_I64 case --
       * it is not a frontend flag. This backend never sets it, so it cannot appear here;
       * the refusal is kept as a tripwire in case that stops being true. */
      if (ic->ic_flags & ICF_ASSIGN_ZERO)
        return X86Refuse(ic, "ICF_ASSIGN_ZERO reached x86, but only a backend sets it");
      if (ic->ic_flags & ICF_FRAME_SLOT) {
        /* Direct store to a local's frame slot: pop the value, store it at FP+off, and leave
         * it pushed -- assignment is an expression. Mirrors EmitIC_ASSIGN. */
        if (*psd) PopVal(b, p, r, psd, X_ACC);
        StoreMem(b, p, r, X_BP, X86FpOff(ic->ic_data), X_ACC, pty);
        PushVal(b, p, r, psd, X_ACC);
        break;
      }
      if (*psd >= 1) {
        if (*psd >= 2) PopVal(b, p, r, psd, X_ACC);         /* value                       */
        PopVal(b, p, r, psd, X_SCR0);                       /* address                     */
        StoreMem(b, p, r, X_SCR0, 0, X_ACC, pty);
      } else {
        MovRegReg(b, p, r, X_SCR0, X_ACC);
        StoreMem(b, p, r, X_SCR0, 0, X_ACC, pty);
      }
      /* assignment is an expression: its value stays live and pushed */
      PushVal(b, p, r, psd, X_ACC);
      break;

    /* ── arithmetic ─────────────────────────────────────────────────────────────────── */
    case IC_ADD: case IC_SUB: case IC_MUL: case IC_DIV: case IC_MOD:
    case IC_AND: case IC_OR:  case IC_XOR:
      /* The RISC-V bitwise/shift group promotes a lone acc onto the stack first (its `psd==1`
       * case); the arithmetic group does not, because IC_IMM_I64 has already pushed. Mirror
       * the promotion rather than refusing -- refusing here rejected valid programs. */
      if (*psd == 1) PushVal(b, p, r, psd, X_ACC);
      if (*psd < 2) return X86Refuse(ic, "binary op with fewer than 2 eval-stack operands");
      PopVal(b, p, r, psd, X_SCR1);                         /* right                       */
      PopVal(b, p, r, psd, X_ACC);                          /* left                        */
      switch (ic->ic_code) {
        case IC_ADD: AluRegReg(b, p, r, 0x01, X_ACC, X_SCR1); break;
        case IC_SUB: AluRegReg(b, p, r, 0x29, X_ACC, X_SCR1); break;
        case IC_AND: AluRegReg(b, p, r, 0x21, X_ACC, X_SCR1); break;
        case IC_OR:  AluRegReg(b, p, r, 0x09, X_ACC, X_SCR1); break;
        case IC_XOR: AluRegReg(b, p, r, 0x31, X_ACC, X_SCR1); break;
        case IC_DIV: DivideAcc(b, p, r, X_SCR1, TRUE, FALSE); break;
        case IC_MOD: DivideAcc(b, p, r, X_SCR1, TRUE, TRUE);  break;
        default:     ImulRegReg(b, p, r, X_ACC, X_SCR1);      break;   /* IC_MUL */
      }
      PushVal(b, p, r, psd, X_ACC);
      break;

    case IC_SHL: case IC_SHR: case IC_USHR:
      /* IC_SHR is ARITHMETIC (RISC-V emits sra, funct7=0x20), IC_USHR is logical. Picking
       * shr for IC_SHR would be right for every non-negative value and wrong only for
       * negative ones -- the kind of difference a test with small positive constants cannot
       * see, so it is taken from the RISC-V encoding rather than from the IC's name. */
      if (*psd == 1) PushVal(b, p, r, psd, X_ACC);
      if (*psd < 2) return X86Refuse(ic, "shift with fewer than 2 eval-stack operands");
      PopVal(b, p, r, psd, X_CX);                           /* count -- x86 wants it in CL */
      PopVal(b, p, r, psd, X_ACC);                          /* value                       */
      ShiftRegCl(b, p, r, ic->ic_code == IC_SHL ? X_SHL
                          : (ic->ic_code == IC_USHR ? X_SHR : X_SAR), X_ACC);
      PushVal(b, p, r, psd, X_ACC);
      break;

    /* ── unsigned integer ops ───────────────────────────────────────────────────────────
     * A SEPARATE IC GROUP because the signedness is in the OPERATION, not in the operands:
     * every eval-stack slot is a raw 64-bit word and nothing about it says how to read the
     * top bit. RISC-V routes these through EmitUnsignedOp, which promotes a lone acc first,
     * exactly like the signed binary ops above. IC_USHR is handled with the shift group
     * instead (x86's shr IS the logical shift), where RISC-V groups it here. */
    case IC_UDIV: case IC_UMOD:
    case IC_ULESS: case IC_ULESS_EQU: case IC_UGREATER: case IC_UGREATER_EQU: {
      if (*psd == 1) PushVal(b, p, r, psd, X_ACC);
      if (*psd < 2) return X86Refuse(ic, "unsigned op with fewer than 2 eval-stack operands");
      PopVal(b, p, r, psd, X_SCR1);                         /* right                       */
      PopVal(b, p, r, psd, X_ACC);                          /* left                        */
      if (ic->ic_code == IC_UDIV || ic->ic_code == IC_UMOD) {
        DivideAcc(b, p, r, X_SCR1, FALSE, ic->ic_code == IC_UMOD);
      } else {
        CmpRegReg(b, p, r, X_ACC, X_SCR1);
        U8 ucc;
        switch (ic->ic_code) {
          case IC_ULESS:     ucc = XCC_B;  break;
          case IC_UGREATER:  ucc = XCC_A;  break;
          case IC_ULESS_EQU: ucc = XCC_BE; break;
          default:           ucc = XCC_AE; break;           /* IC_UGREATER_EQU */
        }
        SetccAcc(b, p, r, ucc);
      }
      PushVal(b, p, r, psd, X_ACC);
      break;
    }

    /* ── compound assignment and ++/-- ─────────────────────────────────────────────────── */
    case IC_ADD_EQU: case IC_SUB_EQU: case IC_MUL_EQU: case IC_DIV_EQU: case IC_MOD_EQU:
    case IC_AND_EQU: case IC_OR_EQU:  case IC_XOR_EQU:
    case IC_SHL_EQU: case IC_SHR_EQU:
    case IC_FADD_EQU: case IC_FSUB_EQU: case IC_FMUL_EQU: case IC_FDIV_EQU:
      /* The lvalue's address is always pushed by the time this is reached, so depth 0 means
       * the IC stream is not the shape this lowering was written against -- refuse rather
       * than pop the slot below the eval stack, which is what RISC-V would do here. */
      if (*psd < 1) return X86Refuse(ic, "compound assignment with an empty eval stack");
      X86CompoundAssign(b, p, r, psd, ic->ic_code, ic->arg1_type_pointed_to);
      break;

    case IC_PP_:  X86IncDec(b, p, r, psd,  (ic->ic_data ? ic->ic_data : 1), FALSE, ic->arg1_type_pointed_to); break;
    case IC_MM_:  X86IncDec(b, p, r, psd, -(ic->ic_data ? ic->ic_data : 1), FALSE, ic->arg1_type_pointed_to); break;
    case IC__PP:  X86IncDec(b, p, r, psd,  (ic->ic_data ? ic->ic_data : 1), TRUE,  ic->arg1_type_pointed_to); break;
    case IC__MM:  X86IncDec(b, p, r, psd, -(ic->ic_data ? ic->ic_data : 1), TRUE,  ic->arg1_type_pointed_to); break;

    /* ── comparisons: leave 0/1 in acc, pushed ──────────────────────────────────────── */
    case IC_EQU_EQU: case IC_NOT_EQU:
    case IC_LESS: case IC_GREATER: case IC_LESS_EQU: case IC_GREATER_EQU: {
      if (*psd == 1) PushVal(b, p, r, psd, X_ACC);
      if (*psd < 2) return X86Refuse(ic, "comparison with fewer than 2 eval-stack operands");
      PopVal(b, p, r, psd, X_SCR1);                         /* right                       */
      PopVal(b, p, r, psd, X_ACC);                          /* left                        */
      CmpRegReg(b, p, r, X_ACC, X_SCR1);
      U8 cc_;
      switch (ic->ic_code) {
        case IC_EQU_EQU:    cc_ = XCC_E;  break;
        case IC_NOT_EQU:    cc_ = XCC_NE; break;
        case IC_LESS:       cc_ = XCC_L;  break;
        case IC_GREATER:    cc_ = XCC_G;  break;
        case IC_LESS_EQU:   cc_ = XCC_LE; break;
        default:            cc_ = XCC_GE; break;            /* IC_GREATER_EQU */
      }
      SetccAcc(b, p, r, cc_);
      PushVal(b, p, r, psd, X_ACC);
      break;
    }

    case IC_CHAIN_CMP:
      if (*psd == 1) PushVal(b, p, r, psd, X_ACC);
      if (*psd < 2)
        return X86Refuse(ic, "chained comparison with fewer than 2 eval-stack operands");
      X86ChainCmp(b, p, r, psd, (int)ic->ic_data);
      break;

    /* ── unary ──────────────────────────────────────────────────────────────────────── */
    case IC_UNARY_MINUS: case IC_NOT: case IC_COM:
      if (*psd > 0) PopVal(b, p, r, psd, X_ACC);
      if (ic->ic_code == IC_UNARY_MINUS)      Grp3Reg(b, p, r, X_F7_NEG, X_ACC);
      else if (ic->ic_code == IC_COM)         Grp3Reg(b, p, r, X_F7_NOT, X_ACC);
      else { CmpRegImm(b, p, r, X_ACC, 0); SetccAcc(b, p, r, XCC_E); }       /* !x  */
      PushVal(b, p, r, psd, X_ACC);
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
    case IC_FNEG:
      if (*psd > 0) PopVal(b, p, r, psd, X_ACC);
      MovRegImm(b, p, r, X_SCR0, (I64)0x8000000000000000LL);
      AluRegReg(b, p, r, 0x31, X_ACC, X_SCR0);          /* xor rax, r10 */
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
      PushVal(b, p, r, psd, X_ACC);
      break;

    /* The slot stride is 8 here, as on the reference; only arm64 differs. Converting a slot
     * that is not the top leaves ACC stale, so ACC is reloaded from slot 0. The stride is 8
     * by construction on this arm: PushVal/PopVal are `push`/`pop r64`. */
    case IC_TO_F64: case IC_TO_I64: {
      I64 off = ic->ic_data * 8;        /* push/pop r64 IS the slot op here, so the stride is 8 */
      LoadMem(b, p, r, X_ACC, X_SP, off, RT_I64);
      if (ic->ic_code == IC_TO_F64) {
        Cvtsi2sd(b, p, r, X_XMM0, X_ACC);
        MovqFromXmm(b, p, r, X_ACC, X_XMM0);
      } else {
        MovqToXmm(b, p, r, X_XMM0, X_ACC);
        Cvttsd2si(b, p, r, X_ACC, X_XMM0);
      }
      StoreMem(b, p, r, X_SP, off, X_ACC, RT_I64);
      if (ic->ic_data) LoadMem(b, p, r, X_ACC, X_SP, 0, RT_I64);
      break;
    }

    case IC_FADD: case IC_FSUB: case IC_FMUL: case IC_FDIV:
      /* XMM0 is LEFT and XMM1 is RIGHT, and subsd/divsd compute dst OP src -- so the pop order
       * here is what makes `a - b` rather than `b - a`. */
      if (*psd == 1) PushVal(b, p, r, psd, X_ACC);
      if (*psd < 2) return X86Refuse(ic, "F64 binary op with fewer than 2 eval-stack operands");
      PopVal(b, p, r, psd, X_SCR1);            /* right */
      PopVal(b, p, r, psd, X_ACC);             /* left  */
      MovqToXmm(b, p, r, X_XMM0, X_ACC);
      MovqToXmm(b, p, r, X_XMM1, X_SCR1);
      if      (ic->ic_code == IC_FADD) Addsd(b, p, r, X_XMM0, X_XMM1);
      else if (ic->ic_code == IC_FSUB) Subsd(b, p, r, X_XMM0, X_XMM1);
      else if (ic->ic_code == IC_FMUL) Mulsd(b, p, r, X_XMM0, X_XMM1);
      else                             Divsd(b, p, r, X_XMM0, X_XMM1);
      MovqFromXmm(b, p, r, X_ACC, X_XMM0);
      PushVal(b, p, r, psd, X_ACC);
      break;

    /* `a % b`, AND IT IS NOT AN INSTRUCTION ANYWHERE. The reference spells it
     * `a - trunc(a/b)*b` in five steps, THREE OF THEM ROUNDED, and every arm has to
     * replicate those exact five -- not reach for a remainder instruction.
     *
     * x86-64 HAS FPREM and m68k HAS an FMOD opmode. Both compute the EXACT remainder, which
     * is a DIFFERENT NUMBER: `1e17 % 3.0` is exactly 1.0, and three rounded steps give 0.0,
     * because a/b is far above 2^53 and the quotient it rounds to is not the true one. The
     * oracle compares bit for bit with rv64, so being more correct than the reference is a
     * failure. x_f64_mod.hc has that row.
     *
     * AND THE TRUNCATION GOES THROUGH A SIGNED 64-BIT INTEGER, not through an FP
     * round-toward-zero, which is a second thing that looks like a free choice and is not.
     * The integer round trip DESTROYS THE SIGN OF A ZERO and cvttsd2si does not keeps it:
     *   reference:  -0.0/3.0 = -0.0 -> integer 0 -> +0.0 -> +0.0*3.0 = +0.0 -> -0.0 - +0.0 = -0.0
     *   cvttsd2si: -0.0/3.0 = -0.0 -> -0.0        -> -0.0*3.0 = -0.0 -> -0.0 - -0.0 = +0.0
     * One row, `-0.0 % 3.0`, opposite patterns, and it is the only row that can tell them
     * apart: everywhere else the two agree, including above 2^53 where every double is
     * already an integer. */
    case IC_FMOD: {
      if (*psd == 1) PushVal(b, p, r, psd, X_ACC);
      if (*psd < 2) return X86Refuse(ic, "F64 modulo with fewer than 2 eval-stack operands");
      PopVal(b, p, r, psd, X_SCR1);                        /* right */
      PopVal(b, p, r, psd, X_ACC);                         /* left  */
      MovqToXmm(b, p, r, X_XMM0, X_ACC);
      MovqToXmm(b, p, r, X_XMM1, X_SCR1);
      /* xmm2 starts as a COPY OF THE LEFT OPERAND, taken from ACC rather than with a
       * register-to-register move: ACC still holds left's bits, so this needs no movapd and
       * therefore no new encoder row on the one arm that has no encoder catalog. */
      MovqToXmm(b, p, r, X_XMM2, X_ACC);
      Divsd(b, p, r, X_XMM2, X_XMM1);                      /* q = a/b                      */
      Cvttsd2si(b, p, r, X_ACC, X_XMM2);                   /* trunc, VIA a signed i64      */
      Cvtsi2sd(b, p, r, X_XMM2, X_ACC);                    /* ... and back                 */
      Mulsd(b, p, r, X_XMM2, X_XMM1);
      Subsd(b, p, r, X_XMM0, X_XMM2);
      MovqFromXmm(b, p, r, X_ACC, X_XMM0);
      PushVal(b, p, r, psd, X_ACC);
      break;
    }

    case IC_FLESS: case IC_FLESS_EQU: case IC_FGREATER: case IC_FGREATER_EQU:
    case IC_FEQU_EQU: case IC_FNOT_EQU: {
      /* `>` and `>=` have no cmpsd predicate of their own: they are `<` and `<=` with the
       * operands the other way round, which is why the destination register differs rather
       * than the immediate. The result is an INTEGER 0/1, not a double. */
      int swap = ic->ic_code == IC_FGREATER || ic->ic_code == IC_FGREATER_EQU;
      U8 pred = ic->ic_code == IC_FLESS    || ic->ic_code == IC_FGREATER     ? X_CMP_LT_OS
              : ic->ic_code == IC_FLESS_EQU || ic->ic_code == IC_FGREATER_EQU ? X_CMP_LE_OS
              : ic->ic_code == IC_FEQU_EQU  ? X_CMP_EQ_OQ : X_CMP_NEQ_UQ;
      if (*psd == 1) PushVal(b, p, r, psd, X_ACC);
      if (*psd < 2) return X86Refuse(ic, "F64 compare with fewer than 2 eval-stack operands");
      PopVal(b, p, r, psd, X_SCR1);            /* right */
      PopVal(b, p, r, psd, X_ACC);             /* left  */
      MovqToXmm(b, p, r, X_XMM0, X_ACC);
      MovqToXmm(b, p, r, X_XMM1, X_SCR1);
      if (swap) { Cmpsd(b, p, r, X_XMM1, X_XMM0, pred); MovqFromXmm(b, p, r, X_ACC, X_XMM1); }
      else      { Cmpsd(b, p, r, X_XMM0, X_XMM1, pred); MovqFromXmm(b, p, r, X_ACC, X_XMM0); }
      AndAccOne(b, p, r);
      PushVal(b, p, r, psd, X_ACC);
      break;
    }

    /* ── control flow ───────────────────────────────────────────────────────────────── */
    case IC_JMP: {
      CLabel *lb = (CLabel *)ic->ic_data;
      if (!lb) return X86Refuse(ic, "jump with no label");
      lb->sd = *psd; lb->sd_set = true;
      Jmp32(b, p, r, lb->addr);
      break;
    }

    /* Fused compare-and-branch. RISC-V needs an operand SWAP for `>` and `<=` because it has
     * only blt/bge; x86's cmp+jcc says both directly, so the swap disappears here -- the
     * conditions below are the same relation BrCmpF3 encodes, not a transliteration of it. */
    case IC_BR_EQU_EQU: case IC_BR_NOT_EQU:
    case IC_BR_LESS: case IC_BR_GREATER_EQU:
    case IC_BR_GREATER: case IC_BR_LESS_EQU: {
      CLabel *lb = (CLabel *)ic->ic_data;
      if (!lb) return X86Refuse(ic, "compare-and-branch with no label");
      if (ic->ic_flags & ICF_CMP_IMM) {
        if (*psd >= 1) PopVal(b, p, r, psd, X_ACC);        /* lhs; rhs is the immediate   */
        MovRegImm(b, p, r, X_SCR1, ic->arg2.disp);
      } else {
        if (*psd >= 2) {
          PopVal(b, p, r, psd, X_SCR1);                    /* rhs                         */
          PopVal(b, p, r, psd, X_ACC);                     /* lhs                         */
        } else if (*psd == 1) {
          /* rhs is still in acc, never pushed -- mirror the binary-op convention */
          MovRegReg(b, p, r, X_SCR1, X_ACC);
          PopVal(b, p, r, psd, X_ACC);
        } else {
          return X86Refuse(ic, "compare-and-branch with an empty eval stack");
        }
      }
      lb->sd = *psd; lb->sd_set = true;
      CmpRegReg(b, p, r, X_ACC, X_SCR1);
      U8 bcc;
      switch (ic->ic_code) {
        case IC_BR_EQU_EQU:    bcc = XCC_E;  break;
        case IC_BR_NOT_EQU:    bcc = XCC_NE; break;
        case IC_BR_LESS:       bcc = XCC_L;  break;
        case IC_BR_GREATER_EQU:bcc = XCC_GE; break;
        case IC_BR_GREATER:    bcc = XCC_G;  break;
        default:               bcc = XCC_LE; break;        /* IC_BR_LESS_EQU */
      }
      Jcc32(b, p, r, bcc, lb->addr);
      break;
    }

    case IC_BR_ZERO: case IC_BR_NOT_ZERO: {
      CLabel *lb = (CLabel *)ic->ic_data;
      if (!lb) return X86Refuse(ic, "branch with no label");
      if (*psd > 0) PopVal(b, p, r, psd, X_ACC);
      lb->sd = *psd; lb->sd_set = true;
      TestRegReg(b, p, r, X_ACC, X_ACC);
      Jcc32(b, p, r, ic->ic_code == IC_BR_ZERO ? XCC_E : XCC_NE, lb->addr);
      break;
    }

    /* ── calls and returns ──────────────────────────────────────────────────────────── */
    case IC_CALL: {
      CLabel *lb = (CLabel *)ic->ic_data;
      I64 argc = ic->ic_flags;
      if (!lb) return X86Refuse(ic, "call target is an import or indirect; not wired yet");
      if (0) {
        /* POP IT INTO THE ARGUMENT REGISTER. The RISC-V backend drops the slot and passes
         * nothing, and its comment ("arg is already in a0") is true THERE only because a0 is
         * simultaneously the accumulator, the first argument register and the return
         * register. On x86-64 those are three different registers: ACC is RAX and ARG0 is
         * RDI. Transliterating that line passed whatever RDI happened to hold, and the
         * callee's IC_ENTER then dutifully spilled the garbage into its parameter slot.
         * RISC-V's own comment names the fix: the duplicate is on the eval stack, so pop it
         * and depend on nothing. A register coincidence in the reference backend is not a
         * calling convention. */
        PopVal(b, p, r, psd, X_DI);
      }
      { I64 nstack = X86CallArgs(b, p, r, psd, argc);
        if (nstack < 0) return X86Refuse(ic, "call passes more than 64 arguments");
        Call32(b, p, r, lb->addr);
        if (nstack > 0) AddRegImm(b, p, r, X_SP, nstack * 8, 0); }
      /* PUBLISH THE RESULT ON THE EVAL STACK. RISC-V's EmitCallArgsAndInvoke ends with an
       * unconditional push of a0 and its comment says why: "match the virtual eval stack
       * (IC_RETURN_VAL / binary ops pop from sp)". A call is a VALUE-PRODUCING IC like
       * IC_IMM_I64, not a statement. Omitting this push did not show up in `return f(x)` --
       * there IC_RETURN_VAL sees depth 0, pops nothing, and RAX already holds the callee's
       * result, so the answer is right for the wrong reason, by the same ACC==RET0 register
       * coincidence that broke the one-argument case above. It showed up only where a second
       * operand had to survive a call: `f(a) + g(b)` arrived at IC_ADD with depth 0. */
      PushVal(b, p, r, psd, X_ACC);
      break;
    }

    case IC_CALL_INDIRECT: {
      /* Call through a POINTER that is on top of the eval stack, above the arguments.
       *
       * The pointer is popped FIRST, into SCR0 -- not into ACC. That is the a0 coincidence a
       * fifth time: RISC-V loads the pointer into t1 and then, for a one-argument call, pops
       * the argument into a0 and notes that "the pointer load above clobbered a0". On x86 the
       * pointer must land somewhere that is neither ACC nor an argument register, or setting
       * up the arguments destroys the target. SCR0 is R10: caller-saved, not an argument
       * register, and not RDX, so nothing below has to spill it. */
      I64 argc = ic->ic_flags;
      if (*psd < 1) return X86Refuse(ic, "indirect call with no target on the eval stack");
      PopVal(b, p, r, psd, X_SCR0);
      /* THE TARGET MOVES OUT OF SCR0 WHEN THERE ARE STACK ARGUMENTS, because X86CallArgs uses
       * SCR0 to carry each one. SCR1 is caller-saved and not an argument register either. */
      if (argc > X86_NARG) MovRegReg(b, p, r, X_SCR1, X_SCR0);
      { I64 nstack = X86CallArgs(b, p, r, psd, argc);
        if (nstack < 0) return X86Refuse(ic, "indirect call passes more than 64 arguments");
        CallReg(b, p, r, argc > X86_NARG ? X_SCR1 : X_SCR0);
        if (nstack > 0) AddRegImm(b, p, r, X_SP, nstack * 8, 0); }
      PushVal(b, p, r, psd, X_ACC);     /* same convention as IC_CALL -- a call is a value */
      break;
    }

    /* ── CALL THROUGH AN IMPORT SLOT ─────────────────────────────────────────────────────
     * IC_CALL_INDIRECT2 is a call to a NAMED function whose body this unit does not have.
     * host/parser.c's EmitCallDispatch emits it through `fn->import_var->data_addr`, and that
     * import slot is AN ORDINARY GLOBAL named __imp_<Fn>, created and hash-added beside the
     * function (host/parser.c:1092-1104). So this is IC_CALL_INDIRECT with exactly one step
     * changed: the target is LOADED FROM THAT GLOBAL instead of popped off the eval stack.
     * Nothing was pushed for it, so *psd is untouched here. THAT IS NOT A SILENT TRAP, which
     * is worth saying because the first draft of this comment claimed it was: the eval-stack
     * depth guards catch the off-by-one loudly and before a byte is emitted. The
     * a64-imp-depth-off-by-one control decrements *psd here and the compiler refuses with
     * "assignment without [address, value] on the eval stack -- IC_ASSIGN". Those guards are
     * load-bearing, not decoration, and that is measured rather than assumed.
     *
     * THE OTHER PRODUCER CANNOT BE SERVED AND IS REFUSED. EmitCallDispatch's last arm passes
     * `&fn->exe_addr` -- a HOST pointer into an earlier REPL unit's CHashFun, not a blob
     * global -- and `ic_class` is NULL there. An AOT cross compile has nothing to resolve it
     * against, so it refuses instead of emitting an address that means something only in this
     * process. Same direction as the GlblAddr helpers: refuse, never invent.
     *
     * THAT THIS IS TESTABLE AT ALL WAS THE PREVIOUS COMMIT'S MISTAKE. It recorded the IC as
     * untestable with this harness, reasoning that `objcopy -I binary` leaves no symbols to
     * fill a slot with. True, and irrelevant: the slot is a global the SOURCE can name, so a
     * kernel-free fixture plants it itself (`__imp_Target = &Real;`).
     * tests/x86/exec/x_import_call.hc.
     */
    case IC_CALL_INDIRECT2: {
      CHashGlblVar *g = (CHashGlblVar *)ic->ic_class;
      I64 argc = ic->ic_flags;
      if (!g) return X86Refuse(ic, "call through exe_addr, not an import slot");
      if (X86GlblAddr(b, p, r, cc, X_SCR0, g, data_base))
        return X86Refuse(ic, "import slot is not an addressable global");
      LoadMem(b, p, r, X_SCR0, X_SCR0, 0, RT_I64);       /* scr0 = *slot, the code address   */
      if (argc > X86_NARG) MovRegReg(b, p, r, X_SCR1, X_SCR0);
      { I64 nstack = X86CallArgs(b, p, r, psd, argc);
        if (nstack < 0) return X86Refuse(ic, "import call passes more than 64 arguments");
        /* Spelled out rather than copied from IC_CALL_INDIRECT above, and deliberately:
         * that line is the exact anchor text of the x86-indirect-tgt-clobber control, and
         * the control harness matches anchors as SUBSTRINGS. A verbatim copy here made that
         * control ambiguous and the preflight refused to run the whole suite -- which is the
         * preflight earning its keep, but the fix belongs on this side. */
        { int tgt = (argc > X86_NARG) ? X_SCR1 : X_SCR0;
          CallReg(b, p, r, tgt); }
        if (nstack > 0) AddRegImm(b, p, r, X_SP, nstack * 8, 0); }
      PushVal(b, p, r, psd, X_ACC);
      break;
    }

    /* ── THE SYSTEM-OP GROUP ─────────────────────────────────────────────────────────────
     * See Pushfq above for why these are the least-checked bytes in the tree.
     *
     * `pushfq` MOVES rsp BY 8 ITSELF, which is this arm's g_slot, so the park needs no
     * separate sp adjustment -- the other three arms spell it out as a sub/store pair. *psd
     * is not touched on any of them: the parked word is not an eval-stack value, and a
     * function that parks flags has IC_END_EXP's frame-pointer unwind disabled by
     * FnParksFlags in the neutral walk, or `rsp = rbp - frame` would discard the park at the
     * next statement boundary and `popfq` would then load a FRAME SLOT into RFLAGS. That is
     * not a quiet wrong answer on this arm: a frame slot with bit 8 set turns on TF and the
     * next instruction single-steps into the harness's trap handler. */
    /* IC_GET_FLAGS / IC_SET_FLAGS: the word PUSHFD/POPFD park, moved through the machine stack
     * because pushfq/popfq are the only way to it. Balanced, so the eval stack never sees it. */
    case IC_GET_FLAGS:
      Pushfq(b, p, r);
      PopReg(b, p, r, X_ACC);
      PushVal(b, p, r, psd, X_ACC);
      break;
    case IC_SET_FLAGS:
      if (*psd < 1) return X86Refuse(ic, "flag write with an empty eval stack");
      PopVal(b, p, r, psd, X_ACC);
      PushReg(b, p, r, X_ACC);
      Popfq(b, p, r);
      MovRegImm(b, p, r, X_ACC, 0);
      PushVal(b, p, r, psd, X_ACC);
      break;
    /* IC_GET_TSC: GetTSC's body. A read of eax alone would pass every value row a fixture can
     * write until the low half wraps, so xchg-atomic-check's tsc suite counts the join too. */
    case IC_GET_TSC:
      Rdtsc(b, p, r);
      ShiftRegImm(b, p, r, 4, X_DX, 32);
      AluRegReg(b, p, r, 0x09, X_ACC, X_DX);
      PushVal(b, p, r, psd, X_ACC);
      break;
    /* IC_INVLPG: InvlPg's body. The address is popped into rax, the one register InvlpgRax names. */
    case IC_INVLPG:
      if (*psd < 1) return X86Refuse(ic, "TLB flush with an empty eval stack");
      PopVal(b, p, r, psd, X_ACC);
      InvlpgRax(b, p, r);
      MovRegImm(b, p, r, X_ACC, 0);
      PushVal(b, p, r, psd, X_ACC);
      break;
    case IC_PUSHFD: Pushfq(b, p, r); break;
    case IC_POPFD:  Popfq(b, p, r);  break;
    case IC_CLI:    Cli(b, p, r);    break;
    case IC_STI:    Sti(b, p, r);    break;
    case IC_PAUSE:  Pause(b, p, r);  break;
    case IC_HLT:    Hlt(b, p, r);    break;
    /* `INT n` is debugger entry, and int3 is exactly that on this arm -- the one case in the
     * group where the HolyC spelling, the reference's intent (`ebreak`) and the native
     * instruction all agree. n is ignored because the reference ignores it. Ud2 above argues
     * for an invalid opcode INSTEAD of int3 for the NO-HANDLER trap, which is a different
     * question: there the point is to fault unconditionally, here it is to enter a debugger.
     * Unreachable from the oracle either way. */
    case IC_INT:    Int3(b, p, r);   break;
    case IC_LOCK_ENTER:
      X86LockEnter(b, p, r, (I64)cc->tgt->stmt_lock_addr);
      break;
    case IC_LOCK_LEAVE:
      X86LockLeave(b, p, r, (I64)cc->tgt->stmt_lock_addr);
      break;

    /* ── PORT I/O: THE ONE ARM WITH A PORT SPACE ──────────────────────────────────────
     * `PortInU8`..`PortOutU32` are `_intern IC_PORT_*` names called only BELOW `1 << 16` by
     * the HolyC accessors (docs/MULTIARCH.md 3ay); here they become a real `in`/`out`. The
     * other four arms lower the same six ICs to "no port space": a read of 0, a write dropped.
     *
     * THE CONTRACT IS IC_CALL'S, because the frontend emitted these in a call's place: the
     * arguments are already on the eval stack, arg0 DEEPEST (X86CallArgs reads arg j at
     * sp + (argc-1-j)*8), and the IC must leave its result in ACC and PUSH it -- a call is a
     * value-producing IC even when the callee returns U0. `SetCallArgCnt` stamps only
     * IC_CALL*, so the arity is not in ic_flags: it is the IC code itself, 1 in and 2 out.
     *
     * Only DX can hold the port number in the register form -- the immediate form reaches
     * ports 0..0xFF only, and these are called with a computed argument. */
    case IC_PORT_IN_U8: case IC_PORT_IN_U16: case IC_PORT_IN_U32: {
      if (*psd < 1) return X86Refuse(ic, "port read with no port on the eval stack");
      PopVal(b, p, r, psd, X_DX);                       /* port -> dx                      */
      PortInDx(b, p, r, ic->ic_code == IC_PORT_IN_U8 ? 8 : ic->ic_code == IC_PORT_IN_U16 ? 16 : 32);
      PushVal(b, p, r, psd, X_ACC);                     /* the value read                  */
      break;
    }
    case IC_PORT_OUT_U8: case IC_PORT_OUT_U16: case IC_PORT_OUT_U32: {
      if (*psd < 2) return X86Refuse(ic, "port write with fewer than 2 eval-stack operands");
      PopVal(b, p, r, psd, X_ACC);                      /* val is on TOP: arg1             */
      PopVal(b, p, r, psd, X_DX);                       /* port is under it: arg0          */
      PortOutDx(b, p, r, ic->ic_code == IC_PORT_OUT_U8 ? 8 : ic->ic_code == IC_PORT_OUT_U16 ? 16 : 32);
      /* A U0 CALL STILL PUSHES, and the value it pushes is ZERO on every arm. IC_CALL pushes
       * unconditionally whatever the callee left in ACC, so omitting the push here would make
       * the depth differ from a call's in any expression context; pushing `al` instead would
       * make the pushed value differ BETWEEN ARMS, where the other four have nothing to push.
       * Zeroing lets a fixture row assert the same answer on all five arms. */
      MovRegImm(b, p, r, X_ACC, 0);
      PushVal(b, p, r, psd, X_ACC);                     /* zero, as all five arms push     */
      break;
    }

    /* ── ATOMIC EXCHANGE (IC_XCHG_I64, LXchgI64's body) ──────────────────────────────
     * `xchg [rdx], rax`: an xchg with a memory operand is LOCKED by the processor whether or
     * not it carries a lock prefix, so this one instruction is the whole primitive. d is on
     * top (arg1) and dst under it (arg0); the old value comes back in rax and is pushed, as
     * the call it replaces would. Bytes from x86_64-elf-as: 48 87 02. */
    case IC_XCHG_I64: {
      if (*psd < 2) return X86Refuse(ic, "exchange with fewer than 2 eval-stack operands");
      PopVal(b, p, r, psd, X_ACC);                      /* d                               */
      PopVal(b, p, r, psd, X_DX);                       /* dst                             */
      XchgMemRdxRax(b, p, r);                           /* xchg [rdx], rax                 */
      PushVal(b, p, r, psd, X_ACC);                     /* the old value                   */
      break;
    }
    /* IC_LOCK_BTS/BTR/BTC: LBts/LBtr/LBtc's bodies. `lock bts/btr/btc` on the ALIGNED DWORD that
     * holds byte field+(bit>>3), at bit ((addr&3)*8 + (bit&7)) -- the same four bytes the rv64
     * lr.w/sc.w touches, and the dword is naturally aligned, so the locked access can never
     * split a cache line. The 64-bit bit-string form (`lock bts [field], bit`) would give the
     * same answer but touch an 8-byte unit up to 7 bytes past the target, which no other arm
     * does. CF is the old bit: setc + movzx makes it exactly 0 or 1. rdx is scratch as in IC_XCHG_I64,
     * and rcx as in the shift and frame lowerings above (an argument only inside a call). */
    case IC_LOCK_BTS: case IC_LOCK_BTR: case IC_LOCK_BTC: {
      if (*psd < 2) return X86Refuse(ic, "locked bit op with fewer than 2 eval-stack operands");
      PopVal(b, p, r, psd, X_ACC);                      /* bit                             */
      PopVal(b, p, r, psd, X_DX);                       /* field                           */
      LockBitOpDword(b, p, r, ic->ic_code == IC_LOCK_BTS ? 0xAB : ic->ic_code == IC_LOCK_BTR ? 0xB3 : 0xBB);
      PushVal(b, p, r, psd, X_ACC);                     /* the old bit                     */
      break;
    }

    /* ── UNWINDING ──────────────────────────────────────────────────────────────────
     * A four-field record {prev, sp, fp, catch_pc} in a frame local, whose address IC_LEA has
     * left in ACC without pushing.
     *
     * THIS ARM HAS TWO SCRATCH REGISTERS, not three (SCR0 = R10, SCR1 = R11), so the record's
     * address STAYS IN ACC through TRY_ENTER instead of being moved out of the way as it is on
     * arm64. Nothing else wants ACC here. In THROW the code must survive two stores, after
     * which ACC is free and carries prev and then the catch address.
     *
     * SP and BP are ordinary registers in every x86 form, so unlike arm64 nothing has to route
     * sp through a scratch -- which is exactly why running only this arm would have hidden
     * that trap. */
    case IC_TRY_ENTER: {
      CLabel *lb = (CLabel *)ic->ic_data;
      if (!lb) return X86Refuse(ic, "try with no catch label");
      if (X86GlblAddr(b, p, r, cc, X_SCR0, cc->try_top_var, data_base))
        return X86Refuse(ic, "try with no addressable __try_top global");
      LoadMem(b, p, r, X_SCR1, X_SCR0, 0, RT_I64);             /* scr1 = __try_top (prev)   */
      StoreMem(b, p, r, X_ACC, 0, X_SCR1, RT_I64);             /* ctx->prev                 */
      StoreMem(b, p, r, X_ACC, 8, X_SP, RT_I64);               /* ctx->sp                   */
      StoreMem(b, p, r, X_ACC, 16, X_BP, RT_I64);              /* ctx->fp                   */
      LeaRip(b, p, r, X_SCR1, lb->addr);                       /* scr1 = catch pc           */
      StoreMem(b, p, r, X_ACC, 24, X_SCR1, RT_I64);            /* ctx->pc                   */
      StoreMem(b, p, r, X_SCR0, 0, X_ACC, RT_I64);             /* __try_top = ctx           */
      break;
    }

    case IC_TRY_LEAVE: {
      if (X86GlblAddr(b, p, r, cc, X_SCR0, cc->try_top_var, data_base))
        return X86Refuse(ic, "try-leave with no addressable __try_top global");
      LoadMem(b, p, r, X_SCR1, X_SCR0, 0, RT_I64);             /* scr1 = ctx                */
      LoadMem(b, p, r, X_SCR1, X_SCR1, 0, RT_I64);             /* scr1 = ctx->prev          */
      StoreMem(b, p, r, X_SCR0, 0, X_SCR1, RT_I64);            /* __try_top = prev          */
      break;
    }

    case IC_THROW: {
      if (*psd > 0) PopVal(b, p, r, psd, X_ACC);               /* the code, if pushed       */
      if (X86GlblAddr(b, p, r, cc, X_SCR0, cc->except_ch_var, data_base))
        return X86Refuse(ic, "throw with no addressable __task global");
      StoreMem(b, p, r, X_SCR0, 0, X_ACC, RT_I64);             /* except_ch = code          */
      /* And Fs->except_ch, the cell HolyC catchers read. Kernel-free it is the SAME cell as
       * above (except_ch is __task's first field and the entry chunk sets Fs = &__task), so
       * only x_try.hc's repointed-Fs row can tell the two stores apart. The offset is looked
       * up because kernel sources define a CTask over a kilobyte long. */
      {
        CHashClass *tcls = (CHashClass *)HashFind("CTask", cc->hash_table, HTT_CLASS);
        CMemberLst *m = NULL;
        for (CHashClass *c = tcls; c && !m; c = c->base_class)
          for (CMemberLst *mm = c->member_lst; mm; mm = mm->next)
            if (mm->str && strcmp(mm->str, "except_ch") == 0) { m = mm; break; }
        if (m && cc->fs_var && m->offset >= 0 && m->offset < 2048 &&
            !X86GlblAddr(b, p, r, cc, X_SCR0, cc->fs_var, data_base)) {
          LoadMem(b, p, r, X_SCR0, X_SCR0, 0, RT_I64);         /* scr0 = Fs                 */
          TestRegReg(b, p, r, X_SCR0, X_SCR0);
          /* Jump over exactly the store that follows. Its length depends on the register
           * numbers and the displacement, so it is MEASURED by emitting it with a null buffer
           * (emit_bytes only advances rip then) rather than assumed. */
          { I64 sz = 0; StoreMem(NULL, NULL, &sz, X_SCR0, m->offset, X_ACC, RT_I64);
            Jcc32(b, p, r, XCC_E, *r + 6 + sz); }
          StoreMem(b, p, r, X_SCR0, m->offset, X_ACC, RT_I64); /* Fs->except_ch = code      */
        }
      }
      if (X86GlblAddr(b, p, r, cc, X_SCR0, cc->try_top_var, data_base))
        return X86Refuse(ic, "throw with no addressable __try_top global");
      LoadMem(b, p, r, X_SCR1, X_SCR0, 0, RT_I64);             /* scr1 = ctx                */
      TestRegReg(b, p, r, X_SCR1, X_SCR1);
      Jcc32(b, p, r, XCC_NE, *r + 6 + 2);                      /* over the 2-byte ud2       */
      Ud2(b, p, r);                                            /* no handler: stop          */
      LoadMem(b, p, r, X_ACC, X_SCR1, 0, RT_I64);              /* acc = ctx->prev (code dead) */
      StoreMem(b, p, r, X_SCR0, 0, X_ACC, RT_I64);             /* __try_top = prev          */
      /* sp LAST: the two loads below still read the record, which lives in the frame sp is
       * about to be re-aimed at. */
      LoadMem(b, p, r, X_ACC, X_SCR1, 24, RT_I64);             /* acc = catch pc            */
      LoadMem(b, p, r, X_BP,  X_SCR1, 16, RT_I64);             /* fp                        */
      LoadMem(b, p, r, X_SP,  X_SCR1, 8,  RT_I64);             /* sp                        */
      JmpReg(b, p, r, X_ACC);
      break;
    }

    case IC_RETURN_VAL: case IC_RETURN_VAL2:
      if (*psd > 0) PopVal(b, p, r, psd, X_ACC);            /* return value in acc = RAX   */
      /* CONVERT TO THE DECLARED RETURN TYPE, after the pop. Mirrors the RISC-V case, whose
       * comment records the bug that put it there: HolyC gets its narrowing from typed stores
       * and the sign-extending loads that follow, so a value that never visits memory is
       * never converted -- an I32 status came back zero-extended and `f() < 0` was false for
       * a negative code. Omitting this on x86 reproduced that bug on a second ISA, and no
       * oracle case could see it because every function in the suite returned I64. */
      if (ic->ic_data) {
        U8 rsh = 0; Bool rsgn = TRUE;
        switch (ic->ic_data) {
        case RT_I8:  rsh = 56; rsgn = TRUE;  break;
        case RT_U8:  rsh = 56; rsgn = FALSE; break;
        case RT_I16: rsh = 48; rsgn = TRUE;  break;
        case RT_U16: rsh = 48; rsgn = FALSE; break;
        case RT_I32: rsh = 32; rsgn = TRUE;  break;
        case RT_U32: rsh = 32; rsgn = FALSE; break;
        default:     rsh = 0;  break;
        }
        if (rsh) {
          ShiftRegImm(b, p, r, X_SHL, X_ACC, rsh);
          ShiftRegImm(b, p, r, rsgn ? X_SAR : X_SHR, X_ACC, rsh);
        }
      }
      /* RV resets the depth here and deliberately does NOT move sp: the epilogue restores it
       * from the frame pointer. Without this, a mid-function `return` left the depth nonzero
       * and later slot offsets were wrong -- Fib only survived it because the following
       * IC_LABEL happened to carry a recorded depth to restore from. */
      *psd = 0;
      break;

    case IC_RET:
      /* Only a frameless expression ends here: a function's epilogue is IC_LEAVE, and RISC-V
       * emits nothing for IC_RET when is_function, so this must not either -- a stray `ret`
       * after IC_LEAVE would be unreachable bytes at best. The epilogue mirrors IC_LEAVE with
       * f=16, matching the prologue above; `has_call` is what decided whether that prologue
       * ran, so it decides whether this unwinds. UNEXERCISED for the same reason as the
       * prologue: no host entry point produces a frameless stream. */
      if (!is_function) {
        if (has_call) {
          LeaReg(b, p, r, X_SP, X_BP, -16);                 /* rsp = frame base            */
          LoadMem(b, p, r, X_BP, X_SP, 8, RT_I64);          /* restore caller rbp          */
          AddRegImm(b, p, r, X_SP, 16, 0);                  /* rsp = entry rsp             */
        }
        Ret(b, p, r);
      }
      break;

    /* ── statement boundaries ───────────────────────────────────────────────────────── */
    case IC_END_EXP:
      /* Restore the stack from the FRAME POINTER, not by popping psd*8. psd is a static
       * counter and diverges from the real depth whenever a branch skips pushes the
       * fall-through path makes; popping the counter then runs past the frame base. The
       * RISC-V backend carries the same note, having been burned by exactly that. */
      if (*psd > 0) {
        LoadMem(b, p, r, X_ACC, X_SP, 0, RT_I64);           /* keep the value in acc       */
        if (*pcf >= 0) LeaReg(b, p, r, X_SP, X_BP, -(*pcf));
        else           AddRegImm(b, p, r, X_SP, *psd * 8, 0);
      }
      *psd = 0;
      break;

    case IC_EVAL_DROP: {
      I64 adj = ic->ic_data;
      if (adj != 0) {
        if (adj > 0) { AddRegImm(b, p, r, X_SP, adj, 0);  *psd -= adj / 8; }
        else         { AddRegImm(b, p, r, X_SP, -adj, 1); *psd += (-adj) / 8; }
      }
      break;
    }

    default:
      return X86Refuse(ic, "no lowering yet for");
  }
  return 0;
}

/* ── THE ENCODER CATALOG (X1) ───────────────────────────────────────────────────────────────
 *
 * One row per byte-writing helper and per boundary, printed as `<hex>\t<GNU as source>` in
 * Intel syntax (check_encoder_catalog.sh prefixes `.intel_syntax noprefix`). Until this
 * existed every byte below was "compared against nothing" (the system-op note above), while
 * arm64/arm32/m68k had ~110 rows each against their assemblers.
 *
 * Where GNU `as` would pick a SHORTER encoding than the backend emits, the row uses an operand
 * that forces the long form, and the long form is what is checked:
 *   * AddRegImm/CmpRegImm always emit the 81 /x imm32 form; `as` uses 83 /x imm8 when the
 *     value fits, so their rows use immediates outside -128..127. The imm32 field is the same
 *     bytes for every value, so a small value adds nothing a large one does not check.
 *   * Jmp32/Jcc32 are always rel32; `as` relaxes a near target to rel8, so their rows branch
 *     4 KiB away, in both directions.
 *   * ShiftRegImm with an immediate of 1 emits C1 /x 01 where `as` uses D1 /x, so rows shift by 3.
 * A row emits at offset 0 (CatBegin resets the running rip), so a PC-relative row's text names
 * the displacement its target produces from there. */
static U8  g_cat[64];
static U8 *g_cat_p;
static I64 g_cat_r;
#define CB g_cat, &g_cat_p, &g_cat_r
static void CatBegin(void) { g_cat_p = g_cat; g_cat_r = 0; }
static int CatEnd(const char *text) {
  int n = (int)(g_cat_p - g_cat);
  if (!n) { fprintf(stderr, "catalog: row emitted no bytes: %s\n", text); return 1; }
  for (int i = 0; i < n; i++) printf("%02x", g_cat[i]);
  printf("\t%s\n", text);
  return 0;
}

static int X86Catalog(void) {
  int rc = 0;
  /* moves, push/pop: low and REX-extended registers */
  CatBegin(); MovRegImm(CB, X_SCR0, (I64)0x1122334455667788LL); rc |= CatEnd("movabs r10, 0x1122334455667788");
  CatBegin(); MovRegImm(CB, X_ACC, 0);                rc |= CatEnd("movabs rax, 0");
  CatBegin(); MovRegImm(CB, X_ACC, -1);               rc |= CatEnd("movabs rax, -1");
  CatBegin(); PushReg(CB, X_ACC);                     rc |= CatEnd("push rax");
  CatBegin(); PushReg(CB, X_SCR0);                    rc |= CatEnd("push r10");
  CatBegin(); PopReg(CB, X_DX);                       rc |= CatEnd("pop rdx");
  CatBegin(); PopReg(CB, X_SCR1);                     rc |= CatEnd("pop r11");
  CatBegin(); MovRegReg(CB, X_SCR0, X_ACC);           rc |= CatEnd("mov r10, rax");
  CatBegin(); MovRegReg(CB, X_ACC, X_DX);             rc |= CatEnd("mov rax, rdx");
  /* addressing: disp8, disp32, rsp/r12 need a SIB byte, rbp/r13 cannot have mod=00 */
  CatBegin(); LeaReg(CB, X_BP, X_SP, 16);             rc |= CatEnd("lea rbp, [rsp+16]");
  CatBegin(); LeaReg(CB, X_ACC, X_BP, -8);            rc |= CatEnd("lea rax, [rbp-8]");
  CatBegin(); LeaReg(CB, X_ACC, X_SCR0, 0x1000);      rc |= CatEnd("lea rax, [r10+0x1000]");
  CatBegin(); LeaReg(CB, X_ACC, 13, 0);               rc |= CatEnd("lea rax, [r13+0]");
  CatBegin(); LeaReg(CB, X_ACC, 12, 8);               rc |= CatEnd("lea rax, [r12+8]");
  CatBegin(); LeaReg(CB, X_ACC, X_SCR0, 0);           rc |= CatEnd("lea rax, [r10]");
  CatBegin(); LeaRip(CB, X_ACC, 0x107);               rc |= CatEnd("lea rax, [rip+0x100]");
  CatBegin(); LeaRip(CB, X_SCR0, -0x100);             rc |= CatEnd("lea r10, [rip-0x107]");
  /* typed stores and loads, every width */
  CatBegin(); StoreMem(CB, X_SP, 8, X_BP, RT_I64);    rc |= CatEnd("mov [rsp+8], rbp");
  CatBegin(); StoreMem(CB, X_SCR0, 0, X_SCR1, RT_I64); rc |= CatEnd("mov [r10], r11");
  CatBegin(); StoreMem(CB, X_SCR0, 0, X_ACC, RT_U8);  rc |= CatEnd("mov byte ptr [r10], al");
  CatBegin(); StoreMem(CB, X_BP, -8, X_ACC, RT_I8);   rc |= CatEnd("mov byte ptr [rbp-8], al");
  CatBegin(); StoreMem(CB, X_BP, -8, X_ACC, RT_U16);  rc |= CatEnd("mov word ptr [rbp-8], ax");
  CatBegin(); StoreMem(CB, X_SCR0, 4, X_ACC, RT_U32); rc |= CatEnd("mov dword ptr [r10+4], eax");
  CatBegin(); LoadMem(CB, X_ACC, X_BP, -8, RT_I8);    rc |= CatEnd("movsx rax, byte ptr [rbp-8]");
  CatBegin(); LoadMem(CB, X_ACC, X_SCR0, 0, RT_U8);   rc |= CatEnd("movzx rax, byte ptr [r10]");
  CatBegin(); LoadMem(CB, X_ACC, X_BP, -8, RT_I16);   rc |= CatEnd("movsx rax, word ptr [rbp-8]");
  CatBegin(); LoadMem(CB, X_ACC, X_SCR0, 2, RT_U16);  rc |= CatEnd("movzx rax, word ptr [r10+2]");
  CatBegin(); LoadMem(CB, X_ACC, X_BP, -8, RT_I32);   rc |= CatEnd("movsxd rax, dword ptr [rbp-8]");
  CatBegin(); LoadMem(CB, X_ACC, X_SCR0, 4, RT_U32);  rc |= CatEnd("mov eax, dword ptr [r10+4]");
  CatBegin(); LoadMem(CB, X_ACC, X_BP, -0x100, RT_I64); rc |= CatEnd("mov rax, [rbp-0x100]");
  CatBegin(); LoadMem(CB, X_SCR1, X_SP, 0, RT_I64);   rc |= CatEnd("mov r11, [rsp]");
  /* the reg/reg ALU group, by the opcodes the lowering passes */
  CatBegin(); AluRegReg(CB, 0x01, X_ACC, X_SCR0);     rc |= CatEnd("add rax, r10");
  CatBegin(); AluRegReg(CB, 0x29, X_ACC, X_SCR0);     rc |= CatEnd("sub rax, r10");
  CatBegin(); AluRegReg(CB, 0x21, X_ACC, X_SCR0);     rc |= CatEnd("and rax, r10");
  CatBegin(); AluRegReg(CB, 0x09, X_ACC, X_DX);       rc |= CatEnd("or rax, rdx");
  CatBegin(); AluRegReg(CB, 0x31, X_ACC, X_SCR0);     rc |= CatEnd("xor rax, r10");
  CatBegin(); CmpRegReg(CB, X_ACC, X_SCR0);           rc |= CatEnd("cmp rax, r10");
  CatBegin(); TestRegReg(CB, X_SCR1, X_SCR1);         rc |= CatEnd("test r11, r11");
  CatBegin(); ImulRegReg(CB, X_ACC, X_SCR0);          rc |= CatEnd("imul rax, r10");
  CatBegin(); AndAccOne(CB);                          rc |= CatEnd("and rax, 1");
  /* group 3, divide, sign extension */
  CatBegin(); Grp3Reg(CB, X_F7_NOT, X_ACC);           rc |= CatEnd("not rax");
  CatBegin(); Grp3Reg(CB, X_F7_NEG, X_ACC);           rc |= CatEnd("neg rax");
  CatBegin(); Grp3Reg(CB, X_F7_DIV, X_SCR0);          rc |= CatEnd("div r10");
  CatBegin(); Grp3Reg(CB, X_F7_IDIV, X_SCR1);         rc |= CatEnd("idiv r11");
  CatBegin(); Cqo(CB);                                rc |= CatEnd("cqo");
  CatBegin(); DivideAcc(CB, X_SCR0, 1, 0);            rc |= CatEnd("cqo; idiv r10");
  CatBegin(); DivideAcc(CB, X_SCR0, 1, 1);            rc |= CatEnd("cqo; idiv r10; mov rax, rdx");
  CatBegin(); DivideAcc(CB, X_SCR0, 0, 0);            rc |= CatEnd("xor rdx, rdx; div r10");
  /* shifts, immediate and by cl */
  CatBegin(); ShiftRegImm(CB, X_SHL, X_ACC, 3);       rc |= CatEnd("shl rax, 3");
  CatBegin(); ShiftRegImm(CB, X_SHR, X_SCR0, 12);     rc |= CatEnd("shr r10, 12");
  CatBegin(); ShiftRegImm(CB, X_SAR, X_ACC, 63);      rc |= CatEnd("sar rax, 63");
  CatBegin(); ShiftRegCl(CB, X_SHL, X_ACC);           rc |= CatEnd("shl rax, cl");
  CatBegin(); ShiftRegCl(CB, X_SHR, X_ACC);           rc |= CatEnd("shr rax, cl");
  CatBegin(); ShiftRegCl(CB, X_SAR, X_SCR0);          rc |= CatEnd("sar r10, cl");
  /* imm32 arithmetic (always the 81 form: see above) */
  /* Not on rax: for rax `as` picks the accumulator short forms (3D id / 05 id), which the
   * backend never emits; its 81 /x id is equally valid, and r10 checks the same ModRM path. */
  CatBegin(); CmpRegImm(CB, X_SCR0, 0x12345);         rc |= CatEnd("cmp r10, 0x12345");
  CatBegin(); CmpRegImm(CB, X_DX, -0x12345);          rc |= CatEnd("cmp rdx, -0x12345");
  CatBegin(); AddRegImm(CB, X_SP, 0x1000, 1);         rc |= CatEnd("sub rsp, 0x1000");
  CatBegin(); AddRegImm(CB, X_SP, 0x1000, 0);         rc |= CatEnd("add rsp, 0x1000");
  CatBegin(); AddRegImm(CB, X_SCR1, 0x7fffffff, 0);   rc |= CatEnd("add r11, 0x7fffffff");
  /* set on condition: every condition the lowering uses, signed and unsigned */
  CatBegin(); SetccAcc(CB, XCC_E);  rc |= CatEnd("sete al; movzx rax, al");
  CatBegin(); SetccAcc(CB, XCC_NE); rc |= CatEnd("setne al; movzx rax, al");
  CatBegin(); SetccAcc(CB, XCC_L);  rc |= CatEnd("setl al; movzx rax, al");
  CatBegin(); SetccAcc(CB, XCC_GE); rc |= CatEnd("setge al; movzx rax, al");
  CatBegin(); SetccAcc(CB, XCC_LE); rc |= CatEnd("setle al; movzx rax, al");
  CatBegin(); SetccAcc(CB, XCC_G);  rc |= CatEnd("setg al; movzx rax, al");
  CatBegin(); SetccAcc(CB, XCC_B);  rc |= CatEnd("setb al; movzx rax, al");
  CatBegin(); SetccAcc(CB, XCC_AE); rc |= CatEnd("setae al; movzx rax, al");
  CatBegin(); SetccAcc(CB, XCC_BE); rc |= CatEnd("setbe al; movzx rax, al");
  CatBegin(); SetccAcc(CB, XCC_A);  rc |= CatEnd("seta al; movzx rax, al");
  /* control flow: rel32 both directions, the PC bias of each length, indirect forms */
  CatBegin(); Jmp32(CB, 0x1000);                      rc |= CatEnd("jmp . + 0x1000");
  CatBegin(); Jmp32(CB, -0x1000);                     rc |= CatEnd("jmp . - 0x1000");
  CatBegin(); Jcc32(CB, XCC_NE, 0x1000);              rc |= CatEnd("jne . + 0x1000");
  CatBegin(); Jcc32(CB, XCC_E, -0x1000);              rc |= CatEnd("je . - 0x1000");
  CatBegin(); Jcc32(CB, XCC_L, 0x1000);               rc |= CatEnd("jl . + 0x1000");
  CatBegin(); Jcc32(CB, XCC_B, -0x1000);              rc |= CatEnd("jb . - 0x1000");
  CatBegin(); Call32(CB, 0x1000);                     rc |= CatEnd("call . + 0x1000");
  CatBegin(); Call32(CB, -0x1000);                    rc |= CatEnd("call . - 0x1000");
  CatBegin(); Ret(CB);                                rc |= CatEnd("ret");
  CatBegin(); CallReg(CB, X_ACC);                     rc |= CatEnd("call rax");
  CatBegin(); CallReg(CB, X_SCR0);                    rc |= CatEnd("call r10");
  CatBegin(); JmpReg(CB, X_SCR1);                     rc |= CatEnd("jmp r11");
  CatBegin(); JmpReg(CB, X_DX);                       rc |= CatEnd("jmp rdx");
  CatBegin(); Ud2(CB);                                rc |= CatEnd("ud2");
  /* SSE2 scalar double */
  CatBegin(); MovqToXmm(CB, X_XMM0, X_ACC);           rc |= CatEnd("movq xmm0, rax");
  CatBegin(); MovqToXmm(CB, X_XMM1, X_SCR0);          rc |= CatEnd("movq xmm1, r10");
  CatBegin(); MovqFromXmm(CB, X_ACC, X_XMM0);         rc |= CatEnd("movq rax, xmm0");
  CatBegin(); Cvtsi2sd(CB, X_XMM0, X_ACC);            rc |= CatEnd("cvtsi2sd xmm0, rax");
  CatBegin(); Cvttsd2si(CB, X_ACC, X_XMM2);           rc |= CatEnd("cvttsd2si rax, xmm2");
  CatBegin(); Addsd(CB, X_XMM0, X_XMM1);              rc |= CatEnd("addsd xmm0, xmm1");
  CatBegin(); Subsd(CB, X_XMM0, X_XMM1);              rc |= CatEnd("subsd xmm0, xmm1");
  CatBegin(); Mulsd(CB, X_XMM0, X_XMM1);              rc |= CatEnd("mulsd xmm0, xmm1");
  CatBegin(); Divsd(CB, X_XMM2, X_XMM1);              rc |= CatEnd("divsd xmm2, xmm1");
  /* the shared form directly, with both registers REX-extended */
  CatBegin(); SseRegReg(CB, 0xF2, 0x58, 0, 8, 9);     rc |= CatEnd("addsd xmm8, xmm9");
  /* The asm{} assembler's encoders (T2). Where as CHOOSES an encoding these must choose the
   * same, so the rows cover each choice: imm8, the rax short form, imm32; rel8 both ways. */
  CatBegin(); AluRR(CB, 0, 0x89, X_CX, X_DX);           rc |= CatEnd("mov ecx, edx");
  CatBegin(); AluRR(CB, 0, 0x31, X_AX, X_AX);           rc |= CatEnd("xor eax, eax");
  CatBegin(); AluRR(CB, 0, 0x01, X_R8, X_R9);           rc |= CatEnd("add r8d, r9d");
  CatBegin(); rc |= AluImm(CB, 1, 5, X_SP, 8);          rc |= CatEnd("sub rsp, 8");
  CatBegin(); rc |= AluImm(CB, 0, 4, X_AX, 7);          rc |= CatEnd("and eax, 7");
  CatBegin(); rc |= AluImm(CB, 1, 4, X_DX, -4);         rc |= CatEnd("and rdx, -4");
  CatBegin(); rc |= AluImm(CB, 1, 0, X_AX, 0x1000);     rc |= CatEnd("add rax, 0x1000");
  CatBegin(); rc |= AluImm(CB, 0, 7, X_AX, 0x12345);    rc |= CatEnd("cmp eax, 0x12345");
  CatBegin(); rc |= AluImm(CB, 1, 7, X_R10, -0x12345);  rc |= CatEnd("cmp r10, -0x12345");
  CatBegin(); rc |= AluImm(CB, 0, 6, X_R11, 0x7fffffff); rc |= CatEnd("xor r11d, 0x7fffffff");
  CatBegin(); ShiftImmW(CB, 0, X_SHL, X_CX, 3);         rc |= CatEnd("shl ecx, 3");
  CatBegin(); ShiftImmW(CB, 0, 7, X_R9, 5);             rc |= CatEnd("sar r9d, 5");
  CatBegin(); Setcc8(CB, XCC_B, X_AX);                  rc |= CatEnd("setb al");
  CatBegin(); Setcc8(CB, XCC_E, X_DX);                  rc |= CatEnd("sete dl");
  CatBegin(); MovzxRR(CB, 0, X_AX, X_AX, 8);            rc |= CatEnd("movzx eax, al");
  CatBegin(); MovzxRR(CB, 0, X_AX, X_AX, 16);           rc |= CatEnd("movzx eax, ax");
  CatBegin(); MovzxRR(CB, 1, X_R10, X_CX, 8);           rc |= CatEnd("movzx r10, cl");
  CatBegin(); rc |= Jmp8(CB, 16);                       rc |= CatEnd("jmp . + 16");
  CatBegin(); rc |= Jcc8(CB, XCC_NE, -8);               rc |= CatEnd("jne . - 8");
  CatBegin(); rc |= Jcc8(CB, XCC_E, 129);               rc |= CatEnd("je . + 129");
  CatBegin(); PortIn(CB, 8);                            rc |= CatEnd("in al, dx");
  CatBegin(); PortIn(CB, 16);                           rc |= CatEnd("in ax, dx");
  CatBegin(); PortIn(CB, 32);                           rc |= CatEnd("in eax, dx");
  CatBegin(); LockBt(CB, 0xAB, X_DX, X_AX);             rc |= CatEnd("lock bts dword ptr [rdx], eax");
  CatBegin(); LockBt(CB, 0xBB, X_R10, X_R9);            rc |= CatEnd("lock btc dword ptr [r10], r9d");
  CatBegin(); BtImm(CB, 1, 6, X_AX, 63);                rc |= CatEnd("btr rax, 63");
  CatBegin(); BtImm(CB, 0, 5, X_R11, 3);                rc |= CatEnd("bts r11d, 3");
  CatBegin(); SseRegReg(CB, 0xF2, 0x51, 0, 0, 0);       rc |= CatEnd("sqrtsd xmm0, xmm0");
  CatBegin(); Cmpsd(CB, X_XMM0, X_XMM1, X_CMP_EQ_OQ); rc |= CatEnd("cmpsd xmm0, xmm1, 0");
  CatBegin(); Cmpsd(CB, X_XMM0, X_XMM1, X_CMP_LT_OS); rc |= CatEnd("cmpsd xmm0, xmm1, 1");
  CatBegin(); Cmpsd(CB, X_XMM0, X_XMM1, X_CMP_LE_OS); rc |= CatEnd("cmpsd xmm0, xmm1, 2");
  CatBegin(); Cmpsd(CB, X_XMM0, X_XMM1, X_CMP_NEQ_UQ); rc |= CatEnd("cmpsd xmm0, xmm1, 4");
  /* the system-op group: the bytes that were "compared against nothing" */
  CatBegin(); Pushfq(CB);                             rc |= CatEnd("pushfq");
  CatBegin(); Popfq(CB);                              rc |= CatEnd("popfq");
  CatBegin(); Cli(CB);                                rc |= CatEnd("cli");
  CatBegin(); Sti(CB);                                rc |= CatEnd("sti");
  CatBegin(); Pause(CB);                              rc |= CatEnd("pause");
  CatBegin(); Hlt(CB);                                rc |= CatEnd("hlt");
  CatBegin(); Iretq(CB);                              rc |= CatEnd("iretq");
  CatBegin(); Int3(CB);                               rc |= CatEnd("int3");
  CatBegin(); Rdtsc(CB);                              rc |= CatEnd("rdtsc");
  CatBegin(); Cpuid(CB);                              rc |= CatEnd("cpuid");
  CatBegin(); InvlpgRax(CB);                          rc |= CatEnd("invlpg [rax]");
  CatBegin(); PushImm8(CB, 0);                        rc |= CatEnd("push 0");
  CatBegin(); PushImm8(CB, -1);                       rc |= CatEnd("push -1");
  CatBegin(); PushImm8(CB, 127);                      rc |= CatEnd("push 127");
  CatBegin(); DescTab(CB, 3, X_DI, 0);                rc |= CatEnd("lidt [rdi]");
  CatBegin(); DescTab(CB, 1, X_DI, 0);                rc |= CatEnd("sidt [rdi]");
  CatBegin(); DescTab(CB, 3, X_SP, 8);                rc |= CatEnd("lidt [rsp+8]");
  CatBegin(); DescTab(CB, 1, X_R10, 0);               rc |= CatEnd("sidt [r10]");
  CatBegin(); MovCr(CB, 0, 2, X_AX);                  rc |= CatEnd("mov rax, cr2");
  CatBegin(); MovCr(CB, 0, 3, X_R10);                 rc |= CatEnd("mov r10, cr3");
  CatBegin(); MovCr(CB, 1, 3, X_AX);                  rc |= CatEnd("mov cr3, rax");
  CatBegin(); MovCr(CB, 0, 0, X_CX);                  rc |= CatEnd("mov rcx, cr0");
  CatBegin(); MovR32Sreg(CB, X_AX, 1);                rc |= CatEnd("mov eax, cs");
  CatBegin(); MovR32Sreg(CB, X_R11, 2);               rc |= CatEnd("mov r11d, ss");
  /* port I/O, every width, with the zero-extension that is part of the read */
  CatBegin(); PortInDx(CB, 8);                        rc |= CatEnd("in al, dx; movzx eax, al");
  CatBegin(); PortInDx(CB, 16);                       rc |= CatEnd("in ax, dx; movzx eax, ax");
  CatBegin(); PortInDx(CB, 32);                       rc |= CatEnd("in eax, dx");
  CatBegin(); PortOutDx(CB, 8);                       rc |= CatEnd("out dx, al");
  CatBegin(); PortOutDx(CB, 16);                      rc |= CatEnd("out dx, ax");
  CatBegin(); PortOutDx(CB, 32);                      rc |= CatEnd("out dx, eax");
  /* atomics: xchg, the `lock` statement's spin and release, the locked bit ops */
  CatBegin(); XchgMemRdxRax(CB);                      rc |= CatEnd("xchg [rdx], rax");
  CatBegin(); LockXchgMem(CB, X_SCR1, X_SCR0);        rc |= CatEnd("lock xchg [r10], r11");
  CatBegin(); X86LockEnter(CB, 0x1000);
  rc |= CatEnd("movabs r10, 0x1000; movabs r11, 1; lock xchg [r10], r11; test r11, r11; {disp32} jne . - 17");
  CatBegin(); X86LockLeave(CB, 0x1000);
  rc |= CatEnd("movabs r10, 0x1000; movabs r11, 0; mov [r10], r11");
  CatBegin(); LockBitOpDword(CB, 0xAB);
  rc |= CatEnd("mov rcx, rax; sar rcx, 3; add rdx, rcx; and eax, 7; mov ecx, edx; and ecx, 3; "
               "shl ecx, 3; add eax, ecx; and rdx, -4; lock bts dword ptr [rdx], eax; setc al; movzx eax, al");
  CatBegin(); LockBitOpDword(CB, 0xB3);
  rc |= CatEnd("mov rcx, rax; sar rcx, 3; add rdx, rcx; and eax, 7; mov ecx, edx; and ecx, 3; "
               "shl ecx, 3; add eax, ecx; and rdx, -4; lock btr dword ptr [rdx], eax; setc al; movzx eax, al");
  CatBegin(); LockBitOpDword(CB, 0xBB);
  rc |= CatEnd("mov rcx, rax; sar rcx, 3; add rdx, rcx; and eax, 7; mov ecx, edx; and ecx, 3; "
               "shl ecx, 3; add eax, ecx; and rdx, -4; lock btc dword ptr [rdx], eax; setc al; movzx eax, al");
  return rc;
}
#undef CB

/* ── THE asm{} TEXT ASSEMBLER (docs/SELF_HOST_PER_ISA.md section 9, T2) ─────────────────────
 *
 * One Intel-syntax (`.intel_syntax noprefix`) x86-64 statement in, its bytes out, ONLY through
 * the encoders above, each with catalog rows `make encoder-check` holds against x86_64-elf-as.
 * Where `as` chooses an encoding (imm8/imm32/accumulator, rel8/rel32) this chooses the same;
 * `{disp32}` forces a branch long, as it does for `as`. A form with no encoder is refused by
 * name. `make isa-table-check` runs every row of tests/isa/x86-64.tsv through this.
 *
 * Not tests/x86's generated TempleOS-table encoder (host/backend/x86/x86_enc.c): that one
 * picks DIFFERENT valid bytes than GNU as for 45 of the table's 99 single rows (89 vs 8B for
 * mov, a redundant REX.W on push r10, no SSE at all), and an asm{} body here is held to `as`. */
typedef struct { int kind, reg, bits; I64 v; int base, has_mem; } X86AsmOp;   /* kind: 0 reg 1 xmm 2 mem 3 imm 4 other */
static int X86AsmReg(const char *s, int *reg, int *bits) {
  static const char *const r64[] = { "rax", "rcx", "rdx", "rbx", "rsp", "rbp", "rsi", "rdi" };
  static const char *const r32[] = { "eax", "ecx", "edx", "ebx", "esp", "ebp", "esi", "edi" };
  static const char *const r16[] = { "ax", "cx", "dx", "bx", "sp", "bp", "si", "di" };
  static const char *const r8[]  = { "al", "cl", "dl", "bl", "spl", "bpl", "sil", "dil" };
  for (int i = 0; i < 8; i++) {
    if (AsmTextEq(s, r64[i])) { *reg = i; *bits = 64; return 1; }
    if (AsmTextEq(s, r32[i])) { *reg = i; *bits = 32; return 1; }
    if (AsmTextEq(s, r16[i])) { *reg = i; *bits = 16; return 1; }
    if (AsmTextEq(s, r8[i]))  { *reg = i; *bits = 8;  return 1; }
  }
  if ((s[0] == 'r' || s[0] == 'R') && isdigit((unsigned char)s[1])) {
    char *e; long n = strtol(s + 1, &e, 10);
    if (n < 8 || n > 15) return 0;
    *reg = (int)n;
    if (!*e) { *bits = 64; return 1; }
    if ((*e == 'd' || *e == 'D') && !e[1]) { *bits = 32; return 1; }
    if ((*e == 'w' || *e == 'W') && !e[1]) { *bits = 16; return 1; }
    if ((*e == 'b' || *e == 'B') && !e[1]) { *bits = 8; return 1; }
  }
  return 0;
}
static int X86AsmParseOp(const char *s0, X86AsmOp *o) {
  char s[96];
  snprintf(s, sizeof s, "%s", s0);
  memset(o, 0, sizeof *o);
  char *q = s;
  int width = 0;
  static const struct { const char *w; int bits; } ptr[] = {
    { "byte ptr", 8 }, { "word ptr", 16 }, { "dword ptr", 32 }, { "qword ptr", 64 } };
  for (int i = 0; i < 4; i++) {
    size_t L = strlen(ptr[i].w);
    if (!strncasecmp(q, ptr[i].w, L)) { width = ptr[i].bits; q += L; while (*q == ' ') q++; break; }
  }
  if (*q == '[') {
    size_t L = strlen(q);
    if (q[L - 1] != ']') return 0;
    q[L - 1] = 0; q++;
    char *op = NULL;
    for (char *t = q; *t; t++) if (*t == '+' || *t == '-') { op = t; break; }
    I64 disp = 0;
    if (op) {
      if (!AsmTextNum(op + 1, &disp)) return 0;
      if (*op == '-') disp = -disp;
      *op = 0;
    }
    char *e = q + strlen(q);
    while (e > q && e[-1] == ' ') *--e = 0;
    while (*q == ' ') q++;
    o->kind = 2; o->bits = width; o->v = disp; o->has_mem = 1;
    if (AsmTextEq(q, "rip")) { o->base = -1; return 1; }
    int bb;
    return X86AsmReg(q, &o->base, &bb) && bb == 64;
  }
  if (width) return 0;
  if (X86AsmReg(q, &o->reg, &o->bits)) { o->kind = 0; return 1; }
  if ((q[0] == 'x' || q[0] == 'X') && !strncasecmp(q, "xmm", 3) && isdigit((unsigned char)q[3])) {
    char *e; long n = strtol(q + 3, &e, 10);
    if (*e || n > 15) return 0;
    o->kind = 1; o->reg = (int)n; return 1;
  }
  if (AsmTextNum(q, &o->v)) { o->kind = 3; return 1; }
  o->kind = 4;
  return 1;
}
static int X86AsmCc(const char *s, U8 *cc) {
  static const struct { const char *n; U8 cc; } t[] = {
    { "o", 0 }, { "no", 1 }, { "b", 2 }, { "c", 2 }, { "nae", 2 }, { "ae", 3 }, { "nb", 3 }, { "nc", 3 },
    { "e", 4 }, { "z", 4 }, { "ne", 5 }, { "nz", 5 }, { "be", 6 }, { "na", 6 }, { "a", 7 }, { "nbe", 7 },
    { "s", 8 }, { "ns", 9 }, { "p", 10 }, { "np", 11 }, { "l", 12 }, { "nge", 12 }, { "ge", 13 },
    { "nl", 13 }, { "le", 14 }, { "ng", 14 }, { "g", 15 }, { "nle", 15 } };
  for (unsigned i = 0; i < sizeof t / sizeof t[0]; i++) if (AsmTextEq(s, t[i].n)) { *cc = t[i].cc; return 1; }
  return 0;
}
/* cr0/cr2/cr3/cr4 and the six segment registers, for MovCr / MovR32Sreg. */
static int X86AsmCr(const char *s, int *n) {
  static const char *const t[] = { "cr0", "", "cr2", "cr3", "cr4" };
  for (int i = 0; i < 5; i++) if (t[i][0] && AsmTextEq(s, t[i])) { *n = i; return 1; }
  return 0;
}
static int X86AsmSreg(const char *s, int *n) {
  static const char *const t[] = { "es", "cs", "ss", "ds", "fs", "gs" };
  for (int i = 0; i < 6; i++) if (AsmTextEq(s, t[i])) { *n = i; return 1; }
  return 0;
}
#define X86_ASM_FAIL(...) do { snprintf(err, errcap, __VA_ARGS__); return -1; } while (0)
static int X86AsmStmt(AsmText *a, char *stmt, U8 *out, char *err, int errcap) {
  int force32 = 0, lock = 0;
  for (;;) {   /* prefixes: {disp32} (as's pseudo-prefix) and lock */
    while (*stmt == ' ' || *stmt == '\t') stmt++;
    if (!strncasecmp(stmt, "{disp32}", 8)) { force32 = 1; stmt += 8; continue; }
    if (!strncasecmp(stmt, "lock ", 5)) { lock = 1; stmt += 5; continue; }
    break;
  }
  char *mn, *op[4];
  int n = AsmTextSplit(stmt, &mn, op, 4);
  if (n < 0) X86_ASM_FAIL("too many operands");
  X86AsmOp o0 = { 0 }, o1 = { 0 }, o2 = { 0 };
  if (n >= 1 && !X86AsmParseOp(op[0], &o0)) X86_ASM_FAIL("bad operand '%s'", op[0]);
  if (n >= 2 && !X86AsmParseOp(op[1], &o1)) X86_ASM_FAIL("bad operand '%s'", op[1]);
  if (n >= 3 && !X86AsmParseOp(op[2], &o2)) X86_ASM_FAIL("bad operand '%s'", op[2]);
  U8 *p = out;
  I64 r = AsmTextPc(a), t = 0;
  int rc = 0;
  U8 cc;
  int cr;
#define B out, &p, &r
#define IS(m, k) (AsmTextEq(mn, m) && n == (k))
#define R64(o) ((o).kind == 0 && (o).bits == 64)
#define R32(o) ((o).kind == 0 && (o).bits == 32)
#define XMM(o) ((o).kind == 1)
#define MEM(o) ((o).kind == 2 && (o).base >= 0)
  if (lock) {
    if (IS("xchg", 2) && MEM(o0) && !o0.v && (o0.bits == 0 || o0.bits == 64) && R64(o1)) LockXchgMem(B, o1.reg, o0.base);
    else if ((IS("bts", 2) || IS("btr", 2) || IS("btc", 2)) && MEM(o0) && !o0.v && o0.bits == 32 && R32(o1))
      LockBt(B, AsmTextEq(mn, "bts") ? 0xAB : AsmTextEq(mn, "btr") ? 0xB3 : 0xBB, o0.base, o1.reg);
    else X86_ASM_FAIL("no encoder for lock %s with these operands", mn);
  }
  else if (IS("ret", 0)) Ret(B);
  else if (IS("ud2", 0)) Ud2(B);
  else if (IS("cqo", 0)) Cqo(B);
  else if (IS("pushfq", 0)) Pushfq(B);
  else if (IS("popfq", 0)) Popfq(B);
  else if (IS("cli", 0)) Cli(B);
  else if (IS("sti", 0)) Sti(B);
  else if (IS("pause", 0)) Pause(B);
  else if (IS("hlt", 0)) Hlt(B);
  else if (IS("iretq", 0)) Iretq(B);
  else if (IS("int3", 0)) Int3(B);
  else if (IS("rdtsc", 0)) Rdtsc(B);
  else if (IS("cpuid", 0)) Cpuid(B);
  else if (IS("invlpg", 1) && MEM(o0) && o0.base == X_AX && !o0.v) InvlpgRax(B);
  else if (IS("movabs", 2) && R64(o0) && o1.kind == 3) MovRegImm(B, o0.reg, o1.v);
  else if (IS("push", 1) && R64(o0)) PushReg(B, o0.reg);
  else if (IS("push", 1) && o0.kind == 3) {
    if (o0.v < -128 || o0.v > 127) X86_ASM_FAIL("push imm: -128..127 only (6A ib)");
    PushImm8(B, o0.v);
  }
  else if ((IS("lidt", 1) || IS("sidt", 1)) && MEM(o0) && !o0.bits)
    DescTab(B, (mn[0] == 'l' || mn[0] == 'L') ? 3 : 1, o0.base, o0.v);
  else if (IS("mov", 2) && R64(o0) && X86AsmCr(op[1], &cr)) MovCr(B, 0, cr, o0.reg);
  else if (IS("mov", 2) && X86AsmCr(op[0], &cr) && R64(o1)) MovCr(B, 1, cr, o1.reg);
  else if (IS("mov", 2) && R32(o0) && X86AsmSreg(op[1], &cr)) MovR32Sreg(B, o0.reg, cr);
  else if (IS("pop", 1) && R64(o0)) PopReg(B, o0.reg);
  else if ((IS("call", 1) || IS("jmp", 1)) && R64(o0)) { if (mn[0] == 'c' || mn[0] == 'C') CallReg(B, o0.reg); else JmpReg(B, o0.reg); }
  else if (IS("call", 1) && o0.kind == 4) {
    if (AsmTextTarget(a, op[0], &t, err, errcap)) return -1;
    Call32(B, t);
  } else if (n == 1 && o0.kind == 4 && (AsmTextEq(mn, "jmp") || ((mn[0] == 'j' || mn[0] == 'J') && X86AsmCc(mn + 1, &cc)))) {
    int is_jmp = AsmTextEq(mn, "jmp");
    if (AsmTextTarget(a, op[0], &t, err, errcap)) return -1;
    I64 d8 = t - (r + 2);
    if (!force32 && d8 >= -128 && d8 <= 127) rc = is_jmp ? Jmp8(B, t) : Jcc8(B, cc, t);
    else if (is_jmp) Jmp32(B, t); else Jcc32(B, cc, t);
  } else if (n == 1 && R32(o0) == 0 && o0.kind == 0 && o0.bits == 8 && (mn[0] == 's' || mn[0] == 'S') &&
             !strncasecmp(mn, "set", 3) && X86AsmCc(mn + 3, &cc)) {
    if (o0.reg > 3) X86_ASM_FAIL("setcc on al/cl/dl/bl only");
    Setcc8(B, cc, o0.reg);
  }
  else if (IS("mov", 2) && R64(o0) && R64(o1)) MovRegReg(B, o0.reg, o1.reg);
  else if (IS("mov", 2) && R32(o0) && R32(o1)) AluRR(B, 0, 0x89, o0.reg, o1.reg);
  else if (IS("lea", 2) && R64(o0) && o1.kind == 2 && !o1.bits) {
    if (o1.base < 0) LeaRip(B, o0.reg, r + 7 + o1.v); else LeaReg(B, o0.reg, o1.base, o1.v);
  }
  else if (IS("mov", 2) && MEM(o0) && o1.kind == 0) {
    int want = o0.bits ? o0.bits : 64;
    if (want != o1.bits) X86_ASM_FAIL("operand sizes differ");
    if (want == 8 && o1.reg >= 4 && o1.reg < 8) X86_ASM_FAIL("byte store from al/cl/dl/bl or r8b..r15b only");
    StoreMem(B, o0.base, o0.v, o1.reg, want == 8 ? RT_U8 : want == 16 ? RT_U16 : want == 32 ? RT_U32 : RT_I64);
  }
  else if (IS("mov", 2) && R64(o0) && MEM(o1) && (o1.bits == 0 || o1.bits == 64)) LoadMem(B, o0.reg, o1.base, o1.v, RT_I64);
  else if (IS("mov", 2) && R32(o0) && MEM(o1) && (o1.bits == 0 || o1.bits == 32)) LoadMem(B, o0.reg, o1.base, o1.v, RT_U32);
  else if ((IS("movzx", 2) || IS("movsx", 2)) && R64(o0) && MEM(o1) && (o1.bits == 8 || o1.bits == 16)) {
    int sx = mn[3] == 's' || mn[3] == 'S';
    LoadMem(B, o0.reg, o1.base, o1.v, o1.bits == 8 ? (sx ? RT_I8 : RT_U8) : (sx ? RT_I16 : RT_U16));
  }
  else if (IS("movsxd", 2) && R64(o0) && MEM(o1) && o1.bits == 32) LoadMem(B, o0.reg, o1.base, o1.v, RT_I32);
  else if (IS("movzx", 2) && o0.kind == 0 && (o0.bits == 64 || o0.bits == 32) && o1.kind == 0 &&
           (o1.bits == 8 || o1.bits == 16)) {
    if (o1.bits == 8 && o1.reg >= 4 && o1.reg < 8) X86_ASM_FAIL("movzx from al/cl/dl/bl only");
    MovzxRR(B, o0.bits == 64, o0.reg, o1.reg, o1.bits);
  }
  else if ((IS("add", 2) || IS("sub", 2) || IS("and", 2) || IS("or", 2) || IS("xor", 2) || IS("cmp", 2) ||
            IS("test", 2)) && o0.kind == 0 && o1.kind == 0 && o0.bits == o1.bits && (o0.bits == 64 || o0.bits == 32)) {
    U8 opc = AsmTextEq(mn, "add") ? 0x01 : AsmTextEq(mn, "sub") ? 0x29 : AsmTextEq(mn, "and") ? 0x21 :
             AsmTextEq(mn, "or") ? 0x09 : AsmTextEq(mn, "xor") ? 0x31 : AsmTextEq(mn, "cmp") ? 0x39 : 0x85;
    AluRR(B, o0.bits == 64, opc, o0.reg, o1.reg);
  }
  else if ((IS("add", 2) || IS("sub", 2) || IS("and", 2) || IS("or", 2) || IS("xor", 2) || IS("cmp", 2)) &&
           o0.kind == 0 && (o0.bits == 64 || o0.bits == 32) && o1.kind == 3) {
    int ext = AsmTextEq(mn, "add") ? 0 : AsmTextEq(mn, "or") ? 1 : AsmTextEq(mn, "and") ? 4 :
              AsmTextEq(mn, "sub") ? 5 : AsmTextEq(mn, "xor") ? 6 : 7;
    rc = AluImm(B, o0.bits == 64, ext, o0.reg, o1.v);
  }
  else if (IS("imul", 2) && R64(o0) && R64(o1)) ImulRegReg(B, o0.reg, o1.reg);
  else if ((IS("not", 1) || IS("neg", 1) || IS("div", 1) || IS("idiv", 1)) && R64(o0))
    Grp3Reg(B, AsmTextEq(mn, "not") ? X_F7_NOT : AsmTextEq(mn, "neg") ? X_F7_NEG : AsmTextEq(mn, "div") ? X_F7_DIV : X_F7_IDIV, o0.reg);
  else if ((IS("shl", 2) || IS("shr", 2) || IS("sar", 2)) && o0.kind == 0 && (o0.bits == 64 || o0.bits == 32)) {
    int which = AsmTextEq(mn, "shl") ? X_SHL : AsmTextEq(mn, "shr") ? X_SHR : 7;
    if (o1.kind == 3) {
      if (o1.v == 1) X86_ASM_FAIL("a shift by 1 is the D1 form, which has no encoder here");
      if (o1.v < 0 || o1.v > 63) X86_ASM_FAIL("shift count out of range");
      ShiftImmW(B, o0.bits == 64, which, o0.reg, (U8)o1.v);
    } else if (o1.kind == 0 && o1.bits == 8 && o1.reg == X_CX && o0.bits == 64) ShiftRegCl(B, which, o0.reg);
    else X86_ASM_FAIL("shift by an immediate or cl");
  }
  else if ((IS("bt", 2) || IS("bts", 2) || IS("btr", 2) || IS("btc", 2)) && o0.kind == 0 &&
           (o0.bits == 64 || o0.bits == 32) && o1.kind == 3 && o1.v >= 0 && o1.v < o0.bits) {
    int ext = AsmTextEq(mn, "bt") ? 4 : AsmTextEq(mn, "bts") ? 5 : AsmTextEq(mn, "btr") ? 6 : 7;
    BtImm(B, o0.bits == 64, ext, o0.reg, (U8)o1.v);
  }
  else if (IS("in", 2) && o0.kind == 0 && o0.reg == X_AX && o0.bits <= 32 && o1.kind == 0 && o1.reg == X_DX && o1.bits == 16)
    PortIn(B, o0.bits);
  else if (IS("out", 2) && o0.kind == 0 && o0.reg == X_DX && o0.bits == 16 && o1.kind == 0 && o1.reg == X_AX && o1.bits <= 32)
    PortOutDx(B, o1.bits);
  else if (IS("xchg", 2) && MEM(o0) && o0.base == X_DX && !o0.v && R64(o1) && o1.reg == X_AX) XchgMemRdxRax(B);
  else if (IS("movq", 2) && XMM(o0) && R64(o1)) MovqToXmm(B, o0.reg, o1.reg);
  else if (IS("movq", 2) && R64(o0) && XMM(o1)) MovqFromXmm(B, o0.reg, o1.reg);
  else if (IS("cvtsi2sd", 2) && XMM(o0) && R64(o1)) Cvtsi2sd(B, o0.reg, o1.reg);
  else if (IS("cvttsd2si", 2) && R64(o0) && XMM(o1)) Cvttsd2si(B, o0.reg, o1.reg);
  else if ((IS("addsd", 2) || IS("subsd", 2) || IS("mulsd", 2) || IS("divsd", 2) || IS("sqrtsd", 2)) && XMM(o0) && XMM(o1)) {
    U8 opc = AsmTextEq(mn, "addsd") ? 0x58 : AsmTextEq(mn, "subsd") ? 0x5C : AsmTextEq(mn, "mulsd") ? 0x59 :
             AsmTextEq(mn, "divsd") ? 0x5E : 0x51;
    SseRegReg(B, 0xF2, opc, 0, o0.reg, o1.reg);
  }
  else if (IS("cmpsd", 3) && XMM(o0) && XMM(o1) && o2.kind == 3 && o2.v >= 0 && o2.v <= 7) Cmpsd(B, o0.reg, o1.reg, (U8)o2.v);
  else X86_ASM_FAIL("no x86-64 encoder for this form (%s with %d operand(s))", mn, n);
#undef MEM
#undef XMM
#undef R32
#undef R64
#undef IS
#undef B
  if (rc) X86_ASM_FAIL("the operand is out of range for %s", mn);
  return (int)(p - out);
}

const TargetBackend x86_64_backend = {
  /*name*/              "x86-64",
  /*begin_compile*/     X86BeginCompile,
  /*begin_pass*/        X86BeginPass,
  /*emit_expr_prologue*/X86EmitExprPrologue,
  /*emit_helpers*/      X86EmitHelpers,
  /*emit_one_ic*/       X86EmitOneIC,
  /* No catalog: these bytes are pinned by EXECUTION under the exec oracle and by nothing
   * else -- as this file's header says, the generated table encoder is a separate encoder
   * that is not compared against these emitters. A catalog here would be worth having. */
  /*emit_catalog*/      X86Catalog,
  /*asm_stmt*/          X86AsmStmt,
};
