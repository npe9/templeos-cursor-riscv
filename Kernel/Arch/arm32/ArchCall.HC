// Call for ARM A32, as raw bytes (`BYTES;`, host/parser.c). Every DU8 line is checked against
// `arm-none-eabi-as -march=armv7-a -mfpu=vfpv3-d16` by tests/scripts/check_raw_bytes.py (make raw-bytes-check).
// THE CONTRACT, the same on every ISA (KernelB.HH: I64 Call(U8 *machine_code)):
//   call machine_code with no arguments and return its I64 result; NULL returns 0 without a
//   call. The caller has just WRITTEN those bytes as data, so the body makes instruction fetch
//   see them where the ISA needs that.
// Held by tests/x86/exec/x_callptr.hc on every arm.
// The argument is on the stack, (lo, hi) at [sp]; the result is the pair r0:r1, which the callee
// sets. OPEN as on arm64: ICIALLU invalidates the instruction side, the data side is not cleaned.
asm {
	Call::
	BYTES;
	DU8	0x00, 0x20, 0x9D, 0xE5;	// ldr r2, [sp]
	DU8	0x00, 0x00, 0xA0, 0xE3;	// mov r0, #0
	DU8	0x00, 0x10, 0xA0, 0xE3;	// mov r1, #0
	DU8	0x00, 0x00, 0x52, 0xE3;	// cmp r2, #0
	DU8	0x1E, 0xFF, 0x2F, 0x01;	// bxeq lr  -- NULL: r0:r1 is 0
	DU8	0x10, 0x40, 0x2D, 0xE9;	// push {r4, lr}  -- r4 keeps sp 8-byte aligned
	DU8	0x15, 0x0F, 0x07, 0xEE;	// mcr p15, 0, r0, c7, c5, 0  -- ICIALLU
	DU8	0x4F, 0xF0, 0x7F, 0xF5;	// dsb
	DU8	0x6F, 0xF0, 0x7F, 0xF5;	// isb
	DU8	0x32, 0xFF, 0x2F, 0xE1;	// blx r2
	DU8	0x10, 0x80, 0xBD, 0xE8;	// pop {r4, pc}
}
