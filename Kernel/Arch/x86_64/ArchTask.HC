// The two context switches the kernel's schedulers call, for x86-64, in the ISA's own assembly
// (`ISA x86-64;`, host/asm_text.c). On rv64 the C runtime supplies them (bootstrap/holy_rt.h
// HolyRVTaskSwitch / HolyRVCtxSw); here they are part of the image (SELF_HOST_PER_ISA 5.3, K3).
// The sibling of Kernel/Arch/arm64/ArchTask.HC.
//
// WHAT IS SAVED. The SysV callee-saved registers rbx, rbp and r12-r15; the return address is
// the one the call pushed. The HolyC x86 back end keeps nothing in rbx or r12-r15 (its
// accumulator is rax, its scratch r10/r11, its eval stack the machine stack, its frame rbp), so
// saving them is for the ABI and for asm bodies, not for HolyC. No XMM register is saved: the
// back end's F64 code keeps nothing in one across a call.
//
// RVTaskSwitch(save, load): the 14-word context KBootRV's RVSpawn/RVYield plant. Same INDICES
// as the RISC-V one: [0] = return address, [1] = sp, [2..7] = rbx, rbp, r12..r15. The saved sp
// is the one the call returns to (rsp + 8), so a switch-in is `mov rsp; jmp`, which is the
// `ret` the save skipped. A spawned slot has [0] = entry, [1] = a 16-aligned stack top and
// zeros, so its first switch-in jumps to the entry with rbp = 0 and rsp % 16 = 0, eight off
// the SysV entry alignment. Nothing the back end emits needs that alignment (no aligned SSE
// access), and a spawned entry never returns (it ends in RVTaskExit).
asm {
	RVTaskSwitch::
	ISA x86-64;
	mov rax, [rsp]
	mov [rdi], rax
	lea rax, [rsp+8]
	mov [rdi+8], rax
	mov [rdi+16], rbx
	mov [rdi+24], rbp
	mov [rdi+32], r12
	mov [rdi+40], r13
	mov [rdi+48], r14
	mov [rdi+56], r15
	mov rbx, [rsi+16]
	mov rbp, [rsi+24]
	mov r12, [rsi+32]
	mov r13, [rsi+40]
	mov r14, [rsi+48]
	mov r15, [rsi+56]
	mov rsp, [rsi+8]
	mov rcx, [rsi]
	xor eax, eax
	jmp rcx
}
// RVCtxSw(from_rsp_slot, to_rsp_slot): the kernel Yield's switch over CTask.rsp. The frame is
// built on the CURRENT task's stack and the new rsp stored in *from_rsp_slot, then
// *to_rsp_slot is loaded and unwound. The layout keeps RVKFixSpawnFrame's (KTask.HC) INDICES:
// words 0..11 callee registers (rbx, rbp, r12..r15, then six pad words), word 12 the return
// address, which here is the one the call pushed. RVKFixSpawnFrame puts a 16-aligned frame at
// (top - 104) & ~15, so a spawned task enters through the `ret` with rsp % 16 = 8: the SysV
// entry alignment.
asm {
	RVCtxSw::
	ISA x86-64;
	sub rsp, 96
	mov [rsp], rbx
	mov [rsp+8], rbp
	mov [rsp+16], r12
	mov [rsp+24], r13
	mov [rsp+32], r14
	mov [rsp+40], r15
	mov [rdi], rsp
	mov rsp, [rsi]
	mov rbx, [rsp]
	mov rbp, [rsp+8]
	mov r12, [rsp+16]
	mov r13, [rsp+24]
	mov r14, [rsp+32]
	mov r15, [rsp+40]
	add rsp, 96
	xor eax, eax
	ret
}
// X86CallOnStack(top, fn, arg): call fn(arg) with rsp = top (16-aligned), then come back on the
// caller's stack. A boot stub's stack is small, so the compiler runs on one the kernel
// allocates. The old rsp is saved on the NEW stack and only caller-saved registers are used.
// rsp is 16-aligned at the call, as SysV wants; fn is HolyC (caller pops), so rsp is the same
// after it returns and [rsp] still holds the old one.
asm {
	X86CallOnStack::
	ISA x86-64;
	mov rax, rsp
	mov rsp, rdi
	sub rsp, 16
	mov [rsp], rax
	mov rdi, rdx
	call rsi
	mov rsp, [rsp]
	ret
}
// Declared here because KBootRV (RVYield) and KRtPort (_YIELD) call them: the guest, as stock,
// refuses a call to a name it has not seen, so the project includes this file before KBootRV.
_extern RVTaskSwitch I64 RVTaskSwitch(I64 *save, I64 *load);
_extern RVCtxSw U0 RVCtxSw(I64 *from_rsp_slot, I64 *to_rsp_slot);
_extern X86CallOnStack U0 X86CallOnStack(I64 top, U0 (*fn)(I64), I64 arg);
