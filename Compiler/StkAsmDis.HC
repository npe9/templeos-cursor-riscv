// StkAsmDis.HC -- `u` (disassemble), `t` (trace) and `n` (trace, over calls) at `asm> ` on the stack
// arms (x86-64, arm64, m68k). ISA-NEUTRAL. rv64 has `u` and `t` in Kernel/RVAsmReplUi.HC.
//
// THE ARM'S HALF, two files under Kernel/Arch/<isa>/:
//   ArchAsmDis.HC    I64 ArchDis(I64 pc, U8 *dst): decode the bytes at asm_dis_buf, which came from
//                    pc. Writes the text and returns the length; 0 = not an instruction it knows.
//                    The text is this arm's assembler syntax, with a branch or a PC-relative
//                    operand as the ADDRESS it reaches. That address, or an immediate that may be
//                    a function's, also goes to asm_dis_target, for the name after the line.
//   ArchAsmTrace.HC  the single step: AsmTraceEnterText/AsmTraceTrapText (the code that goes in and
//                    the debug exception that comes out), AsmTraceArm/AsmTraceDisarm (the vector),
//                    AsmTraceCall (arguments and a return address), AsmTraceResult; for `n`,
//                    AsmTraceCalled (was that a call?) and AsmTraceRetSet (where it returns to).
//
// TRACE IS THE CPU'S OWN SINGLE STEP (m68k T1, x86-64 TF, arm64 MDSCR_EL1.SS), and the instruction
// runs where it lies: a branch, a call and a PC-relative operand need no special case, and what
// runs does not depend on the disassembler. Between two steps the registers live in asm_stk_ctx,
// so `r`, `d`, the panes and an ordinary asm line see and may change them.
// `n` IS `t`, AND A CALL IT STEPS INTO RUNS TO ITS END AT FULL SPEED. What the instruction did says
// whether it was a call: it left the address after itself where a return looks for it. That address
// becomes asm_trace_land's, the tail of a stepped line's wrapper (AsmStkWrap), which stores the
// registers and comes back here. Nothing is written into the code, and a recursive callee's inner
// returns are its own. The callee runs under the timer and the recovery point, as a typed line does.
// If it faults or never ends, the trace is back at the call, and `t` goes in to see why.
// LIMITS. A callee that never returns but throws past the call ends in a FAULT too, and one whose
// recursion outgrows the stepper's stack writes over what lies below it, as a typed call would.
// Of the status register only the condition codes are carried from step to step: an
// interrupt mask the code sets is gone at the next one. On arm64 an exclusive pair (ldaxr/stlxr)
// never succeeds when stepped, as the exception between them clears the monitor.
//
// Gate: tests/scripts/check_stk_asm_dis.py (GNU as and objdump judge the text), in the kernel smoke.
// Include after AsmReplNum (Compiler/StkAsmRepl.HC includes it).
#define ASM_DIS_BYTES 24
#define ASM_DIS_LINES 10
//fewer when the panes leave less room than that, the typed line and the next prompt (AsmDisCmd)
#define ASM_DIS_TEXT 160
#define ASM_TRACE_STK_CALL 2048
//what `n` wants free before it runs a call whole: Print takes 1.6 KB
U8 asm_dis_buf[ASM_DIS_BYTES];
I64 asm_dis_n = 0, asm_dis_i = 0, asm_dis_addr = 0;
//how many of asm_dis_buf's bytes could be read, and from where; global for the fault path
I64 asm_dis_target = -1, asm_dis_next = 0, asm_dis_valid = 0;
#include "/Kernel/Arch/Target/ArchAsmDis"
I64 asm_trace_pc = 0, asm_trace_on = 0, asm_trace_sp = 0;
I64 asm_trace_frame[8];
//[0] is the PC, in and out; the rest is the arm's
I64 asm_trace_stop[2];
//trapping instructions; the traced function returns to them, and reaching them ends the trace
I64 asm_trace_land = 0, asm_trace_pc0 = 0, asm_trace_epc = 0;
I64 asm_trace_keep[ASM_STK_SLOTS_MAX];
//`n`: the landing, and the call's address and registers, which a fault inside it goes back to; and where
//it faulted
U8 *asm_trace_enter = NULL;
U8 *asm_trace_trap = NULL;
#include "/Kernel/Arch/Target/ArchAsmTrace"
CHashFun *AsmDisFunAt(I64 addr)
{
  //The function that starts at addr, or NULL.
  CHashTable *t = Fs->hash_table;
  CHashFun *f;
  I64 i;
  while (t) {
    for (i = 0; i <= t->mask; i++) {
      f = t->body[i];
      while (f) {
        if (f->type & HTT_FUN && f->exe_addr == addr && !Bt(&f->flags, Cf_EXTERN))
          return f;
        f = f->next;
      }
    }
    t = t->next;
  }
  return NULL;
}

U0 AsmDisFetch(I64 addr)
{
  //Read the bytes at addr; a fault leaves the ones before it.
  asm_dis_addr = addr;
  asm_dis_n = 0;
  if (RVTrapRecoverArm) {
    RVTrapRecoverDisarm;
    return;
  }
  for (asm_dis_i = 0; asm_dis_i < ASM_DIS_BYTES; asm_dis_i++) {
    asm_dis_buf[asm_dis_i] = asm_dis_addr(U8 *)[asm_dis_i];
    asm_dis_n = asm_dis_i + 1;
  }
  RVTrapRecoverDisarm;
}

I64 AsmDisLine(I64 addr)
{
  //Print one instruction: address, bytes, text, and the name of a function it refers to. Returns
  //its length, 0 if the address cannot be read. What is no instruction is printed as data.
  U8 text[ASM_DIS_TEXT];
  CHashFun *f;
  I64 i, n;
  AsmDisFetch(addr);
  if (asm_dis_n < ASM_DIS_UNIT) {
    Print("  cannot read %X (%s)\n", addr, AsmStkCauseName(RVTrapRecoverCause));
    return 0;
  }
  asm_dis_target = -1;
  text[0] = 0;
  n = ArchDis(addr, text);
  if (!n || n > asm_dis_n) {
    n = ASM_DIS_UNIT;
    StrPrint(text, ".byte 0x%02X", asm_dis_buf[0]);
    for (i = 1; i < n; i++)
      CatPrint(text, ",0x%02X", asm_dis_buf[i]);
    asm_dis_target = -1;
  }
  Print("  %08X: ", addr);
  for (i = 0; i < n; i++)
    Print("%02X", asm_dis_buf[i]);
  for (; i < ASM_DIS_PAD; i++)
    Print("  ");
  Print(" %s", text);
  if (asm_dis_target >= 0 && (f = AsmDisFunAt(asm_dis_target)))
    Print("  <%s>", f->str);
  Print("\n");
  return n;
}

U8 *AsmDisWhere(U8 *s, I64 *_a, CHashFun **_f)
{
  //A function's name, a register's, or a hex address. Returns past it; NULL after saying why not.
  U8 name[64];
  U8 *e;
  CHashFun *f;
  I64 k = 0;
  *_f = NULL;
  while (s[k] && s[k] != ' ' && s[k] != '\t' && k < 63) {
    name[k] = s[k];
    k++;
  }
  name[k] = 0;
  f = HashFind(name, Fs->hash_table, HTT_FUN);
  if (f) {
    if (Bt(&f->flags, Cf_EXTERN) || !f->exe_addr) {
      Print("  %s has no code here\n", name);
      return NULL;
    }
    *_f = f;
    *_a = f->exe_addr;
    return s + k;
  }
  e = AsmReplNum(s, _a);
  if (e && e == s + k)
    return e;
  Print("  no function, register or hex address '%s'\n", name);
  return NULL;
}

U0 AsmDisCmd(U8 *arg)
{
  //u [WHERE [N]]: N instructions (hex) at WHERE; on its own, the next ones.
  I64 a = asm_dis_next, n = ASM_DIS_LINES, k;
  CHashFun *f = NULL;
  U8 *e;
  k = rv_vt_term_rows - asm_ui_rows - 2;
  if (asm_ui_on && k < n)
    n = k;
  arg = AsmReplSkip(arg);
  if (*arg) {
    arg = AsmDisWhere(arg, &a, &f);
    if (!arg)
      return;
    arg = AsmReplSkip(arg);
    if (*arg) {
      e = AsmReplNum(arg, &n);
      if (!e || *AsmReplSkip(e)) {
        Print("  u: want a number of instructions (hex)\n");
        return;
      }
    }
  } else if (!asm_dis_valid) {
    Print("  u: want a function's name, a register or a hex address\n");
    return;
  }
  while (n-- > 0) {
    k = AsmDisLine(a);
    if (!k)
      break;
    a += k;
  }
  asm_dis_next = a;
  asm_dis_valid = 1;
}

U8 *AsmTraceCode(U8 *text)
{
  //Assemble one of the arm's two routines into memory of its own.
  U8 err[256];
  I64 n;
  U8 *code = AsmTextBlock(text, 1, &n, err);
  if (!code) {
    Print("  t: %s\n", err);
    return NULL;
  }
  AsmTracePatch(code, n);
  BSACodeDone(code, n);
  return code;
}

Bool AsmTraceReady()
{
  //Build the two routines, once.
  U8 *text;
  if (asm_trace_enter && asm_trace_trap)
    return TRUE;
  text = MAlloc(8192);
  AsmTraceEnterText(text);
  asm_trace_enter = AsmTraceCode(text);
  AsmTraceTrapText(text);
  asm_trace_trap = AsmTraceCode(text);
  Free(text);
  BSATrapFill(asm_trace_stop, sizeof(asm_trace_stop));
  BSACodeDone(asm_trace_stop, sizeof(asm_trace_stop));
  return asm_trace_enter && asm_trace_trap;
}

Bool AsmTraceLandReady()
{
  //Build the landing, once: the wrapper of an empty line, from the line on.
  U8 *text;
  if (asm_trace_land)
    return TRUE;
  text = MAlloc(8192);
  AsmStkWrap(text, "_AsmTraceLand", "", 0);
  ExePutS(text);
  Free(text);
  if (HashFind("_AsmTraceLand", Fs->hash_table, HTT_FUN))
    asm_trace_land = ExePutS("&_AsmTraceLand;") + ASM_STK_LINE_OFF;
  return asm_trace_land != 0;
}

U0 AsmTraceStep()
{
  //Run the instruction at asm_trace_pc under the CPU's single step. asm_stk_status as AsmStkStep.
  asm_stk_n++;
  asm_trace_frame[0] = asm_trace_pc;
  asm_stk_addr = asm_trace_enter;
  asm_stk_quiet = 1;
  AsmTraceArm(TRUE);
  AsmStkRun;
  AsmTraceDisarm;
  asm_stk_quiet = 0;
  if (asm_stk_status == ASM_STK_OK)
    asm_trace_pc = asm_trace_frame[0];
}

U0 AsmTraceOver()
{
  //AsmTraceStep, and if that was a call, the rest of it.
  I64 i, ret;
  asm_trace_epc = 0;
  asm_trace_pc0 = asm_trace_pc;
  MemCpy(asm_trace_keep, asm_stk_ctx, sizeof(asm_stk_ctx));
  if (!AsmTraceLandReady) {
    Print("  n: no landing for a call: this is a t\n");
    AsmTraceStep;
    return;
  }
  AsmTraceStep;
  if (asm_stk_status != ASM_STK_OK)
    return;
  ret = AsmTraceCalled(asm_trace_pc0, asm_trace_keep[ASM_STK_SP_SLOT]);
  if (!ret)
    return;
  i = asm_stk_ctx[ASM_STK_SP_SLOT] - asm_stk_stack(I64);
  if (asm_stk_wheels && i >= 0 && i < ASM_TRACE_STK_CALL) {
    Print("  %d bytes of stack are left, too few to run a call at full speed: this is a t\n", i);
    return;
  }
  AsmTraceRetSet(asm_trace_land);
  asm_trace_frame[0] = asm_trace_pc;
  asm_stk_addr = asm_trace_enter;
  asm_stk_quiet = 1;
  AsmTraceArm(FALSE);
  AsmStkRun;
  AsmTraceDisarm;
  asm_stk_quiet = 0;
  if (asm_stk_status == ASM_STK_OK) {
    asm_trace_pc = ret;
    //a register the callee returned through (x30, m68k %a1) holds the landing
    for (i = 0; i < ASM_STK_SLOTS; i++)
      if (asm_stk_ctx[i] == asm_trace_land)
        asm_stk_ctx[i] = ret;
  } else {
    asm_trace_epc = RVTrapRecoverEpc;
    asm_trace_pc = asm_trace_pc0;
    MemCpy(asm_stk_ctx, asm_trace_keep, sizeof(asm_stk_ctx));
  }
}

U0 AsmTraceEnd()
{
  //However a trace ends, the stepper has its stack pointer back, or each one would leave less stack.
  if (asm_trace_on)
    asm_stk_ctx[ASM_STK_SP_SLOT] = asm_trace_sp;
  asm_trace_on = 0;
}

U0 AsmTraceNext()
{
  //Show the instruction the next `t` runs, or end the trace.
  if (asm_trace_pc == &asm_trace_stop) {
    AsmTraceEnd;
    Print("  returned %X\n", AsmTraceResult);
    return;
  }
  if (!AsmDisLine(asm_trace_pc))
    AsmTraceEnd;
}

U0 AsmTraceCmd(U8 *arg, Bool over = FALSE)
{
  //t WHERE [ARGS]: call WHERE and stop before its first instruction. t: run one instruction.
  //n (over): run one instruction, and all of a call.
  I64 a, i, n = 0, want = 0, args[ASM_TRACE_ARGS];
  CHashFun *f;
  arg = AsmReplSkip(arg);
  for (i = 0; i < ASM_STK_SLOTS; i++)
    asm_repl_prev[i] = asm_stk_ctx[i];
  if (over && *arg) {
    Print("  n takes nothing after it; t WHERE starts a trace\n");
    return;
  }
  if (*arg) {
    arg = AsmDisWhere(arg, &a, &f);
    if (!arg)
      return;
    for (i = 0; i < ASM_TRACE_ARGS; i++)
      args[i] = 0;
    arg = AsmReplSkip(arg);
    while (*arg) {
      if (n == ASM_TRACE_ARGS) {
        Print("  t passes at most %d arguments: the rest are left off\n", ASM_TRACE_ARGS);
        break;
      }
      arg = AsmReplNum(arg, &args[n]);
      if (!arg || *arg && *arg != ' ' && *arg != '\t') {
        Print("  t: arguments are hex numbers or register names\n");
        return;
      }
      n++;
      arg = AsmReplSkip(arg);
    }
    if (f && asm_stk_wheels) {
      //m68k finds its arguments by how many there are, so a call passes exactly the function's; with
      //the wheels off it passes what was typed
      want = BSPubArgs(f);
      if (n > want)
        Print("  %s takes %d argument(s): the rest are left off (`wheels off` passes them)\n", f->str, want);
      if (want > ASM_TRACE_ARGS) {
        Print("  %s takes %d arguments and t passes only %d\n", f->str, want, ASM_TRACE_ARGS);
        want = ASM_TRACE_ARGS;
      }
      n = want;
    }
    if (!AsmTraceReady)
      return;
    AsmTraceEnd;
    asm_trace_sp = asm_stk_ctx[ASM_STK_SP_SLOT];
    AsmTraceCall(args, n, &asm_trace_stop);
    asm_trace_pc = a;
    asm_trace_on = 1;
    Print("  t runs the instruction shown and shows the next; n does not stop inside a call\n");
    AsmTraceNext;
    return;
  }
  if (!asm_trace_on) {
    if (over)
      Print("  n goes on with a trace: t and a function's name start one\n");
    else
      Print("  t: want a function's name (and its arguments, in hex) or an address\n");
    return;
  }
  a = asm_stk_ctx[ASM_STK_SP_SLOT] - asm_stk_stack(I64);
  //below the stack too: one instruction can make a frame bigger than what is left
  if (-0x10000 <= a < ASM_TRACE_STK_MIN) {
    Print("  t: the stepper's stack (%d bytes) is full; the trace ends here\n", ASM_STK_STACK_SZ);
    AsmTraceEnd;
    return;
  }
  asm_trace_epc = 0;
  if (over)
    AsmTraceOver;
  else
    AsmTraceStep;
  if (asm_stk_status == ASM_STK_FAULT) {
    AsmConFresh;
    Print("  FAULT %X: %s -- registers as before it\n", asm_stk_cause, AsmStkCauseName(asm_stk_cause));
    if (asm_trace_epc) {
      Print("  inside the call, at\n");
      AsmDisLine(asm_trace_epc);
      Print("  back at the call (t goes into it)\n");
    }
  } else
    AsmReplChanged;
  AsmTraceNext;
}
