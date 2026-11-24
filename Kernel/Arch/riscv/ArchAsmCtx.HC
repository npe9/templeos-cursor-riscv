// ArchAsmCtx.HC (RISC-V, rv64) -- this ISA's half of the asm stepper: which registers the context
// carries, their names, and the ld/sd wrapper text AsmStep puts around a stepped line. The
// contract and the neutral half: Kernel/RVAsmCtx.HH. Moved verbatim from Compiler/RVAsmRepl.HC
// (T0, docs/SELF_HOST_PER_ISA.md section 9); AsmCtxFReg/AsmCtxSpReg/AsmRegWords are new, so the
// neutral loops stop assuming "32 FP registers" and "sp is x2".
//
// Context: t0-t5, a0-a7, s1-s11 (21 registers). Excluded and why:
//   x0            hardwired
//   sp gp tp s0   the running REPL stands on them
//   ra            return address of the JIT'd fragment itself
//   t6            the prologue/epilogue's own base-address scratch (same exclusion
//                 host/rv32_lift.c makes, for the same reason)
#define ASM_FCTX_OFF 0x400
// ASM_FCTX - ASM_CTX: 1024, which fits a 12-bit offset, so the float block is reached from the
// same base register as the integer one and costs no extra setup
#define ASM_FREGS 32
#define ASM_SP_SAVE 0x108
#define ASM_RA_SAVE 0x110
#define ASM_S0_SAVE 0x118
// Offsets from the context base where the wrapper parks the REPL's OWN sp, ra and s0 while a
// stepped line runs. They have to be within a 12-bit offset of the base register, which is why
// they live here rather than out with the other scratch. 0x100 is skipped: the seed image's
// TRAP_POST_S1 is one I64 there (bootstrap/seed/debug.hc).
//
// ra and s0 are parked for the same reason sp is, and it is not a register-pressure reason: the
// wrapper is CALLED, so loading the context's ra over the return address strands it, and s0 is
// the calling HolyC frame pointer, so loading over it strands every local the caller still has.
// gp and tp are deliberately NOT carried — nothing a person steps writes them, and they address
// the runtime's own globals.
// Context registers, in display order: x-numbers.
I64 AsmCtxReg(I64 i)
{
  if (i < 3)
    return 5 + i;
  // t0 t1 t2
  if (i < 6)
    return 28 + i - 3;
  // t3 t4 t5
  if (i < 14)
    return 10 + i - 6;
  // a0..a7
  if (i == 14)
    return 9;
  // s1
  if (i < 25)
    return 18 + i - 15;
  // s2..s11
  if (i == 25)
    return 1;
  // ra — carried so a prologue's `sd ra,0(sp)` and a `ret` are steppable
  if (i == 26)
    return 8;
  // s0 — carried so `addi s0,sp,N` completes instead of being refused
  if (i == 27)
    return 31;
  // t6 — the wrapper's own base register, which is why it needs the care below
  if (i == 28)
    return 2;
  // sp — on the stepper's own stack, so a traced prologue has somewhere to push
  return -1;
}
#define ASM_CTX_BASE_REG 31
// t6: the wrapper needs SOME register to address the context array with, and whichever one it
// picks it cannot also carry that register's value across the step. The answer is to handle it
// last on the way in and first on the way out:
//   in   load everything else with t6 as the base, then load t6 itself from it — the base is
//        consumed at the moment it is no longer needed
//   out  park t6 on the stack (a store needs no base register beyond sp, which is not part of
//        the context), rebuild the base in t6, store everything else, then bring the parked
//        value back through t5 — already stored by then, so it is free to borrow
// Without this, `li t6,3` ran and then vanished: the wrapper overwrote t6 before it was saved.
U0 AsmCtxBase(U8 *dst)
{
  StrCat(dst, "lui t6,0x10E00\nslli t6,t6,3\naddi t6,t6,0x400\n");
}

U0 AsmRegName(I64 n, U8 *out)
{
  if (n == 0)
    StrPrint(out, "zero");
  else if (n == 1)
    StrPrint(out, "ra");
  else if (n == 2)
    StrPrint(out, "sp");
  else if (n == 3)
    StrPrint(out, "gp");
  else if (n == 4)
    StrPrint(out, "tp");
  else if (n >= 5 && n <= 7)
    StrPrint(out, "t%d", n - 5);
  else if (n >= 28 && n <= 31)
    StrPrint(out, "t%d", n - 25);
  else if (n >= 10 && n <= 17)
    StrPrint(out, "a%d", n - 10);
  else if (n == 8)
    StrPrint(out, "s0");
  else if (n == 9)
    StrPrint(out, "s1");
  else if (n >= 18 && n <= 27)
    StrPrint(out, "s%d", n - 16);
  else
    StrPrint(out, "x%d", n);
}
// Append the ld/sd block that moves the whole context between the array and the machine.
U0 AsmCtxIo(U8 *dst, Bool store)
{
  U8 line[64];
  I64 i, n;
  if (store) {
    StrPrint(line, "addi sp,sp,-16\nsd x%d,8(sp)\n", ASM_CTX_BASE_REG);
    StrCat(dst, line);
  }
  AsmCtxBase(dst);
  if (!store) {
    // Park the REPL's own sp, ra and s0 before the context's values replace them, and put them
    // back at the end of the store block. Everything between runs on the stepper's stack, with
    // the stepper's return address and frame pointer held aside.
    StrPrint(line, "sd x2,%d(t6)\n", ASM_SP_SAVE);
    StrCat(dst, line);
    StrPrint(line, "sd x1,%d(t6)\n", ASM_RA_SAVE);
    StrCat(dst, line);
    StrPrint(line, "sd x8,%d(t6)\n", ASM_S0_SAVE);
    StrCat(dst, line);
  }
  i = 0;
  while (TRUE) {
    n = AsmCtxReg(i);
    if (n < 0)
      break;
    if (n == ASM_CTX_BASE_REG || (store && n == 2)) {
      i++;
      continue;
      // both handled either side of this loop: the base register because it addresses the
      // array, and sp on the way OUT because the wrapper has pushed onto it by then and would
      // record a value 16 bytes low
    }
    if (store)
      StrPrint(line, "sd x%d,%d(t6)\n", n, n * 8);
    else
      StrPrint(line, "ld x%d,%d(t6)\n", n, n * 8);
    StrCat(dst, line);
    i++;
  }
  // The float registers ride along: same base, offset by 1024. Without them `fadd.d fa0,fa1,fa2`
  // stepped and left nothing to look at — the value was in f10 and f10 was not saved anywhere.
  n = 0;
  while (n < ASM_FREGS) {
    if (store)
      StrPrint(line, "fsd f%d,%d(t6)\n", n, ASM_FCTX_OFF + n * 8);
    else
      StrPrint(line, "fld f%d,%d(t6)\n", n, ASM_FCTX_OFF + n * 8);
    StrCat(dst, line);
    n++;
  }
  if (store) {
    // t5 has been stored, so it can carry the parked t6 into its slot
    StrPrint(line, "ld x30,8(sp)\nsd x30,%d(t6)\naddi sp,sp,16\n", ASM_CTX_BASE_REG * 8);
    StrCat(dst, line);
    // sp is the line's own again now that the wrapper has popped: record it, THEN take the
    // REPL's back
    StrCat(dst, "sd x2,16(t6)\n");
    StrPrint(line, "ld x2,%d(t6)\n", ASM_SP_SAVE);
    StrCat(dst, line);
    // ...and the REPL has its own stack back, its own return address, and its own frame pointer.
    // Both of these come AFTER the loop above has written the stepped values into the context,
    // so what the instruction did to ra or s0 is recorded before it is undone here.
    StrPrint(line, "ld x1,%d(t6)\n", ASM_RA_SAVE);
    StrCat(dst, line);
    StrPrint(line, "ld x8,%d(t6)\n", ASM_S0_SAVE);
    StrCat(dst, line);
  } else {
    StrPrint(line, "ld x%d,%d(t6)\n", ASM_CTX_BASE_REG, ASM_CTX_BASE_REG * 8);
    StrCat(dst, line);
  }
}
// The float register's ABI name, which is what anyone typing at a stepper uses.
U0 AsmFRegName(I64 n, U8 *out)
{
  if (n <= 7)
    StrPrint(out, "ft%d", n);
  else if (n <= 9)
    StrPrint(out, "fs%d", n - 8);
  else if (n <= 17)
    StrPrint(out, "fa%d", n - 10);
  else if (n <= 27)
    StrPrint(out, "fs%d", n - 16);
  else
    StrPrint(out, "ft%d", n - 20);
}
// The i-th carried FP register: all 32, f0..f31, in ASM_FCTX order.
I64 AsmCtxFReg(I64 i)
{
  if (i < ASM_FREGS)
    return i;
  return -1;
}
// x2: the slot AsmClr points at the stepper's own stack.
I64 AsmCtxSpReg()
{
  return 2;
}
// Tab's register vocabulary (Kernel/RVAsmReplUi.HC).
U8 *AsmRegWords()
{
  return "zero ra sp gp tp t0 t1 t2 s0 s1 a0 a1 a2 a3 a4 a5 a6 a7 s2 s3 s4 s5 s6 s7 s8 s9 s10 " "s11 t3 t4 t5 t6";
}
