// Floor, Trunc, Round and CPUId for m68k, in the ISA's own assembly (`ISA m68k;`,
// host/asm_text.c). raw-bytes-check requires `m68k-elf-as -m68040` to give the same bytes for the
// same text. The sibling of Kernel/Arch/riscv/ArchUtils.HC and Kernel/Arch/x86_64/ArchUtils.HC.
//
// The F64 argument is (hi, lo) above the return address, at 4(sp); the result is the pair d0:d1
// (hi, lo), as in ArchF64.HC.
// Floor / Trunc / Round truncate IN THE FP UNIT (fintrz, no trip through an integer register, which
// on this arm holds 32 bits) and correct by one with a compare: fs<cc> sets a byte to 0 or 0xFF,
// extb.l makes it 0 or -1, and fmove.l brings that back as a double to add. The correction uses
// r = d - Trunc(d), which is exact. Every result is an addition whose other operand is +0.0 or an
// integer, so -0.0 comes back +0.0, as on the other arms. Outside the I64 range they return d's
// own integral value (fintrz is exact there), and NaN stays NaN: each arm keeps its ISA's answer.
// On a real 68040 fintrz is emulated by the FPSP (be_m68k.c); QEMU implements it.
asm {
	Trunc::
	ISA m68k;
	fmove.d 4(sp),fp0
	fintrz.x fp0,fp0
	moveq #0,d0
	fmove.l d0,fp1
	fadd.x fp1,fp0		// -0.0 + +0.0 = +0.0
	fmove.d fp0,-(sp)
	move.l (sp)+,d0
	move.l (sp)+,d1
	rts
}
// Floor: Trunc, minus one when d < Trunc(d).
asm {
	Floor::
	ISA m68k;
	fmove.d 4(sp),fp0
	fintrz.x fp0,fp1
	fcmp.x fp1,fp0		// d - t
	fsolt d0		// 0xFF when d < t (false for NaN)
	extb.l d0
	fmove.l d0,fp0
	fadd.x fp1,fp0
	fmove.d fp0,-(sp)
	move.l (sp)+,d0
	move.l (sp)+,d1
	rts
}
// Round: nearest, ties AWAY from zero (RISC-V's rmm, AArch64's fcvtas). Trunc, plus one when
// r >= 0.5, minus one when r <= -0.5. 0.5 is 1/2, a division: no constant pool, and fscale is
// FPSP-emulated on a real 68040.
asm {
	Round::
	ISA m68k;
	fmove.d 4(sp),fp0
	fintrz.x fp0,fp1	// t
	fsub.x fp1,fp0		// r = d - t
	moveq #1,d0
	fmove.l d0,fp2
	moveq #2,d0
	fmove.l d0,fp3
	fdiv.x fp3,fp2		// 0.5
	moveq #0,d0
	fmove.l d0,fp3
	fsub.x fp2,fp3		// -0.5
	fcmp.x fp2,fp0
	fsoge d1		// 0xFF when r >= 0.5
	fcmp.x fp3,fp0
	fsole d0		// 0xFF when r <= -0.5
	extb.l d0
	extb.l d1
	sub.l d1,d0		// -1, 0 or +1
	fmove.l d0,fp0
	fadd.x fp1,fp0
	fmove.d fp0,-(sp)
	move.l (sp)+,d0
	move.l (sp)+,d1
	rts
}
// CPUId(leaf, res): the m68k has no identification instruction or register (the 68060's PCR
// is the first), so the CPU is named the way Motorola's own probes name it: by which bits of
// the cache control register exist. All ones are written to CACR and read back, then the old
// value is restored. Only implemented bits stick, and the set differs per model. res->rax gets
// that mask (the leaf is ignored); rbx, rcx and rdx are 0. Big-endian: rax's low word is at +4.
// The caller pushes argument 0 FIRST (be_m68k.c IC_ENTER: argument i of n is at 4 + (n-1-i)*8),
// so the LAST argument is nearest the return address: res is at 4(sp), its 32-bit low word at
// 8(sp), and the leaf at 12(sp).
asm {
	CPUId::
	ISA m68k;
	movea.l 8(sp),a0
	movec cacr,d1
	moveq #-1,d0
	movec d0,cacr
	movec cacr,d0
	movec d1,cacr
	moveq #0,d1
	move.l d1,(a0)
	move.l d0,4(a0)
	move.l d1,8(a0)
	move.l d1,12(a0)
	move.l d1,16(a0)
	move.l d1,20(a0)
	move.l d1,24(a0)
	move.l d1,28(a0)
	rts
}
