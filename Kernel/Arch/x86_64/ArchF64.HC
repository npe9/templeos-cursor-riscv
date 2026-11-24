// Sqrt, Sqr, Abs for x86-64, as raw bytes (`BYTES;`, host/parser.c). Every DU8 line is checked
// against `x86_64-elf-as` by tests/scripts/check_raw_bytes.py (make raw-bytes-check).
// THE CONTRACT, the same on every ISA (KernelB.HH; each is an ordinary call, not an intrinsic):
//   Sqrt(d) -- IEEE square root, correctly rounded to double, round to nearest.
//   Sqr(d)  -- d*d, one correctly rounded IEEE multiply.
//   Abs(d)  -- d with its sign bit cleared (bitwise: Abs(-0.0) is +0.0, NaN stays NaN).
// For a NaN result only NaN-ness is the contract: the PAYLOAD differs by ISA (RISC-V returns the
// canonical 0x7FF8.., x86 the negative "indefinite" 0xFFF8..). Held by
// tests/x86/exec/x_f64contract.hc on every arm.
// The F64 argument is its bit pattern in rdi, the result its bit pattern in rax.
asm {
	Sqrt::
	BYTES;
	DU8	0x66, 0x48, 0x0F, 0x6E, 0xC7;	// movq xmm0,rdi
	DU8	0xF2, 0x0F, 0x51, 0xC0;		// sqrtsd xmm0,xmm0
	DU8	0x66, 0x48, 0x0F, 0x7E, 0xC0;	// movq rax,xmm0
	DU8	0xC3;				// ret
}

asm {
	Sqr::
	BYTES;
	DU8	0x66, 0x48, 0x0F, 0x6E, 0xC7;	// movq xmm0,rdi
	DU8	0xF2, 0x0F, 0x59, 0xC0;		// mulsd xmm0,xmm0
	DU8	0x66, 0x48, 0x0F, 0x7E, 0xC0;	// movq rax,xmm0
	DU8	0xC3;				// ret
}

asm {
	Abs::
	BYTES;
	DU8	0x48, 0x89, 0xF8;		// mov rax,rdi
	DU8	0x48, 0x0F, 0xBA, 0xF0, 0x3F;	// btr rax,63
	DU8	0xC3;				// ret
}
