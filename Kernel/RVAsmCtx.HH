// RVAsmCtx.HH -- the asm stepper's context ARRAY: where the register file lives, shared with the
// debugger's fault freeze (_X0.._X31 / _A0 / _PC alias it) and with the UI's panes. This half is
// the memory layout and is ISA-neutral; which registers ride in it, what they are called, and the
// load/store wrapper text that moves them are the ISA's half, Kernel/Arch/<isa>/ArchAsmCtx.HC.
//
// THE CONTRACT an ArchAsmCtx.HC provides (docs/SELF_HOST_PER_ISA.md section 9, T0):
//   I64  AsmCtxReg(I64 i)        i-th carried integer register's slot number, -1 past the end
//   I64  AsmCtxFReg(I64 i)       i-th carried FP register's slot in ASM_FCTX, -1 past the end
//   I64  AsmCtxSpReg()           the slot holding the stepper's stack pointer
//   U0   AsmRegName(n, out)      ABI name of integer slot n;  U0 AsmFRegName(n, out) for FP
//   U0   AsmCtxIo(dst, store)    append the asm text that loads (store=FALSE) or saves the context
//   U8  *AsmRegWords()           register names for Tab completion, space separated
// An arm without one yet compiles against an empty stand-in, and every name above is then an
// import -- which is what tests/scripts/check_arch_imports.py measures.
//
// Included by Compiler/RVAsmRepl.HC (the stepper, compiler image) and Kernel/RVAsmReplUi.HC (the
// loop, kernel image); one unit can hold both, hence the guard.
#ifndef RV_ASM_CTX_HH
#define RV_ASM_CTX_HH
#define ASM_CTX      0x87000400
// x0..x31 -- the fault freeze
#define ASM_CTX_PREV 0x87000600
#define ASM_FCTX 0x87000800
// f0..f31, the float half of the stepper's register file
#define ASM_FCTX_PREV 0x87000900
// Addresses match bootstrap/seed/trap.hc and bootstrap/holy_rt.h.
#include "/Kernel/Arch/Target/ArchAsmCtx"
#endif
