// Sqrt, Sqr, Abs for ARM A32, as raw bytes (`BYTES;`, host/parser.c). Every DU8 line is checked
// against `arm-none-eabi-as -march=armv7-a -mfpu=vfpv3-d16` by tests/scripts/check_raw_bytes.py (make raw-bytes-check).
// THE CONTRACT, the same on every ISA (KernelB.HH; each is an ordinary call, not an intrinsic):
//   Sqrt(d) -- IEEE square root, correctly rounded to double, round to nearest.
//   Sqr(d)  -- d*d, one correctly rounded IEEE multiply.
//   Abs(d)  -- d with its sign bit cleared (bitwise: Abs(-0.0) is +0.0, NaN stays NaN).
// For a NaN result only NaN-ness is the contract: the PAYLOAD differs by ISA (RISC-V returns the
// canonical 0x7FF8.., x86 the negative "indefinite" 0xFFF8..). Held by
// tests/x86/exec/x_f64contract.hc on every arm.
// The F64 argument is on the stack, (lo, hi) at [sp]; the result is the pair r0:r1. d0 is a
// scratch register under AAPCS-VFP.
asm {
	Sqrt::
	BYTES;
	DU8	0x00, 0x0B, 0x9D, 0xED;	// vldr d0, [sp]
	DU8	0xC0, 0x0B, 0xB1, 0xEE;	// vsqrt.f64 d0, d0
	DU8	0x10, 0x0B, 0x51, 0xEC;	// vmov r0, r1, d0
	DU8	0x1E, 0xFF, 0x2F, 0xE1;	// bx lr
}

asm {
	Sqr::
	BYTES;
	DU8	0x00, 0x0B, 0x9D, 0xED;	// vldr d0, [sp]
	DU8	0x00, 0x0B, 0x20, 0xEE;	// vmul.f64 d0, d0, d0
	DU8	0x10, 0x0B, 0x51, 0xEC;	// vmov r0, r1, d0
	DU8	0x1E, 0xFF, 0x2F, 0xE1;	// bx lr
}
// Abs is bitwise: the low word unchanged, bit 31 of the high word cleared.
asm {
	Abs::
	BYTES;
	DU8	0x00, 0x00, 0x9D, 0xE5;	// ldr r0, [sp]
	DU8	0x04, 0x10, 0x9D, 0xE5;	// ldr r1, [sp, #4]
	DU8	0x02, 0x11, 0xC1, 0xE3;	// bic r1, r1, #0x80000000
	DU8	0x1E, 0xFF, 0x2F, 0xE1;	// bx lr
}
