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
#include "/Kernel/RVComplete.HC"
#define BS_REPL_LINE 1024
U8 bs_repl_buf[BS_REPL_LINE];
I64 bs_repl_lines = 0, bs_repl_faults = 0, bs_repl_last = 0;
// A BLOCK: STX (0x02) at the start of a line, then raw bytes up to ETX (0x03), compiled by ONE
// ExePutS. A whole source file -- multi-line functions, // comments, #define -- goes in this
// way; a typed line cannot carry one (the line editor drops control bytes and stops at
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
// THE LINE EDITOR (Kernel/RVLineEd.HC, the rv64 REPL's) reads both prompts' lines: history, cursor
// keys, Tab. It sends escape codes only in answer to an editing key, so a pipe sees plain text.
// The first such key of a line asks the terminal how wide it is (a line longer than that scrolls
// sideways instead of wrapping), never before: tools/k6_parity.py needs the first "> " right after
// the banner. A terminal that does not answer is not asked again.
#define BS_LED_WIDTH_MIN 36
//Backspace in a line this long asks too: it may have wrapped, and "\b" does not go back up a row
I64 bs_led_asked = 0, bs_led_silent = 0;
U0 BSReplAskWidth()
{
  I64 ms = ASM_UI_PROBE_MS;
  bs_led_asked = 1;
  if (bs_led_silent)
    return;
  if (rv_vt_probe_ok)
    ms = RVVtProbeBudget;
  if (RVVtProbeSize(ms) || rv_vt_probe_ok)
    RVLineEdWrap(rv_vt_term_cols);
  else
    bs_led_silent = 1;
}

I64 BSReplKey(I64 ch, I64 n)
{
  //rv_led_key_fn: STX starts a block, the LF of a CR LF is dropped, an editing key asks the width
  I64 last = bs_repl_last, wide;
  bs_repl_last = ch;
  if (ch == '\n')
    return !n && last == '\r';
  if (ch == 2 && !n) {
    BSReplGetBlock;
    return 2;
  }
  wide = (ch == 8 || ch == 127 || ch == 21) && n >= BS_LED_WIDTH_MIN && !rv_led_wrap;
  if (!asm_ui_on && !bs_led_asked && (ch == 27 || ch == 9 && n || wide))
    BSReplAskWidth;
  return 0;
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
  rv_led_key_fn = &BSReplKey;
  n = BSPubsInit;
  AsmStkPubs;
  StkAsmDocPubs;
  StkAsmReplPubs;
  //AsmList/AsmDoc over the arm's catalog (Compiler/StkAsmDoc.HC), also apart from the count
  //the native asm stepper (Compiler/StkAsmStep.HC), apart from the kernel count above
  Print("TempleOS/%s HolyC prompt: the guest compiler emits %s (%d kernel functions)\n", BS_ARCH, BS_ARCH, n);
  while (TRUE) {
    bs_led_asked = 0;
    if (asm_repl_on) {
      //AsmRepl's mode (Compiler/StkAsmRepl.HC): the line is an instruction or an asm command
      if (asm_repl_enter)
        AsmReplEnter;
      RVLineEdComplete(&AsmUiComplete);
      n = RVLineEd(bs_repl_buf, BS_REPL_LINE, "asm> ");
      if (n > 0)
        AsmReplLine(bs_repl_buf);
      continue;
    }
    RVLineEdComplete(&RVHashComplete);
    n = RVLineEd(bs_repl_buf, BS_REPL_LINE, "> ");
    if (n == -2)
      bs_repl_src = bs_repl_blk;
    else if (n > 0)
      bs_repl_src = bs_repl_buf;
    else
      continue; //an empty line, or Ctrl-C
    bs_repl_lines++;
    BSReplEval;
  }
}
