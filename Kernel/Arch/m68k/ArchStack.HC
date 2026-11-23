// GetRSP/GetRBP for m68k, as raw bytes: the host assembles only RISC-V, so each body is the
// ISA's own machine code (`BYTES;`, host/parser.c). Every DU8 line is checked against
// `m68k-elf-as -m68000` by tests/scripts/check_raw_bytes.py (make raw-bytes-check).
// THE CONTRACT, the same on every ISA (declared in KernelB.HH):
//   GetRSP() -- the CALLER's stack pointer at the call, i.e. sp with this call's own return
//               address (if the ISA pushes one) already popped.
//   GetRBP() -- the CALLER's frame pointer, untouched by the call.
// Held by tests/x86/exec/x_getrsp.hc on every arm.
asm {
	GetRSP::
	BYTES;
	DU8	0x70, 0x00;		// moveq #0,d0  -- the result is the pair d0:d1 (high, low)
	DU8	0x22, 0x0F;		// move.l sp,d1
	DU8	0x58, 0x81;		// addq.l #4,d1  -- past the return address
	DU8	0x4E, 0x75;		// rts
}

asm {
	GetRBP::
	BYTES;
	DU8	0x70, 0x00;		// moveq #0,d0
	DU8	0x22, 0x0E;		// move.l a6,d1
	DU8	0x4E, 0x75;		// rts
}
