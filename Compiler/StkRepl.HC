// StkRepl.HC -- the HolyC prompt on the arms whose guest back end is Compiler/BackStk.HC
// (x86-64, arm64): K5 of docs/SELF_HOST_PER_ISA.md 5.3. ISA-NEUTRAL. A UART line loop: each
// line goes through the guest compiler (ExePutS -> COCCompile -> OptPass789A) and runs; the
// answer prints as rv64's serial prompt prints it ("ans=N", a bare newline for a U0 line).
// A compile error, and an IC the back end does not lower yet (it names the IC), is caught by
// ExePutS itself. A CPU fault in a line (an unmapped address) comes back through the image's recovery point (RVTrapRecoverArm, the arm's
// ArchTrap.HC) and the prompt continues.
//
// Include after Compiler/StkPubs.HC, Compiler/StkAsmStep.HC and Compiler/StkAsmRepl.HC. The arm's unit calls BSReplMain on a large stack
// (KCallOnStack), after KUp and RVTrapInit.
//
// RECOVERY RESTORES ONLY ra, sp AND fp. A register the line clobbered is still clobbered when
// the second return of RVTrapRecoverArm lands, so nothing the loop needs after a fault may live
// in a register across the line: the loop's state is in these globals.
#define BS_REPL_LINE 1024
U8 bs_repl_buf[BS_REPL_LINE];
I64 bs_repl_lines = 0, bs_repl_faults = 0, bs_repl_last = 0;
// A BLOCK: STX (0x02) at the start of a line, then raw bytes up to ETX (0x03), compiled by ONE
// ExePutS. A whole source file -- multi-line functions, // comments, #define -- goes in this
// way; a typed line cannot carry one (BSReplGetLine drops control bytes and stops at
// BS_REPL_LINE). The guest answers "block n=<bytes> sum=<byte sum>" BEFORE compiling, so a
// driver can tell a short or damaged transfer from a program that compiled differently.
// K6 (docs/SELF_HOST_PER_ISA.md) loads each exec-oracle case this way.
// FLOW CONTROL: a '.' after every BS_REPL_ACK bytes, and the sender waits for it before the next
// chunk. Paced sending without it lost bytes on m68k when the host was loaded.
#define BS_REPL_BLOCK 0x40000
#define BS_REPL_ACK   16
U8 *bs_repl_blk = NULL;
I64 bs_repl_blk_n = 0;
U8 *bs_repl_src = NULL;
//what BSReplEval compiles: bs_repl_buf, or bs_repl_blk for a block
U0 BSReplGetBlock()
{
  //Raw bytes up to ETX into bs_repl_blk (no echo); the count and byte sum are printed.
  I64 c, sum = 0;
  if (!bs_repl_blk)
    bs_repl_blk = MAlloc(BS_REPL_BLOCK);
  bs_repl_blk_n = 0;
  while (TRUE) {
    c = RVUartGetC;
    if (c == 3)
      break;
    if (bs_repl_blk_n < BS_REPL_BLOCK - 1) {
      bs_repl_blk[bs_repl_blk_n++] = c;
      sum += c;
      if (!(bs_repl_blk_n & (BS_REPL_ACK - 1)))
        PutChars('.');
    }
  }
  bs_repl_blk[bs_repl_blk_n] = 0;
  Print("block n=%d sum=%d\n", bs_repl_blk_n, sum);
}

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
    if (c == 2 && !n) {
      BSReplGetBlock;
      return -1;
    }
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
  bs_try_top = 0; //a fault or a stray break in an earlier line's try left a dead record
  r = ExePutS(bs_repl_src);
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
  StkAsmDocPubs;
  StkAsmReplPubs;
  //AsmList/AsmDoc over the arm's catalog (Compiler/StkAsmDoc.HC), also apart from the count
  //the native asm stepper (Compiler/StkAsmStep.HC), apart from the kernel count above
  Print("TempleOS/%s HolyC prompt: the guest compiler emits %s (%d kernel functions)\n", BS_ARCH, BS_ARCH, n);
  while (TRUE) {
    if (asm_repl_on) {
      //AsmRepl's mode (Compiler/StkAsmRepl.HC): the line is an instruction or an asm command
      if (asm_repl_enter)
        AsmReplEnter;
      if (asm_ui_on)
        n = RVLineEd(bs_repl_buf, BS_REPL_LINE, "asm> ");
      else {
        Print("asm> ");
        n = BSReplGetLine;
      }
      if (n > 0)
        AsmReplLine(bs_repl_buf);
      continue;
    }
    Print("> ");
    n = BSReplGetLine;
    if (!n)
      continue;
    if (n < 0)
      bs_repl_src = bs_repl_blk;
    else
      bs_repl_src = bs_repl_buf;
    bs_repl_lines++;
    BSReplEval;
  }
}
