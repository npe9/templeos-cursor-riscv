/* THE HALT STATEMENT'S BYTES, for xchg-atomic-check's `hlt` suite. Kernel/KUtilsPortable.HC's
 * SysHlt is `HLT;` and nothing else, and no value row can run it: wfi/hlt/stop would sleep the
 * harness forever. tests/x86/exec/x_sysops.hc says HLT has no row at all, so a DEAD HLT, or HLT
 * swapped for INT, passed every gate. This file is compiled, disassembled and counted, never
 * run: one halt instruction per `HLT;` below on each arm --
 *   rv64/rv32 wfi | x86-64 hlt | arm64 wfi | arm32 wfi | m68k stop
 * and the control (each `HLT;` rewritten to `PAUSE;`) must count zero.
 *
 * The three shapes are the bare body SysHlt has, a conditional one, and one inside a loop. */
I64 g_h;
U0 HaltBare()
{
  HLT;
}

U0 HaltIf()
{
  if (g_h)
    HLT;
}

U0 HaltLoop()
{
  while (g_h--)
    HLT;
}

I64 main()
{
  return g_h;
}
