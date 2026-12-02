// Call for m68k, in the ISA's own assembly (`ISA m68k;`, host/asm_text.c): the host assembles
// each body with the backend's catalog-checked encoders, and tests/scripts/check_raw_bytes.py
// (make raw-bytes-check) requires `m68k-elf-as -m68040` to give the same bytes for the same text.
// THE CONTRACT, the same on every ISA (KernelB.HH: I64 Call(U8 *machine_code)):
//   call machine_code with no arguments and return its I64 result; NULL returns 0 without a
//   call. The caller has just WRITTEN those bytes as data, so the body makes instruction fetch
//   see them where the ISA needs that.
// Held by tests/x86/exec/x_callptr.hc on every arm.
// The argument is (hi, lo) above the return address, so the 32-bit pointer is the LOW word at
// 8(sp); the result is the pair d0:d1, which the callee sets. Before the jump, `cpusha bc`
// pushes the 68040's copyback data cache and invalidates its instruction cache (as
// M68kSyncCode, ArchTrap.HC): supervisor only, 68040/060 only, and QEMU models no cache, so
// only the bytes are checked.
asm {
	Call::
	ISA m68k;
	move.l 8(sp),d1
	beq.s null		// NULL: d1 is already 0
	move.l d1,a0
	cpusha bc
	jsr (a0)
	rts
	null:
	moveq #0,d0
	rts
}
