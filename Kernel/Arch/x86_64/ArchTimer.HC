// ASP (Kernel/Arch/x86_64/): the board-timer counter read, moved verbatim out of
// Kernel/Drv/X86Tsc.HC, which keeps the PIT calibration in portable HolyC. In the ISA's own
// assembly (`ISA x86-64;`, host/asm_text.c).
// GetTSC: a monotonic tick count in units of CONFIG_TIMEBASE_FREQ (the RVTimer.HC contract). Here
// it is rdtsc, edx:eax joined. raw-bytes-check holds the bytes to `x86_64-elf-as`.
asm {
	GetTSC::
	ISA x86-64;
	rdtsc
	shl rdx, 32
	or rax, rdx
	ret
}
