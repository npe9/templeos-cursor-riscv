// ASP (Kernel/Arch/riscv/): software breakpoints, moved verbatim from Kernel/RVDisasm.HC and
// included there in place. Planting one writes this ISA's EBREAK (and fence.i) over code, so
// another arm provides its own under the same names (Kernel/Arch/ArchBp.HH), or none.
// ---- Breakpoints: Bp(addr) plants EBREAK; the trap returns to the prompt (recovery) with a
// symbolized report and every breakpoint restored (stock Bp/BpClr shape; no Step yet). ----
#define RV_BP_MAX 16
I64 rv_bp_addr[RV_BP_MAX];
I64 rv_bp_orig[RV_BP_MAX];
I64 rv_bp_n;
// RVBpFence (fence.i after planting/restoring an EBREAK) is in Kernel/Arch/riscv/ArchUtils.HC, the ASP.
I64 RVBpFind(I64 addr)
{
  I64 i;
  for (i = 0; i < rv_bp_n; i++)
    if (rv_bp_addr[i] == addr)
      return i;
  return -1;
}

U0 RVBpSymPrint(I64 addr)
{
  U8 *nm = RVDisSymName(addr);
  if (nm)
    Print(" <%s+0x%X>", nm, addr - RVDisSymBase(addr));
}

U0 RVBpList()
{
  I64 i;
  if (!rv_bp_n)
    Print("Bp: none\n");
  for (i = 0; i < rv_bp_n; i++) {
    Print("Bp #%d %08X", i, rv_bp_addr[i]);
    RVBpSymPrint(rv_bp_addr[i]);
    Print("\n");
  }
}

I64 RVBp(I64 addr = 0)
{
  //Bp(addr): set a breakpoint (EBREAK) at a code address; Bp() lists. Returns count.
  if (!addr) {
    RVBpList;
    return rv_bp_n;
  }
  if (addr & 1 || !RVWinSerialInRam(addr)) {
    Print("Bp: bad code address %08X\n", addr);
    return -1;
  }
  if (RVBpFind(addr) >= 0)
    return rv_bp_n;
  if (rv_bp_n >= RV_BP_MAX) {
    Print("Bp: table full (%d)\n", RV_BP_MAX);
    return -1;
  }
  rv_bp_addr[rv_bp_n] = addr;
  rv_bp_orig[rv_bp_n] = *(U32 *)addr;
  rv_bp_n++;
  *(U32 *)addr = 0x00100073;
  // ebreak (4 bytes: a compressed insn there loses its neighbor until restore)
  RVBpFence;
  Print("Bp set at %08X", addr);
  RVBpSymPrint(addr);
  Print("\n");
  return rv_bp_n;
}

I64 RVBpClr(I64 addr = 0)
{
  //BpClr(addr): restore one breakpoint; BpClr() restores all. Returns remaining count.
  I64 i, j;
  for (i = rv_bp_n - 1; i >= 0; i--) {
    if (addr && rv_bp_addr[i] != addr)
      continue;
    *(U32 *)rv_bp_addr[i] = rv_bp_orig[i];
    for (j = i; j < rv_bp_n - 1; j++) {
      rv_bp_addr[j] = rv_bp_addr[j + 1];
      rv_bp_orig[j] = rv_bp_orig[j + 1];
    }
    rv_bp_n--;
  }
  RVBpFence;
  return rv_bp_n;
}

U0 RVBpRestoreAll()
{
  RVBpClr(0);
}
