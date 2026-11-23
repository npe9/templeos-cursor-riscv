// GetRSP/GetRBP for RISC-V (moved verbatim from ArchUtils.HC).
// THE CONTRACT, the same on every ISA (declared in KernelB.HH):
//   GetRSP() -- the CALLER's stack pointer at the call, i.e. sp with this call's own return
//               address (if the ISA pushes one) already popped.
//   GetRBP() -- the CALLER's frame pointer, untouched by the call.
// Held by tests/x86/exec/x_getrsp.hc on every arm.
// GetRSP/GetRBP: return the current stack / frame pointer. On RISC-V these are sp / fp(s0)
// directly (no x86 register file); used by KTask/KExcept to capture task context.
asm {
	GetRSP::
	mv	a0,sp
	ret
}

asm {
	GetRBP::
	mv	a0,fp
	ret
}
