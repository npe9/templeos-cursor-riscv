// Call for m68k, as raw bytes (`BYTES;`, host/parser.c). Every DU8 line is checked against
// `m68k-elf-as -m68000` by tests/scripts/check_raw_bytes.py (make raw-bytes-check).
// THE CONTRACT, the same on every ISA (KernelB.HH: I64 Call(U8 *machine_code)):
//   call machine_code with no arguments and return its I64 result; NULL returns 0 without a
//   call. The caller has just WRITTEN those bytes as data, so the body makes instruction fetch
//   see them where the ISA needs that.
// Held by tests/x86/exec/x_callptr.hc on every arm.
// The argument is (hi, lo) above the return address, so the 32-bit pointer is the LOW word at
// 8(sp); the result is the pair d0:d1, which the callee sets. OPEN: a 68020/030 I-cache or a
// 68040 one would need flushing (CINVA is privileged); the 68000 has none and QEMU models none.
asm {
	Call::
	BYTES;
	DU8	0x22, 0x2F, 0x00, 0x08;	// move.l 8(sp),d1
	DU8	0x67, 0x06;		// beq.s .+8  -- NULL: d1 is already 0
	DU8	0x20, 0x41;		// move.l d1,a0
	DU8	0x4E, 0x90;		// jsr (a0)
	DU8	0x4E, 0x75;		// rts
	DU8	0x70, 0x00;		// moveq #0,d0
	DU8	0x4E, 0x75;		// rts
}
