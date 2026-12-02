// StkRepl.HC -- the HolyC prompt on the arms whose guest back end is Compiler/BackStk.HC
// (x86-64, arm64): K5 of docs/SELF_HOST_PER_ISA.md 5.3. ISA-NEUTRAL. A UART line loop: each
// line goes through the guest compiler (ExePutS -> COCCompile -> OptPass789A) and runs; the
// answer prints as rv64's serial prompt prints it ("ans=N", a bare newline for a U0 line).
// A compile error, and an IC the back end does not lower yet (it names the IC), is caught by
// ExePutS itself. A CPU fault in a line (an unmapped address) comes back through the image's recovery point (RVTrapRecoverArm, the arm's
// ArchTrap.HC) and the prompt continues.
//
// Include after Compiler/StkPubs.HC and Compiler/StkAsmStep.HC. The arm's unit calls BSReplMain on a large stack
// (KCallOnStack), after KUp and RVTrapInit.
//
// RECOVERY RESTORES ONLY ra, sp AND fp. A register the line clobbered is still clobbered when
// the second return of RVTrapRecoverArm lands, so nothing the loop needs after a fault may live
// in a register across the line: the loop's state is in these globals.
#define BS_REPL_LINE 1024
U8 bs_repl_buf[BS_REPL_LINE];
I64 bs_repl_lines = 0, bs_repl_faults = 0, bs_repl_last = 0;
I64 BSReplGetLine()
{
  //Read one line into bs_repl_buf, echoing it. CR, LF or CR LF ends it; BS/DEL erases.
  I64 n = 0, c;
  while (TRUE) {
    c = RVUartGetC;
    if (c == '\n' && bs_repl_last == '\r') {
      bs_repl_last = 0;
      continue;
    }
    bs_repl_last = c;
    if (c == '\r' || c == '\n') {
      Print("\n");
      bs_repl_buf[n] = 0;
      return n;
    }
    if (c == 8 || c == 127) {
      if (n) {
        n--;
        Print("\b \b");
      }
    } else if (c >= ' ' && n < BS_REPL_LINE - 1) {
      bs_repl_buf[n++] = c;
      PutChars(c);
    }
  }
}

U0 BSReplEval()
{
  //One line, with the fault recovery point armed around exactly its compile and run.
  I64 r;
  if (RVTrapRecoverArm) {
    RVTrapRecoverDisarm;
    bs_repl_faults++;
    Print("\n*** fault in that line -- back at the prompt\n");
    Print("    cause=%X pc=%X addr=%X\n", RVTrapRecoverCause, RVTrapRecoverEpc, RVTrapRecoverTval);
    return;
  }
  r = ExePutS(bs_repl_buf);
  RVTrapRecoverDisarm;
  if (Fs->answer_type == RT_U0)
    Print("\n");
  else
    Print("ans=%d\n", r);
}

U0 BSReplMain(I64 arg)
{
  I64 n;
  no_warn arg;
  CInit;
  n = BSPubsInit;
  AsmStkPubs;
  //the native asm stepper (Compiler/StkAsmStep.HC), apart from the kernel count above
  Print("TempleOS/%s HolyC prompt: the guest compiler emits %s (%d kernel functions)\n", BS_ARCH, BS_ARCH, n);
  while (TRUE) {
    Print("> ");
    if (!BSReplGetLine)
      continue;
    bs_repl_lines++;
    BSReplEval;
  }
}
