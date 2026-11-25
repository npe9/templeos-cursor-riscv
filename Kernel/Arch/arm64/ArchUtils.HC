// Floor, Trunc, Round and CPUId for AArch64, in the ISA's own assembly (`ISA arm64;`,
// host/asm_text.c). raw-bytes-check requires `aarch64-elf-as` to give the same bytes for the
// same text. This is the arm64 sibling of Kernel/Arch/riscv/ArchUtils.HC, and holds only that
// file's portable CONTRACTS. RVBpFence and _GET_MCAUSE serve the RISC-V debugger and CSR
// decoder, which an arm64 image does not include.
//
// Floor / Trunc / Round: the same shape as the RISC-V bodies. Convert to a signed I64 in the
// rounding mode, then back to F64. That reproduces RISC-V's answers outside the I64 range: a
// value past 2^63 saturates, so Floor(1e30) is 2^63, and -0 comes back +0. The one difference
// is NaN. RISC-V's fcvt gives 2^63-1 and AArch64's gives 0, so Floor(NaN) here is +0.0, not
// 2^63. Each arm keeps its ISA's own NaN answer; the oracle pins it per arm.
// The F64 argument is its bit pattern in x0, and so is the result.
asm {
	Floor::
	ISA arm64;
	fmov d0, x0
	fcvtms x9, d0		// toward -inf
	scvtf d0, x9
	fmov x0, d0
	ret
}

asm {
	Trunc::
	ISA arm64;
	fmov d0, x0
	fcvtzs x9, d0		// toward zero
	scvtf d0, x9
	fmov x0, d0
	ret
}

// Round: nearest, ties AWAY from zero (fcvtas), the same as RISC-V's rmm.
asm {
	Round::
	ISA arm64;
	fmov d0, x0
	fcvtas x9, d0
	scvtf d0, x9
	fmov x0, d0
	ret
}

// CPUId(func, res): x86 CPUID has no AArch64 analogue. Like the RISC-V body, it ignores func,
// fills the 32-byte res buffer (x1) with this ISA's four identity registers, and returns 0:
//   res[0] MIDR_EL1 (implementer/part/revision)   res[1] MPIDR_EL1 (core affinity)
//   res[2] ID_AA64PFR0_EL1 (ELs, FP/SIMD)         res[3] ID_AA64ISAR0_EL1 (atomics, CRC, ...)
asm {
	CPUId::
	ISA arm64;
	mrs x9, midr_el1
	str x9, [x1]
	mrs x9, mpidr_el1
	str x9, [x1, #8]
	mrs x9, id_aa64pfr0_el1
	str x9, [x1, #16]
	mrs x9, id_aa64isar0_el1
	str x9, [x1, #24]
	movz x0, #0
	ret
}
