// The 68040 exception vector table and the REPL's fault recovery, in HolyC plus the ISA's own
// assembly (`ISA m68k;`). On rv64 the C runtime supplies these names (bootstrap/holy_rt.h
// HolyRVTrapInit, HolyRVTrapRecoverArm, ...); here they are part of the image (K3 of
// docs/SELF_HOST_PER_ISA.md 5.3). The sibling of Kernel/Arch/arm64/ArchTrap.HC.
//
// STATE. One CM68kTrap. An asm{} block cannot name a HolyC global, and the m68k has no spare
// system register (arm64 uses TPIDR_EL1), so the state's address lives in the VECTOR TABLE
// ITSELF: entry 0 is the reset stack pointer, which the CPU reads only at reset, and only from
// address 0 (reset clears VBR). The handler and RVTrapRecoverArm read VBR and take entry 0. So no
// code is patched (x86 patches an immediate) and nothing needs a cache push. Consequence:
// RVTrapRecoverArm is valid only after RVTrapInit, which installs the table.
// Every field is an I64 and the asm writes only its LOW word (+4, big-endian); the high words
// stay the zeros the global starts with. Offsets below are the asm's; keep the class and the asm
// in step.
//
// THE TABLE is 256 longs, built at run time in the heap: entries 2..255 all point at
// M68kTrapEntry, which tells the vectors apart by the stack frame's format/offset word (6 bytes
// into every 68040 frame). VBR has no alignment rule on the 68020 and later.
//
// RECOVERY is setjmp/longjmp, as on RISC-V. RVTrapRecoverArm() saves its return address, the sp
// its caller has after the rts, and a6, and returns 0. An EXCEPTION (vectors 2..23 and 32..63:
// faults, traps, FP and MMU conditions, and 24..31, the interrupts: only DogOn, Drv/GoldfishDog.HC,
// lets one in) while armed disarms, abandons the exception frame (sp
// is restored, so there is no rte; the SR stays the handler's, supervisor as before), and jumps
// to the saved return address with d0:d1 = 1, so the RVTrapRecoverArm call returns a second
// time with 1. d2..d7 and a2..a5 are not restored: the HolyC back end keeps nothing there.
// Anything else (not armed, a user interrupt 64+)
// goes to M68kTrapPanic, which prints the frame on the console and halts.
//
// RVTrapRecoverCause = the frame's format/offset word (format << 12 | vector * 4: an illegal
// instruction is 0x0010, an access fault 0x7008), Epc = the frame's PC, Tval = the fault address
// of an access fault (a format 7 frame's FA, at +0x14; 0 for every other format), Ra = the
// address of the exception frame. The interrupted sp is above it by the frame's size, which
// depends on the format, and the m68k keeps no return address in a register.
class CM68kTrap
{
  I64 rec_ret, rec_sp, rec_fp, armed;
  // 0, 8, 16, 24
  I64 cause, epc, tval, frame;
  // 32, 40, 48, 56: the last exception
  I64 entry, panic, vec;
  // 64 M68kTrapEntry, 72 M68kTrapPanic, 80 vector number
  I64 traps;
  // 88: exceptions taken
  // One pointer per declaration (limit #32: a second `*p` in a comma list is mis-typed).
  U8 *vec_mem;
  U8 *vec_base;
};
CM68kTrap m68k_trap_state;
// Every vector lands here, on the frame the CPU pushed: 0(sp) SR, 2(sp) PC, 6(sp) format/offset,
// and for format 7 (access fault) the fault address at 0x14(sp). d0 and a0 are pushed first, so
// the frame starts at 8(sp).
asm {
	M68kTrapEntry::
	ISA m68k;
	move.l a0,-(sp)
	move.l d0,-(sp)
	movec vbr,d0
	movea.l d0,a0
	movea.l (a0),a0
	moveq #0,d0
	move.w 14(sp),d0
	move.l d0,36(a0)
	andi.l #0xfff,d0
	lsr.l #2,d0
	move.l d0,84(a0)
	move.l 10(sp),d0
	move.l d0,44(a0)
	moveq #0,d0
	move.l d0,52(a0)
	move.w 14(sp),d0
	lsr.l #8,d0
	lsr.l #4,d0
	subq.l #7,d0
	bne.s nofa
	move.l 28(sp),d0
	move.l d0,52(a0)
	nofa:
	move.l sp,d0
	addq.l #8,d0
	move.l d0,60(a0)
	move.l 92(a0),d0
	addq.l #1,d0
	move.l d0,92(a0)
	move.l 84(a0),d0
	moveq #64,d1
	sub.l d1,d0
	bpl.s panic
	move.l 28(a0),d0
	beq.s panic
	moveq #0,d0
	move.l d0,28(a0)
	movea.l 12(a0),sp
	movea.l 20(a0),a6
	movea.l 4(a0),a1
	moveq #0,d0
	moveq #1,d1
	jmp (a1)
	panic:
	move.l a0,-(sp)
	moveq #0,d0
	move.l d0,-(sp)
	movea.l 76(a0),a1
	jsr (a1)
	hang:
	bra.s hang
}
// RVTrapRecoverArm(): returns 0 now, and 1 again after an exception while armed.
asm {
	RVTrapRecoverArm::
	ISA m68k;
	movec vbr,d0
	movea.l d0,a0
	movea.l (a0),a0
	move.l (sp),d0
	move.l d0,4(a0)
	move.l sp,d0
	addq.l #4,d0
	move.l d0,12(a0)
	move.l a6,20(a0)
	moveq #1,d0
	move.l d0,28(a0)
	moveq #0,d0
	moveq #0,d1
	rts
}
// M68kSetVbr(table): the pointer is the low word of the one argument's slot, at 8(sp).
asm {
	M68kSetVbr::
	ISA m68k;
	move.l 8(sp),d0
	movec d0,vbr
	rts
}

asm {
	M68kGetVbr::
	ISA m68k;
	movec vbr,d1
	moveq #0,d0
	rts
}
// M68kSyncCode(): make freshly written code visible to instruction fetch. The 68040's data
// cache is copyback, so the new bytes may sit in it while the instruction cache holds stale
// lines: `cpusha bc` writes back every dirty data line and invalidates both caches. Whole
// caches, not a range (cpushl per 16-byte line would be the ranged form); supervisor only, and
// 68040/060 only (an F-line trap on the 68020/030). QEMU models no cache, so nothing here is
// held by behaviour, only by GNU as agreeing on the bytes (make raw-bytes-check).
asm {
	M68kSyncCode::
	ISA m68k;
	cpusha bc
	rts
}
// The interrupt mask for Drv/GoldfishDog.HC: M68kIplDog lets level 6 in, M68kIplMask nothing.
asm {
	M68kIplDog::
	ISA m68k;
	move.w #0x2500,%sr
	rts
}

asm {
	M68kIplMask::
	ISA m68k;
	move.w #0x2700,%sr
	rts
}
_extern M68kTrapEntry U0 M68kTrapEntry();
_extern M68kSetVbr U0 M68kSetVbr(U8 *table);
_extern M68kGetVbr U8 *M68kGetVbr();
_extern M68kSyncCode U0 M68kSyncCode();
U0 M68kTrapPanic(CM68kTrap *st)
{
  //The exception nothing recovers: say what it was, then stop.
  Print("\nKTRAP vec=%d cause=%X pc=%X fa=%X frame=%X\n", st->vec, st->cause, st->epc, st->tval, st->frame);
  while (TRUE)
    ;
}

I64 RVTrapInit()
{
  //Install the table. Safe to call again: it is built once.
  U32 *v;
  I64 i;
  if (!m68k_trap_state.vec_mem) {
    m68k_trap_state.vec_mem = MAlloc(1024 + 16);
    m68k_trap_state.vec_base = (m68k_trap_state.vec_mem(I64) + 15) & (~15);
    v = m68k_trap_state.vec_base;
    v[0] = &m68k_trap_state;
    // the state, for the handler (see STATE)
    v[1] = 0;
    for (i = 2; i < 256; i++)
      v[i] = &M68kTrapEntry;
  }
  m68k_trap_state.entry = &M68kTrapEntry;
  m68k_trap_state.panic = &M68kTrapPanic;
  M68kSetVbr(m68k_trap_state.vec_base);
  return 0;
}

I64 RVTrapRecoverDisarm()
{
  m68k_trap_state.armed = 0;
  return 0;
}

I64 RVTrapRecoverCause()
{
  return m68k_trap_state.cause;
}

I64 RVTrapRecoverEpc()
{
  return m68k_trap_state.epc;
}

I64 RVTrapRecoverTval()
{
  return m68k_trap_state.tval;
}

I64 RVTrapRecoverRa()
{
  return m68k_trap_state.frame;
}

I64 RVCrashMonInit()
{
  //No crash monitor on this ISA yet: an unrecovered fault prints KTRAP and halts.
  return RVTrapInit;
}
// --- KExcept.HC's `_extern _TEST_EXCEPT`/`_TAKE_EXCEPT` are x86 asm. A try here pushes a
// bs_try_top record (Compiler/BackStk.HC BSTry), never a SysTry CExcept, so throw()'s walk of
// Fs->next_except finds nothing and these are not reached. If one is, say so and stop.
U0 _TEST_EXCEPT()
{
  Print("\nKPANIC: TestExcept (x86 SysTry unwind) on m68k\n");
  while (TRUE)
    ;
}

U0 _TAKE_EXCEPT()
{
  Print("\nKPANIC: TakeExcept (x86 SysTry unwind) on m68k\n");
  while (TRUE)
    ;
}
