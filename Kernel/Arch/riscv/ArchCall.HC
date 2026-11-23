// Call for RISC-V (moved verbatim from ArchUtils.HC).
// THE CONTRACT, the same on every ISA (KernelB.HH: I64 Call(U8 *machine_code)):
//   call machine_code with no arguments and return its I64 result; NULL returns 0 without a
//   call. The caller has just WRITTEN those bytes as data, so the body makes instruction fetch
//   see them where the ISA needs that.
// Held by tests/x86/exec/x_callptr.hc on every arm.
// I64 Call(U8 *machine_code=a0); jump to freshly written code and return what it returns.
// Tier 1 of the platform seam (docs/ASM_PORTABILITY.md): this was HolyCall in bootstrap/holy_rt.h,
// so every image took it from the C runtime. It is load-bearing — Kernel/KLoad.HC:183 calls it to
// enter a freshly loaded module, KTask.HC:356 and KCmpStubsRV.HC:214 to run just-compiled code.
//
// The fence.i is the whole point: the caller has just WRITTEN these bytes as data, and RISC-V does
// not guarantee the instruction fetch sees them without one. The C could not write the mnemonic —
// -march=rv64imafdc leaves Zifencei out, so it emitted `.word 0x0000100f` by hand — but this
// assembler has `fencei` (host/parser.c:4787, same encoding).
//
// A real call, not a tail `jr`: `jalr a0` sets ra, so the callee returns HERE and the frame
// behaves exactly as the C version's indirect call did. Its result is already in a0.
asm {
	Call::
	beq	a0,zero,call_null
	addi	sp,sp,-16
	sd	ra,8(sp)
	fencei
	jalr	a0
	ld	ra,8(sp)
	addi	sp,sp,16
	ret
	call_null:
	li	a0,0
	ret
}
