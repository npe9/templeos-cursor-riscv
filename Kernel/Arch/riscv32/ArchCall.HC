// Call for rv32. Not rv64's body, which saved ra with `sd` -- an illegal instruction here
// (mcause 2 at Call+8, measured). The pointer is the low word of the first argument, a0; the
// callee's I64 result is already the pair a0:a1.
// THE CONTRACT, the same on every ISA (KernelB.HH: I64 Call(U8 *machine_code)):
//   call machine_code with no arguments and return its I64 result; NULL returns 0 without a
//   call. The caller has just WRITTEN those bytes as data, so the body makes instruction fetch
//   see them where the ISA needs that.
// Held by tests/x86/exec/x_callptr.hc on every arm.
asm {
	Call::
	beq	a0,zero,call_null
	addi	sp,sp,-16
	sw	ra,12(sp)
	fencei
	jalr	a0
	lw	ra,12(sp)
	addi	sp,sp,16
	ret
	call_null:
	li	a0,0
	li	a1,0
	ret
}
