// GetRSP/GetRBP for ARM A32, as raw bytes: the host assembles only RISC-V, so each body is the
// ISA's own machine code (`BYTES;`, host/parser.c). Every DU8 line is checked against
// `arm-none-eabi-as -march=armv7-a -mfpu=vfpv3-d16` by tests/scripts/check_raw_bytes.py (make raw-bytes-check).
// THE CONTRACT, the same on every ISA (declared in KernelB.HH):
//   GetRSP() -- the CALLER's stack pointer at the call, i.e. sp with this call's own return
//               address (if the ISA pushes one) already popped.
//   GetRBP() -- the CALLER's frame pointer, untouched by the call.
// Held by tests/x86/exec/x_getrsp.hc on every arm.
asm {
	GetRSP::
	BYTES;
	DU8	0x0D, 0x00, 0xA0, 0xE1;	// mov r0, sp  -- bl pushes nothing
	DU8	0x00, 0x10, 0xA0, 0xE3;	// mov r1, #0  -- the result is the pair r0:r1 (low, high)
	DU8	0x1E, 0xFF, 0x2F, 0xE1;	// bx lr
}

asm {
	GetRBP::
	BYTES;
	DU8	0x0B, 0x00, 0xA0, 0xE1;	// mov r0, r11
	DU8	0x00, 0x10, 0xA0, 0xE3;	// mov r1, #0
	DU8	0x1E, 0xFF, 0x2F, 0xE1;	// bx lr
}
