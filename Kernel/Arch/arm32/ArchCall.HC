// Call for ARM A32, in the ISA's own assembly (`ISA arm32;`, host/asm_text.c): the host assembles
// each body with the backend's catalog-checked encoders, and tests/scripts/check_raw_bytes.py
// (make raw-bytes-check) requires `arm-none-eabi-as -march=armv7-a -mfpu=vfpv3-d16` to give the same bytes for the same text.
// THE CONTRACT, the same on every ISA (KernelB.HH: I64 Call(U8 *machine_code)):
//   call machine_code with no arguments and return its I64 result; NULL returns 0 without a
//   call. The caller has just WRITTEN those bytes as data, so the body makes instruction fetch
//   see them where the ISA needs that.
// Held by tests/x86/exec/x_callptr.hc on every arm.
// The argument is on the stack, (lo, hi) at [sp]; the result is the pair r0:r1, which the callee
// sets. OPEN as on arm64: ICIALLU invalidates the instruction side, the data side is not cleaned.
asm {
	Call::
	ISA arm32;
	ldr r2, [sp]
	mov r0, #0
	mov r1, #0
	cmp r2, #0
	bxeq lr		// NULL: r0:r1 is 0
	push {r4, lr}		// r4 keeps sp 8-byte aligned
	mcr p15, 0, r0, c7, c5, 0		// ICIALLU
	dsb
	isb
	blx r2
	pop {r4, pc}
}
