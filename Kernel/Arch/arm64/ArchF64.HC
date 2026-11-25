// Sqrt, Sqr, Abs for AArch64, in the ISA's own assembly (`ISA arm64;`, host/asm_text.c): the host assembles
// each body with the backend's catalog-checked encoders, and tests/scripts/check_raw_bytes.py
// (make raw-bytes-check) requires `aarch64-elf-as` to give the same bytes for the same text.
// THE CONTRACT, the same on every ISA (KernelB.HH; each is an ordinary call, not an intrinsic):
//   Sqrt(d) -- IEEE square root, correctly rounded to double, round to nearest.
//   Sqr(d)  -- d*d, one correctly rounded IEEE multiply.
//   Abs(d)  -- d with its sign bit cleared (bitwise: Abs(-0.0) is +0.0, NaN stays NaN).
// For a NaN result only NaN-ness is the contract: the PAYLOAD differs by ISA (RISC-V returns the
// canonical 0x7FF8.., x86 the negative "indefinite" 0xFFF8..). Held by
// tests/x86/exec/x_f64contract.hc on every arm.
// The F64 argument is its bit pattern in x0, the result its bit pattern in x0.
asm {
	Sqrt::
	ISA arm64;
	fmov d0, x0
	fsqrt d0, d0
	fmov x0, d0
	ret
}

asm {
	Sqr::
	ISA arm64;
	fmov d0, x0
	fmul d0, d0, d0
	fmov x0, d0
	ret
}

asm {
	Abs::
	ISA arm64;
	fmov d0, x0
	fabs d0, d0
	fmov x0, d0
	ret
}
