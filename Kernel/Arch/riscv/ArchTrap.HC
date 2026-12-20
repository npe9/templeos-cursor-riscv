// ASP (Kernel/Arch/riscv/): the machine-mode trap vector, the prompt's fault recovery and the timer
// preemption, in HolyC. They were C (bootstrap/holy_rt.h: HolyTrapVector, HolyPreemptVector,
// HolyRealPreemptVector and the code under them); a kernel compiled on the guest has no C runtime.
// The names share state (the recovery point, the tick count, the hooks), so they move together: an
// image must not take half of them from here and half from the C.
//
// ONE VECTOR. _RV_TRAP_VEC saves every register but sp in a 256-byte frame on the interrupted stack
// (xN at N * 8) and calls RVTrapDispatch(frame), which answers the frame to resume. Resuming another
// frame is the whole of a task switch, and of the return to the prompt after a fault.
//
// THE LITERALS. The two asm bodies must reach a HolyC function, and no form for that assembles on both
// compilers (the guest has no `la`, the host no numeric `jal`). So each loads the address from two
// words after its code, and RVTrapInit writes those words. They are read as two 32-bit halves because
// the code is only 4-aligned and a SiFive U74 traps a misaligned `ld`. RVTrapRecoverArm is therefore
// valid only after RVTrapInit, as on the other arms.
#ifndef ARCH_RISCV_TRAP_HC
#define ARCH_RISCV_TRAP_HC
asm {
	_RV_TRAP_VEC::
	addi	sp,sp,-256
	sd	ra,8(sp)
	sd	gp,24(sp)
	sd	tp,32(sp)
	sd	t0,40(sp)
	sd	t1,48(sp)
	sd	t2,56(sp)
	sd	s0,64(sp)
	sd	s1,72(sp)
	sd	a0,80(sp)
	sd	a1,88(sp)
	sd	a2,96(sp)
	sd	a3,104(sp)
	sd	a4,112(sp)
	sd	a5,120(sp)
	sd	a6,128(sp)
	sd	a7,136(sp)
	sd	s2,144(sp)
	sd	s3,152(sp)
	sd	s4,160(sp)
	sd	s5,168(sp)
	sd	s6,176(sp)
	sd	s7,184(sp)
	sd	s8,192(sp)
	sd	s9,200(sp)
	sd	s10,208(sp)
	sd	s11,216(sp)
	sd	t3,224(sp)
	sd	t4,232(sp)
	sd	t5,240(sp)
	sd	t6,248(sp)
	mv	a0,sp
	auipc	t0,0
	lwu	t1,156(t0)
	lwu	t2,160(t0)
	slli	t2,t2,32
	or	t1,t1,t2
	jalr	t1
	mv	sp,a0
	ld	ra,8(sp)
	ld	gp,24(sp)
	ld	tp,32(sp)
	ld	t0,40(sp)
	ld	t1,48(sp)
	ld	t2,56(sp)
	ld	s0,64(sp)
	ld	s1,72(sp)
	ld	a0,80(sp)
	ld	a1,88(sp)
	ld	a2,96(sp)
	ld	a3,104(sp)
	ld	a4,112(sp)
	ld	a5,120(sp)
	ld	a6,128(sp)
	ld	a7,136(sp)
	ld	s2,144(sp)
	ld	s3,152(sp)
	ld	s4,160(sp)
	ld	s5,168(sp)
	ld	s6,176(sp)
	ld	s7,184(sp)
	ld	s8,192(sp)
	ld	s9,200(sp)
	ld	s10,208(sp)
	ld	s11,216(sp)
	ld	t3,224(sp)
	ld	t4,232(sp)
	ld	t5,240(sp)
	ld	t6,248(sp)
	addi	sp,sp,256
	mret
	_RV_TRAP_VEC_FN::
	nop
	nop
	RVTrapRecoverArm::
	mv	a0,ra
	mv	a1,sp
	mv	a2,s0
	auipc	t0,0
	lwu	t1,24(t0)
	lwu	t2,28(t0)
	slli	t2,t2,32
	or	t1,t1,t2
	jr	t1
	_RV_RECOVER_ARM_FN::
	nop
	nop
	_RV_TRAP_ON::
	fencei
	csrw	0x305,a0
	csrsi	0x300,8
	ret
	_RV_TRAP_LEAVE::
	csrw	0x300,a0
	csrw	0x341,a1
	ret
	_RV_MTIE_ON::
	li	t0,128
	csrs	0x304,t0
	ret
	_RV_FP_SAVE::
	fsd	f0,0(a0)
	fsd	f1,8(a0)
	fsd	f2,16(a0)
	fsd	f3,24(a0)
	fsd	f4,32(a0)
	fsd	f5,40(a0)
	fsd	f6,48(a0)
	fsd	f7,56(a0)
	fsd	f8,64(a0)
	fsd	f9,72(a0)
	fsd	f10,80(a0)
	fsd	f11,88(a0)
	fsd	f12,96(a0)
	fsd	f13,104(a0)
	fsd	f14,112(a0)
	fsd	f15,120(a0)
	fsd	f16,128(a0)
	fsd	f17,136(a0)
	fsd	f18,144(a0)
	fsd	f19,152(a0)
	fsd	f20,160(a0)
	fsd	f21,168(a0)
	fsd	f22,176(a0)
	fsd	f23,184(a0)
	fsd	f24,192(a0)
	fsd	f25,200(a0)
	fsd	f26,208(a0)
	fsd	f27,216(a0)
	fsd	f28,224(a0)
	fsd	f29,232(a0)
	fsd	f30,240(a0)
	fsd	f31,248(a0)
	ret
	_RV_FP_LOAD::
	fld	f0,0(a0)
	fld	f1,8(a0)
	fld	f2,16(a0)
	fld	f3,24(a0)
	fld	f4,32(a0)
	fld	f5,40(a0)
	fld	f6,48(a0)
	fld	f7,56(a0)
	fld	f8,64(a0)
	fld	f9,72(a0)
	fld	f10,80(a0)
	fld	f11,88(a0)
	fld	f12,96(a0)
	fld	f13,104(a0)
	fld	f14,112(a0)
	fld	f15,120(a0)
	fld	f16,128(a0)
	fld	f17,136(a0)
	fld	f18,144(a0)
	fld	f19,152(a0)
	fld	f20,160(a0)
	fld	f21,168(a0)
	fld	f22,176(a0)
	fld	f23,184(a0)
	fld	f24,192(a0)
	fld	f25,200(a0)
	fld	f26,208(a0)
	fld	f27,216(a0)
	fld	f28,224(a0)
	fld	f29,232(a0)
	fld	f30,240(a0)
	fld	f31,248(a0)
	ret
}
_extern _RV_TRAP_VEC U0 RVTrapVec();
_extern _RV_TRAP_VEC_FN U0 RVTrapVecFn();
_extern _RV_RECOVER_ARM_FN U0 RVTrapRecoverArmFn();
_extern _RV_TRAP_ON U0 RVTrapOn(I64 vec);
_extern _RV_TRAP_LEAVE U0 RVTrapLeave(I64 mstatus, I64 mepc);
_extern _RV_MTIE_ON U0 RVTrapMtieOn();
_extern _RV_FP_SAVE U0 RVTrapFpSave(I64 *f);
_extern _RV_FP_LOAD U0 RVTrapFpLoad(I64 *f);
#define RV_TRAP_FRAME  256
#define RV_AUIPC_T0    0x297 // `auipc t0,0`, the word the two literals are measured from
#define RV_MSTATUS_MPP 0x1880 // MPP = M, MPIE = 1
// Where the debugger reads the stopped machine (RVDbgView.HC DBGV_SNAP, RVAsmCtx.HH ASM_CTX). The same
// addresses as bootstrap/seed/trap.hc; 0x87000200/0x208 between them belong to the live backtrace.
#define RV_TRAP_SNAP    0x87000100 // ra t0-t6 a0-a7 sp fp mcause mepc mtval mstatus, ten CSRs
#define RV_TRAP_SNAP_X  0x87000400 // x0..x31 by register number
#define RV_TRAP_SNAP_F  0x87000E00 // f0..f31
#define RV_TRAP_SNAP_FV 0x87000F00 // [0] = the f block is this trap's, [1] = fcsr
// What a machine interrupt does: RVTrapInit's counts ticks, RVPreemptInit's picks the next slot,
// RVPreemptReal's calls the kernel's Yield. The last of the three called decides.
#define RV_TRAP_PLAIN 0
#define RV_TRAP_SLOTS 1
#define RV_TRAP_REAL  2
I64 rv_trap_mode = RV_TRAP_PLAIN;
I64 rv_trap_ticks = 0;
I64 rv_trap_interval = 0;
I64 rv_rec_armed = 0, rv_rec_ra = 0, rv_rec_sp = 0, rv_rec_fp = 0;
I64 rv_rec_cause = 0, rv_rec_epc = 0, rv_rec_tval = 0;
I64 (*rv_trap_dbg_hook)(I64 cause, I64 epc, I64 tval) = NULL;
#include "ArchMisalign.HC"
// --- The slot scheduler: up to eight bare functions sharing the CPU by timer. Slot 0 is the caller.
#define RV_PMAX 8
I64 rv_pfrm[RV_PMAX];
I64 rv_pepc[RV_PMAX];
I64 rv_pdone[RV_PMAX];
I64 rv_pwake[RV_PMAX]; // the tick at which a sleeping slot may run again
I64 rv_pn = 1, rv_pcur = 0;
U0 RVTrapTimerArm()
{
  RVClintSetMtimecmp(RVClintMtime + rv_trap_interval);
}

I64 RVTrapSlotPick(I64 frame, I64 epc)
{
  //Park the running slot and choose the next that may run; its frame. With none, the same slot.
  I64 i;
  rv_pfrm[rv_pcur] = frame;
  rv_pepc[rv_pcur] = epc;
  for (i = 0; i < rv_pn; i++) {
    rv_pcur = (rv_pcur + 1) % rv_pn;
    if (!rv_pdone[rv_pcur] && rv_pwake[rv_pcur] <= rv_trap_ticks)
      break;
  }
  return rv_pfrm[rv_pcur];
}

U0 RVTrapFreeze(I64 *frame)
{
  rv_trap_ra = frame[1];
  rv_trap_sp = frame(I64) + RV_TRAP_FRAME;
  rv_trap_fp = frame[8];
}

U0 RVTrapPublish(I64 *frame, I64 cause, I64 epc, I64 tval, I64 mstatus)
{
  //Copy the stopped machine to where the debugger reads it. mstatus is the value AFTER the trap.
  I64 *leg = RV_TRAP_SNAP;
  I64 *xs = RV_TRAP_SNAP_X;
  I64 *fv = RV_TRAP_SNAP_FV;
  I64 i;
  for (i = 1; i < 32; i++)
    xs[i] = frame[i];
  xs[0] = 0;
  xs[2] = frame(I64) + RV_TRAP_FRAME;
  leg[0] = frame[1];
  for (i = 0; i < 3; i++)
    leg[1 + i] = frame[5 + i];
  for (i = 0; i < 4; i++)
    leg[4 + i] = frame[28 + i];
  for (i = 0; i < 8; i++)
    leg[8 + i] = frame[10 + i];
  leg[16] = xs[2];
  leg[17] = frame[8];
  leg[18] = cause;
  leg[19] = epc;
  leg[20] = tval;
  leg[21] = mstatus;
  // Read here because a read at the prompt answers about the prompt. The order is DBG_I_* in
  // bootstrap/seed/debug.hc, and ten is all that fits below 0x87000200.
  leg[22] = RVWinCsrrMtvec;
  leg[23] = RVWinCsrrMie;
  leg[24] = RVWinCsrrMip;
  leg[25] = RVWinCsrrMisa;
  leg[26] = RVWinCsrrMscratch;
  leg[27] = RVWinCsrrMhartid;
  leg[28] = RVWinCsrrSatp;
  leg[29] = RVWinCsrrMcounteren;
  leg[30] = RVWinCsrrMedeleg;
  leg[31] = RVWinCsrrMideleg;
  // With mstatus.FS off an fsd is an illegal instruction, which here would be a trap loop.
  fv[0] = 0;
  if ((mstatus >> 13) & 3) {
    RVTrapFpSave(RV_TRAP_SNAP_F);
    fv[1] = RVWinCsrrFcsr;
    fv[0] = 1;
  }
}

U0 RVTrapApply(I64 *frame)
{
  //A register edited while the machine was stopped is live when it goes on. x2 is the frame's address.
  I64 *xs = RV_TRAP_SNAP_X;
  I64 i;
  for (i = 1; i < 32; i++)
    if (i != 2)
      frame[i] = xs[i];
}

I64 RVTrapRecoverFrame(I64 *frame)
{
  //The frame that makes RVTrapRecoverArm return a second time, with 1. It ends at the sp saved there,
  //so it can overlap `frame`, which is never above it: copy downwards.
  I64 *to = rv_rec_sp - RV_TRAP_FRAME;
  I64 i;
  for (i = 31; i > 0; i--)
    to[i] = frame[i];
  to[1] = rv_rec_ra;
  to[8] = rv_rec_fp;
  to[10] = 1;
  return to;
}

I64 RVTrapRecover(I64 *frame, I64 cause, I64 epc, I64 tval)
{
  //One shot: a fault in the prompt's own recovery must reach the monitor, not come back here.
  rv_rec_armed = 0;
  rv_rec_cause = cause;
  rv_rec_epc = epc;
  rv_rec_tval = tval;
  return RVTrapRecoverFrame(frame);
}

I64 RVTrapDispatch(I64 *frame)
{
  //Called by _RV_TRAP_VEC with interrupts off. Answers the frame to resume. The three CSRs are read
  //first and two are written back last: Yield can come back with others' values in them, and so does
  //a trap taken in here (a misaligned access on a U74).
  I64 cause = RVWinCsrrMcause;
  I64 epc = RVWinCsrrMepc;
  I64 tval = RVWinCsrrMtval;
  I64 st = RVWinCsrrMstatus;
  I64 res = frame;
  I64 resume;
  if (cause < 0) {
    if ((cause & 0xFF) == 7) {
      rv_trap_ticks++;
      RVTrapTimerArm;
      if (rv_trap_mode == RV_TRAP_REAL)
        Yield;
    } else if ((cause & 0xFF) == 11) {
      RVIrqExternal;
      if (rv_break_req && rv_rec_armed && rv_trap_mode != RV_TRAP_SLOTS) {
        rv_break_req = 0;
        RVTrapFreeze(frame);
        res = RVTrapRecover(frame, -1, 0, 0); // -1 = the user's Ctrl-C, not a trap
        epc = rv_rec_ra;
        st |= RV_MSTATUS_MPP;
      }
    }
    if (rv_trap_mode == RV_TRAP_SLOTS) {
      res = RVTrapSlotPick(frame, epc);
      epc = rv_pepc[rv_pcur];
    }
    RVTrapLeave(st, epc);
    return res;
  }
  if (cause == 4 || cause == 6) {
    resume = RVMisalignEmu(frame, epc, tval);
    if (resume) {
      RVTrapLeave(st, epc + resume);
      return frame;
    }
  }
  RVTrapFreeze(frame);
  RVTrapPublish(frame, cause, epc, tval, st);
  if (rv_trap_dbg_hook) {
    resume = rv_trap_dbg_hook(cause, epc, tval);
    if (resume) { //the debugger says where to go on
      RVTrapApply(frame);
      RVTrapLeave(st, resume);
      return frame;
    }
  }
  RVTrapApply(frame);
  if (rv_rec_armed) {
    res = RVTrapRecover(frame, cause, epc, tval);
    epc = rv_rec_ra;
    st |= RV_MSTATUS_MPP; // the prompt is M-mode, whatever mode the fault came from
  } else {
    if (rv_crash_mon_on) {
      RVCrashMonEnter(cause, epc, tval);
      RVTrapApply(frame);
    }
    epc += 4; // skip the instruction that faulted
  }
  RVTrapLeave(st, epc);
  return res;
}

I64 RVTrapRecoverSet(I64 ra, I64 sp, I64 fp)
{
  //RVTrapRecoverArm jumps here, so this return is its first one.
  rv_rec_ra = ra;
  rv_rec_sp = sp;
  rv_rec_fp = fp;
  rv_rec_armed = 1;
  return 0;
}

U0 RVTrapPlant(U32 *lit, I64 off, I64 fn)
{
  //Write fn into the two words at lit. The `auipc` that measures from itself must be `off` before.
  U32 *at = lit(I64) - off;
  if (at[0] != RV_AUIPC_T0 || (lit(I64) & 3)) {
    Print("\nKPANIC: ArchTrap's asm is not laid out as RVTrapInit expects\n");
    while (TRUE)
      ;
  }
  lit[0] = fn & 0xFFFFFFFF;
  lit[1] = (fn >> 32) & 0xFFFFFFFF;
}

U0 RVTrapInstall(I64 mode)
{
  RVTrapPlant(&RVTrapVecFn, 156, &RVTrapDispatch);
  RVTrapPlant(&RVTrapRecoverArmFn, 24, &RVTrapRecoverSet);
  rv_trap_mode = mode;
  RVTrapOn(&RVTrapVec);
}

U0 RVTrapInit()
{
  //The vector and the global interrupt enable, not the timer: mtimecmp still reads 0 here, so MTIE
  //would fire at once and for ever. RVTimerArm turns it on once there is a deadline.
  RVTrapInstall(RV_TRAP_PLAIN);
}

I64 RVTimerArm(I64 interval)
{
  rv_trap_interval = interval;
  RVTrapTimerArm;
  RVTrapMtieOn;
  return 0;
}

I64 RVGetTicks()
{
  return rv_trap_ticks;
}

I64 RVSetDbgHook(I64 fn)
{
  //fn(cause, epc, tval) runs on a fault, after RVTrapPublish: 0, or the address to go on at.
  rv_trap_dbg_hook = fn;
  return 0;
}

U0 RVTrapRecoverDisarm()
{
  rv_rec_armed = 0;
}

I64 RVTrapRecoverArmed()
{
  return rv_rec_armed;
}

I64 RVTrapRecoverCause()
{
  return rv_rec_cause;
}

I64 RVTrapRecoverEpc()
{
  return rv_rec_epc;
}

I64 RVTrapRecoverTval()
{
  return rv_rec_tval;
}

I64 RVTrapRecoverRa()
{
  //ra at the trap. For a fault in a leaf this is the caller, which mepc alone does not say.
  return rv_trap_ra;
}

I64 RVPreemptReal(I64 interval)
{
  //From here the timer calls the kernel's Yield, so a task that never yields still shares the CPU.
  RVTrapInstall(RV_TRAP_REAL);
  return RVTimerArm(interval);
}

I64 RVPreemptInit(I64 interval)
{
  rv_pn = 1;
  rv_pcur = 0;
  rv_pdone[0] = 0;
  rv_pwake[0] = 0;
  RVTrapInstall(RV_TRAP_SLOTS);
  return RVTimerArm(interval);
}

I64 RVPreemptSpawn(I64 fn, I64 stack_top)
{
  //A slot that starts at fn with sp = stack_top. Its number, or -1 when all are taken.
  I64 *frame = stack_top - RV_TRAP_FRAME;
  I64 s = rv_pn, i;
  if (s >= RV_PMAX)
    return -1;
  for (i = 0; i < 32; i++)
    frame[i] = 0;
  rv_pfrm[s] = frame;
  rv_pepc[s] = fn;
  rv_pdone[s] = 0;
  rv_pwake[s] = 0;
  rv_pn++;
  return s;
}

I64 RVPreemptExit()
{
  rv_pdone[rv_pcur] = 1;
  while (TRUE)
    ;
  return 0;
}

I64 RVSleep(I64 ticks)
{
  I64 wake = rv_trap_ticks + 1;
  if (ticks > 0)
    wake += ticks - 1;
  rv_pwake[rv_pcur] = wake;
  while (rv_trap_ticks < wake)
    ; // only until the next tick takes the CPU away
  return 0;
}
#endif
