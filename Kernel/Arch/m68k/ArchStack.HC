// GetRSP/GetRBP for m68k, in the ISA's own assembly (`ISA m68k;`, host/asm_text.c): the host assembles
// each body with the backend's catalog-checked encoders, and tests/scripts/check_raw_bytes.py
// (make raw-bytes-check) requires `m68k-elf-as -m68040` to give the same bytes for the same text.
// THE CONTRACT, the same on every ISA (declared in KernelB.HH):
//   GetRSP() -- the CALLER's stack pointer at the call, i.e. sp with this call's own return
//               address (if the ISA pushes one) already popped.
//   GetRBP() -- the CALLER's frame pointer, untouched by the call.
// Held by tests/x86/exec/x_getrsp.hc on every arm.
asm {
	GetRSP::
	ISA m68k;
	moveq #0,d0		// the result is the pair d0:d1 (high, low)
	move.l sp,d1
	addq.l #4,d1		// past the return address
	rts
}

asm {
	GetRBP::
	ISA m68k;
	moveq #0,d0
	move.l a6,d1
	rts
}
