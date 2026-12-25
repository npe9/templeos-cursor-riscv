// The x86-64 interrupt descriptor table and the REPL's fault recovery, in HolyC plus the ISA's
// own assembly (`ISA x86-64;`). On rv64 the C runtime supplies these names (bootstrap/holy_rt.h
// HolyRVTrapInit, HolyRVTrapRecoverArm, ...); here they are part of the image (K3 of
// docs/SELF_HOST_PER_ISA.md 5.3). The sibling of Kernel/Arch/arm64/ArchTrap.HC.
//
// STATE. One CX86Trap. An asm{} block cannot name a HolyC global and x86 has no spare system
// register for it (arm64 uses TPIDR_EL1), so the state's address is an IMMEDIATE: each vector
// stub is built at run time with it in a `movabs rax`, and RVTrapInit patches the same
// immediate into RVTrapRecoverArm's first instruction (the code is RAM; x86 keeps
// instruction fetch coherent with stores). Offsets below are the asm's; keep the class and the
// asm in step.
//
// THE IDT covers vectors 0..31, the CPU exceptions, with 64-bit interrupt gates (IF cleared on
// entry) on the code selector the CPU is running with. Nothing here enables interrupts: the
// boot harness masks both PICs and K3 runs with IF = 0. A vector past 31 is beyond the limit
// and would raise #GP.
//
// THE STUBS. The CPU pushes an error code for vectors 8, 10-14, 17, 21, 29 and 30 and not for
// the others, so each stub is a copy of X86VecSlot that, for the others, starts with a
// `push 0` in its place: every frame then has the same shape. The stub pushes the vector, rax
// and rcx, loads the state into rax and jumps to X86TrapEntry through it.
//
// RECOVERY is setjmp/longjmp, as on RISC-V. RVTrapRecoverArm() saves the return address, the
// sp it will return to, rbp and the SysV callee-saved rbx and r12-r15 (the HolyC x86 back end
// keeps nothing in those, but asm bodies may), and returns 0. A CPU exception or
// an NMI (DogOn's, Drv/X86HpetDog.HC), but not a double fault, while armed disarms, restores them
// and returns to the saved return address with rax = 1, so the call returns a second time with 1.
// It returns by iretq, because the CPU holds back every NMI after one until then. The frame is the
// CPU's own, rewritten where it lies: nothing is pushed at the saved sp, below which the asm
// stepper's parked registers are. RFLAGS become 2 (IF = 0, as the kernel runs). Anything else
// (not armed, #DF) goes to X86TrapPanic, which prints the frame and halts.
//
// RVTrapRecoverCause = error code << 8 | vector, Epc = the faulting rip, Tval = CR2 (the fault
// address of a #PF; stale for other vectors), Ra = the interrupted rsp (x86 keeps no return
// address in a register) -- the x86 meanings of RISC-V's mcause / mepc / mtval / ra.
#define X86_TRAP_VECS 32
class CX86Trap
{
  I64 rec_ret, rec_sp, rec_fp, armed;
  // 0, 8, 16, 24
  I64 err, rip, cr2, rsp;
  // 32, 40, 48, 56: the last exception
  I64 entry, panic, vec;
  // 64 X86TrapEntry, 72 X86TrapPanic, 80 vector
  I64 traps;
  // 88: exceptions taken
  I64 rbx, r12, r13, r14, r15;
  // 96..128: the callee-saved registers RVTrapRecoverArm saved
  // One pointer per declaration: in `U8 *a, *b;` the second is mis-typed as pointing at 8-byte
  // units (limit #32), so idt + i * 16 would step 128 bytes.
  U8 *slots;
  U8 *idt;
};
CX86Trap x86_trap_state;
// The stub template. Bytes 0-1 are the `push 0` an error-code vector skips, byte 3 is the
// vector (patched), bytes 8-15 the state's address (patched). X86_VEC_SLOT_BYTES must equal its
// length; RVTrapInit checks the opcodes it patches around.
#define X86_VEC_SLOT_BYTES 22
#define X86_VEC_SLOT_STRIDE 32
asm {
	X86VecSlot::
	ISA x86-64;
	push 0
	push 0
	push rax
	push rcx
	movabs rax, 0
	mov rcx, [rax+64]
	jmp rcx
}
// Entered from a stub: rax = &x86_trap_state, and on the stack [rsp] = rcx, +8 = rax,
// +16 = vector, +24 = error code, then the CPU's frame: +32 rip, +40 cs, +48 rflags, +56 rsp,
// +64 ss.
asm {
	X86TrapEntry::
	ISA x86-64;
	mov rcx, [rsp+16]
	mov [rax+80], rcx
	mov rcx, [rsp+24]
	mov [rax+32], rcx
	mov rcx, [rsp+32]
	mov [rax+40], rcx
	mov rcx, cr2
	mov [rax+48], rcx
	mov rcx, [rsp+56]
	mov [rax+56], rcx
	mov rcx, [rax+88]
	add rcx, 1
	mov [rax+88], rcx
	mov rcx, [rax+80]
	cmp rcx, 32
	jae panic
	cmp rcx, 8
	je panic
	mov rcx, [rax+24]
	test rcx, rcx
	je panic
	xor ecx, ecx
	mov [rax+24], rcx
	mov rbx, [rax+96]
	mov r12, [rax+104]
	mov r13, [rax+112]
	mov r14, [rax+120]
	mov r15, [rax+128]
	mov rbp, [rax+16]
	mov rcx, [rax]
	mov [rsp+32], rcx
	movabs rcx, 2
	mov [rsp+48], rcx
	mov rcx, [rax+8]
	mov [rsp+56], rcx
	add rsp, 32
	xor eax, eax
	add rax, 1
	iretq
	panic:
	mov rdi, rax
	mov rcx, [rax+72]
	call rcx
	hang:
	hlt
	jmp hang
}
// RVTrapRecoverArm(): returns 0 now, and 1 again after a CPU exception while armed. The
// `movabs rax, 0` is patched to the state's address by RVTrapInit.
asm {
	RVTrapRecoverArm::
	ISA x86-64;
	movabs rax, 0
	mov rcx, [rsp]
	mov [rax], rcx
	lea rcx, [rsp+8]
	mov [rax+8], rcx
	mov [rax+16], rbp
	mov [rax+96], rbx
	mov [rax+104], r12
	mov [rax+112], r13
	mov [rax+120], r14
	mov [rax+128], r15
	xor ecx, ecx
	add rcx, 1
	mov [rax+24], rcx
	xor eax, eax
	ret
}

asm {
	X86Lidt::
	ISA x86-64;
	lidt [rdi]
	ret
}

asm {
	X86Sidt::
	ISA x86-64;
	sidt [rdi]
	ret
}

asm {
	X86GetCs::
	ISA x86-64;
	mov eax, cs
	ret
}

asm {
	X86GetCr3::
	ISA x86-64;
	mov rax, cr3
	ret
}
_extern X86VecSlot U0 X86VecSlot();
_extern X86TrapEntry U0 X86TrapEntry();
_extern RVTrapRecoverArm I64 RVTrapRecoverArm();
_extern X86Lidt U0 X86Lidt(I64 *desc);
_extern X86Sidt U0 X86Sidt(I64 *desc);
_extern X86GetCs I64 X86GetCs();
U0 X86TrapPanic(CX86Trap *st)
{
  //The exception nothing recovers: say what it was, then stop.
  Print("\nKTRAP vec=%d err=%X rip=%X cr2=%X rsp=%X\n", st->vec, st->err, st->rip, st->cr2, st->rsp);
  while (TRUE)
    ;
}

Bool X86VecHasErr(I64 v)
{
  //The exceptions for which the CPU pushes an error code.
  return v == 8 || (v >= 10 && v <= 14) || v == 17 || v == 21 || v == 29 || v == 30;
}

I64 X86TrapIdtBase()
{
  //IDTR's base, as sidt reads it (the limit is the low 16 bits of the first word).
  I64 d[2];
  d[0] = 0;
  d[1] = 0;
  X86Sidt(d);
  return (d[0](U64) >> 16) | (d[1] << 48);
}

I64 X86TrapIdtLimit()
{
  I64 d[2];
  d[0] = 0;
  d[1] = 0;
  X86Sidt(d);
  return d[0] & 0xFFFF;
}

I64 RVTrapInit()
{
  //Build the stubs and the IDT once, then load IDTR. Safe to call again.
  // One pointer per declaration: a second `*p` in a comma list is mis-typed (limit #32).
  U8 *src = &X86VecSlot;
  U8 *rec = &RVTrapRecoverArm;
  U8 *s;
  I64 *g;
  I64 *imm;
  I64 i, j, b, start, h, sel, st = &x86_trap_state;
  I64 d[2];
  if (src[0] != 0x6A || src[2] != 0x6A || src[6] != 0x48 || src[7] != 0xB8 || rec[0] != 0x48 || rec[1] != 0xB8) {
    Print("\nKPANIC: X86VecSlot / RVTrapRecoverArm are not the bytes RVTrapInit patches\n");
    while (TRUE)
      ;
  }
  if (!x86_trap_state.idt) {
    x86_trap_state.slots = MAlloc(X86_TRAP_VECS *X86_VEC_SLOT_STRIDE + 64);
    x86_trap_state.idt = MAlloc(X86_TRAP_VECS * 16 + 64);
    sel = X86GetCs & 0xFFFF;
    for (i = 0; i < X86_TRAP_VECS; i++) {
      s = x86_trap_state.slots + i * X86_VEC_SLOT_STRIDE;
      start = 0;
      if (X86VecHasErr(i))
        start = 2;
      // Ascending order, one byte at a time, each byte computed before it is written.
      for (j = start; j < X86_VEC_SLOT_BYTES; j++) {
        b = src[j];
        if (j == 3)
          b = i;
        else if (j >= 8 && j < 16)
          b = (st >> (8 * (j - 8))) & 0xFF;
        s[j - start] = b;
      }
      // A 64-bit interrupt gate: offset 15..0, selector, type 0x8E (present, DPL 0), offset
      // 31..16; then offset 63..32.
      h = s;
      g = x86_trap_state.idt + i * 16;
      g[0] = (h & 0xFFFF) | (sel << 16) | (0x8E00 << 32) | (((h >> 16) & 0xFFFF) << 48);
      g[1] = (h >> 32) & 0xFFFFFFFF;
    }
  }
  x86_trap_state.entry = &X86TrapEntry;
  x86_trap_state.panic = &X86TrapPanic;
  imm = rec + 2;
  *imm = st;
  d[0] = (X86_TRAP_VECS * 16 - 1) | (x86_trap_state.idt(I64) << 16);
  d[1] = (x86_trap_state.idt(I64) >> 48) & 0xFFFF;
  X86Lidt(d);
  return 0;
}

I64 RVTrapRecoverDisarm()
{
  x86_trap_state.armed = 0;
  return 0;
}

I64 RVTrapRecoverCause()
{
  return x86_trap_state.err << 8 | x86_trap_state.vec;
}

I64 RVTrapRecoverEpc()
{
  return x86_trap_state.rip;
}

I64 RVTrapRecoverTval()
{
  return x86_trap_state.cr2;
}

I64 RVTrapRecoverRa()
{
  return x86_trap_state.rsp;
}

I64 RVCrashMonInit()
{
  //No crash monitor on this ISA yet: an unrecovered fault prints KTRAP and halts.
  return RVTrapInit;
}
