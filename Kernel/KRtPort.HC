// HolyC bodies for the ISA-NEUTRAL names the C runtime fills on rv64 (bootstrap/holy_rt.h), so
// an image for another ISA needs no C runtime for them (K3 of docs/SELF_HOST_PER_ISA.md 5.3).
// The per-ISA halves (the context switches, the trap vector) are in Kernel/Arch/<isa>/; this
// file uses only GetTSC (the board timer), the CTask list and the board UART.
//
// Included by a kernel project AFTER KernelCore.PRJ. Kernel_RV.PRJ does not include it: rv64
// has interrupts and preemption, so its bodies are others (Arch/riscv/ArchTrap.HC, Drv/RVUartIrq.HC).
//
// The `_extern` names (Yield = _YIELD, TaskEndNow = _TASK_END_NOW, SaveExceptRegs =
// _SAVE_EXCEPT_REGS, FarCall32 = _FAR_CALL32) are declared long before this file. The host
// compiler binds such an alias when its label's body arrives later (BindForwardAliases in
// host/parser.c), so the calls already compiled reach these bodies, not the loader's stub.
// --- The jiffy clock: 0 until RVJiffiesInit, then GetTSC / ticks-per-jiffy, so it advances
// whether anyone polls it or not. RVKMain passes CONFIG_TIMEBASE_FREQ / 1000 (1 ms jiffies).
I64 rt_jiffy_div = 0;
I64 RVJiffies()
{
  if (!rt_jiffy_div)
    return 0;
  return GetTSC / rt_jiffy_div;
}

I64 RVJiffiesInit(I64 ticks_per_jiffy)
{
  rt_jiffy_div = ticks_per_jiffy;
  return 0;
}
// --- The kernel Yield: round robin over Fs->next_task, the shape of Sched.HC _YIELD. Before
// RVYieldInit names the Fs slot it returns at once, so single-task code runs unchanged.
CTask **rt_fs_slot = NULL;
I64 RVYieldInit(CTask **fs_slot)
{
  rt_fs_slot = fs_slot;
  return 0;
}

Bool RtTaskRunnable(CTask *t)
{
  //Sched.HC's skip conditions: killed, suspended, awaiting a message, or asleep.
  if (t->task_flags & ((1 << TASKf_KILL_TASK) | (1 << TASKf_SUSPENDED) | (1 << TASKf_AWAITING_MSG)))
    return FALSE;
  if (rt_jiffy_div && t->wake_jiffy > RVJiffies)
    return FALSE;
  return TRUE;
}

U0 _YIELD()
{
  //No timer interrupt yet: when nothing at all is runnable this spins until a sleeper wakes.
  CTask *cur, *nxt;
  if (!rt_fs_slot || !*rt_fs_slot)
    return;
  cur = *rt_fs_slot;
  while (TRUE) {
    nxt = cur->next_task;
    while (nxt != cur && !RtTaskRunnable(nxt))
      nxt = nxt->next_task;
    if (nxt != cur)
      break;
    if (RtTaskRunnable(cur))
      return;
  }
  *rt_fs_slot = nxt;
  RVCtxSw(&cur->rsp, &nxt->rsp);
}

U0 _TASK_END_NOW()
{
  //What the rv64 runtime does too: the task-kill path is not ported, so say so and stop.
  Print("[TaskEndNow]\n");
  while (TRUE)
    ;
}

U0 _SAVE_EXCEPT_REGS(CExcept *t)
{
  //Every throw calls this. The rv64 runtime's is a no-op too: try/catch unwinds through the
  //CExcept frame's own saved state, not through these registers.
  no_warn t;
}
// --- The UART input the REPL reads. POLLED: no interrupt controller is driven yet, so there
// is no receive ring, and Ctrl-C cannot interrupt an evaluation that never polls. That is a
// real gap (SELF_HOST_PER_ISA 5.3), not a feature: RVUartIrqInit answers -1 to say so.
I64 RVUartGetBuffered()
{
  return RVUartTryGet;
}

I64 RVUartIrqInit()
{
  return -1;
}

I64 RVUartIrqOff()
{
  return 0;
}
// --- Names that must never be reached on this ISA. A missing one compiles clean and jumps
// to address 0 (an undefined import), so each gets a body that names itself and stops.
U0 RtNotOnThisIsa(U8 *name)
{
  Print("\nKPANIC: %s is not available on this ISA\n", name);
  while (TRUE)
    ;
}

Bool _FAR_CALL32(U0 (*fp_addr)())
{
  //x86 real-mode PCI BIOS call (PCIBIOS.HC).
  no_warn fp_addr;
  RtNotOnThisIsa("FarCall32");
  return FALSE;
}

I64 RVSifiveGemRd(I64 a)
{
  no_warn a;
  RtNotOnThisIsa("RVSifiveGemRd");
  return 0;
}

I64 RVVirtioPciIsrReg(I64 a)
{
  no_warn a;
  RtNotOnThisIsa("RVVirtioPciIsrReg");
  return 0;
}
// --- The 9P share (BlkDev/FileSys9P_RV.HC, neutral) calls the virtio-9p driver, which only
// Kernel_RV.PRJ includes. No P: drive is ever mounted here, so FSt_9P never dispatches to these.
I64 Virtio9pReadPath(U8 *path, U8 *buf, I64 cap)
{
  no_warn path, buf, cap;
  RtNotOnThisIsa("Virtio9pReadPath");
  return -1;
}

U0 Virtio9pNormSharePath(U8 *path, U8 *out, I64 cap)
{
  no_warn path, out, cap;
  RtNotOnThisIsa("Virtio9pNormSharePath");
}

CDirEntry *Virtio9pFilesFindMask(U8 *dir, U8 *mask, I64 fuf_flags)
{
  no_warn dir, mask, fuf_flags;
  RtNotOnThisIsa("Virtio9pFilesFindMask");
  return NULL;
}
// --- Job.HC's JOBT_EXE_STR syncs a SEPARATELY loaded Compiler.BIN with this task (rv64's
// Compiler/RVExePubs.HC). The compiler of a stack-arm image is in the image, so there is
// nothing to sync: no-ops, not stops, since a real job reaches them.
U0 RVAotLibSync(I64 fs, I64 gs)
{
  no_warn fs, gs;
}

U0 RVCmpWireAsmHash()
{
}

// The stack back end's run-time cells (Compiler/BackStk.HC BSTaskReg, BSTry). A module the guest
// compiler writes imports them BY NAME, so they are the kernel's, and a guest-written kernel finds
// its own. bs_try_top heads the try chain in every image. bs_fs_slot and bs_gs_slot are Fs and Gs
// in a GUEST-written module: there every Fs/Gs and `&Fs` goes through them. A host-built image has
// its own Fs and Gs and never reads these two; a module Loaded into it gets &Fs as bs_fs_slot
// (StkPubs.HC BSRtNames).
I64 bs_try_top = 0;
CTask *bs_fs_slot = NULL;
CCPU *bs_gs_slot = NULL;

I64 KTryTop()
{
  //The try chain's head, for KExcept.HC's throw, which comes before this file.
  return bs_try_top;
}
