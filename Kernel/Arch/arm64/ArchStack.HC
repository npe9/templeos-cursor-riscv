// GetRSP/GetRBP for AArch64, as raw bytes: the host assembles only RISC-V, so each body is the
// ISA's own machine code (`BYTES;`, host/parser.c). Every DU8 line is checked against
// `aarch64-elf-as` by tests/scripts/check_raw_bytes.py (make raw-bytes-check).
// THE CONTRACT, the same on every ISA (declared in KernelB.HH):
//   GetRSP() -- the CALLER's stack pointer at the call, i.e. sp with this call's own return
//               address (if the ISA pushes one) already popped.
//   GetRBP() -- the CALLER's frame pointer, untouched by the call.
// Held by tests/x86/exec/x_getrsp.hc on every arm.
asm {
	GetRSP::
	BYTES;
	DU8	0xE0, 0x03, 0x00, 0x91;	// mov x0, sp  -- bl pushes nothing
	DU8	0xC0, 0x03, 0x5F, 0xD6;	// ret
}

asm {
	GetRBP::
	BYTES;
	DU8	0xE0, 0x03, 0x1D, 0xAA;	// mov x0, x29
	DU8	0xC0, 0x03, 0x5F, 0xD6;	// ret
}
