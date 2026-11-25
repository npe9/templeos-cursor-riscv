// Call for x86-64, in the ISA's own assembly (`ISA x86-64;`, host/asm_text.c): the host assembles
// each body with the backend's catalog-checked encoders, and tests/scripts/check_raw_bytes.py
// (make raw-bytes-check) requires `x86_64-elf-as` to give the same bytes for the same text.
// THE CONTRACT, the same on every ISA (KernelB.HH: I64 Call(U8 *machine_code)):
//   call machine_code with no arguments and return its I64 result; NULL returns 0 without a
//   call. The caller has just WRITTEN those bytes as data, so the body makes instruction fetch
//   see them where the ISA needs that.
// Held by tests/x86/exec/x_callptr.hc on every arm.
// x86 keeps instruction fetch coherent with stores to the same linear address, so no cache op.
asm {
	Call::
	ISA x86-64;
	test rdi,rdi
	je null		// NULL: to the xor below
	sub rsp,8		// callee sees our caller's alignment; not measured
	call rdi
	add rsp,8
	ret
	null:
	xor eax,eax
	ret
}
