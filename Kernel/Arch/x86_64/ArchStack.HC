// GetRSP/GetRBP for x86-64, in the ISA's own assembly (`ISA x86-64;`, host/asm_text.c): the host assembles
// each body with the backend's catalog-checked encoders, and tests/scripts/check_raw_bytes.py
// (make raw-bytes-check) requires `x86_64-elf-as` to give the same bytes for the same text.
// THE CONTRACT, the same on every ISA (declared in KernelB.HH):
//   GetRSP() -- the CALLER's stack pointer at the call, i.e. sp with this call's own return
//               address (if the ISA pushes one) already popped.
//   GetRBP() -- the CALLER's frame pointer, untouched by the call.
// Held by tests/x86/exec/x_getrsp.hc on every arm.
asm {
	GetRSP::
	ISA x86-64;
	lea rax,[rsp+8]		// past the return address
	ret
}

asm {
	GetRBP::
	ISA x86-64;
	mov rax,rbp
	ret
}
