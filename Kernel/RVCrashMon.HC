// The UART crash monitor: what an unrecovered fault, or `crash` at the prompt, drops into. It was
// HolyCrashMonEnter in the C runtime (bootstrap/holy_rt.h). It talks to the UART itself
// (RVUartRawGet/RawPut): the soft ring and the RX interrupt are what may have just broken, and a
// driver call that drains the FIFO into that ring would eat the commands typed here.
// tests/scripts/run_kernel_win_serial_smoke.sh and tools/guest/hc.py match these strings.
#ifndef RV_CRASH_MON_HC
#define RV_CRASH_MON_HC
extern U8 *McauseCauseName(I64 v);
I64 rv_crash_mon_on = 0; // off: an unrecovered fault is skipped in silence
I64 rv_crash_cause = 0, rv_crash_epc = 0, rv_crash_tval = 0;
I64 rv_trap_ra = 0, rv_trap_sp = 0, rv_trap_fp = 0; // the interrupted code's, set by ArchTrap.HC
U0 RVCrashPutS(U8 *s)
{
  while (*s)
    RVUartRawPut (*s++);
}

U0 RVCrashHex(I64 v, I64 digits = 16)
{
  I64 d;
  while (--digits >= 0) {
    d = (v >> (digits * 4)) & 15;
    if (d < 10)
      RVUartRawPut('0' + d);
    else
      RVUartRawPut('a' + d - 10);
  }
}

Bool RVCrashInRam(I64 a)
{
  return CONFIG_DRAM_BASE <= a < CONFIG_DRAM_BASE + CONFIG_DRAM_SIZE;
}

Bool RVCrashInCode(I64 a)
{
  //Code is linked below the heap. A heap address is not code, or every pointer on a stack would look
  //like a caller; so a function compiled at the prompt does not show either.
  return !(a & 1) && CONFIG_DRAM_BASE <= a < the_heap(I64);
}

U0 RVCrashCause()
{
  U8 *kind = " Exception code=";
  I64 code = rv_crash_cause & 0x7FFFFFFFFFFFFFFF;
  if (rv_crash_cause < 0)
    kind = " Interrupt code=";
  RVCrashPutS("mcause=");
  RVCrashHex(rv_crash_cause);
  RVCrashPutS(kind);
  if (code >= 10)
    RVUartRawPut('0' + code / 10 % 10);
  RVUartRawPut('0' + code % 10);
  RVCrashPutS(" (");
  RVCrashPutS(McauseCauseName(rv_crash_cause));
  RVCrashPutS(")\nmepc=");
  RVCrashHex(rv_crash_epc);
  RVCrashPutS(" mtval=");
  RVCrashHex(rv_crash_tval);
  RVCrashPutS("\n");
}

U0 RVCrashInsn(U8 *label)
{
  U32 *at = rv_crash_epc;
  I64 insn;
  if (rv_crash_epc & 3)
    return;
  insn = *at;
  RVCrashPutS(label);
  RVCrashHex(insn);
  if (!insn)
    RVCrashPutS(" (0: often a jump to null or to freed code)");
  else if (!(insn >> 16))
    RVCrashPutS(" (halfword: a jump into data?)");
  RVCrashPutS("\n");
}

U0 RVCrashBt()
{
  //#0 is mepc and #1 is ra at the trap: the caller, if the faulting function had not saved ra yet. The
  //rest is every stack word that looks like a code address, old ones included: the frame sizes this
  //compiler makes differ, so there is no chain to walk.
  I64 *p = rv_trap_sp;
  I64 hits = 0, i, n;
  RVCrashPutS("bt (mepc + trap-frozen ra, then conservative stack scan)\n");
  if (RVCrashInCode(rv_crash_epc)) {
    RVCrashPutS("  #0 ");
    RVCrashHex(rv_crash_epc);
    RVCrashPutS("\n");
    RVCrashInsn("  insn=");
  } else {
    RVCrashPutS("  (mepc not in code range)\n  mepc=");
    RVCrashHex(rv_crash_epc);
    RVCrashPutS("\n");
  }
  if (rv_trap_ra) {
    RVCrashPutS("  #1 ");
    RVCrashHex(rv_trap_ra);
    if (RVCrashInCode(rv_trap_ra))
      RVCrashPutS("  <- ra at trap (caller, if the faulting fn is a leaf)\n");
    else
      RVCrashPutS("  (ra not in code range)\n");
  }
  if (!rv_trap_sp || (rv_trap_sp & 7) || rv_trap_fp <= rv_trap_sp)
    return;
  n = (rv_trap_fp - rv_trap_sp) / 8;
  if (n > 512)
    n = 512;
  RVCrashPutS("  -- stack scan (may include stale frames) --\n");
  for (i = 0; i < n && hits < 12; i++)
    if (RVCrashInCode(p[i])) {
      RVCrashPutS("     ");
      RVCrashHex(p[i]);
      RVCrashPutS("\n");
      hits++;
    }
  if (!hits)
    RVCrashPutS("     (none)\n");
}
I64 rv_crash_on_demand = 0;
I64 RVCrashGetC()
{
  //After a fault, the bare device. The `crash` command comes from a working prompt, and what was typed
  //ahead of the monitor is already in the rings.
  if (rv_crash_on_demand)
    return RVUartTryGet;
  return RVUartRawGet;
}

U0 RVCrashGets(U8 *buf, I64 max)
{
  I64 n = 0, ch;
  while (n < max - 1) {
    while ((ch = RVCrashGetC) < 0)
      ;
    if (ch == '\r' || ch == '\n') {
      RVUartRawPut('\n');
      break;
    }
    if (ch == 3) {
      RVCrashPutS("^C\n");
      n = 0;
      break;
    }
    if (ch == 8 || ch == 127) {
      if (n > 0) {
        n--;
        RVUartRawPut(8);
        RVUartRawPut(' ');
        RVUartRawPut(8);
      }
    } else if (32 <= ch < 127) {
      buf[n++] = ch;
      RVUartRawPut(ch);
    }
  }
  buf[n] = 0;
}

U8 *RVCrashArg(U8 *p)
{
  //Past this word and the blanks after it.
  while (*p && *p != ' ' && *p != '\t')
    p++;
  while (*p == ' ' || *p == '\t')
    p++;
  return p;
}

Bool RVCrashCmd(U8 *line, U8 *cmd)
{
  while (*cmd && *line == *cmd) {
    line++;
    cmd++;
  }
  return !*cmd && (!*line || *line == ' ' || *line == '\t');
}

U0 RVCrashMd(I64 addr, I64 n)
{
  U8 *p = addr;
  I64 i;
  if (!RVCrashInRam(addr) || n <= 0) {
    RVCrashPutS("md: bad addr/len\n");
    return;
  }
  if (n > 0x1000)
    n = 0x1000;
  for (i = 0; i < n; i++) {
    if (!(i & 15)) {
      RVCrashHex(addr + i);
      RVUartRawPut(':');
    }
    RVUartRawPut(' ');
    RVCrashHex(p[i], 2);
    if ((i & 15) == 15 || i == n - 1)
      RVUartRawPut('\n');
  }
}

U0 RVCrashMw(I64 addr, I64 val)
{
  I64 *p = addr;
  if (!RVCrashInRam(addr)) {
    RVCrashPutS("mw: bad addr\n");
    return;
  }
  *p = val;
  RVCrashPutS("mw ok\n");
}

U0 RVCrashMonEnter(I64 cause, I64 epc, I64 tval)
{
  U8 line[128];
  U8 *arg;
  U8 *arg2;
  I64 n;
  rv_crash_cause = cause;
  rv_crash_epc = epc;
  rv_crash_tval = tval;
  RVCrashPutS("\n*** UART crash dump (FB/Win serial)\n");
  RVCrashCause;
  if (RVCrashInCode(epc))
    RVCrashInsn("insn@mepc=");
  else if (epc & 1)
    RVCrashPutS("mepc odd: a misaligned PC or a corrupt return\n");
  RVCrashPutS("crash> cmds: md mw regs bt dump go reboot help\n");
  while (TRUE) {
    RVCrashPutS("crash> ");
    RVCrashGets(line, 128);
    arg = RVCrashArg(line);
    arg2 = RVCrashArg(arg);
    if (RVCrashCmd(line, "go") || RVCrashCmd(line, "c")) {
      RVCrashPutS("crash: leave monitor\n");
      return;
    }
    if (RVCrashCmd(line, "reboot") || RVCrashCmd(line, "reset")) {
      RVCrashPutS("crash: reboot (halt)\n");
      while (TRUE)
        ;
    }
    if (RVCrashCmd(line, "help") || RVCrashCmd(line, "?"))
      RVCrashPutS("md ADDR [N]  mw ADDR VAL  regs  bt  dump  go  reboot\n");
    else if (RVCrashCmd(line, "regs") || RVCrashCmd(line, "dump"))
      RVCrashCause;
    else if (RVCrashCmd(line, "bt"))
      RVCrashBt;
    else if (RVCrashCmd(line, "md")) {
      n = 64;
      if (*arg2)
        n = Str2I64(arg2);
      RVCrashMd(Str2I64(arg), n);
    } else if (RVCrashCmd(line, "mw"))
      RVCrashMw(Str2I64(arg), Str2I64(arg2));
    else if (*line)
      RVCrashPutS("?\n");
  }
}

U0 RVCrashMonInit()
{
  rv_crash_mon_on = 1;
  RVTrapInit;
}

U0 RVCrashMon()
{
  //On demand. The cause shown is the last trap's.
  rv_crash_mon_on = 1;
  rv_crash_on_demand = 1;
  RVCrashMonEnter(RVWinCsrrMcause, RVWinCsrrMepc, RVWinCsrrMtval);
  rv_crash_on_demand = 0;
}
#endif
