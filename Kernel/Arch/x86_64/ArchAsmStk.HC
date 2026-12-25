// ArchAsmStk.HC (x86-64) -- this ISA's half of the native asm stepper, Compiler/StkAsmStep.HC
// (T4, docs/SELF_HOST_PER_ISA.md section 9). The list and the layout are the T3 stub's
// (tests/tether/tether_x86_64.S): the 16 GPRs in encoding order, then rflags, 8 bytes each.
//
// The wrapper, as text for the GUEST assembler (every form is an enc row of tests/isa/x86-64.tsv):
//   entry  {disp32} jmp P                          the line is at +5 (ASM_STK_LINE_OFF)
//   L      <the line>
//          push rax; pushfq                        on the LINE's stack; push sets no flag
//          rax = &ctx; store rcx..r15 but rsp; pop the flags and rax into their slots via rcx
//          store rsp (back where the line left it)
//          rax = &park; rsp = park[0]; popfq; pop r15..rbx; ret
//   P      push rbx rbp r12..r15 and the caller's rflags; park[0] = rsp
//          rax = &ctx; rsp; rflags through the line's stack (push, popfq); the rest, rax last; jmp L
// The caller's rflags come back at the end: the context's IF is 0, and leaving it in force would
// mask interrupts for the rest of the session.
#define ASM_STK_ISA "x86-64"
#define ASM_STK_NAMES "rax rcx rdx rbx rsp rbp rsi rdi r8 r9 r10 r11 r12 r13 r14 r15 rflags"
#define ASM_STK_SLOTS 17
#define ASM_STK_HEX 16
// hex digits in a register, for the panes (Compiler/StkAsmReplUi.HC)
#define ASM_STK_SP_SLOT 4
#define ASM_STK_FLAGS_SLOT 16
#define ASM_STK_FLAGS_BOOT 2
// the always-one bit, as the stub boots
#define ASM_STK_SCRATCH_SLOT 3
// rbx points at scratch memory, as in the stub
#define ASM_STK_CONTROL_SLOT 1
#define ASM_STK_LINE_OFF 5
#define ASM_STK_PARK_BYTES 56
// what the wrapper parks at park[0] (rflags, r15..r12, rbp, rbx): the stepper's control 2 overwrites it
U8 *asm_stk_x86_reg = "rax\0rcx\0rdx\0rbx\0rsp\0rbp\0rsi\0rdi\0r8\0r9\0r10\0r11\0r12\0r13\0r14\0r15\0";
U8 *AsmStkReg(I64 n)
{
  U8 *s = asm_stk_x86_reg;
  while (n-- > 0)
    s += StrLen(s) + 1;
  return s;
}

U0 AsmStkUnparkText(U8 *dst)
{
  //Append: the caller's rsp, rflags and registers back, and return to it.
  CatPrint(dst, "movabs rax, 0x%X\nmov rsp, [rax]\npopfq\n", asm_stk_park);
  StrCat(dst, "pop r15\npop r14\npop r13\npop r12\npop rbp\npop rbx\nret\n");
}

U0 AsmStkParkText(U8 *dst)
{
  //Append: park the caller's registers on its stack and its rsp in asm_stk_park.
  StrCat(dst, "push rbx\npush rbp\npush r12\npush r13\npush r14\npush r15\npushfq\n");
  CatPrint(dst, "movabs rax, 0x%X\nmov [rax], rsp\n", asm_stk_park);
}

U0 AsmStkWrap(U8 *dst, U8 *name, U8 *line, I64 control)
{
  I64 i;
  StrPrint(dst, "asm {\n%s::\nISA x86-64;\n{disp32} jmp AsmStkP\nAsmStkL:\n%s\n", name, line);
  CatPrint(dst, "push rax\npushfq\nmovabs rax, 0x%X\n", asm_stk_ctx);
  for (i = 1; i < 16; i++)
    if (i != ASM_STK_SP_SLOT && !(control && i == ASM_STK_CONTROL_SLOT))
      CatPrint(dst, "mov [rax+%d], %s\n", i * 8, AsmStkReg(i));
  // CONTROL: rcx is never stored, so its change is lost
  CatPrint(dst, "pop rcx\nmov [rax+%d], rcx\npop rcx\nmov [rax], rcx\n", ASM_STK_FLAGS_SLOT * 8);
  CatPrint(dst, "mov [rax+%d], rsp\n", ASM_STK_SP_SLOT * 8);
  AsmStkUnparkText(dst);
  StrCat(dst, "AsmStkP:\n");
  AsmStkParkText(dst);
  CatPrint(dst, "movabs rax, 0x%X\n", asm_stk_ctx);
  CatPrint(dst, "mov rsp, [rax+%d]\n", ASM_STK_SP_SLOT * 8);
  CatPrint(dst, "mov rcx, [rax+%d]\npush rcx\npopfq\n", ASM_STK_FLAGS_SLOT * 8);
  for (i = 1; i < 16; i++)
    if (i != ASM_STK_SP_SLOT)
      CatPrint(dst, "mov %s, [rax+%d]\n", AsmStkReg(i), i * 8);
  StrCat(dst, "mov rax, [rax]\njmp AsmStkL\n}\n");
}
// After a fault in the line: recovery put back rsp and rbp only, so reload rbx and r12..r15 from
// where the wrapper pushed them (park[0] = the caller's rsp after its pushes: rflags at +0, then
// r15, r14, r13, r12, rbp, rbx). The caller's rflags too: the fault left the LINE's in force
// (DF, say), and recovery does not iretq.
asm {
	AsmStkUnpark::
	ISA x86-64;
	mov rax, [rdi]
	mov r15, [rax+8]
	mov r14, [rax+16]
	mov r13, [rax+24]
	mov r12, [rax+32]
	mov rbx, [rax+48]
	mov rcx, [rax]
	push rcx
	popfq
	ret
}
_extern AsmStkUnpark U0 AsmStkUnpark(I64 *park);
// For AsmRepl (Compiler/StkAsmRepl.HC): what a fault's vector means (RVTrapRecoverCause is
// error code << 8 | vector), and rflags decoded.
U8 *AsmStkCauseName(I64 cause)
{
  switch (cause & 0xFF) {
    case 0 :
    return "divide error";
    case 1 :
    return "debug";
    case 2 :
    return "timed out: the CPU was halted or still looping after 1 s";
    case 3 :
    return "breakpoint (int3)";
    case 4 :
    return "overflow (into)";
    case 5 :
    return "bound range";
    case 6 :
    return "invalid opcode";
    case 13 :
    return "general protection";
    case 14 :
    return "page fault: no memory at that address";
    case 17 :
    return "alignment check";
  }
  return "exception";
}

U0 AsmStkFlagsStr(U8 *dst, I64 v)
{
  //rflags: OF 11, SF 7, ZF 6, AF 4, PF 2, CF 0
  StrPrint(dst, "%s%s%s%s%s%s", Bt(&v, 11) ? "O" : "-", Bt(&v, 7) ? "S" : "-", Bt(&v, 6) ? "Z" : "-", Bt(&v, 4) ? "A" : "-", Bt(&v, 2) ? "P" : "-", Bt(&v, 0) ? "C" : "-");
}
