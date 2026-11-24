// Sqrt, Sqr, Abs for m68k, as raw bytes (`BYTES;`, host/parser.c). Every DU8 line is checked
// against `m68k-elf-as -m68040` by tests/scripts/check_raw_bytes.py (make raw-bytes-check).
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
	BYTES;
	DU8	0xF2, 0x2F, 0x54, 0x00, 0x00, 0x04;	// fmove.d 4(sp),fp0
	DU8	0xF2, 0x00, 0x00, 0x04;		// fsqrt.x fp0,fp0
	DU8	0xF2, 0x27, 0x74, 0x00;		// fmove.d fp0,-(sp)  -- high word lands at (sp)
	DU8	0x20, 0x1F;			// move.l (sp)+,d0
	DU8	0x22, 0x1F;			// move.l (sp)+,d1
	DU8	0x4E, 0x75;			// rts
}

asm {
	Sqr::
	BYTES;
	DU8	0xF2, 0x2F, 0x54, 0x00, 0x00, 0x04;	// fmove.d 4(sp),fp0
	DU8	0xF2, 0x00, 0x00, 0x23;		// fmul.x fp0,fp0
	DU8	0xF2, 0x27, 0x74, 0x00;		// fmove.d fp0,-(sp)
	DU8	0x20, 0x1F;			// move.l (sp)+,d0
	DU8	0x22, 0x1F;			// move.l (sp)+,d1
	DU8	0x4E, 0x75;			// rts
}
// Abs is bitwise: bit 31 of the high word cleared, the low word unchanged.
asm {
	Abs::
	BYTES;
	DU8	0x20, 0x2F, 0x00, 0x04;		// move.l 4(sp),d0
	DU8	0x08, 0x80, 0x00, 0x1F;		// bclr #31,d0
	DU8	0x22, 0x2F, 0x00, 0x08;		// move.l 8(sp),d1
	DU8	0x4E, 0x75;			// rts
}
