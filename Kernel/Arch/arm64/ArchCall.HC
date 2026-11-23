// Call for AArch64, as raw bytes (`BYTES;`, host/parser.c). Every DU8 line is checked against
// `aarch64-elf-as` by tests/scripts/check_raw_bytes.py (make raw-bytes-check).
// THE CONTRACT, the same on every ISA (KernelB.HH: I64 Call(U8 *machine_code)):
//   call machine_code with no arguments and return its I64 result; NULL returns 0 without a
//   call. The caller has just WRITTEN those bytes as data, so the body makes instruction fetch
//   see them where the ISA needs that.
// Held by tests/x86/exec/x_callptr.hc on every arm.
// OPEN: `ic iallu` invalidates the instruction side, but the DATA side is not cleaned to the
// point of unification (`dc cvau` needs the length, which Call does not have). QEMU models no
// caches, so no gate here can show the difference; a real core with CTR_EL0.IDC=0 could.
asm {
	Call::
	BYTES;
	DU8	0x20, 0x01, 0x00, 0xB4;	// cbz x0, .+36  -- NULL: x0 is already the 0 to return
	DU8	0xFD, 0x7B, 0xBF, 0xA9;	// stp x29, x30, [sp, #-16]!
	DU8	0x9F, 0x3B, 0x03, 0xD5;	// dsb ish
	DU8	0x1F, 0x75, 0x08, 0xD5;	// ic iallu
	DU8	0x9F, 0x3B, 0x03, 0xD5;	// dsb ish
	DU8	0xDF, 0x3F, 0x03, 0xD5;	// isb
	DU8	0x00, 0x00, 0x3F, 0xD6;	// blr x0
	DU8	0xFD, 0x7B, 0xC1, 0xA8;	// ldp x29, x30, [sp], #16
	DU8	0xC0, 0x03, 0x5F, 0xD6;	// ret
	DU8	0xC0, 0x03, 0x5F, 0xD6;	// ret
}
