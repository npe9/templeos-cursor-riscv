// Call for AArch64, in the ISA's own assembly (`ISA arm64;`, host/asm_text.c): the host assembles
// each body with the backend's catalog-checked encoders, and tests/scripts/check_raw_bytes.py
// (make raw-bytes-check) requires `aarch64-elf-as` to give the same bytes for the same text.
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
	ISA arm64;
	cbz x0, null		// NULL: x0 is already the 0 to return
	stp x29, x30, [sp, #-16]!
	dsb ish
	ic iallu
	dsb ish
	isb
	blr x0
	ldp x29, x30, [sp], #16
	ret
	null:
	ret
}
