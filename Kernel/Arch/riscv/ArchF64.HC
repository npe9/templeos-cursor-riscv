// Sqrt, Sqr, Abs for rv64 (moved verbatim from ArchUtils.HC).
// THE CONTRACT, the same on every ISA (KernelB.HH; each is an ordinary call, not an intrinsic):
//   Sqrt(d) -- IEEE square root, correctly rounded to double, round to nearest.
//   Sqr(d)  -- d*d, one correctly rounded IEEE multiply.
//   Abs(d)  -- d with its sign bit cleared (bitwise: Abs(-0.0) is +0.0, NaN stays NaN).
// For a NaN result only NaN-ness is the contract: the PAYLOAD differs by ISA (RISC-V returns the
// canonical 0x7FF8.., x86 the negative "indefinite" 0xFFF8..). Held by
// tests/x86/exec/x_f64contract.hc on every arm.
// RV64D float math (native RISC-V, replacing the x87 FPU asm of original TempleOS). F64 args/returns
// travel as raw bits in a0, so each moves bits->fa0, computes, moves fa0->a0.
asm {
	Sqrt::
	fmvdx	fa0,a0
	fsqrtd	fa0,fa0
	fmvxd	a0,fa0
	ret
}
// Sqr: d*d (replaces KMathA _SQR x87; needed by AMathODE MassFind / state_scale).
asm {
	Sqr::
	fmvdx	fa0,a0
	fmuld	fa0,fa0,fa0
	fmvxd	a0,fa0
	ret
}
// Abs: clear sign bit (RV64D fabs.d).
asm {
	Abs::
	fmvdx	fa0,a0
	fabsd	fa0,fa0
	fmvxd	a0,fa0
	ret
}
