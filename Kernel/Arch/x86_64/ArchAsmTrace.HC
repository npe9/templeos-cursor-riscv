// ArchAsmTrace.HC (x86-64) -- the single step under `t` at `asm> ` (Compiler/StkAsmDis.HC). RFLAGS.TF:
// the CPU runs one instruction and raises #DB (vector 1). Every vector stub jumps through
// x86_trap_state.entry (Arch/x86_64/ArchTrap.HC), which points at asm_trace_trap for the length of
// the step; that hands every other vector on to X86TrapEntry.
//   in:   park the caller; the registers from asm_stk_ctx; iretq from asm_trace_frame, which is
//         rip, cs, rflags with TF, rsp, ss.
//   out:  rax = the state, and on the stack rcx, rax, vector, error code, then the CPU's rip, cs,
//         rflags, rsp, ss. Store the registers, unpark, ret to the stepper.
#define ASM_TRACE_ARGS 6
#define ASM_TRACE_STK_MIN 512
U0 AsmTraceEnterText(U8 *dst)
{
  I64 i;
  *dst = 0;
  AsmStkParkText(dst);
  CatPrint(dst, "movabs rcx, 0x%X\nmov eax, ss\nmov [rcx+32], rax\n", asm_trace_frame);
  CatPrint(dst, "movabs rax, 0x%X\nmovabs rsp, 0x%X\n", asm_stk_ctx, asm_trace_frame);
  for (i = 1; i < 16; i++)
    if (i != ASM_STK_SP_SLOT)
      CatPrint(dst, "mov %s, [rax+%d]\n", AsmStkReg(i), i * 8);
  StrCat(dst, "mov rax, [rax]\niretq\n");
}

U0 AsmTraceTrapText(U8 *dst)
{
  I64 i;
  StrPrint(dst, "mov rcx, [rsp+16]\ncmp rcx, 1\nje Step\nmovabs rcx, 0x%X\njmp rcx\nStep:\n", &X86TrapEntry);
  CatPrint(dst, "movabs rax, 0x%X\n", asm_stk_ctx);
  for (i = 2; i < 16; i++)
    if (i != ASM_STK_SP_SLOT)
      CatPrint(dst, "mov [rax+%d], %s\n", i * 8, AsmStkReg(i));
  StrCat(dst, "mov rcx, [rsp]\nmov [rax+8], rcx\nmov rcx, [rsp+8]\nmov [rax], rcx\n");
  //without TF and RF
  CatPrint(dst, "mov rcx, [rsp+48]\nand rcx, -65793\nmov [rax+%d], rcx\n", ASM_STK_FLAGS_SLOT * 8);
  CatPrint(dst, "mov rcx, [rsp+56]\nmov [rax+%d], rcx\n", ASM_STK_SP_SLOT * 8);
  CatPrint(dst, "mov rcx, [rsp+32]\nmovabs rax, 0x%X\nmov [rax], rcx\n", asm_trace_frame);
  AsmStkUnparkText(dst);
}

U0 AsmTracePatch(U8 *code, I64 n)
{
  no_warn code, n;
}

U0 AsmTraceArm()
{
  asm_trace_frame[1] = X86GetCs & 0xFFFF;
  //TF on, IF off as the kernel runs
  asm_trace_frame[2] = asm_stk_ctx[ASM_STK_FLAGS_SLOT] & ~0x200 | 0x102;
  asm_trace_frame[3] = asm_stk_ctx[ASM_STK_SP_SLOT];
  x86_trap_state.entry = asm_trace_trap;
}

U0 AsmTraceDisarm()
{
  x86_trap_state.entry = &X86TrapEntry;
}

U0 AsmTraceCall(I64 *args, I64 n, I64 ret)
{
  //SysV: rdi rsi rdx rcx r8 r9, and rsp 16-aligned before the return address is pushed.
  I64 i, r;
  I64 *sp;
  for (i = 0; i < n; i++) {
    switch (i) {
      case 0 :
      r = 7;
      break;
      case 1 :
      r = 6;
      break;
      case 2 :
      r = 2;
      break;
      case 3 :
      r = 1;
      break;
      default:
      r = i + 4;
    }
    asm_stk_ctx[r] = args[i];
  }
  sp = (asm_stk_ctx[ASM_STK_SP_SLOT] & ~15) - 8;
  *sp = ret;
  asm_stk_ctx[ASM_STK_SP_SLOT] = sp;
}

I64 AsmTraceResult()
{
  return asm_stk_ctx[0];
}
