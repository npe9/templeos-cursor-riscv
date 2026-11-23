// Call for x86-64, as raw bytes (`BYTES;`, host/parser.c). Every DU8 line is checked against
// `x86_64-elf-as` by tests/scripts/check_raw_bytes.py (make raw-bytes-check).
// THE CONTRACT, the same on every ISA (KernelB.HH: I64 Call(U8 *machine_code)):
//   call machine_code with no arguments and return its I64 result; NULL returns 0 without a
//   call. The caller has just WRITTEN those bytes as data, so the body makes instruction fetch
//   see them where the ISA needs that.
// Held by tests/x86/exec/x_callptr.hc on every arm.
// x86 keeps instruction fetch coherent with stores to the same linear address, so no cache op.
asm {
	Call::
	BYTES;
	DU8	0x48, 0x85, 0xFF;		// test rdi,rdi
	DU8	0x74, 0x0B;			// je .+13  -- NULL: to the xor below
	DU8	0x48, 0x83, 0xEC, 0x08;		// sub rsp,8  -- callee sees our caller's alignment; not measured
	DU8	0xFF, 0xD7;			// call rdi
	DU8	0x48, 0x83, 0xC4, 0x08;		// add rsp,8
	DU8	0xC3;				// ret
	DU8	0x31, 0xC0;			// xor eax,eax
	DU8	0xC3;				// ret
}
