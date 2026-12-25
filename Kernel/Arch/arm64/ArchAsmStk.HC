// ArchAsmStk.HC (arm64) -- this ISA's half of the native asm stepper, Compiler/StkAsmStep.HC
// (T4, docs/SELF_HOST_PER_ISA.md section 9): the register list, the context layout and the
// wrapper text around a stepped line. The list and the layout are the T3 stub's
// (tests/tether/tether_arm64.S), so one script checks both: x0..x30, sp, nzcv, 8 bytes each.
//
// The wrapper, as text for the GUEST assembler (every form below is an enc row of
// tests/isa/arm64.tsv, so K5 has checked it on the arm):
//   entry  b P                                     the line is at +4 (ASM_STK_LINE_OFF)
//   L      <the line>
//          stp x0, x1, [sp, #-16]!                 free two registers: on the LINE's stack,
//          mrs x1, nzcv                            with writeback, so an interrupt pushes below
//          x0 = &ctx; store x1 as nzcv, x2..x30    the flags first: nothing before sets them
//          ldp x2, x3, [sp], #16; store as x0, x1
//          store sp (already back where the line left it)
//          x9 = &park; sp = park[0]; pop x29/x30 and x19..x28; ret
//   P      push x19..x28, x29/x30 on the caller's stack; park[0] = sp
//          x0 = &ctx; nzcv, sp, x2..x30, x1, and x0 last (it is the base); b L
// No system register is borrowed: tpidr_el1 holds the trap state (ArchTrap.HC), so the stub's
// scratch trick would break the fault path.
#define ASM_STK_ISA "arm64"
#define ASM_STK_NAMES "x0 x1 x2 x3 x4 x5 x6 x7 x8 x9 x10 x11 x12 x13 x14 x15 x16 x17 x18 x19 x20 x21 x22 x23 x24 x25 x26 x27 x28 x29 x30 sp nzcv"
#define ASM_STK_SLOTS 33
#define ASM_STK_HEX 16
// hex digits in a register, for the panes (Compiler/StkAsmReplUi.HC)
#define ASM_STK_SP_SLOT 31
#define ASM_STK_FLAGS_SLOT 32
#define ASM_STK_FLAGS_BOOT 0
#define ASM_STK_SCRATCH_SLOT 19
// x19 points at scratch memory, as in the stub
#define ASM_STK_CONTROL_SLOT 1
#define ASM_STK_LINE_OFF 4
#define ASM_STK_PARK_BYTES 96
// what the wrapper parks at park[0] (x29/x30, x27/x28 .. x19/x20): the stepper's control 2 overwrites it
U0 AsmStkImm(U8 *dst, I64 r, I64 v)
{
  //x<r> = v, as movz + three movk (fixed length, whatever v is)
  CatPrint(dst, "movz x%d, #0x%X\n", r, v & 0xFFFF);
  CatPrint(dst, "movk x%d, #0x%X, lsl #16\n", r, (v >> 16) & 0xFFFF);
  CatPrint(dst, "movk x%d, #0x%X, lsl #32\n", r, (v >> 32) & 0xFFFF);
  CatPrint(dst, "movk x%d, #0x%X, lsl #48\n", r, (v >> 48) & 0xFFFF);
}

U0 AsmStkUnparkText(U8 *dst)
{
  //Append: the caller's sp and registers back, and return to it.
  I64 i;
  AsmStkImm(dst, 9, asm_stk_park);
  StrCat(dst, "ldr x10, [x9]\nmov sp, x10\nldp x29, x30, [sp], #16\n");
  for (i = 27; i >= 19; i -= 2)
    CatPrint(dst, "ldp x%d, x%d, [sp], #16\n", i, i + 1);
  StrCat(dst, "ret\n");
}

U0 AsmStkParkText(U8 *dst)
{
  //Append: park the caller's registers on its stack and its sp in asm_stk_park.
  I64 i;
  for (i = 19; i <= 27; i += 2)
    CatPrint(dst, "stp x%d, x%d, [sp, #-16]!\n", i, i + 1);
  StrCat(dst, "stp x29, x30, [sp, #-16]!\n");
  AsmStkImm(dst, 9, asm_stk_park);
  StrCat(dst, "mov x10, sp\nstr x10, [x9]\n");
}

U0 AsmStkWrap(U8 *dst, U8 *name, U8 *line, I64 control)
{
  I64 i;
  StrPrint(dst, "asm {\n%s::\nISA arm64;\nb AsmStkP\nAsmStkL:\n%s\n", name, line);
  StrCat(dst, "stp x0, x1, [sp, #-16]!\nmrs x1, nzcv\n");
  AsmStkImm(dst, 0, asm_stk_ctx);
  CatPrint(dst, "str x1, [x0, #%d]\n", ASM_STK_FLAGS_SLOT * 8);
  for (i = 2; i <= 30; i++)
    CatPrint(dst, "str x%d, [x0, #%d]\n", i, i * 8);
  StrCat(dst, "ldp x2, x3, [sp], #16\nstr x2, [x0]\n");
  if (!control)
    StrCat(dst, "str x3, [x0, #8]\n");
  // CONTROL: x1 is never stored, so its change is lost
  CatPrint(dst, "mov x1, sp\nstr x1, [x0, #%d]\n", ASM_STK_SP_SLOT * 8);
  AsmStkUnparkText(dst);
  StrCat(dst, "AsmStkP:\n");
  AsmStkParkText(dst);
  AsmStkImm(dst, 0, asm_stk_ctx);
  CatPrint(dst, "ldr x1, [x0, #%d]\nmsr nzcv, x1\n", ASM_STK_FLAGS_SLOT * 8);
  CatPrint(dst, "ldr x1, [x0, #%d]\nmov sp, x1\n", ASM_STK_SP_SLOT * 8);
  for (i = 2; i <= 30; i++)
    CatPrint(dst, "ldr x%d, [x0, #%d]\n", i, i * 8);
  StrCat(dst, "ldr x1, [x0, #8]\nldr x0, [x0]\nb AsmStkL\n}\n");
}
// After a fault in the line: recovery put back sp, fp and lr only, so reload x19..x28 from
// where the wrapper pushed them (park[0] = the caller's sp after its pushes: x29/x30 at +0, then
// x27/x28, x25/x26, ... x19/x20 at +80).
asm {
	AsmStkUnpark::
	ISA arm64;
	ldr x9, [x0]
	ldr x27, [x9, #16]
	ldr x28, [x9, #24]
	ldr x25, [x9, #32]
	ldr x26, [x9, #40]
	ldr x23, [x9, #48]
	ldr x24, [x9, #56]
	ldr x21, [x9, #64]
	ldr x22, [x9, #72]
	ldr x19, [x9, #80]
	ldr x20, [x9, #88]
	ret
}
_extern AsmStkUnpark U0 AsmStkUnpark(I64 *park);
// For AsmRepl (Compiler/StkAsmRepl.HC): what a fault's ESR class (bits 31..26) means, and nzcv
// decoded.
U8 *AsmStkCauseName(I64 cause)
{
  if (cause >> 32 == 5)
    return "timed out: the CPU was halted or still looping after 1 s";
  switch ((cause >> 26) & 0x3F) {
    case 0x00 :
    return "undefined instruction";
    case 0x15 :
    return "svc";
    case 0x20 :
    case 0x21 :
    return "instruction abort";
    case 0x22 :
    return "pc alignment";
    case 0x24 :
    case 0x25 :
    return "data abort: no memory at that address";
    case 0x26 :
    return "sp alignment";
    case 0x3C :
    return "brk";
  }
  return "exception";
}

U0 AsmStkFlagsStr(U8 *dst, I64 v)
{
  //nzcv: N 31, Z 30, C 29, V 28
  StrPrint(dst, "%s%s%s%s", Bt(&v, 31) ? "N" : "-", Bt(&v, 30) ? "Z" : "-", Bt(&v, 29) ? "C" : "-", Bt(&v, 28) ? "V" : "-");
}
