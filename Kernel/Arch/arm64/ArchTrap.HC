// The AArch64 exception vector and the REPL's fault recovery, in HolyC plus the ISA's own
// assembly (`ISA arm64;`). On rv64 the C runtime supplies these names (bootstrap/holy_rt.h
// HolyRVTrapInit, HolyRVTrapRecoverArm, ...); here they are part of the image (K3 of
// docs/SELF_HOST_PER_ISA.md 5.3).
//
// STATE. One CArm64Trap, found from assembly through TPIDR_EL1: a vector entry has no free
// register and an asm{} block cannot name a HolyC global, so RVTrapInit plants the state's
// address there. Offsets below are the asm's; keep the class and the asm in step.
//
// THE VECTOR is built at run time. VBAR_EL1 needs 2 KiB alignment, which the blob cannot
// promise, so RVTrapInit copies ArmVecSlot (position-independent: no PC-relative reference)
// into each of the 16 slots of a 2 KiB-aligned buffer, patches the slot's index into its
// `movz x2`, and cleans the lines to the point of unification before `ic iallu`.
//
// RECOVERY is setjmp/longjmp, as on RISC-V. RVTrapRecoverArm() saves lr/sp/fp and returns 0.
// A SYNCHRONOUS exception or an IRQ at EL1 (vectors 4 and 5; only DogOn, Drv/Arm64GicDog.HC, lets
// an IRQ in) while armed disarms, stops the virtual timer, restores sp/fp and branches to that
// saved lr with x0 = 1, so the RVTrapRecoverArm call returns a second time with 1. It is a branch,
// not an `eret`: PSTATE stays the handler's (EL1h, everything masked, as the kernel runs), not the
// interrupted code's. ELR_EL1 is left at 0x4000000000, an unmapped address, so a stray `eret`
// faults there and is recovered too. x19..x28 are not restored: the HolyC back end keeps nothing
// there. Anything else (not armed, an SError, a fault from EL0) goes to ArmTrapPanic, which prints
// the frame on the console and halts.
//
// RVTrapRecoverCause is 5 << 32 for an IRQ, which has no syndrome. Otherwise
// RVTrapRecoverCause / Epc / Tval / Ra return ESR_EL1 / ELR_EL1 / FAR_EL1 and the interrupted
// x30 -- the arm64 meanings of RISC-V's mcause / mepc / mtval / ra.
class CArm64Trap
{
  I64 rec_lr, rec_sp, rec_fp, armed;
  // 0, 8, 16, 24
  I64 esr, elr, far, lr;
  // 32, 40, 48, 56: the last exception
  I64 entry, panic, vec;
  // 64 ArmTrapEntry, 72 ArmTrapPanic, 80 vector index
  I64 traps;
  // 88: exceptions taken
  // One pointer per declaration (limit #32: a second `*p` in a comma list is mis-typed).
  U8 *vec_mem;
  U8 *vec_base;
};
CArm64Trap arm64_trap_state;
// One vector slot. Saves x0/x1 and x2/x30 on the interrupted stack (32 bytes, so sp stays
// 16-aligned), loads the slot index into x2 (patched per slot) and the state into x0, and
// jumps to ArmTrapEntry through the state -- an absolute jump, because the copy is not where
// this was assembled. ARM64_VEC_SLOT_WORDS must equal the instruction count.
#define ARM64_VEC_SLOT_WORDS 6
#define ARM64_VEC_MOVZ_X2    0xD2800002
asm {
	ArmVecSlot::
	ISA arm64;
	stp x0, x1, [sp, #-16]!
	stp x2, x30, [sp, #-16]!
	movz x2, #0
	mrs x0, tpidr_el1
	ldr x1, [x0, #64]
	br x1
}
// Entered from a slot: x0 = &arm64_trap_state, x2 = vector index, [sp] = x2, x30 and
// [sp+16] = x0, x1 of the interrupted code.
asm {
	ArmTrapEntry::
	ISA arm64;
	mrs x1, esr_el1
	str x1, [x0, #32]
	mrs x1, elr_el1
	str x1, [x0, #40]
	mrs x1, far_el1
	str x1, [x0, #48]
	ldr x1, [sp, #8]
	str x1, [x0, #56]
	str x2, [x0, #80]
	ldr x1, [x0, #88]
	add x1, x1, #1
	str x1, [x0, #88]
	cmp x2, #4
	b.eq mine
	cmp x2, #5
	b.ne panic
	mine:
	ldr x1, [x0, #24]
	cbz x1, panic
	str xzr, [x0, #24]
	movz x1, #0
	msr cntv_ctl_el0, x1
	movz x1, #0x3C5
	msr spsr_el1, x1
	movz x1, #0x40, lsl #32
	msr elr_el1, x1
	isb
	ldr x1, [x0, #8]
	mov sp, x1
	ldr x29, [x0, #16]
	ldr x30, [x0]
	movz x0, #1
	ret
	panic:
	ldr x1, [x0, #72]
	blr x1
	hang:
	wfi
	b hang
}
// RVTrapRecoverArm(): returns 0 now, and 1 again after a synchronous fault while armed.
asm {
	RVTrapRecoverArm::
	ISA arm64;
	mrs x9, tpidr_el1
	str x30, [x9]
	mov x10, sp
	str x10, [x9, #8]
	str x29, [x9, #16]
	movz x10, #1
	str x10, [x9, #24]
	movz x0, #0
	ret
}

asm {
	ArmSetTpidr::
	ISA arm64;
	msr tpidr_el1, x0
	ret
}
// ArmNoReturn(): a stray `eret` goes to 0x4000000000 (unmapped) at EL1h.
asm {
	ArmNoReturn::
	ISA arm64;
	movz x0, #0x3C5
	msr spsr_el1, x0
	movz x0, #0x40, lsl #32
	msr elr_el1, x0
	ret
}

asm {
	ArmSetVbar::
	ISA arm64;
	msr vbar_el1, x0
	isb
	ret
}

asm {
	ArmGetVbar::
	ISA arm64;
	mrs x0, vbar_el1
	ret
}
// ArmSyncCode(addr, len): make len bytes of freshly written code at addr (64-byte aligned,
// len a multiple of 64) visible to instruction fetch.
asm {
	ArmSyncCode::
	ISA arm64;
	add x1, x0, x1
	loop:
	dc cvau, x0
	add x0, x0, #64
	cmp x0, x1
	b.ne loop
	dsb ish
	ic iallu
	dsb ish
	isb
	ret
}
_extern ArmVecSlot U0 ArmVecSlot();
_extern ArmTrapEntry U0 ArmTrapEntry();
_extern ArmSetTpidr U0 ArmSetTpidr(CArm64Trap *st);
_extern ArmSetVbar U0 ArmSetVbar(U8 *vec);
_extern ArmNoReturn U0 ArmNoReturn();
_extern ArmGetVbar U8 *ArmGetVbar();
_extern ArmSyncCode U0 ArmSyncCode(U8 *addr, I64 len);
U0 ArmTrapPanic(CArm64Trap *st)
{
  //The exception nothing recovers: say what it was, then stop.
  Print("\nKTRAP vec=%d esr=%X elr=%X far=%X lr=%X\n", st->vec, st->esr, st->elr, st->far, st->lr);
  while (TRUE)
    ;
}

I64 RVTrapInit()
{
  //Install the vector. Safe to call again: the buffer is built once.
  U32 *src, *v;
  I64 i, j, w;
  if (!arm64_trap_state.vec_mem) {
    arm64_trap_state.vec_mem = MAlloc(4096);
    arm64_trap_state.vec_base = (arm64_trap_state.vec_mem(I64) + 2047) & (~2047);
    src = &ArmVecSlot;
    v = arm64_trap_state.vec_base;
    // Ascending order, one 32-bit word at a time: the patched word is computed first rather
    // than written over the copy (an over-wide store would clobber its neighbour).
    for (i = 0; i < 16; i++)
      for (j = 0; j < ARM64_VEC_SLOT_WORDS; j++) {
        w = src[j];
        if (j == 2)
          w = ARM64_VEC_MOVZ_X2 | (i << 5);
        v[i * 32 + j] = w;
      }
    ArmSyncCode(arm64_trap_state.vec_base, 2048);
  }
  arm64_trap_state.entry = &ArmTrapEntry;
  arm64_trap_state.panic = &ArmTrapPanic;
  ArmSetTpidr(&arm64_trap_state);
  ArmSetVbar(arm64_trap_state.vec_base);
  ArmNoReturn;
  return 0;
}

I64 RVTrapRecoverDisarm()
{
  arm64_trap_state.armed = 0;
  return 0;
}

I64 RVTrapRecoverCause()
{
  if (arm64_trap_state.vec == 5)
    return 5 << 32;
  return arm64_trap_state.esr;
}

I64 RVTrapRecoverEpc()
{
  return arm64_trap_state.elr;
}

I64 RVTrapRecoverTval()
{
  return arm64_trap_state.far;
}

I64 RVTrapRecoverRa()
{
  return arm64_trap_state.lr;
}

I64 RVCrashMonInit()
{
  //No crash monitor on this ISA yet: an unrecovered fault prints KTRAP and halts.
  return RVTrapInit;
}
