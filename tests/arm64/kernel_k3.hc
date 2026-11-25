// K3 (docs/SELF_HOST_PER_ISA.md 5.3): the AArch64 kernel's runtime is its own. The names the
// C runtime fills on rv64 come from the image: the exception vector and fault recovery
// (Kernel/Arch/arm64/ArchTrap.HC), the context switches (ArchTask.HC), and Yield, the jiffy
// clock and UART input (Kernel/KRtPort.HC). main()'s return is the ORACLE line; the smoke
// requires K3_PASS and "K3: fails=0".
//
// K3_CTRL_NO_ARM (the control unit) skips the RVTrapRecoverArm before the first fault, so the
// fault must reach ArmTrapPanic through THIS image's vector and print KTRAP. The exec harness
// has a vector of its own that prints "TRAP", so a KTRAP line says the kernel's vector caught
// it and an unarmed fault was not quietly recovered.
#include "kernel_up.hc"
#define K3_PASS 0x4B33
// A fault address in the 39-bit VA range that the harness's 4 GiB identity map leaves
// unmapped: a translation fault at EL1, with FAR = this address.
#define K3_UNMAPPED 0x4000000000
asm {
	ArmBrk::
	ISA arm64;
	brk #0
	ret
}
_extern ArmBrk U0 ArmBrk();
I64 k3_peek_sink;
U0 K3Peek(I64 *p)
{
  k3_peek_sink = *p;
}
// RVSpawn / RVYield / RVTaskExit (KBootRV) switch with RVTaskSwitch.
U8 k3_log[16];
I64 k3_n = 0;
U0 K3Log(I64 c)
{
  if (k3_n < 15)
    k3_log[k3_n++] = c;
  k3_log[k3_n] = 0;
}

U0 K3TaskA()
{
  K3Log('A');
  RVYield;
  K3Log('a');
  RVTaskExit;
}

U0 K3TaskB()
{
  K3Log('B');
  RVYield;
  K3Log('b');
  RVTaskExit;
}
// Spawn + the kernel Yield (_YIELD over Fs->next_task) switch with RVCtxSw.
I64 k3_kid = 0;
U0 K3Kid(U8 *data)
{
  no_warn data;
  k3_kid = 1;
  Yield;
  k3_kid = 2;
  while (TRUE)
    Yield;
}
// The control's one difference, as a value: a conditional straddling a brace is what
// holyc-riscv --fmt cannot format (tests/fmt/broken/preproc_straddles_brace.hc).
#ifdef K3_CTRL_NO_ARM
#define K3_ARM_FIRST FALSE
#else
#define K3_ARM_FIRST TRUE
#endif
I64 main()
{
  I64 fails = 0, c, j0, j1, t0;
  Arm64KernelUp;
  Print("TempleOS/AArch64 K3: the runtime is the image's own\n");
  // 1. The vector is this image's, 2 KiB aligned.
  RVTrapInit;
  I64 vbar = ArmGetVbar;
  if (vbar != arm64_trap_state.vec_base || vbar & 2047)
    fails |= 1;
  // 2. A breakpoint while armed comes back as a second return of 1, with ESR's EC = 0x3C.
  if (!K3_ARM_FIRST || !RVTrapRecoverArm) {
    ArmBrk;
    fails |= 2;
  } else if (RVTrapRecoverCause >> 26 != 0x3C)
    fails |= 4;
  Print("brk: esr=%X elr=%X\n", RVTrapRecoverCause, RVTrapRecoverEpc);
  // 3. A data abort on an unmapped address: EC 0x25 (same EL), FAR the address.
  if (!RVTrapRecoverArm) {
    K3Peek(K3_UNMAPPED);
    fails |= 8;
  } else {
    c = RVTrapRecoverCause >> 26;
    if (c != 0x25 || RVTrapRecoverTval != K3_UNMAPPED)
      fails |= 16;
  }
  Print("abort: esr=%X far=%X lr=%X\n", RVTrapRecoverCause, RVTrapRecoverTval, RVTrapRecoverRa);
  // Exactly two exceptions so far, and recovery disarmed itself.
  if (arm64_trap_state.traps != 2 || arm64_trap_state.armed)
    fails |= 32;
  // 4. The jiffy clock: 0 before init, then 1 ms ticks of the board timer.
  if (RVJiffies)
    fails |= 64;
  RVJiffiesInit(CONFIG_TIMEBASE_FREQ / 1000);
  j0 = RVJiffies;
  t0 = GetTSC;
  while ((j1 = RVJiffies) < j0 + 3)
    ;
  if (GetTSC - t0 < 2 * (CONFIG_TIMEBASE_FREQ / 1000))
    fails |= 128;
  Print("jiffies: %d -> %d\n", j0, j1);
  // 5. RVTaskSwitch: two spawned slots and main interleave in round-robin order.
  RVSpawn(&K3TaskA);
  RVSpawn(&K3TaskB);
  RVYield;
  K3Log('M');
  RVYield;
  K3Log('m');
  if (StrCmp(k3_log, "ABMabm"))
    fails |= 256;
  Print("tasks: [%s]\n", k3_log);
  // 6. The kernel Yield over real CTasks (Spawn plants RVCtxSw's frame).
  RVYieldInit(&Fs);
  CTask *kid = Spawn(&K3Kid, NULL, "K3Kid");
  if (!kid)
    fails |= 512;
  Yield;
  if (k3_kid != 1)
    fails |= 1024;
  Yield;
  if (k3_kid != 2 || Fs != adam_task)
    fails |= 2048;
  Print("Yield: kid=%d\n", k3_kid);
  // 7. try/catch: a throw lands in its catch with the thrown code.
  c = 0;
  try {
    throw('K3');
  } catch {
    if (Fs->except_ch == 'K3')
      c = 1;
    Fs->catch_except = TRUE;
  }
  if (!c)
    fails |= 4096;
  Print("K3: fails=%X\n", fails);
  if (fails)
    return fails;
  return K3_PASS;
}
