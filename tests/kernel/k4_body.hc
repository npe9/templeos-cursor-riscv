// K4 (docs/SELF_HOST_PER_ISA.md 5.3), ISA-NEUTRAL: the guest compiler's front end runs on the
// arm. The kernel image links Compiler/CompilerFront.PRJ (Lex, Prs, OptPass012-6, no back end).
// The test runs CInit, lexes and parses one line, then runs passes 0-6 in COCCompile's order and
// stops where OptPass789A (the back end, K5) would start.
//
// The line is `1+2*3<<2;`. In HolyC `<<` binds tightest, so it is 1+2*(3<<2) = 25; in C it
// would be 28. The gate is the constant the passes leave behind: one IMM_I64 25 and no ADD,
// MUL or SHL. The parser alone gives the raw tree, so the control (K4_CTRL_NO_PASSES) skips
// the passes and has to go red on the fold check.
//
// It all runs on a 1 MiB stack of its own (KCallOnStack), because a boot stub's stack is too
// small for the compiler. The stack is filled with a pattern first. The depth used is measured
// afterwards, and the lowest 4 KiB must still hold the pattern: there is no guard page, so an
// overflow would otherwise corrupt silently.
//
// The arm defines, before including this file (after its kernel_up.hc):
//   K4_ARCH                       the arm's name, for the banner line
//   KCallOnStack(top, fn, arg)    call fn(arg) with the stack pointer at top (16-aligned)
//                                 and return on the caller's stack
#include "/Compiler/RISCVRegs.HH"
#include "/Compiler/CompilerFront.PRJ"
#include "/tests/kernel/k4_front.hc"
#define K4_PASS   0x4B34
#define K4_STACK  0x100000
#define K4_GUARD  0x1000
#define K4_FILL   0x5A
#ifdef K4_CTRL_NO_PASSES
#define K4_RUN_PASSES FALSE
#else
#define K4_RUN_PASSES TRUE
#endif
U0 K4Body(I64 arg)
{
  //Everything that needs the big stack.
  no_warn arg;
  CInit;
  if (!cmp.internal_types[RT_I64])
    k4_fails |= 1;
  K4Front(K4_LINE, K4_RUN_PASSES);
}

I64 main()
{
  I64 i, used;
  U8 *stk;
  KUp;
  Print("TempleOS/%s K4: the guest compiler's front end runs here\n", K4_ARCH);
  RVTrapInit;
  stk = MAlloc(K4_STACK);
  MemSet(stk, K4_FILL, K4_STACK);
  KCallOnStack ((stk(I64) + K4_STACK) & ~15, &K4Body, 0);
  for (i = 0; i < K4_STACK && stk[i] == K4_FILL; i++)
    ;
  used = K4_STACK - i;
  Print("stack: %d of %d bytes used\n", used, K4_STACK);
  if (i < K4_GUARD)
    k4_fails |= 16;
  // The compiler must have run ON this stack: a KCallOnStack that never moved the stack
  // pointer leaves the pattern whole and passes everything else.
  if (used < K4_GUARD / 4)
    k4_fails |= 128;
  if (k4_raw < 5)
    k4_fails |= 32;
  if (k4_folded != 1 || k4_ops)
    k4_fails |= 64;
  Print("K4: fails=%X raw=%d left=%d\n", k4_fails, k4_raw, k4_left);
  if (k4_fails)
    return k4_fails;
  return K4_PASS;
}
