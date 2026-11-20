// ASP (Kernel/Arch/riscv/): the core clock MEASURED, moved verbatim from Kernel/RVClkUi.HC and
// included there in place. It counts mcycle against the CLINT's mtime, both RISC-V, so another
// arm measures its own way under the same name or leaves it undefined.
// RVClkRdMCycle (csrr mcycle) is in Kernel/Arch/riscv/ArchCsr.HC, the ASP.
// Core clock from first principles: mcycle counts core clocks, the CLINT's mtime counts rtcclk
// at CONFIG_TIMEBASE_FREQ (1 MHz on the FU740, and a number the board documents rather than one
// this port chose). Nothing here depends on the PRCI register map being right.
//
// The first mtime read is thrown away and the loop re-armed on a tick boundary, because at
// 1 MHz against a ~1 GHz core a partial first tick is a whole 0.1% of a short window.
I64 RVClkMeasureCoreHz(I64 ms)
{
  I64 t0, tw, c0, c1, dt, dc, want, spin;
#ifdef CONFIG_HAS_CLINT
  if (ms <= 0)
    ms = 100;
  want = CONFIG_TIMEBASE_FREQ / 1000 * ms;
  if (want <= 0)
    return 0;
  // Both waits are bounded. A stopped mtime is not expected -- it runs off the always-on rtcclk
  // -- but this is a verb typed at a prompt on a board with no debugger attached, and an
  // unbounded spin there costs a reset. Returning 0 makes Clk() say "not available" instead.
  spin = 0;
  t0 = *(I64 *)(CONFIG_CLINT_BASE + CONFIG_CLINT_MTIME_OFF);
  while (*(I64 *)(CONFIG_CLINT_BASE + CONFIG_CLINT_MTIME_OFF) == t0) {
    spin++;
    if (spin > 200000000)
      return 0;
  }
  t0 = *(I64 *)(CONFIG_CLINT_BASE + CONFIG_CLINT_MTIME_OFF);
  c0 = RVClkRdMCycle();
  // The second wait bails to whatever window it got rather than failing: a short measurement is
  // less precise but still true, and the ratio below does not care how long the window was.
  spin = 0;
  while (1) {
    tw = *(I64 *)(CONFIG_CLINT_BASE + CONFIG_CLINT_MTIME_OFF);
    if (tw - t0 >= want)
      break;
    spin++;
    if (spin > 200000000)
      break;
  }
  c1 = RVClkRdMCycle();
  dt = tw - t0;
  dc = c1 - c0;
  if (dt <= 0 || dc <= 0)
    return 0;
  return dc / dt * CONFIG_TIMEBASE_FREQ + (dc % dt) * CONFIG_TIMEBASE_FREQ / dt;
#else
  return 0;
#endif
}
