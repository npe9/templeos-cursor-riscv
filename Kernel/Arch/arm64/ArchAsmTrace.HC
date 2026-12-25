// ArchAsmTrace.HC (arm64) -- the single step under `t` at `asm> ` (Compiler/StkAsmDis.HC). Software
// step: MDSCR_EL1.SS and .KDE set, the OS lock clear, and an eret to a state with PSTATE.SS set and
// PSTATE.D clear run one instruction and raise a debug exception (ESR class 0x33) at EL1. Every
// vector slot jumps through arm64_trap_state.entry (Arch/arm64/ArchTrap.HC), which points at
// asm_trace_trap for the length of the step; that hands any other exception on to ArmTrapEntry.
//   in:   park the caller; ELR and SPSR from asm_trace_frame [0] and [1]; the registers from
//         asm_stk_ctx; eret.
//   out:  x0 = the state, x2 = the vector, [sp] = x2, x30, x0, x1 of the traced code. Store the
//         registers, stop stepping, put ELR back at an unmapped address (a stray `eret` must fault,
//         ArmNoReturn), unpark, ret to the stepper.
// The guest assembler has no name for the two debug registers: `yield` stands for their msr and
// AsmTracePatch writes the words, in the order the text has them.
#define ASM_TRACE_ARGS 8
#define ASM_TRACE_STK_MIN 512
#define A64_MSR_OSLAR_X1 0xD5101081
#define A64_MSR_MDSCR_X2 0xD5100242
U0 AsmTraceEnterText(U8 *dst)
{
  I64 i;
  *dst = 0;
  AsmStkParkText(dst);
  //oslar_el1 = 0, then mdscr_el1 = KDE | SS
  StrCat(dst, "movz x1, #0\nyield\nmovz x2, #0x2001\nyield\nisb\n");
  AsmStkImm(dst, 0, asm_trace_frame);
  StrCat(dst, "ldr x1, [x0]\nmsr elr_el1, x1\nldr x1, [x0, #8]\nmsr spsr_el1, x1\n");
  AsmStkImm(dst, 0, asm_stk_ctx);
  CatPrint(dst, "ldr x1, [x0, #%d]\nmov sp, x1\n", ASM_STK_SP_SLOT * 8);
  for (i = 2; i <= 30; i++)
    CatPrint(dst, "ldr x%d, [x0, #%d]\n", i, i * 8);
  StrCat(dst, "ldr x1, [x0, #8]\nldr x0, [x0]\neret\n");
}

U0 AsmTraceTrapText(U8 *dst)
{
  I64 i;
  *dst = 0;
  StrCat(dst, "stp x3, x4, [sp, #-16]!\nmrs x1, esr_el1\nmovz x3, #26\nlsr x1, x1, x3\n");
  StrCat(dst, "ldp x3, x4, [sp], #16\ncmp x1, #0x33\nb.eq Step\n");
  AsmStkImm(dst, 1, &ArmTrapEntry);
  StrCat(dst, "br x1\nStep:\n");
  AsmStkImm(dst, 0, asm_stk_ctx);
  for (i = 3; i < 30; i++)
    CatPrint(dst, "str x%d, [x0, #%d]\n", i, i * 8);
  StrCat(dst, "ldr x1, [sp]\nstr x1, [x0, #16]\nldr x1, [sp, #8]\nstr x1, [x0, #240]\n");
  StrCat(dst, "ldr x1, [sp, #16]\nstr x1, [x0]\nldr x1, [sp, #24]\nstr x1, [x0, #8]\n");
  CatPrint(dst, "add x1, sp, #32\nstr x1, [x0, #%d]\n", ASM_STK_SP_SLOT * 8);
  StrCat(dst, "mrs x1, spsr_el1\nmovz x2, #0xF000, lsl #16\nand x1, x1, x2\n");
  CatPrint(dst, "str x1, [x0, #%d]\n", ASM_STK_FLAGS_SLOT * 8);
  AsmStkImm(dst, 0, asm_trace_frame);
  StrCat(dst, "mrs x1, elr_el1\nstr x1, [x0]\nmovz x2, #0\nyield\n");
  StrCat(dst, "movz x1, #0x3C5\nmsr spsr_el1, x1\nmovz x1, #0x40, lsl #32\nmsr elr_el1, x1\nisb\n");
  AsmStkUnparkText(dst);
}

U0 AsmTracePatch(U8 *code, I64 n)
{
  //Each `yield` becomes the msr its operand register was loaded for.
  U32 *w = code;
  I64 i;
  for (i = 1; i < n / 4; i++)
    if (w[i] == 0xD503203F) {
      if ((w[i - 1] & 31) == 1)
        w[i] = A64_MSR_OSLAR_X1;
      else
        w[i] = A64_MSR_MDSCR_X2;
    }
}

U0 AsmTraceArm()
{
  //EL1h, PSTATE.SS, D clear, A and F masked; I masked unless the training wheels need the timer
  I64 st = 0x200145;
  if (!asm_stk_wheels)
    st |= 0x80;
  asm_trace_frame[1] = st | asm_stk_ctx[ASM_STK_FLAGS_SLOT] & 0xF0000000;
  arm64_trap_state.entry = asm_trace_trap;
}

U0 AsmTraceDisarm()
{
  arm64_trap_state.entry = &ArmTrapEntry;
}

U0 AsmTraceCall(I64 *args, I64 n, I64 ret)
{
  //AAPCS64: x0..x7, the return address in x30, sp 16-aligned.
  I64 i;
  for (i = 0; i < n; i++)
    asm_stk_ctx[i] = args[i];
  asm_stk_ctx[30] = ret;
  asm_stk_ctx[ASM_STK_SP_SLOT] &= ~15;
}

I64 AsmTraceResult()
{
  return asm_stk_ctx[0];
}
