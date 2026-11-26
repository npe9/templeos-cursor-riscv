// Floor, Trunc, Round and CPUId for x86-64, in the ISA's own assembly (`ISA x86-64;`,
// host/asm_text.c). raw-bytes-check requires `x86_64-elf-as` to give the same bytes for the same
// text. The sibling of Kernel/Arch/riscv/ArchUtils.HC and Kernel/Arch/arm64/ArchUtils.HC.
//
// The F64 argument is its bit pattern in rdi, the result its bit pattern in rax.
// Floor / Trunc / Round convert to a signed I64 with cvttsd2si (toward zero) and correct it, with
// no SSE4.1 roundsd, so they run on any x86-64. The correction uses r = d - Trunc(d), which is
// exact for every d inside the I64 range. Outside that range, and for NaN, cvttsd2si gives the
// "integer indefinite" -2^63, so Floor(1e30) and Floor(NaN) are -2^63 here, where RISC-V
// saturates to 2^63 (and gives 2^63-1 for NaN) and AArch64 gives 2^63 and +0.0. Each arm keeps its
// ISA's own answer. -0.0 comes back +0.0, as on the other arms.
asm {
	Trunc::
	ISA x86-64;
	movq xmm0, rdi
	cvttsd2si rax, xmm0
	cvtsi2sd xmm0, rax
	movq rax, xmm0
	ret
}
// Floor: Trunc, minus one when d - Trunc(d) < 0.
asm {
	Floor::
	ISA x86-64;
	movq xmm0, rdi
	cvttsd2si rax, xmm0
	cvtsi2sd xmm1, rax
	subsd xmm0, xmm1
	movabs rcx, 0
	movq xmm1, rcx
	cmpsd xmm0, xmm1, 1
	movq rcx, xmm0
	add rax, rcx
	cvtsi2sd xmm0, rax
	movq rax, xmm0
	ret
}
// Round: nearest, ties AWAY from zero (RISC-V's rmm, AArch64's fcvtas). Trunc, plus one when
// r >= 0.5, minus one when r <= -0.5. cmpsd writes all-ones (-1) or zero, so subtracting the
// first mask adds one and adding the second subtracts one.
asm {
	Round::
	ISA x86-64;
	movq xmm0, rdi
	cvttsd2si rax, xmm0
	cvtsi2sd xmm1, rax
	subsd xmm0, xmm1
	movq rdx, xmm0
	movabs rcx, 0x3FE0000000000000
	movq xmm2, rcx
	cmpsd xmm2, xmm0, 2
	movq rcx, xmm2
	sub rax, rcx
	movq xmm0, rdx
	movabs rcx, 0xBFE0000000000000
	movq xmm2, rcx
	cmpsd xmm0, xmm2, 2
	movq rcx, xmm0
	add rax, rcx
	cvtsi2sd xmm0, rax
	movq rax, xmm0
	ret
}
// CPUId(leaf, res): the real CPUID, subleaf 0, into res = CRAXRBCRCXRDX {rax, rbx, rcx, rdx}.
// Writing a 32-bit register zero-extends it, so each 8-byte slot holds its 32-bit result. rbx is
// saved: CPUID clobbers it, and the caller may rely on it.
asm {
	CPUId::
	ISA x86-64;
	push rbx
	mov eax, edi
	xor ecx, ecx
	cpuid
	mov [rsi], rax
	mov [rsi+8], rbx
	mov [rsi+16], rcx
	mov [rsi+24], rdx
	pop rbx
	xor eax, eax
	ret
}
