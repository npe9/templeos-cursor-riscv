// StkAsmStep.HC -- the NATIVE asm stepper on the stack arms (x86-64, arm64, m68k): T4 of
// docs/SELF_HOST_PER_ISA.md section 9. ISA-NEUTRAL. The same session T3 runs tethered
// (tools/asm_tether.py, a stub that runs host-assembled bytes) runs here on the arm itself: the
// GUEST assembler (Compiler/AsmText.HC + AsmStk_<isa>.HC) assembles each line, wrapped in a
// load and a store of the register context, and the stepper calls it.
//
// It speaks the tether's protocol over the prompt, so the host checks a native session with the
// T3 script and the T3 checker (tools/asm_tether.py --native):
//   AsmStkBoot(control);   ->  "TETHER <isa>" "REGS <name>..." "S <hex>..."
//   AsmStkStep("line");    ->  "S <hex>..."                    the context after the line
//                          or  "F <cause> <pc - line>" "S ..."  a fault; the context from BEFORE
//                          or  "A refused" "S ..."             the guest assembler refused it
// THE REGISTER LIST IS THE ARM'S ArchAsmStk.HC (ASM_STK_NAMES); the host names slots by it.
//
// How a line runs: AsmStkWrap (the arm's half) writes
//     asm { _AsmStk<n>:: ISA <arm>; <jump to P>; <the line>; <store>; <unpark>; ret;
//           P: <park the caller>; <load>; <jump to the line> }
// ExePutS defines it (each step a new name, so a refused line can never rerun the last one),
// `&_AsmStk<n>` gives its address, and the stepper calls it with the recovery point armed. The
// line is at a fixed offset from the entry (ASM_STK_LINE_OFF), so a fault reports its offset in
// the line as the stub does.
//
// The wrapper parks the caller's callee-saved registers on the caller's stack and the caller's sp
// in asm_stk_park[0]; the line runs on asm_stk_stack. A fault never reaches the unpark, and
// recovery restores only ra, sp and fp, so the fault path calls AsmStkUnpark (the arm's half) to
// put the rest back from the same stack before anything else runs.
//
// A LINE THAT NEVER ENDS (`stop`, `hlt`, `wfi`, a branch to itself) would take the prompt with it, as
// nothing else here interrupts. So each line runs under a one-shot timer (DogOn/DogOff, the board's
// Kernel/Drv/*Dog.HC): after ASM_STK_DOG_MS its interrupt goes through the arm's trap entry and is
// recovered and reported as any fault is.
// asm_stk_wheels = 0 (`wheels off` at `asm> `) takes the timer away, for whoever wants the bare
// machine: such a line then does what the CPU does with it, and the session is gone.
//
// CONTROL (the T3 control, without a rebuild): AsmStkBoot(1) has the wrapper skip storing one
// register (ASM_STK_CONTROL_SLOT: x1 / rcx / d1), so the script must go red naming it.
// AsmStkBoot(2), after a fault, zeroes the parked registers (ASM_STK_PARK_BYTES at park[0]) and
// unparks again from them, as an unpark after the block was overwritten would: the caller's
// callee-saved registers must then come back wrong, and the keep check in
// tests/scripts/run_kernel_smoke.sh must go red naming one. That is the
// bug it was written for: a call between recovery and the unpark overwrote r12/r13 (x86-64)
// and x20/x21/x23 (arm64) in that dead stack.
#define ASM_STK_SLOTS_MAX 40
#define ASM_STK_STACK_SZ 8192
#define ASM_STK_SCRATCH_SZ 4096
#define ASM_STK_DOG_MS 1000
I64 asm_stk_ctx[ASM_STK_SLOTS_MAX];
I64 asm_stk_before[ASM_STK_SLOTS_MAX];
U8 asm_stk_stack_before[ASM_STK_STACK_SZ];
// The context and the stack before the line, which a fault puts back. The stack too: the CPU (m68k,
// x86-64) or the vector (arm64) pushes the fault's frame on it, over what the line popped, so a
// bare `rts` typed again would return to a piece of that frame.
I64 asm_stk_park[4];
U8 asm_stk_stack[ASM_STK_STACK_SZ];
U8 asm_stk_scratch[ASM_STK_SCRATCH_SZ];
I64 asm_stk_n = 0, asm_stk_control = 0, asm_stk_addr = 0;
I64 asm_stk_n2 = 0, asm_stk_wheels = 1;
// the control-2 loop index: a global, as no local is trusted after recovery
U8 *asm_stk_src = NULL;
// AsmRepl (Compiler/StkAsmRepl.HC) steps QUIETLY: no protocol lines, the outcome in
// asm_stk_status (ASM_STK_OK / _REFUSED / _FAULT) and, for a fault, the cause and the offset.
#define ASM_STK_OK      0
#define ASM_STK_REFUSED 1
#define ASM_STK_FAULT   2
I64 asm_stk_quiet = 0, asm_stk_status = ASM_STK_OK, asm_stk_cause = 0, asm_stk_off = 0;
// The arm's half reads the arrays above (their addresses go into the wrapper text).
#include "/Kernel/Arch/Target/ArchAsmStk"
U0 AsmStkState()
{
  I64 i;
  if (asm_stk_quiet)
    return;
  Print("S");
  for (i = 0; i < ASM_STK_SLOTS; i++)
    Print(" %X", asm_stk_ctx[i]);
  Print("\n");
}

U0 AsmStkBoot(I64 control = 0)
{
  //Zero the context, point the scratch register at memory a line may use and sp at the top of
  //the stepper's stack, and print the banner, the register list and the state.
  I64 i;
  for (i = 0; i < ASM_STK_SLOTS_MAX; i++)
    asm_stk_ctx[i] = 0;
  asm_stk_ctx[ASM_STK_SCRATCH_SLOT] = asm_stk_scratch;
  asm_stk_ctx[ASM_STK_FLAGS_SLOT] = ASM_STK_FLAGS_BOOT;
  // 256-aligned, as the stub's is: x86's `sub rsp, 16` row expects PF from a low byte of 0xF0
  asm_stk_ctx[ASM_STK_SP_SLOT] = (asm_stk_stack(I64) + ASM_STK_STACK_SZ) & ~255;
  asm_stk_control = control;
  if (!asm_stk_quiet)
    Print("TETHER %s\nREGS %s\n", ASM_STK_ISA, ASM_STK_NAMES);
  AsmStkState;
}

U0 AsmStkRun()
{
  //Call the code at asm_stk_addr, which parks the caller, runs one instruction or line with the
  //context and unparks, with the recovery point and the timer around it. `t` comes here too
  //(Compiler/StkAsmDis.HC).
  U0 (*fn)();
  MemCpy(asm_stk_before, asm_stk_ctx, sizeof(asm_stk_ctx));
  MemCpy(asm_stk_stack_before, asm_stk_stack, ASM_STK_STACK_SZ);
  if (RVTrapRecoverArm) {
    // Unpark FIRST, before any other statement: the parked registers are below this frame's sp,
    // in stack that is dead after recovery, and a call or even an expression's temporaries (arm64
    // pushes 16 bytes each) overwrite them. CONTROL 2 then unparks again from a zeroed block.
    AsmStkUnpark(asm_stk_park);
    if (asm_stk_control & 2) {
      asm_stk_src = asm_stk_park[0];
      for (asm_stk_n2 = 0; asm_stk_n2 < ASM_STK_PARK_BYTES; asm_stk_n2++)
        asm_stk_src[asm_stk_n2] = 0;
      AsmStkUnpark(asm_stk_park);
    }
    DogOff;
    RVTrapRecoverDisarm;
    MemCpy(asm_stk_ctx, asm_stk_before, sizeof(asm_stk_ctx));
    MemCpy(asm_stk_stack, asm_stk_stack_before, ASM_STK_STACK_SZ);
    asm_stk_status = ASM_STK_FAULT;
    asm_stk_cause = RVTrapRecoverCause;
    asm_stk_off = RVTrapRecoverEpc - asm_stk_addr - ASM_STK_LINE_OFF;
    if (!asm_stk_quiet)
      Print("F %X %X\n", asm_stk_cause, asm_stk_off);
    AsmStkState;
    return;
  }
  fn = asm_stk_addr;
  asm_stk_status = ASM_STK_OK;
  if (asm_stk_wheels)
    DogOn(ASM_STK_DOG_MS);
  fn();
  // Still armed: a line that dropped to user mode (m68k) faults in DogOff, back in the branch above.
  DogOff;
  RVTrapRecoverDisarm;
  AsmStkState;
}

U0 AsmStkStep(U8 *line)
{
  //Assemble `line` (the guest assembler), run it with the context, print the context after it.
  //Everything the fault path needs is in globals: after recovery, only sp/fp/ra are trusted.
  U8 name[32];
  asm_stk_n++;
  StrPrint(name, "_AsmStk%d", asm_stk_n);
  asm_stk_src = MAlloc(StrLen(line) + 8192);
  AsmStkWrap(asm_stk_src, name, line, asm_stk_control & 1);
  ExePutS(asm_stk_src);
  StrPrint(asm_stk_src, "&%s;", name);
  asm_stk_addr = 0;
  if (HashFind(name, Fs->hash_table, HTT_FUN))
    asm_stk_addr = ExePutS(asm_stk_src);
  Free(asm_stk_src);
  if (!asm_stk_addr) {
    asm_stk_status = ASM_STK_REFUSED;
    if (!asm_stk_quiet)
      Print("A refused\n");
    AsmStkState;
    return;
  }
  AsmStkRun;
}

I64 AsmStkPubs()
{
  //Plant the two stepper calls at the prompt. Returns the number planted (2).
  I64 n0 = bs_pubs_planted;
  BSPub("U0 AsmStkBoot(I64 control=0)", &AsmStkBoot);
  BSPub("U0 AsmStkStep(U8 *line)", &AsmStkStep);
  return bs_pubs_planted - n0;
}
