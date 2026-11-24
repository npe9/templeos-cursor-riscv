// Sqrt, Sqr, Abs for rv32. Not rv64's bodies: `fmv.d.x` does not exist on rv32, and an F64 is
// a PAIR here -- argument (a0 low, s1 high), result (a0 low, a1 high) -- so the value goes
// through the stack with fld/fsd, as the rv32 backend's own F64 code does.
// THE CONTRACT, the same on every ISA (KernelB.HH; each is an ordinary call, not an intrinsic):
//   Sqrt(d) -- IEEE square root, correctly rounded to double, round to nearest.
//   Sqr(d)  -- d*d, one correctly rounded IEEE multiply.
//   Abs(d)  -- d with its sign bit cleared (bitwise: Abs(-0.0) is +0.0, NaN stays NaN).
// For a NaN result only NaN-ness is the contract: the PAYLOAD differs by ISA (RISC-V returns the
// canonical 0x7FF8.., x86 the negative "indefinite" 0xFFF8..). Held by
// tests/x86/exec/x_f64contract.hc on every arm.
asm {
	Sqrt::
	addi	sp,sp,-16
	sw	a0,0(sp)
	sw	s1,4(sp)
	fld	fa0,0(sp)
	fsqrtd	fa0,fa0
	fsd	fa0,0(sp)
	lw	a0,0(sp)
	lw	a1,4(sp)
	addi	sp,sp,16
	ret
}

asm {
	Sqr::
	addi	sp,sp,-16
	sw	a0,0(sp)
	sw	s1,4(sp)
	fld	fa0,0(sp)
	fmuld	fa0,fa0,fa0
	fsd	fa0,0(sp)
	lw	a0,0(sp)
	lw	a1,4(sp)
	addi	sp,sp,16
	ret
}
// Abs is bitwise: the low word unchanged, bit 31 of the high word cleared.
asm {
	Abs::
	slli	a1,s1,1
	srli	a1,a1,1
	ret
}
