// ASP (Kernel/Arch/riscv/): the RISC-V half of the console's debugger, moved verbatim from
// Kernel/RVWinSerial.HC and included there in place. What another arm provides here, under the
// same names, is its own: mcause names and decoding, GPR names x0..x31, the `regs` and `csrs`
// dumps, Reg("name") and the deliberate `fault`. Nothing in this file is ISA-neutral.
//
// Names other files call: RVWinMcauseName (RVDbgView), RVWinSerialRegs, RVWinSerialCsrs, Reg,
// RVWinSerialFault (RVWinSerial's command dispatch). The RV prefixes are kept for this move.
// Mirror of bootstrap/seed/csr.hc McauseCauseName — Kernel has no seed include.
U8 *RVWinMcauseName(I64 v)
{
  I64 intr, code;
  intr = (v >> 63) & 1;
  code = v & 0x7FFFFFFFFFFFFFFF;
  if (intr) {
    if (code == 3)
      return "machine soft interrupt";
    if (code == 7)
      return "machine timer interrupt";
    if (code == 11)
      return "machine external interrupt";
    if (code == 1)
      return "supervisor soft interrupt";
    if (code == 5)
      return "supervisor timer interrupt";
    if (code == 9)
      return "supervisor external interrupt";
    return "interrupt";
  }
  if (code == 0)
    return "insn address misaligned";
  if (code == 1)
    return "insn access fault";
  if (code == 2)
    return "illegal instruction";
  if (code == 3)
    return "breakpoint";
  if (code == 4)
    return "load address misaligned";
  if (code == 5)
    return "load access fault";
  if (code == 6)
    return "store address misaligned";
  if (code == 7)
    return "store access fault";
  if (code == 8)
    return "ecall from U-mode";
  if (code == 9)
    return "ecall from S-mode";
  if (code == 11)
    return "ecall from M-mode";
  if (code == 12)
    return "insn page fault";
  if (code == 13)
    return "load page fault";
  if (code == 15)
    return "store page fault";
  return "exception";
}

U0 RVWinMcausePrint(I64 v, I64 mepc)
{
  I64 intr, code;
  U8 *name;
  // Idle / no fault snap: mcause=0 is still "insn address misaligned" in the
  // ISA table, but printing that at Regs; is misleading — say none.
  if (!v && !mepc) {
    Print("     mcause=0x0  (none — no fault snap)\n");
    return;
  }
  if (v < 0) {
    // Bit 63 set: the last trap was an interrupt (UART RX / timer), not a fault.
    Print("     mcause=0x%X  (none — no fault snap) [last trap: interrupt %d]\n", v, v & 0xFF);
    return;
  }
  intr = (v >> 63) & 1;
  code = v & 0x7FFFFFFFFFFFFFFF;
  name = RVWinMcauseName(v);
  if (intr)
    Print("     mcause=0x%X  Interrupt code=%d (%s)\n", v, code, name);
  else
    Print("     mcause=0x%X  Exception code=%d (%s)\n", v, code, name);
}
// RVWinRegsSnapOnly / RVWinRegsRestoreOnly moved to Kernel/Arch/riscv/ArchRegs.HC (the ASP).
I64 RVWinRegGprDigit(U8 *s)
{
  I64 n;
  if (!s || !*s)
    return -1;
  n = 0;
  while (*s >= '0' && *s <= '9') {
    n = n * 10 + (*s - '0');
    s++;
  }
  if (*s)
    return -1;
  return n;
}

I64 RVWinRegGprIndex(U8 *name)
{
  I64 n;
  U8 *p;
  U8 c0;
  if (!name || !*name)
    return -1;
  if ((name[0] == 'x' || name[0] == 'X') && name[1] >= '0' && name[1] <= '9') {
    n = 0;
    p = name + 1;
    while (*p >= '0' && *p <= '9') {
      n = n * 10 + (*p - '0');
      p++;
    }
    if (!*p && n >= 0 && n < 32)
      return n;
    return -1;
  }
  if ((name[0] == 'R' || name[0] == 'r') && (name[1] == 'E' || name[1] == 'e') && (name[2] == 'G' || name[2] == 'g')) {
    p = name + 3;
    if (*p == '_')
      p++;
    name = p;
    if (!*name)
      return -1;
  }
  if (!StrICmp(name, "zero"))
    return REG_ZERO;
  if (!StrICmp(name, "ra"))
    return REG_RA;
  if (!StrICmp(name, "sp"))
    return REG_SP;
  if (!StrICmp(name, "gp"))
    return REG_GP;
  if (!StrICmp(name, "tp"))
    return REG_TP;
  if (!StrICmp(name, "fp") || !StrICmp(name, "s0"))
    return REG_FP;
  if (!StrICmp(name, "s1"))
    return REG_S1;
  c0 = name[0];
  if (c0 >= 'A' && c0 <= 'Z')
    c0 += 32;
  if (c0 == 't' && name[1]) {
    n = RVWinRegGprDigit(name + 1);
    if (n >= 0 && n <= 2)
      return REG_T0 + n;
    if (n >= 3 && n <= 6)
      return REG_T3 + (n - 3);
  }
  if (c0 == 'a' && name[1]) {
    n = RVWinRegGprDigit(name + 1);
    if (n >= 0 && n <= 7)
      return REG_A0 + n;
  }
  if (c0 == 's' && name[1]) {
    n = RVWinRegGprDigit(name + 1);
    if (n == 0 || n == 1)
      return REG_S0 + n;
    if (n >= 2 && n <= 11)
      return REG_S2 + (n - 2);
  }
  return -1;
}

U0 RVWinRegGprLine(I64 i, I64 v)
{
  if (i == 1)
    Print("  x01/ra = 0x%X\n", v);
  else if (i == 2)
    Print("  x02/sp = 0x%X\n", v);
  else if (i == 3)
    Print("  x03/gp = 0x%X\n", v);
  else if (i == 4)
    Print("  x04/tp = 0x%X\n", v);
  else if (i == 5)
    Print("  x05/t0 = 0x%X\n", v);
  else if (i == 6)
    Print("  x06/t1 = 0x%X\n", v);
  else if (i == 7)
    Print("  x07/t2 = 0x%X\n", v);
  else if (i == 8)
    Print("  x08/s0 = 0x%X\n", v);
  else if (i == 9)
    Print("  x09/s1 = 0x%X\n", v);
  else if (i == 10)
    Print("  x10/a0 = 0x%X\n", v);
  else if (i == 11)
    Print("  x11/a1 = 0x%X\n", v);
  else if (i == 12)
    Print("  x12/a2 = 0x%X\n", v);
  else if (i == 13)
    Print("  x13/a3 = 0x%X\n", v);
  else if (i == 14)
    Print("  x14/a4 = 0x%X\n", v);
  else if (i == 15)
    Print("  x15/a5 = 0x%X\n", v);
  else if (i == 16)
    Print("  x16/a6 = 0x%X\n", v);
  else if (i == 17)
    Print("  x17/a7 = 0x%X\n", v);
  else if (i == 18)
    Print("  x18/s2 = 0x%X\n", v);
  else if (i == 19)
    Print("  x19/s3 = 0x%X\n", v);
  else if (i == 20)
    Print("  x20/s4 = 0x%X\n", v);
  else if (i == 21)
    Print("  x21/s5 = 0x%X\n", v);
  else if (i == 22)
    Print("  x22/s6 = 0x%X\n", v);
  else if (i == 23)
    Print("  x23/s7 = 0x%X\n", v);
  else if (i == 24)
    Print("  x24/s8 = 0x%X\n", v);
  else if (i == 25)
    Print("  x25/s9 = 0x%X\n", v);
  else if (i == 26)
    Print("  x26/s10 = 0x%X\n", v);
  else if (i == 27)
    Print("  x27/s11 = 0x%X\n", v);
  else if (i == 28)
    Print("  x28/t3 = 0x%X\n", v);
  else if (i == 29)
    Print("  x29/t4 = 0x%X\n", v);
  else if (i == 30)
    Print("  x30/t5 = 0x%X\n", v);
  else if (i == 31)
    Print("  x31/t6 = 0x%X\n", v);
  else
    Print("  x%d = 0x%X\n", i, v);
}

U0 RVWinSerialRegs()
{
  I64 cause, mepc, i, v;
  RVWinRegsSnapOnly;
  Print("GPRs (soft snap @ stub entry):\n");
  for (i = 1; i < 32; i++) {
    v = *(I64 *)(MEM_REGS_SNAP + i * 8);
    RVWinRegGprLine(i, v);
  }
  cause = RVWinCsrrMcause();
  mepc = RVWinCsrrMepc();
  Print("regs mstatus=0x%X mie=0x%X mip=0x%X\n", RVWinCsrrMstatus(), RVWinCsrrMie(), RVWinCsrrMip());
  Print("     mepc=0x%X mtval=0x%X sp=0x%X\n", mepc, RVWinCsrrMtval(), GetRSP());
  RVWinMcausePrint(cause, mepc);
  Print("(Fault snap: UART crash> after RVCrashMonInit + fault.)\n");
  RVWinRegsRestoreOnly;
}
// `csrs` — machine/supervisor CSR dump. Direct, like `regs`: no ExePutS JIT in the path, so it
// still works when the compiler is the thing being debugged. Reading a CSR the platform does not
// implement traps, and the REPL's fault recovery now catches that and returns to the prompt
// rather than wedging, so an unimplemented row costs one line instead of the session.
U0 RVWinSerialCsrs()
{
  I64 mc, me;
  Print("Machine:\n");
  Print("  mstatus  =0x%016X  misa   =0x%016X\n", RVWinCsrrMstatus(), RVWinCsrrMisa());
  Print("  mie      =0x%016X  mip    =0x%016X\n", RVWinCsrrMie(), RVWinCsrrMip());
  Print("  mtvec    =0x%016X  mscratch=0x%016X\n", RVWinCsrrMtvec(), RVWinCsrrMscratch());
  Print("  mepc     =0x%016X  mcause =0x%016X\n", RVWinCsrrMepc(), RVWinCsrrMcause());
  Print("  mtval    =0x%016X  mhartid=0x%016X\n", RVWinCsrrMtval(), RVWinCsrrMhartid());
  Print("  medeleg  =0x%016X  mideleg=0x%016X\n", RVWinCsrrMedeleg(), RVWinCsrrMideleg());
  Print("  mcounteren=0x%016X\n", RVWinCsrrMcounteren());
  Print("Supervisor:\n");
  Print("  sstatus  =0x%016X  satp   =0x%016X\n", RVWinCsrrSstatus(), RVWinCsrrSatp());
  Print("  sie      =0x%016X  sip    =0x%016X\n", RVWinCsrrSie(), RVWinCsrrSip());
  Print("  stvec    =0x%016X  sepc   =0x%016X\n", RVWinCsrrStvec(), RVWinCsrrSepc());
  Print("  scause   =0x%016X  stval  =0x%016X\n", RVWinCsrrScause(), RVWinCsrrStval());
  Print("Counters:\n");
  Print("  cycle    =0x%016X  time   =0x%016X\n", RVWinCsrrCycle(), RVWinCsrrTime());
  Print("  instret  =0x%016X\n", RVWinCsrrInstret());
  // Hoisted, not RVWinMcausePrint(RVWinCsrrMcause(), RVWinCsrrMepc()): nested calls in the
  // argument list of a NON-variadic callee wedged here (the same nesting inside the variadic
  // Print()s above is fine, so the two arg paths differ).
  mc = RVWinCsrrMcause();
  me = RVWinCsrrMepc();
  RVWinMcausePrint(mc, me);
}

public I64 Reg(U8 *name)
{
  I64 v, gi;
  if (!name)
    return -1;
  gi = RVWinRegGprIndex(name);
  if (gi >= 0) {
    RVWinRegsSnapOnly;
    v = *(I64 *)(MEM_REGS_SNAP + gi * 8);
    Print("Reg(\"%s\")=0x%X\n", name, v);
    return v;
  }
  if (!StrICmp(name, "mstatus")) {
    v = RVWinCsrrMstatus();
    Print("Reg(\"%s\")=0x%X\n", name, v);
    return v;
  }
  if (!StrICmp(name, "mie")) {
    v = RVWinCsrrMie();
    Print("Reg(\"%s\")=0x%X\n", name, v);
    return v;
  }
  if (!StrICmp(name, "mip")) {
    v = RVWinCsrrMip();
    Print("Reg(\"%s\")=0x%X\n", name, v);
    return v;
  }
  if (!StrICmp(name, "mepc")) {
    v = RVWinCsrrMepc();
    Print("Reg(\"%s\")=0x%X\n", name, v);
    return v;
  }
  if (!StrICmp(name, "mcause")) {
    v = RVWinCsrrMcause();
    Print("Reg(\"%s\")=0x%X\n", name, v);
    return v;
  }
  if (!StrICmp(name, "mtval")) {
    v = RVWinCsrrMtval();
    Print("Reg(\"%s\")=0x%X\n", name, v);
    return v;
  }
  Print("Reg(\"%s\"): unknown (try a0/sp/ra/xN or mstatus/mie/mip/mepc/mcause/mtval)\n", name);
  return -1;
}

U0 RVWinSerialFault()
{
  // Soft RX must not drain HW FIFO during fault Print — host CrashMon reads
  // LSR/RBR directly (go/q would land in the soft ring and be invisible).
  RVUartSoftOn(0);
  Print("RVWinSerial: deliberate fault → UART crash>\n");
  RVWinSerialFaultAsm();
  RVUartSoftOn(1);
}
