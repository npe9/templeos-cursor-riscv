// Sqrt, Sqr, Abs for ARM A32, in the ISA's own assembly (`ISA arm32;`, host/asm_text.c): the host assembles
// each body with the backend's catalog-checked encoders, and tests/scripts/check_raw_bytes.py
// (make raw-bytes-check) requires `arm-none-eabi-as -march=armv7-a -mfpu=vfpv3-d16` to give the same bytes for the same text.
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
	ISA arm32;
	vldr d0, [sp]
	vsqrt.f64 d0, d0
	vmov r0, r1, d0
	bx lr
}

asm {
	Sqr::
	ISA arm32;
	vldr d0, [sp]
	vmul.f64 d0, d0, d0
	vmov r0, r1, d0
	bx lr
}
// Abs is bitwise: the low word unchanged, bit 31 of the high word cleared.
asm {
	Abs::
	ISA arm32;
	ldr r0, [sp]
	ldr r1, [sp, #4]
	bic r1, r1, #0x80000000
	bx lr
}
