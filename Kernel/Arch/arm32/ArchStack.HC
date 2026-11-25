// GetRSP/GetRBP for ARM A32, in the ISA's own assembly (`ISA arm32;`, host/asm_text.c): the host assembles
// each body with the backend's catalog-checked encoders, and tests/scripts/check_raw_bytes.py
// (make raw-bytes-check) requires `arm-none-eabi-as -march=armv7-a -mfpu=vfpv3-d16` to give the same bytes for the same text.
// THE CONTRACT, the same on every ISA (declared in KernelB.HH):
//   GetRSP() -- the CALLER's stack pointer at the call, i.e. sp with this call's own return
//               address (if the ISA pushes one) already popped.
//   GetRBP() -- the CALLER's frame pointer, untouched by the call.
// Held by tests/x86/exec/x_getrsp.hc on every arm.
asm {
	GetRSP::
	ISA arm32;
	mov r0, sp		// bl pushes nothing
	mov r1, #0		// the result is the pair r0:r1 (low, high)
	bx lr
}

asm {
	GetRBP::
	ISA arm32;
	mov r0, r11
	mov r1, #0
	bx lr
}
