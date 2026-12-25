// ArchAsmStk.HC (m68k) -- this ISA's half of the native asm stepper, Compiler/StkAsmStep.HC
// (T4, docs/SELF_HOST_PER_ISA.md section 9). The list is the T3 stub's
// (tests/tether/tether_m68k.S): d0..d7, a0..a6, sp, ccr. Each is one 8-byte I64 slot of
// asm_stk_ctx, the register in its LOW half (+4, big-endian) and ccr in the low word (+6), so the
// neutral half prints the same numbers as the stub, whose slots are 4 bytes.
//
// The wrapper, as text for the GUEST assembler (every form is an enc row of tests/isa/m68k.tsv):
//   entry  bra.w P                                 the line is at +4 (ASM_STK_LINE_OFF)
//   L      <the line>
//          move.w %ccr,-(%sp)                      FIRST: every move of a register to memory
//          move.l %a0,-(%sp)                       sets the flags, so they go before anything
//          a0 = &ctx; store d0..d7, a1..a6; the pushed a0 and ccr via d0 (already stored)
//          store sp (back where the line left it)
//          a0 = &park; sp = park; pop a6..a2, d7..d2; rts
//   P      push d2..d7, a2..a6 on the caller's stack; park = sp
//          a0 = &ctx; sp; ccr pushed on the LINE's stack; d0..d7 and a1..a6 (move sets the
//          flags, so ccr is popped after them); movea a0 last (movea sets none); bra.w L
// `stop` with a mask of 6 or 7 shuts out the stepper's timer (Drv/GoldfishDog.HC), so that one line
// runs in user mode, where the CPU answers it with a privilege violation.
// Low memory is RAM here, and zeros are `ori.b #0,%d0`: a bare `rts`, or a jump through a zero
// register, would run up through it into the boot code at 64 KiB. Nothing uses the RAM below that
// (Drv/M68kVirtConf.HH; VBR points into the heap), so it is filled with `illegal` before each line.
// All of it, not address 0 alone: a jump through a small number lands there too.
// `wheels off` (asm_stk_wheels = 0) drops both.
// The caller's sr is not saved: a line writes only the ccr half (move to %sr is supervisor-only,
// and a line that does that is stepping the kernel, not a register).
#define ASM_STK_ISA "m68k"
#define ASM_STK_NAMES "d0 d1 d2 d3 d4 d5 d6 d7 a0 a1 a2 a3 a4 a5 a6 sp ccr"
#define ASM_STK_SLOTS 17
#define ASM_STK_HEX 8
// hex digits in a register, for the panes (Compiler/StkAsmReplUi.HC)
#define ASM_STK_SP_SLOT 15
#define ASM_STK_FLAGS_SLOT 16
#define ASM_STK_FLAGS_BOOT 0
#define ASM_STK_SCRATCH_SLOT 10
// a2 points at scratch memory, as in the stub
#define ASM_STK_CONTROL_SLOT 1
#define ASM_STK_LINE_OFF 4
#define ASM_STK_LOW_SZ 0x10000
// the RAM below the boot code, kept full of `illegal`
#define ASM_STK_PARK_BYTES 44
// what the wrapper parks at park[0] (a6..a2, d7..d2): the stepper's control 2 overwrites it
U0 AsmStkUnparkText(U8 *dst)
{
  //Append: the caller's sp and registers back, and return to it.
  I64 i;
  CatPrint(dst, "move.l #0x%X,%%a0\nmove.l 4(%%a0),%%sp\n", asm_stk_park);
  for (i = 6; i >= 2; i--)
    CatPrint(dst, "move.l (%%sp)+,%%a%d\n", i);
  for (i = 7; i >= 2; i--)
    CatPrint(dst, "move.l (%%sp)+,%%d%d\n", i);
  StrCat(dst, "rts\n");
}

U0 AsmStkParkText(U8 *dst)
{
  //Append: park the caller's registers on its stack and its sp in asm_stk_park.
  I64 i;
  for (i = 2; i < 8; i++)
    CatPrint(dst, "move.l %%d%d,-(%%sp)\n", i);
  for (i = 2; i < 7; i++)
    CatPrint(dst, "move.l %%a%d,-(%%sp)\n", i);
  CatPrint(dst, "move.l #0x%X,%%a0\nmove.l %%sp,4(%%a0)\n", asm_stk_park);
}

U0 AsmStkWrap(U8 *dst, U8 *name, U8 *line, I64 control)
{
  I64 i, n, halt = 0;
  U8 err[256];
  U8 *code = AsmTextBlock(line, 1, &n, err);
  U16 *zero = 0;
  if (code) {
    halt = asm_stk_wheels && n == 4 && code[0] == 0x4E && code[1] == 0x72 && (code[2] & 7) >= 6;
    Free(code);
  }
  if (asm_stk_wheels || *zero == 0x4AFC)
    for (i = 0; i < ASM_STK_LOW_SZ / 2; i++)
      zero[i] = asm_stk_wheels * 0x4AFC;
  StrPrint(dst, "asm {\n%s::\nISA m68k;\nbra.w AsmStkP\nAsmStkL:\n%s\n", name, line);
  CatPrint(dst, "move.w %%ccr,-(%%sp)\nmove.l %%a0,-(%%sp)\nmove.l #0x%X,%%a0\n", asm_stk_ctx);
  for (i = 0; i < 8; i++)
    if (!(control && i == ASM_STK_CONTROL_SLOT))
      CatPrint(dst, "move.l %%d%d,%d(%%a0)\n", i, i * 8 + 4);
  // CONTROL: d1 is never stored, so its change is lost
  for (i = 1; i < 7; i++)
    CatPrint(dst, "move.l %%a%d,%d(%%a0)\n", i, (8 + i) * 8 + 4);
  CatPrint(dst, "move.l (%%sp)+,%%d0\nmove.l %%d0,%d(%%a0)\n", 8 * 8 + 4);
  CatPrint(dst, "move.w (%%sp)+,%%d0\nmove.w %%d0,%d(%%a0)\n", ASM_STK_FLAGS_SLOT * 8 + 6);
  CatPrint(dst, "move.l %%sp,%d(%%a0)\n", ASM_STK_SP_SLOT * 8 + 4);
  AsmStkUnparkText(dst);
  StrCat(dst, "AsmStkP:\n");
  AsmStkParkText(dst);
  CatPrint(dst, "move.l #0x%X,%%a0\n", asm_stk_ctx);
  CatPrint(dst, "move.l %d(%%a0),%%sp\n", ASM_STK_SP_SLOT * 8 + 4);
  CatPrint(dst, "move.w %d(%%a0),%%d0\nmove.w %%d0,-(%%sp)\n", ASM_STK_FLAGS_SLOT * 8 + 6);
  for (i = 0; i < 8; i++)
    CatPrint(dst, "move.l %d(%%a0),%%d%d\n", i * 8 + 4, i);
  for (i = 1; i < 7; i++)
    CatPrint(dst, "movea.l %d(%%a0),%%a%d\n", (8 + i) * 8 + 4, i);
  CatPrint(dst, "move.w (%%sp)+,%%ccr\nmovea.l %d(%%a0),%%a0\n", 8 * 8 + 4);
  if (halt)
    StrCat(dst, "andi.w #0xdfff,%sr\n");
  StrCat(dst, "bra.w AsmStkL\n}\n");
}
// After a fault in the line: recovery put back sp, fp and the return address only, so reload
// d2..d7 and a2..a6 from where the wrapper pushed them. The argument is an I64 on the stack
// (hi, lo), so the pointer is the low word at 8(%sp); park's sp is its low word (+4). Pushed
// order d2..d7, a2..a6: a6 at +0, a5 +4, a4 +8, a3 +12, a2 +16, d7 +20 ... d2 +40.
asm {
	AsmStkUnpark::
	ISA m68k;
	move.l 8(%sp),%a0
	move.l 4(%a0),%a1
	movea.l 4(%a1),%a5
	movea.l 8(%a1),%a4
	movea.l 12(%a1),%a3
	movea.l 16(%a1),%a2
	move.l 20(%a1),%d7
	move.l 24(%a1),%d6
	move.l 28(%a1),%d5
	move.l 32(%a1),%d4
	move.l 36(%a1),%d3
	move.l 40(%a1),%d2
	rts
}
_extern AsmStkUnpark U0 AsmStkUnpark(I64 *park);
// For AsmRepl (Compiler/StkAsmRepl.HC): what a fault means, and ccr decoded. The cause is the
// exception frame's format/offset word (ArchTrap.HC): the vector is its offset / 4.
U8 *AsmStkCauseName(I64 cause)
{
  cause = (cause & 0xFFF) >> 2;
  switch (cause) {
    case 2 :
    return "bus error: no memory at that address";
    case 3 :
    return "address error: a word or long access at an odd address";
    case 4 :
    return "illegal instruction";
    case 5 :
    return "divide by zero";
    case 6 :
    return "chk: value out of bounds";
    case 7 :
    return "trapv: overflow set";
    case 8 :
    return "privilege violation: a supervisor-only instruction";
    case 9 :
    return "trace";
    case 10 :
    return "line A: unimplemented opcode";
    case 11 :
    return "line F: FPU or unimplemented opcode";
    case 14 :
    return "format error: rte found no exception frame";
    case 30 :
    return "timed out: the CPU was halted or still looping after 1 s";
  }
  if (32 <= cause < 48)
    return "trap #n";
  return "exception";
}

U0 AsmStkFlagsStr(U8 *dst, I64 v)
{
  //ccr: X N Z V C in bits 4..0
  StrPrint(dst, "%s%s%s%s%s", Bt(&v, 4) ? "X" : "-", Bt(&v, 3) ? "N" : "-", Bt(&v, 2) ? "Z" : "-", Bt(&v, 1) ? "V" : "-", Bt(&v, 0) ? "C" : "-");
}
