// K3 (docs/SELF_HOST_PER_ISA.md 5.3), ISA-NEUTRAL: the kernel's runtime is the image's own. The
// names the C runtime fills on rv64 come from the image: the trap vector and fault recovery
// (Kernel/Arch/<isa>/ArchTrap.HC), the context switches (ArchTask.HC), and Yield, the jiffy
// clock and UART input (Kernel/KRtPort.HC). main()'s return is the ORACLE line; the smoke
// requires K3_PASS and "K3: fails=0".
//
// The arm's unit (tests/<arm>/kernel_k3.hc) defines, before including this file:
//   K3_ARCH              the ISA's name for the banner
//   K3_UNMAPPED          an address the harness leaves unmapped (a translation fault)
//   KUp()                the kernel bring-up (K2's hook)
//   KTrapVecCheck()      0 if the installed trap vector is this image's
//   KBreak()             raise the ISA's breakpoint-class exception
//   KBreakOk(cause,epc)  the recovered cause/pc are KBreak's
//   KFaultOk(cause,tval) the recovered cause/address are a read of K3_UNMAPPED
//   KTrapTaken()         exceptions the image's vector has taken
//   KTrapArmed()         whether recovery is still armed
//
// K3_CTRL_NO_ARM (the control unit) skips the RVTrapRecoverArm before the first fault, so the
// fault must reach the image's panic path and print KTRAP. Each exec harness has a vector of
// its own that prints "TRAP", so a KTRAP line says the kernel's vector caught it and an
// unarmed fault was not quietly recovered.
#define K3_PASS 0x4B33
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
  I64 fails = 0, j0, j1, t0;
  KUp;
  Print("TempleOS/%s K3: the runtime is the image's own\n", K3_ARCH);
  // 1. The trap vector is this image's.
  RVTrapInit;
  if (KTrapVecCheck)
    fails |= 1;
  // 2. A breakpoint while armed comes back as a second return of 1, with KBreak's cause and pc.
  if (!K3_ARM_FIRST || !RVTrapRecoverArm) {
    KBreak;
    fails |= 2;
  } else if (!KBreakOk(RVTrapRecoverCause, RVTrapRecoverEpc))
    fails |= 4;
  Print("brk: cause=%X epc=%X\n", RVTrapRecoverCause, RVTrapRecoverEpc);
  // 3. A read of an unmapped address, recovered a second time: the first recovery left the
  // state it restored usable.
  if (!RVTrapRecoverArm) {
    K3Peek(K3_UNMAPPED);
    fails |= 8;
  } else if (!KFaultOk(RVTrapRecoverCause, RVTrapRecoverTval))
    fails |= 16;
  Print("fault: cause=%X tval=%X ra=%X\n", RVTrapRecoverCause, RVTrapRecoverTval, RVTrapRecoverRa);
  // Exactly two exceptions so far, and recovery disarmed itself.
  if (KTrapTaken != 2 || KTrapArmed)
    fails |= 32;
  // 4. The jiffy clock: 0 before init, then 1 ms ticks of the board timer.
  if (RVJiffies)
    fails |= 64;
  RVJiffiesInit(CONFIG_TIMEBASE_FREQ / 1000);
  // t0 BEFORE j0: j0 >= t0/div, so reaching j0+3 takes more than 2 jiffies of TSC after t0
  // whenever the CPU is taken away. Read the other way round (j0 then t0), a pause of 2 ms
  // between the two reads (on TCG the TSC follows host time) let the loop end soon after t0,
  // and the check went red on x86 under load and once solo (a 3 ms pause injected there gave
  // fails=80; the same pause after t0 in this order passes).
  t0 = GetTSC;
  j0 = RVJiffies;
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
  I64 c = 0;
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
