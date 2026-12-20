// ASP (Kernel/Arch/riscv/): the kernel Yield() for rv64. Kernel/Sched.HC has only an x86 asm{} body,
// which every compiler for this ISA drops; until 2026-12-19 the C runtime's HolyYield stood in
// (bootstrap/holy_rt.h), and a kernel the guest compiles has no C runtime. It does what HolyYield does.
// The other arms have theirs in Kernel/KRtPort.HC, over their own ArchTask.HC.
// The timer's preemption (RVPreemptReal, ArchTrap.HC) calls this same Yield.
#ifndef ARCH_RISCV_YIELD_HC
#define ARCH_RISCV_YIELD_HC
// _RV_YIELD_SW(from, to): push s0..s11 and ra, store sp in *from, take sp from *to and unwind. The
// frame is the one RVKFixSpawnFrame (KTask.HC) plants, so a new task starts at its entry. mstatus.MIE
// (0x300, bit 3) goes on last, when Fs and sp name the same task: a timer tick between the two would
// save one task's sp in the other.
asm {
	_RV_YIELD_SW::
	addi	sp,sp,-104
	sd	s0,0(sp)
	sd	s1,8(sp)
	sd	s2,16(sp)
	sd	s3,24(sp)
	sd	s4,32(sp)
	sd	s5,40(sp)
	sd	s6,48(sp)
	sd	s7,56(sp)
	sd	s8,64(sp)
	sd	s9,72(sp)
	sd	s10,80(sp)
	sd	s11,88(sp)
	sd	ra,96(sp)
	sd	sp,0(a0)
	ld	sp,0(a1)
	ld	s0,0(sp)
	ld	s1,8(sp)
	ld	s2,16(sp)
	ld	s3,24(sp)
	ld	s4,32(sp)
	ld	s5,40(sp)
	ld	s6,48(sp)
	ld	s7,56(sp)
	ld	s8,64(sp)
	ld	s9,72(sp)
	ld	s10,80(sp)
	ld	s11,88(sp)
	ld	ra,96(sp)
	addi	sp,sp,104
	csrsi	0x300,8
	ret
	_RV_YIELD_IRQ_OFF::
	csrci	0x300,8
	ret
	_RV_YIELD_IRQ_ON::
	csrsi	0x300,8
	ret
}
_extern _RV_YIELD_SW U0 RVYieldSw(I64 *from, I64 *to);
_extern _RV_YIELD_IRQ_OFF U0 RVYieldIrqOff();
_extern _RV_YIELD_IRQ_ON U0 RVYieldIrqOn();
I64 rv_jiffy_div = 0; // clock ticks in a jiffy, 0 until RVJiffiesInit
CTask **rv_fs_slot = NULL;
I64 RVYieldInit(CTask **fs_slot)
{
  //Where the current-task pointer is. Without this call Yield uses this image's own Fs.
  rv_fs_slot = fs_slot;
  return 0;
}

I64 RVJiffiesInit(I64 ticks_per_jiffy)
{
  rv_jiffy_div = ticks_per_jiffy;
  return 0;
}

I64 RVJiffies()
{
  //It follows the board's clock, so it advances whether or not anyone polls it.
  if (!rv_jiffy_div)
    return 0;
  return GetTSC / rv_jiffy_div;
}

Bool RVYieldRunnable(CTask *t)
{
  //Sched.HC's skip conditions: killed, suspended, awaiting a message, or asleep.
  if (t->task_flags & ((1 << TASKf_KILL_TASK) | (1 << TASKf_SUSPENDED) | (1 << TASKf_AWAITING_MSG)))
    return FALSE;
  if (rv_jiffy_div)
    return t->wake_jiffy <= RVJiffies;
  return t->wake_jiffy <= GetTSC / (CONFIG_TIMEBASE_FREQ / 1000);
}

U0 Yield()
{
  //Give the CPU to the next runnable task. Returns at once while there is no task ring yet.
  CTask **slot = rv_fs_slot;
  CTask *cur;
  CTask *nxt;
  I64 t0;
  if (!slot)
    slot = &Fs;
  cur = *slot;
  if (!cur || !cur->next_task)
    return;
  while (TRUE) {
    nxt = cur->next_task;
    while (nxt != cur && !RVYieldRunnable(nxt))
      nxt = nxt->next_task;
    if (nxt != cur)
      break;
    if (RVYieldRunnable(cur)) {
      RVYieldIrqOn;
      return;
    }
    // Nobody can run: wait for a sleeper, with no timer tick to switch from here.
    RVYieldIrqOff;
    t0 = GetTSC;
    while (GetTSC - t0 < 1000)
      ;
  }
  RVYieldIrqOff;
  *slot = nxt;
  RVYieldSw(&cur->rsp, &nxt->rsp);
}
#endif
