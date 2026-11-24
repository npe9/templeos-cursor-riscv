// Sqrt, Sqr, Abs for AArch64, as raw bytes (`BYTES;`, host/parser.c). Every DU8 line is checked
// against `aarch64-elf-as` by tests/scripts/check_raw_bytes.py (make raw-bytes-check).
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
	BYTES;
	DU8	0x00, 0x00, 0x67, 0x9E;	// fmov d0, x0
	DU8	0x00, 0xC0, 0x61, 0x1E;	// fsqrt d0, d0
	DU8	0x00, 0x00, 0x66, 0x9E;	// fmov x0, d0
	DU8	0xC0, 0x03, 0x5F, 0xD6;	// ret
}

asm {
	Sqr::
	BYTES;
	DU8	0x00, 0x00, 0x67, 0x9E;	// fmov d0, x0
	DU8	0x00, 0x08, 0x60, 0x1E;	// fmul d0, d0, d0
	DU8	0x00, 0x00, 0x66, 0x9E;	// fmov x0, d0
	DU8	0xC0, 0x03, 0x5F, 0xD6;	// ret
}

asm {
	Abs::
	BYTES;
	DU8	0x00, 0x00, 0x67, 0x9E;	// fmov d0, x0
	DU8	0x00, 0xC0, 0x60, 0x1E;	// fabs d0, d0
	DU8	0x00, 0x00, 0x66, 0x9E;	// fmov x0, d0
	DU8	0xC0, 0x03, 0x5F, 0xD6;	// ret
}
