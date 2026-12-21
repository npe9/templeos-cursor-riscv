// The two context switches the kernel's schedulers call, for AArch64, in the ISA's own assembly
// (`ISA arm64;`, host/asm_text.c). On rv64 the C runtime supplies them (bootstrap/holy_rt.h
// HolyRVTaskSwitch / HolyRVCtxSw); here they are part of the image (SELF_HOST_PER_ISA 5.3, K3).
//
// WHAT IS SAVED. AAPCS64's callee-saved integer registers x19..x28, the frame pointer x29 and
// the link register x30. The HolyC arm64 back end keeps nothing in x19..x28 (regs.h: its
// accumulator and scratch are x9..x12), so saving them is for the ABI, not for HolyC.
// d8..d15 are NOT saved: the back end's F64 code uses only d0/d1. A body that keeps a double
// in d8..d15 across a Yield must save it itself.
//
// RVTaskSwitch(save, load): the 14-word context KBootRV's RVSpawn/RVYield plant. Same INDICES
// as the RISC-V one: [0] = return address, [1] = sp, [2..12] = x19..x29, [13] unused. A
// spawned slot has [0] = entry, [1] = stack top, and zeros, so its first switch-in `ret`s
// into the entry with x29 = 0.
asm {
	RVTaskSwitch::
	ISA arm64;
	str x30, [x0]
	mov x10, sp
	str x10, [x0, #8]
	str x19, [x0, #16]
	str x20, [x0, #24]
	str x21, [x0, #32]
	str x22, [x0, #40]
	str x23, [x0, #48]
	str x24, [x0, #56]
	str x25, [x0, #64]
	str x26, [x0, #72]
	str x27, [x0, #80]
	str x28, [x0, #88]
	str x29, [x0, #96]
	ldr x30, [x1]
	ldr x10, [x1, #8]
	mov sp, x10
	ldr x19, [x1, #16]
	ldr x20, [x1, #24]
	ldr x21, [x1, #32]
	ldr x22, [x1, #40]
	ldr x23, [x1, #48]
	ldr x24, [x1, #56]
	ldr x25, [x1, #64]
	ldr x26, [x1, #72]
	ldr x27, [x1, #80]
	ldr x28, [x1, #88]
	ldr x29, [x1, #96]
	movz x0, #0
	ret
}
// RVCtxSw(from_rsp_slot, to_rsp_slot): the kernel Yield's switch over CTask.rsp. The frame is
// pushed on the CURRENT task's stack and the new sp stored in *from_rsp_slot, then
// *to_rsp_slot is loaded and popped. The layout keeps RVKFixSpawnFrame's (KTask.HC) INDICES:
// word 0..11 callee registers (x19..x29, then one pad word), word 12 the return address. The
// frame is 112 bytes, not RISC-V's 104, because SCTLR_EL1.SA faults an sp that is not
// 16-aligned. RVKFixSpawnFrame aligns the frame BASE, so popping 112 leaves sp aligned.
asm {
	RVCtxSw::
	ISA arm64;
	sub sp, sp, #112
	str x19, [sp, #0]
	str x20, [sp, #8]
	str x21, [sp, #16]
	str x22, [sp, #24]
	str x23, [sp, #32]
	str x24, [sp, #40]
	str x25, [sp, #48]
	str x26, [sp, #56]
	str x27, [sp, #64]
	str x28, [sp, #72]
	str x29, [sp, #80]
	str x30, [sp, #96]
	mov x10, sp
	str x10, [x0]
	ldr x10, [x1]
	mov sp, x10
	ldr x19, [sp, #0]
	ldr x20, [sp, #8]
	ldr x21, [sp, #16]
	ldr x22, [sp, #24]
	ldr x23, [sp, #32]
	ldr x24, [sp, #40]
	ldr x25, [sp, #48]
	ldr x26, [sp, #56]
	ldr x27, [sp, #64]
	ldr x28, [sp, #72]
	ldr x29, [sp, #80]
	ldr x30, [sp, #96]
	add sp, sp, #112
	movz x0, #0
	ret
}
// ArmCallOnStack(top, fn, arg): call fn(arg) with sp = top (16-aligned), then come back on the
// caller's stack. The boot stub's stack is 16 KiB, so the compiler runs on one the kernel
// allocates. The old sp and lr are saved on the NEW stack, and only scratch registers are
// used: the HolyC back end keeps nothing in x19..x28.
asm {
	ArmCallOnStack::
	ISA arm64;
	mov x9, sp
	mov sp, x0
	sub sp, sp, #16
	str x9, [sp]
	str x30, [sp, #8]
	mov x0, x2
	blr x1
	ldr x30, [sp, #8]
	ldr x9, [sp]
	mov sp, x9
	ret
}
// Declared here because KBootRV (RVYield) and KRtPort (_YIELD) call them: the guest, as stock,
// refuses a call to a name it has not seen, so the project includes this file before KBootRV.
_extern RVTaskSwitch I64 RVTaskSwitch(I64 *save, I64 *load);
_extern RVCtxSw U0 RVCtxSw(I64 *from_rsp_slot, I64 *to_rsp_slot);
_extern ArmCallOnStack U0 ArmCallOnStack(I64 top, U0 (*fn)(I64), I64 arg);
