// The two context switches the kernel's schedulers call, for the 68040, in the ISA's own
// assembly (`ISA m68k;`, host/asm_text.c). On rv64 the C runtime supplies them (bootstrap/holy_rt.h
// HolyRVTaskSwitch / HolyRVCtxSw); here they are part of the image (SELF_HOST_PER_ISA 5.3, K3).
// The sibling of Kernel/Arch/arm64/ArchTask.HC.
//
// ARGUMENTS. Every argument is on the stack and the caller pushes argument 0 FIRST (be_m68k.c
// IC_ENTER), so for f(a, b) the return address is at 0(sp), b's 8-byte slot at 4(sp) and a's
// at 12(sp). Big-endian: a pointer is the LOW word of its slot, +4 into it (8(sp) for b,
// 16(sp) for a). The same holds for every I64 the kernel stores: its low 32 bits are at +4.
//
// WHAT IS SAVED. The SysV m68k callee-saved d2..d7 and a2..a6. The HolyC m68k back end keeps
// nothing in a register across a call except the frame pointer a6 (regs.h), so the rest is for
// the ABI and for asm bodies, not for HolyC. THE HOLYC CONTRACT IS NARROWER THAN SysV: compiled
// HolyC uses d2..d7 and a2 as scratch WITHOUT saving them, so an asm body that calls a HolyC
// function keeps only a3..a6 across it (measured 2026-12-02 by the keep check in
// tests/scripts/run_kernel_smoke.sh, which pins "kept=3": a3..a5). The FP registers are not saved: the back end's F64
// code uses fp0..fp3 only between two instructions of one IC.
//
// RVTaskSwitch(save, load): the 14-word context KBootRV's RVSpawn/RVYield plant. Same INDICES
// as the RISC-V one: [0] = return address, [1] = sp, [2..12] = d2..d7, a2..a6, [13] unused.
// Each is written in its slot's LOW word; the high words stay the zeros KBootRV's table starts
// with. The saved sp is the one the caller has after the rts (the return address popped), and
// the switch-in JUMPS to [0] with that sp, so a spawned slot ([0] = entry, [1] = stack top)
// enters its function with nothing pushed, a6 = 0 and the return value d0:d1 = 0.
asm {
	RVTaskSwitch::
	ISA m68k;
	movea.l 16(sp),a0
	movea.l 8(sp),a1
	move.l (sp),d0
	move.l d0,4(a0)
	move.l sp,d0
	addq.l #4,d0
	move.l d0,12(a0)
	move.l d2,20(a0)
	move.l d3,28(a0)
	move.l d4,36(a0)
	move.l d5,44(a0)
	move.l d6,52(a0)
	move.l d7,60(a0)
	move.l a2,68(a0)
	move.l a3,76(a0)
	move.l a4,84(a0)
	move.l a5,92(a0)
	move.l a6,100(a0)
	move.l 20(a1),d2
	move.l 28(a1),d3
	move.l 36(a1),d4
	move.l 44(a1),d5
	move.l 52(a1),d6
	move.l 60(a1),d7
	movea.l 68(a1),a2
	movea.l 76(a1),a3
	movea.l 84(a1),a4
	movea.l 92(a1),a5
	movea.l 100(a1),a6
	movea.l 12(a1),sp
	movea.l 4(a1),a0
	moveq #0,d0
	moveq #0,d1
	jmp (a0)
}
// RVCtxSw(from_rsp_slot, to_rsp_slot): the kernel Yield's switch over CTask.rsp. The frame is
// built on the CURRENT task's stack and its address stored in *from_rsp_slot, then
// *to_rsp_slot is loaded and unwound. The layout keeps RVKFixSpawnFrame's (KTask.HC) INDICES,
// thirteen 8-byte words: 0..10 the callee registers (d2..d7, a2..a6, each in its word's low
// half), 11 a pad, 12 the return address. Word 12's LOW half is the return address the call
// pushed, so the frame is the 100 bytes below it plus that long: `lea -100(sp),sp` builds it and
// `lea 100(sp),sp; rts` unwinds it. RVKFixSpawnFrame writes a spawned task's entry as the I64
// frame[12], whose low half is exactly where the rts reads it.
// The slots are I64 (CTask.rsp): the frame address is the low word at +4, and the high word is
// cleared so the slot reads back as that address.
asm {
	RVCtxSw::
	ISA m68k;
	lea -100(sp),sp
	move.l d2,4(sp)
	move.l d3,12(sp)
	move.l d4,20(sp)
	move.l d5,28(sp)
	move.l d6,36(sp)
	move.l d7,44(sp)
	move.l a2,52(sp)
	move.l a3,60(sp)
	move.l a4,68(sp)
	move.l a5,76(sp)
	move.l a6,84(sp)
	movea.l 116(sp),a0
	movea.l 108(sp),a1
	moveq #0,d0
	move.l d0,(a0)
	move.l sp,4(a0)
	movea.l 4(a1),sp
	move.l 4(sp),d2
	move.l 12(sp),d3
	move.l 20(sp),d4
	move.l 28(sp),d5
	move.l 36(sp),d6
	move.l 44(sp),d7
	movea.l 52(sp),a2
	movea.l 60(sp),a3
	movea.l 68(sp),a4
	movea.l 76(sp),a5
	movea.l 84(sp),a6
	lea 100(sp),sp
	moveq #0,d0
	moveq #0,d1
	rts
}
// M68kCallOnStack(top, fn, arg): call fn(arg) with sp = top, then come back on the caller's
// stack. A boot stub's stack is small, so the compiler runs on one the kernel allocates (K4).
// The sibling of ArmCallOnStack / X86CallOnStack. The arguments: arg's slot at 4(sp), fn's low
// word at 16(sp), top's low word at 24(sp). The old sp is pushed on the NEW stack, then arg's
// 8-byte slot (high word at the lower address: big-endian), and fn is called. HolyC's caller
// pops, so `lea 8(sp),sp` drops the slot and (sp) is the old sp again. Only the scratch
// registers d0, d1, a0, a1 are used.
asm {
	M68kCallOnStack::
	ISA m68k;
	movea.l 24(sp),a0
	movea.l 16(sp),a1
	move.l 4(sp),d0
	move.l 8(sp),d1
	move.l sp,-(a0)
	move.l d1,-(a0)
	move.l d0,-(a0)
	movea.l a0,sp
	jsr (a1)
	lea 8(sp),sp
	movea.l (sp),sp
	rts
}
// Declared here because KBootRV (RVYield) and KRtPort (_YIELD) call them: the guest, as stock,
// refuses a call to a name it has not seen, so the project includes this file before KBootRV.
_extern RVTaskSwitch I64 RVTaskSwitch(I64 *save, I64 *load);
_extern RVCtxSw U0 RVCtxSw(I64 *from_rsp_slot, I64 *to_rsp_slot);
_extern M68kCallOnStack U0 M68kCallOnStack(I64 top, U0 (*fn)(I64), I64 arg);
