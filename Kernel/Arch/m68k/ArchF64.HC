// Sqrt, Sqr, Abs for m68k, in the ISA's own assembly (`ISA m68k;`, host/asm_text.c): the host assembles
// each body with the backend's catalog-checked encoders, and tests/scripts/check_raw_bytes.py
// (make raw-bytes-check) requires `m68k-elf-as -m68040` to give the same bytes for the same text.
// THE CONTRACT, the same on every ISA (KernelB.HH; each is an ordinary call, not an intrinsic):
//   Sqrt(d) -- IEEE square root, correctly rounded to double, round to nearest.
//   Sqr(d)  -- d*d, one correctly rounded IEEE multiply.
//   Abs(d)  -- d with its sign bit cleared (bitwise: Abs(-0.0) is +0.0, NaN stays NaN).
// For a NaN result only NaN-ness is the contract: the PAYLOAD differs by ISA (RISC-V returns the
// canonical 0x7FF8.., x86 the negative "indefinite" 0xFFF8..). Held by
// tests/x86/exec/x_f64contract.hc on every arm.
// The F64 argument is (hi, lo) above the return address, at 4(sp); the result is the pair d0:d1
// (hi, lo). The harness sets FPCR to DOUBLE precision, round to nearest (be_m68k.c K_FPCR_RN),
// so fsqrt/fmul round once, to double, as the other ISAs do -- extended precision followed by a
// second rounding to double could differ in the last bit.
asm {
	Sqrt::
	ISA m68k;
	fmove.d 4(sp),fp0
	fsqrt.x fp0,fp0
	fmove.d fp0,-(sp)		// high word lands at (sp)
	move.l (sp)+,d0
	move.l (sp)+,d1
	rts
}

asm {
	Sqr::
	ISA m68k;
	fmove.d 4(sp),fp0
	fmul.x fp0,fp0
	fmove.d fp0,-(sp)
	move.l (sp)+,d0
	move.l (sp)+,d1
	rts
}
// Abs is bitwise: bit 31 of the high word cleared, the low word unchanged.
asm {
	Abs::
	ISA m68k;
	move.l 4(sp),d0
	bclr #31,d0
	move.l 8(sp),d1
	rts
}
