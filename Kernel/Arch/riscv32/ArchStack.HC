// GetRSP/GetRBP for rv32. Not rv64's body: the I64 result is the PAIR a0:a1 (low, high), and
// `mv a0,sp; ret` alone returned whatever a1 held as the high half.
// THE CONTRACT, the same on every ISA (declared in KernelB.HH):
//   GetRSP() -- the CALLER's stack pointer at the call, i.e. sp with this call's own return
//               address (if the ISA pushes one) already popped.
//   GetRBP() -- the CALLER's frame pointer, untouched by the call.
// Held by tests/x86/exec/x_getrsp.hc on every arm.
asm {
	GetRSP::
	mv	a0,sp
	li	a1,0
	ret
}

asm {
	GetRBP::
	mv	a0,fp
	li	a1,0
	ret
}
