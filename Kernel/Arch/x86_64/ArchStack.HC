// GetRSP/GetRBP for x86-64, as raw bytes: the host assembles only RISC-V, so each body is the
// ISA's own machine code (`BYTES;`, host/parser.c). Every DU8 line is checked against
// `x86_64-elf-as` by tests/scripts/check_raw_bytes.py (make raw-bytes-check).
// THE CONTRACT, the same on every ISA (declared in KernelB.HH):
//   GetRSP() -- the CALLER's stack pointer at the call, i.e. sp with this call's own return
//               address (if the ISA pushes one) already popped.
//   GetRBP() -- the CALLER's frame pointer, untouched by the call.
// Held by tests/x86/exec/x_getrsp.hc on every arm.
asm {
	GetRSP::
	BYTES;
	DU8	0x48, 0x8D, 0x44, 0x24, 0x08;	// lea rax,[rsp+8]  -- past the return address
	DU8	0xC3;				// ret
}

asm {
	GetRBP::
	BYTES;
	DU8	0x48, 0x89, 0xE8;		// mov rax,rbp
	DU8	0xC3;				// ret
}
