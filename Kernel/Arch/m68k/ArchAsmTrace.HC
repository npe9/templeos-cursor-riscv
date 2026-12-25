// ArchAsmTrace.HC (m68k) -- the single step under `t` at `asm> ` (Compiler/StkAsmDis.HC). The trace
// bit T1 of the status register: the CPU runs one instruction and takes vector 9, whose entry in the
// table points at asm_trace_trap for the length of the step and at M68kTrapEntry otherwise.
//   in:   park the caller; sp and the registers from asm_stk_ctx; an rte frame on the traced stack
//         (sr with T1, the PC, format 0); rte. asm_trace_frame: [0] the PC, [1] the sr.
//   out:  the CPU's frame is sr, PC, format 2 / vector 9, the traced instruction's address: 12 bytes.
//         Store the registers, ccr, the PC and sp above the frame; unpark; rts to the stepper.
// AsmTraceArm(FALSE) leaves T1 and vector 9 alone: the enter code then runs on at full speed (`n`).
// Interrupts: the mask is 5 with the training wheels on, as DogOn leaves it, else 7.
#define ASM_TRACE_ARGS 8
#define ASM_TRACE_STK_MIN 512
U0 AsmTraceEnterText(U8 *dst)
{
  I64 i;
  *dst = 0;
  AsmStkParkText(dst);
  CatPrint(dst, "move.l #0x%X,%%a0\nmove.l #0x%X,%%a1\n", asm_stk_ctx, asm_trace_frame);
  CatPrint(dst, "move.l %d(%%a0),%%sp\n", ASM_STK_SP_SLOT * 8 + 4);
  StrCat(dst, "clr.w -(%sp)\nmove.l 4(%a1),-(%sp)\nmove.w 14(%a1),-(%sp)\n");
  for (i = 0; i < 8; i++)
    CatPrint(dst, "move.l %d(%%a0),%%d%d\n", i * 8 + 4, i);
  for (i = 1; i < 7; i++)
    CatPrint(dst, "movea.l %d(%%a0),%%a%d\n", (8 + i) * 8 + 4, i);
  CatPrint(dst, "movea.l %d(%%a0),%%a0\nstop #0x4E73\n", 8 * 8 + 4);
}

U0 AsmTraceTrapText(U8 *dst)
{
  I64 i;
  StrPrint(dst, "move.l %%a0,-(%%sp)\nmove.l #0x%X,%%a0\n", asm_stk_ctx);
  for (i = 0; i < 8; i++)
    CatPrint(dst, "move.l %%d%d,%d(%%a0)\n", i, i * 8 + 4);
  for (i = 1; i < 7; i++)
    CatPrint(dst, "move.l %%a%d,%d(%%a0)\n", i, (8 + i) * 8 + 4);
  CatPrint(dst, "move.l (%%sp)+,%%d0\nmove.l %%d0,%d(%%a0)\n", 8 * 8 + 4);
  CatPrint(dst, "moveq #0,%%d0\nmove.w (%%sp),%%d0\nandi.l #31,%%d0\nmove.l %%d0,%d(%%a0)\n", ASM_STK_FLAGS_SLOT * 8 + 4);
  CatPrint(dst, "lea 12(%%sp),%%a1\nmove.l %%a1,%d(%%a0)\n", ASM_STK_SP_SLOT * 8 + 4);
  CatPrint(dst, "move.l 2(%%sp),%%d0\nmove.l #0x%X,%%a0\nmove.l %%d0,4(%%a0)\n", asm_trace_frame);
  AsmStkUnparkText(dst);
}

U0 AsmTracePatch(U8 *code, I64 n)
{
  //`rte` has no form in the assembler: the text ends in `stop #0x4E73`, whose first word goes.
  if (n >= 4 && code[n - 4] == 0x4E && code[n - 3] == 0x72 && code[n - 2] == 0x4E && code[n - 1] == 0x73)
    code[n - 3] = 0x71;
}

U0 AsmTraceArm(Bool step)
{
  U32 *v = m68k_trap_state.vec_base;
  I64 ipl = 0x700;
  if (asm_stk_wheels)
    ipl = 0x500;
  asm_trace_frame[1] = 0x2000 | ipl | (asm_stk_ctx[ASM_STK_FLAGS_SLOT] & 31);
  if (step) {
    asm_trace_frame[1] |= 0x8000;
    v[9] = asm_trace_trap;
  }
}

U0 AsmTraceDisarm()
{
  U32 *v = m68k_trap_state.vec_base;
  v[9] = &M68kTrapEntry;
}

U0 AsmTraceCall(I64 *args, I64 n, I64 ret)
{
  //The host's convention: every argument 8 bytes, the first one deepest, then the return address.
  U32 *sp;
  I64 i;
  for (i = 0; i < n; i++) {
    sp = asm_stk_ctx[ASM_STK_SP_SLOT] - 8;
    sp[0] = args[i] >> 32;
    sp[1] = args[i];
    asm_stk_ctx[ASM_STK_SP_SLOT] = sp;
  }
  sp = asm_stk_ctx[ASM_STK_SP_SLOT] - 4;
  sp[0] = ret;
  asm_stk_ctx[ASM_STK_SP_SLOT] = sp;
}

I64 AsmTraceCalled(I64 pc0, I64 sp0)
{
  //Was the instruction just stepped, at pc0 with sp0, a call? Its return address, or 0.
  U32 *sp = asm_stk_ctx[ASM_STK_SP_SLOT];
  I64 r;
  if (sp(I64) != sp0 - 4)
    return 0;
  r = *sp;
  if (r <= pc0 || r > pc0 + 12 || r == asm_trace_pc)
    return 0;
  return r;
}

U0 AsmTraceRetSet(I64 a)
{
  //The call just stepped returns to a instead.
  U32 *sp = asm_stk_ctx[ASM_STK_SP_SLOT];
  *sp = a;
}

I64 AsmTraceResult()
{
  return asm_stk_ctx[0] << 32 | asm_stk_ctx[1] & 0xFFFFFFFF;
}
