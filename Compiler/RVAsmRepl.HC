// RVAsmRepl.HC — asm REPL: run one instruction at a time and watch the registers change.
//
// The guest Compiler already compiles and runs a string (ExePutS), asm{} included — that is
// the JIT. The debugger's fault-freeze array doubles as the REPL's REGISTER FILE, so the two
// are the same thing: what `_A0` reads is what the next instruction will run with, and what a
// trap freezes is what you then inspect.
//
// AsmStep("addi a0,a0,1") builds
//     asm { <prologue: ld the context from the array> <your line> <epilogue: sd it back> }
// and hands that to ExePutS. The register context is therefore implemented BY the existing
// JIT — no second execution path, no interpreter.
//
// Context: t0-t5, a0-a7, s1-s11 (21 registers). Excluded and why:
//   x0            hardwired
//   sp gp tp s0   the running REPL stands on them
//   ra            return address of the JIT'd fragment itself
//   t6            the prologue/epilogue's own base-address scratch (same exclusion
//                 host/rv32_lift.c makes, for the same reason)
// Addresses match bootstrap/seed/trap.hc and bootstrap/holy_rt.h.
// The context-array addresses (neutral) and this ISA's half of the stepper -- register set,
// names, and the load/store wrapper text -- live in Kernel/RVAsmCtx.HH and
// Kernel/Arch/<isa>/ArchAsmCtx.HC (docs/SELF_HOST_PER_ISA.md section 9, T0).
#include "/Kernel/RVAsmCtx.HH"
#define ASM_STACK_SZ 8192
U8 asm_stack[ASM_STACK_SZ];
// The stepper's private stack. Without it a traced function's prologue — `sd ra,0(sp)` is the
// second instruction of almost every one — stored through the REPL's live sp and overwrote the
// return address it was about to use. A stepper has to have somewhere of its own to push.
// shadow: what the registers held before the last step
I64 asm_ctx_ready;
I64 asm_watch_fn;
// optional pane painter (Kernel/RVRegPane.HC), installed at runtime
// AsmWatchInstall -- AsmWatchInstall(&RegPaneUpdate)
// NAME
//   AsmWatchInstall - have AsmStep repaint a live register pane after each line
// DESCRIPTION
//   Takes a U0(*)() and calls it after every step. Kept as a pointer so the asm REPL (compiler
//   image) does not have to link the pane (kernel image) — whoever builds an image with both
//   installs it. Pass 0 to stop.
// SEE ALSO
//   AsmStep  RegPaneUpdate
public U0 AsmWatchInstall(I64 fn)
{
  asm_watch_fn = fn;
}

U0 AsmCtxSnapPrev()
{
  I64 i, n;
  i = 0;
  while (TRUE) {
    n = AsmCtxReg(i);
    if (n < 0)
      break;
    *(I64 *)(ASM_CTX_PREV + n * 8) = *(I64 *)(ASM_CTX + n * 8);
    i++;
  }
  i = 0;
  while ((n = AsmCtxFReg(i)) >= 0) {
    *(I64 *)(ASM_FCTX_PREV + n * 8) = *(I64 *)(ASM_FCTX + n * 8);
    i++;
  }
}
// AsmRegs -- AsmRegs()
// NAME
//   AsmRegs - print the asm REPL's register context
// SYNOPSIS
//   AsmRegs;
// SEE ALSO
//   AsmStep  AsmClr  Dr
public U0 AsmRegs()
{
  U8 nm[8];
  I64 i, n, col = 0;
  i = 0;
  while (TRUE) {
    n = AsmCtxReg(i);
    if (n < 0)
      break;
    AsmRegName(n, nm);
    "%-4s=%016X  ", nm, *(I64 *)(ASM_CTX + n * 8);
    col++;
    if (col % 3 == 0)
      "\n";
    i++;
  }
  if (col % 3)
    "\n";
}
// AsmClr -- AsmClr()
// NAME
//   AsmClr - zero the asm REPL's register context
// SYNOPSIS
//   AsmClr;
// SEE ALSO
//   AsmStep  AsmRegs
public U0 AsmClr()
{
  I64 i, n;
  i = 0;
  while (TRUE) {
    n = AsmCtxReg(i);
    if (n < 0)
      break;
    *(I64 *)(ASM_CTX + n * 8) = 0;
    *(I64 *)(ASM_CTX_PREV + n * 8) = 0;
    i++;
  }
  i = 0;
  while ((n = AsmCtxFReg(i)) >= 0) {
    *(I64 *)(ASM_FCTX + n * 8) = 0;
    *(I64 *)(ASM_FCTX_PREV + n * 8) = 0;
    i++;
  }
  // sp starts at the top of the stepper's own stack rather than at zero: a traced function
  // pushes before it does anything else, and pushing through a null sp is a fault, not a step.
  *(I64 *)(ASM_CTX + AsmCtxSpReg() * 8) = asm_stack + ASM_STACK_SZ - 16;
  *(I64 *)(ASM_CTX_PREV + AsmCtxSpReg() * 8) = asm_stack + ASM_STACK_SZ - 16;
  asm_ctx_ready = 1;
}
// AsmStep -- AsmStep("addi a0,a0,1")
// NAME
//   AsmStep - assemble and run one line with the register context, then show what changed
// SYNOPSIS
//   AsmStep(U8 *text);
// DESCRIPTION
//   Wraps `text` in a load/store of the context array and ExePutS's it, so the line runs with
//   the registers the previous line left behind. Prints only the registers whose value moved
//   (and nothing if the line was pure control flow), so a session reads as a trace.
//   `_A0 = 5;` between steps works: the labels alias the same array.
// EXAMPLES
//   AsmClr;  AsmStep("addi a0,a0,7");  AsmStep("add a1,a0,a0");  AsmRegs;
// SEE ALSO
//   AsmRegs  AsmClr  Dr  U  Disasm
// BUGS
//   sp/gp/tp/s0/ra belong to the running REPL and are left alone, so a line that writes them
//   is not carried to the next step. t6 IS carried, though it is also the wrapper's base
//   register — see AsmCtxBase for how.
public I64 AsmStep(U8 *text)
{
  U8 *src, nm[8];
  I64 i, n, now, was, changed = 0;
  U0 (*watch)();
  if (!text)
    return 0;
  if (!asm_ctx_ready)
    AsmClr;
  AsmCtxSnapPrev;
  src = MAlloc(4096);
  StrCpy(src, "asm{\n");
  AsmCtxIo(src, FALSE);
  StrCat(src, text);
  StrCat(src, "\n");
  AsmCtxIo(src, TRUE);
  StrCat(src, "}\n");
  ExePutS(src);
  Free(src);
  i = 0;
  while (TRUE) {
    n = AsmCtxReg(i);
    if (n < 0)
      break;
    now = *(I64 *)(ASM_CTX + n * 8);
    was = *(I64 *)(ASM_CTX_PREV + n * 8);
    if (now != was) {
      AsmRegName(n, nm);
      "  %-4s %016X -> %016X\n", nm, was, now;
      changed++;
    }
    i++;
  }
  i = 0;
  while ((n = AsmCtxFReg(i)) >= 0) {
    now = *(I64 *)(ASM_FCTX + n * 8);
    was = *(I64 *)(ASM_FCTX_PREV + n * 8);
    if (now != was) {
      AsmFRegName(n, nm);
      // raw bits: a float's hex is what you check an encoding against, and printing it as a
      // number would round away the thing you are looking at
      "  %-4s %016X -> %016X\n", nm, was, now;
      changed++;
    }
    i++;
  }
  if (!changed)
    "  (no register changed)\n";
  if (asm_watch_fn) {
    watch = asm_watch_fn;
    watch();
  }
  return changed;
}
