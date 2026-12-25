// StkAsmRepl.HC -- AsmRepl on the stack arms (x86-64, arm64, m68k): type an instruction, see the
// registers it changed, by name. ISA-NEUTRAL. The engine is the native stepper
// (Compiler/StkAsmStep.HC, run QUIETLY); the arm's half (Kernel/Arch/<isa>/ArchAsmStk.HC) names
// the registers, a fault's cause and the flag bits. On a terminal that answers a size probe the
// registers and memory stay on screen above the prompt (Compiler/StkAsmReplUi.HC); on anything
// else, and with `AsmRepl(0);`, it is the PLAIN mode: lines in, lines out, no escape codes.
// rv64's AsmRepl (Kernel/RVAsmReplUi.HC) is the same idea over DolDoc panes.
//
// `AsmRepl;` at the HolyC prompt switches the PROMPT LOOP (Compiler/StkRepl.HC BSReplMain) to
// asm lines; `q` switches it back. It is a mode of the loop and not a loop of its own, so every
// asm line runs at the top level with its own recovery point, exactly as a HolyC line does.
// The registers carry from line to line and across a `q` and a later `AsmRepl;`.
//
// Include after Compiler/StkAsmStep.HC and Compiler/StkAsmDoc.HC, before Compiler/StkRepl.HC (it
// includes Compiler/StkAsmReplUi.HC itself, before the commands);
// call StkAsmReplPubs after BSPubsInit.
#define ASM_REPL_NAME 8
I64 asm_repl_on = 0, asm_repl_booted = 0;
I64 asm_repl_enter = 0, asm_repl_want = -1;
//asm_repl_enter: AsmRepl was called, and the loop has yet to put the screen up (AsmReplEnter)
I64 asm_repl_prev[ASM_STK_SLOTS_MAX];
U8 asm_repl_names[ASM_STK_SLOTS_MAX * ASM_REPL_NAME];
I64 asm_repl_d_addr = 0, asm_repl_d_n = 0, asm_repl_d_i = 0;
//the dump's state is global: a fault in it lands back with only sp and fp trusted
U8 *AsmReplName(I64 i)
{
  return asm_repl_names + i * ASM_REPL_NAME;
}

U0 AsmReplNamesSplit()
{
  //ASM_STK_NAMES ("d0 d1 ... ccr") into one fixed-width name per slot
  U8 *s = ASM_STK_NAMES, *d;
  I64 i = 0, k;
  while (*s && i < ASM_STK_SLOTS) {
    while (*s == ' ')
      s++;
    d = AsmReplName(i);
    k = 0;
    while (*s && *s != ' ') {
      if (k < ASM_REPL_NAME - 1)
        d[k++] = *s;
      s++;
    }
    d[k] = 0;
    i++;
  }
}

U0 AsmReplRegPrint(I64 i)
{
  U8 fl[16];
  Print("%s=%X", AsmReplName(i), asm_stk_ctx[i]);
  if (i == ASM_STK_FLAGS_SLOT) {
    AsmStkFlagsStr(fl, asm_stk_ctx[i]);
    Print(" (%s)", fl);
  }
}

U0 AsmReplRegs()
{
  //every register, four to a line
  I64 i;
  for (i = 0; i < ASM_STK_SLOTS; i++) {
    Print("  ");
    AsmReplRegPrint(i);
    if ((i & 3) == 3 || i == ASM_STK_SLOTS - 1)
      Print("\n");
  }
}

U0 AsmReplReset()
{
  //A fresh context: everything zero, the scratch register at scratch memory, sp at the top of
  //the stepper's own stack (AsmStkBoot, without its protocol lines).
  I64 i;
  asm_stk_quiet = 1;
  AsmStkBoot(0);
  asm_stk_quiet = 0;
  for (i = 0; i < ASM_STK_SLOTS_MAX; i++)
    asm_repl_prev[i] = asm_stk_ctx[i];
  asm_repl_booted = 1;
}

U8 *AsmReplSkip(U8 *s)
{
  while (*s == ' ' || *s == '\t')
    s++;
  return s;
}

I64 AsmReplWord(U8 *s, U8 *w)
{
  //Is the first word of s exactly w? (then the rest is the argument)
  I64 n = StrLen(w);
  return !StrNCmp(s, w, n) && (!s[n] || s[n] == ' ' || s[n] == '\t');
}

U8 *AsmReplNum(U8 *s, I64 *_v)
{
  //A register name, or a hex number (0x optional). Returns past it, or NULL.
  I64 i, v = 0, k = 0, c;
  U8 *n;
  for (i = 0; i < ASM_STK_SLOTS; i++) {
    n = AsmReplName(i);
    if (*n && !StrNCmp(s, n, StrLen(n)) && (!s[StrLen(n)] || s[StrLen(n)] == ' ')) {
      *_v = asm_stk_ctx[i];
      return s + StrLen(n);
    }
  }
  if (s[0] == '0' && (s[1] == 'x' || s[1] == 'X'))
    s += 2;
  while (TRUE) {
    c = ToUpper (*s);
    if ('0' <= c <= '9')
      v = (v << 4) + c - '0';
    else if ('A' <= c <= 'F')
      v = (v << 4) + c - 'A' + 10;
    else
      break;
    s++;
    k++;
  }
  if (!k)
    return NULL;
  *_v = v;
  return s;
}
#include "/Compiler/StkAsmReplUi.HC"
I64 AsmReplRegWidth(I64 i)
{
  //the columns AsmReplRegPrint takes
  U8 buf[32];
  I64 n;
  StrPrint(buf, "%X", asm_stk_ctx[i]);
  n = StrLen(AsmReplName(i)) + 1 + StrLen(buf);
  if (i == ASM_STK_FLAGS_SLOT) {
    AsmStkFlagsStr(buf, asm_stk_ctx[i]);
    n += StrLen(buf) + 3;
  }
  return n;
}

U0 AsmReplChanged()
{
  //The registers that differ from asm_repl_prev: one to a line, or on the full screen as many as
  //fit, as a call changes a dozen and the rows below the panes should still show what it printed.
  I64 i, k = 0;
  AsmConFresh;
  for (i = 0; i < ASM_STK_SLOTS; i++)
    if (asm_stk_ctx[i] != asm_repl_prev[i]) {
      if (k && (!asm_ui_on || asm_con_x + 2 + AsmReplRegWidth(i) > asm_ui_text))
        Print("\n");
      Print("  ");
      AsmReplRegPrint(i);
      k++;
    }
  if (!k)
    Print("  (no register changed)");
  Print("\n");
}
#include "/Compiler/StkAsmDis.HC"
#define ASM_REPL_P_CLASS 24
#define ASM_REPL_P_NAMES 256
#define ASM_REPL_P_EX    4
U8 asm_repl_p_class[ASM_REPL_P_CLASS];
I64 asm_repl_p_i = 0;
//the family `p` is working through ("" = none), and the page it shows next
U8 asm_repl_p_names[ASM_REPL_P_NAMES];
U0 AsmReplClasses()
{
  //Every class of the catalog with its number of pages, four to a line.
  U8 cls[ASM_REPL_P_CLASS];
  U8 *rec;
  I64 k, n = 0;
  StkAsmDocReady;
  Print("  families, and how many instructions each has:\n");
  rec = arch_asm_doc_raw;
  while (rec && *rec) {
    StkAsmDocField(rec, 2);
    for (k = 0; stk_asm_doc_buf[k] && k < ASM_REPL_P_CLASS - 1; k++)
      cls[k] = stk_asm_doc_buf[k];
    cls[k] = 0;
    if (StkAsmDocClassNth(cls, 0) == rec) {
      Print("  %s", cls);
      while (k++ < 10)
        PutChars(' ');
      Print("%3d", StkAsmDocClassPages(cls));
      if (!(++n & 3))
        Print("\n");
    }
    rec = StkAsmDocNext(rec);
  }
  if (n & 3)
    Print("\n");
  Print("  p FAMILY works through one; p is the next instruction in it\n");
}

U0 AsmReplPage(U8 *rec)
{
  //One page, short enough to stay below the panes on a 25-line screen (AsmDoc's does not):
  //the spellings, the operands, what it does, a few lines to type.
  U8 *end = StkAsmDocPageNext(rec);
  U8 *r = rec;
  U8 *ex;
  I64 i, k = 0, n = 0;
  while (r && r != end) {
    StkAsmDocField(r, 0);
    if (k + StrLen(stk_asm_doc_buf) + 2 > ASM_REPL_P_NAMES)
      break;
    for (i = 0; stk_asm_doc_buf[i]; i++)
      asm_repl_p_names[k++] = stk_asm_doc_buf[i];
    asm_repl_p_names[k++] = ' ';
    r = StkAsmDocNext(r);
  }
  asm_repl_p_names[k] = 0;
  StkAsmDocWrap(asm_repl_p_names, stk_asm_doc_cols);
  StkAsmDocWrap(StkAsmDocField(rec, 1), stk_asm_doc_cols);
  StkAsmDocWrap(StkAsmDocField(rec, 6), stk_asm_doc_cols);
  //one example of each spelling before a second of any
  for (i = 1; i <= 3; i++) {
    r = rec;
    while (r && r != end && n < ASM_REPL_P_EX) {
      StkAsmDocField(r, 0);
      ex = StkAsmDocFind(arch_asm_ex_raw, stk_asm_doc_buf);
      if (ex && *StkAsmDocField(ex, i)) {
        Print("  e.g. %s\n", stk_asm_doc_buf);
        n++;
      }
      r = StkAsmDocNext(r);
    }
  }
  if (!n) {
    //nothing to type: the table says why (hlt would stop the machine)
    StkAsmDocField(rec, 0);
    ex = StkAsmDocFind(arch_asm_ex_raw, stk_asm_doc_buf);
    if (ex) {
      Print("  do not type it here:\n");
      StkAsmDocWrap(StkAsmDocField(ex, 4), stk_asm_doc_cols);
    }
  }
}

U0 AsmReplPractise(U8 *arg)
{
  //p [CLASS]: work through a family. Each `p` shows one instruction; the person types it and
  //watches the registers.
  I64 k = 0, n;
  U8 *rec;
  arg = AsmReplSkip(arg);
  if (*arg) {
    while (arg[k] && arg[k] != ' ' && arg[k] != '\t' && k < ASM_REPL_P_CLASS - 1) {
      asm_repl_p_class[k] = arg[k];
      k++;
    }
    asm_repl_p_class[k] = 0;
    asm_repl_p_i = 0;
    if (!StkAsmDocClassPages(asm_repl_p_class)) {
      Print("  p: no family '%s'\n", asm_repl_p_class);
      asm_repl_p_class[0] = 0;
    }
  }
  if (!asm_repl_p_class[0]) {
    AsmReplClasses;
    return;
  }
  n = StkAsmDocClassPages(asm_repl_p_class);
  rec = StkAsmDocClassNth(asm_repl_p_class, asm_repl_p_i);
  if (!rec) {
    Print("  that is all %d of %s -- p lists the families\n", n, asm_repl_p_class);
    asm_repl_p_class[0] = 0;
    return;
  }
  asm_repl_p_i++;
  Print("-- %s %d of %d: %s\n", asm_repl_p_class, asm_repl_p_i, n, StkAsmDocField(rec, 5));
  AsmReplPage(rec);
}

U0 AsmReplHelp()
{
  Print("  Type one %s instruction per line; it runs on this CPU and the registers it\n", ASM_STK_ISA);
  Print("  changed are printed. Registers carry from line to line.\n");
  Print("    r            all registers\n");
  Print("    d [ADDR [N]] dump N bytes (default 64) at ADDR (hex, or a register name);\n");
  Print("                 no ADDR: %s, which points at %d bytes of scratch memory\n", AsmReplName(ASM_STK_SCRATCH_SLOT), ASM_STK_SCRATCH_SZ);
  Print("    u [WHERE [N]] disassemble N instructions (hex; 10, or what fits) at a function's\n");
  Print("                 name, a register or a hex address; then u goes on from there\n");
  Print("    t WHERE [ARG..] call a function (t Foo 5) and stop before its first instruction;\n");
  Print("                 t on its own runs one instruction and shows the next\n");
  Print("    n            as t, but it does not stop inside a call: the call runs to its end\n");
  Print("    list         the instruction forms this assembler knows\n");
  Print("    doc MN       what instruction MN does\n");
  Print("    p [FAMILY]   practise a family of instructions (p alu), then p for the next one;\n");
  Print("                 p on its own lists the families\n");
  Print("    reset        zero the registers\n");
  Print("    wheels off   run lines bare: one that halts or loops takes the machine with it\n");
  Print("    wheels on    stop such a line after a second and come back here (the default)\n");
  Print("    q            back to the HolyC prompt\n");
  Print("  Up/Down recall lines, Tab completes a mnemonic or a family, Ctrl-U clears the line.\n");
  if (asm_ui_on) {
    Print("  Full screen: d ADDR points the memory pane at ADDR (a register name: it follows that\n");
    Print("  register); r redraws.\n");
  }
}

U0 AsmRepl(I64 ui = -1)
{
  //Switch the prompt to asm lines (the loop reads asm_repl_on after this line returns). ui: 0 =
  //plain, 1 = full screen even if the terminal does not say how big it is, -1 = ask it.
  AsmConInstall;
  if (!asm_repl_booted) {
    AsmReplNamesSplit;
    AsmReplReset;
  }
  asm_repl_want = ui;
  asm_repl_on = 1;
  asm_repl_enter = 1;
}

U0 AsmReplEnter()
{
  //The loop's first act in asm mode. Not done in AsmRepl itself: that runs inside a HolyC line's
  //fault recovery point. There is ONE such point, and painting the memory pane arms and disarms
  //it, so the rest of that line would run unprotected.
  asm_repl_enter = 0;
  AsmUiOpen(asm_repl_want);
  Print("asm REPL on %s: one instruction per line; ? for help, q to leave.\n", ASM_STK_ISA);
  Print("%s points at scratch memory (%X); %s is a stack of its own.\n", AsmReplName(ASM_STK_SCRATCH_SLOT), asm_stk_ctx[ASM_STK_SCRATCH_SLOT], AsmReplName(ASM_STK_SP_SLOT));
}

U0 AsmReplDump(U8 *arg)
{
  //d [ADDR [N]]: N bytes at ADDR, sixteen to a line. A fault reading them comes back here.
  I64 a, n = 64;
  arg = AsmReplSkip(arg);
  if (!*arg)
    a = asm_stk_ctx[ASM_STK_SCRATCH_SLOT];
  else if (!(arg = AsmReplNum(arg, &a))) {
    Print("  d: want an address (hex) or a register name\n");
    return;
  } else {
    arg = AsmReplSkip(arg);
    if (*arg && !AsmReplNum(arg, &n)) {
      Print("  d: want a byte count (hex)\n");
      return;
    }
  }
  if (n > 0x400)
    n = 0x400;
  asm_repl_d_addr = a;
  asm_repl_d_n = n;
  if (RVTrapRecoverArm) {
    RVTrapRecoverDisarm;
    Print("\n  d: cannot read %X (%s)\n", RVTrapRecoverTval, AsmStkCauseName(RVTrapRecoverCause));
    return;
  }
  for (asm_repl_d_i = 0; asm_repl_d_i < asm_repl_d_n; asm_repl_d_i++) {
    if (!(asm_repl_d_i & 15))
      Print("  %08X:", asm_repl_d_addr + asm_repl_d_i);
    Print(" %02X", asm_repl_d_addr(U8 *)[asm_repl_d_i]);
    if ((asm_repl_d_i & 15) == 15 || asm_repl_d_i == asm_repl_d_n - 1)
      Print("\n");
  }
  RVTrapRecoverDisarm;
}

U0 AsmReplStep(U8 *line)
{
  //Run one instruction and print what it changed. The line goes through the guest assembler
  //on its own first, so a line it refuses gets the assembler's one-line reason and not the
  //compiler's error report about the wrapper block.
  I64 i, n;
  U8 err[256], *code = AsmTextBlock(line, 1, &n, err);
  if (!code) {
    Print("  ? %s\n", err);
    return;
  }
  Free(code);
  for (i = 0; i < ASM_STK_SLOTS; i++)
    asm_repl_prev[i] = asm_stk_ctx[i];
  asm_stk_quiet = 1;
  AsmStkStep(line);
  asm_stk_quiet = 0;
  if (asm_stk_status == ASM_STK_REFUSED) {
    Print("  ? the %s assembler does not know that line (try: list, doc MNEMONIC)\n", ASM_STK_ISA);
    return;
  }
  if (asm_stk_status == ASM_STK_FAULT) {
    AsmConFresh;
    Print("  FAULT %X: %s -- registers as before the line\n", asm_stk_cause, AsmStkCauseName(asm_stk_cause));
    return;
  }
  AsmReplChanged;
}

U0 AsmReplWheels(U8 *arg)
{
  //wheels [on|off]: whether a line that never ends is stopped (asm_stk_wheels, StkAsmStep.HC).
  arg = AsmReplSkip(arg);
  if (AsmReplWord(arg, "on"))
    asm_stk_wheels = 1;
  else if (AsmReplWord(arg, "off"))
    asm_stk_wheels = 0;
  else if (*arg) {
    Print("  wheels: want on or off\n");
    return;
  }
  if (asm_stk_wheels)
    Print("  training wheels on: a line that halts or loops is stopped after a second\n");
  else
    Print("  training wheels off: a line that halts or loops takes the machine with it\n");
}

U0 AsmReplLine(U8 *line)
{
  //One line in asm mode: a command, or an instruction.
  line = AsmReplSkip(line);
  if (!*line)
    return;
  if (AsmReplWord(line, "q") || AsmReplWord(line, "quit")) {
    asm_repl_on = 0;
    AsmUiClose;
    Print("  back to HolyC (AsmRepl; returns, with the registers kept)\n");
  } else if (AsmReplWord(line, "?") || AsmReplWord(line, "help"))
    AsmReplHelp;
  else if (AsmReplWord(line, "r")) {
    if (asm_ui_on)
      AsmUiRedraw;
    else
      AsmReplRegs;
  } else if (AsmReplWord(line, "d")) {
    if (!asm_ui_on || !AsmUiMemAt(line + 1))
      AsmReplDump(line + 1);
  } else if (AsmReplWord(line, "u"))
    AsmDisCmd(line + 1);
  else if (AsmReplWord(line, "t"))
    AsmTraceCmd(line + 1);
  else if (AsmReplWord(line, "n"))
    AsmTraceCmd(line + 1, TRUE);
  else if (AsmReplWord(line, "list"))
    AsmList;
  else if (AsmReplWord(line, "doc"))
    AsmDoc(AsmReplSkip(line + 3));
  else if (AsmReplWord(line, "p"))
    AsmReplPractise(line + 1);
  else if (AsmReplWord(line, "wheels"))
    AsmReplWheels(line + 6);
  else if (AsmReplWord(line, "reset")) {
    AsmReplReset;
    if (!asm_ui_on)
      AsmReplRegs;
  } else
    AsmReplStep(line);
  if (asm_ui_on)
    AsmUiAfterLine;
}

I64 StkAsmReplPubs()
{
  //Plant AsmRepl at the prompt. Returns the number planted (1).
  I64 n0 = bs_pubs_planted;
  BSPub("U0 AsmRepl(I64 ui=-1)", &AsmRepl);
  return bs_pubs_planted - n0;
}
