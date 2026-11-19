// ASP (Kernel/Arch/riscv/): the RISC-V CSR readers behind the register explorer (Kernel/RVExplore.HC)
// and the deliberate illegal instruction behind `fault`. Moved verbatim from Kernel/RVWinSerial.HC:
// reading a named CSR is this ISA's own operation, so the words belong to its ASP and not to a
// file every arm's image includes (docs/SELF_HOST_PER_ISA.md section 2, the gap metric). Another
// arm supplies its own Kernel/Arch/<isa>/ArchCsr.HC, or leaves the names undefined -- never a stub
// that reads 0.
asm {
	RVWinCsrrMstatus::
	csrr	a0, 0x300
	ret
	RVWinCsrrFcsr::
	csrr	a0, 0x003
	ret
	#ifdef CONFIG_HAS_PMP
	// PMP is optional in the ISA: reading pmpcfg/pmpaddr on a hart without it raises an illegal
	// instruction, so whether these stubs exist at all is a configuration question (CONFIG_HAS_PMP,
	// templeos-riscv/Kconfig). QEMU virt implements 16 entries.
	RVWinCsrrPmpcfg0::
	csrr	a0, 0x3A0
	ret
	RVWinCsrrPmpcfg2::
	csrr	a0, 0x3A2
	ret
	RVWinCsrrPmpaddr0::
	csrr	a0, 0x3B0
	ret
	RVWinCsrrPmpaddr1::
	csrr	a0, 0x3B1
	ret
	RVWinCsrrPmpaddr2::
	csrr	a0, 0x3B2
	ret
	RVWinCsrrPmpaddr3::
	csrr	a0, 0x3B3
	ret
	RVWinCsrrPmpaddr4::
	csrr	a0, 0x3B4
	ret
	RVWinCsrrPmpaddr5::
	csrr	a0, 0x3B5
	ret
	RVWinCsrrPmpaddr6::
	csrr	a0, 0x3B6
	ret
	RVWinCsrrPmpaddr7::
	csrr	a0, 0x3B7
	ret
	RVWinCsrrPmpaddr8::
	csrr	a0, 0x3B8
	ret
	RVWinCsrrPmpaddr9::
	csrr	a0, 0x3B9
	ret
	RVWinCsrrPmpaddr10::
	csrr	a0, 0x3BA
	ret
	RVWinCsrrPmpaddr11::
	csrr	a0, 0x3BB
	ret
	RVWinCsrrPmpaddr12::
	csrr	a0, 0x3BC
	ret
	RVWinCsrrPmpaddr13::
	csrr	a0, 0x3BD
	ret
	RVWinCsrrPmpaddr14::
	csrr	a0, 0x3BE
	ret
	RVWinCsrrPmpaddr15::
	csrr	a0, 0x3BF
	ret
	#endif
	RVWinCsrrMcycle::
	csrr	a0, 0xB00
	ret
	RVWinCsrrMinstret::
	csrr	a0, 0xB02
	ret
	RVWinCsrrMie::
	csrr	a0, 0x304
	ret
	RVWinCsrrMip::
	csrr	a0, 0x344
	ret
	RVWinCsrrMepc::
	csrr	a0, 0x341
	ret
	RVWinCsrrMcause::
	csrr	a0, 0x342
	ret
	RVWinCsrrMtval::
	csrr	a0, 0x343
	ret
	RVWinCsrrMtvec::
	csrr	a0, 0x305
	ret
	RVWinCsrrMscratch::
	csrr	a0, 0x340
	ret
	RVWinCsrrMisa::
	csrr	a0, 0x301
	ret
	RVWinCsrrMhartid::
	csrr	a0, 0xF14
	ret
	RVWinCsrrMedeleg::
	csrr	a0, 0x302
	ret
	RVWinCsrrMideleg::
	csrr	a0, 0x303
	ret
	RVWinCsrrMcounteren::
	csrr	a0, 0x306
	ret
	RVWinCsrrSstatus::
	csrr	a0, 0x100
	ret
	RVWinCsrrSie::
	csrr	a0, 0x104
	ret
	RVWinCsrrSip::
	csrr	a0, 0x144
	ret
	RVWinCsrrStvec::
	csrr	a0, 0x105
	ret
	RVWinCsrrSepc::
	csrr	a0, 0x141
	ret
	RVWinCsrrScause::
	csrr	a0, 0x142
	ret
	RVWinCsrrStval::
	csrr	a0, 0x143
	ret
	RVWinCsrrSatp::
	csrr	a0, 0x180
	ret
	RVWinCsrrCycle::
	csrr	a0, 0xC00
	ret
	RVWinCsrrTime::
	csrr	a0, 0xC01
	ret
	RVWinCsrrInstret::
	csrr	a0, 0xC02
	ret
	// Deliberate illegal insn for `fault` → UART crash>. Encodes as
	// csrrw x0,cycle,x0 (0xC0001073) — RO CSR write. Not GetTSC/IC_RDTSC.
	RVWinSerialFaultAsm::
	unimp
	ret
}
// mcycle for Clk()'s core-clock measurement (Kernel/RVClkUi.HC). Moved verbatim from there.
asm {
	RVClkRdMCycle::
	csrr	a0, 0xB00
	ret
}
// CsrNum: moved verbatim from Kernel/RVExplore.HC. It writes RISC-V machine code, so all of it is
// this ISA's, not only its fence.i.
// ---- reading a CSR by NUMBER ----------------------------------------------------------------
//
// A CSR number is an immediate inside the instruction, not an operand, so there is no such
// thing as `csrr rd, rs`. Every reader in this tree is therefore an if-chain over hand-written
// stubs, and about four thousand numbers are unreachable.
//
// This writes the instruction instead: `csrr a0, num` is 0x2573 with the number in the top
// twelve bits, followed by `ret`. Two words into a scratch array, a fence.i so the fetch path
// sees them, and call it.
//
// An unimplemented CSR raises an illegal instruction. That is survivable HERE and nowhere else:
// this REPL recovers from faults and puts you back at the prompt with mcause=2, which is also a
// perfectly good answer to "does this hart have that register". Do not call it from a trap
// handler, where the fault would be the second one.
U32 rv_csr_stub[8];
public I64 CsrNum(I64 num)
{
  I64 (*fn)();
  if (num < 0 || num > 0xFFF) {
    Print("CsrNum: 0..0xFFF, not 0x%X\n", num);
    return 0;
  }
  rv_csr_stub[0] = 0x2573 + (num << 20);
  // csrr a0, num  ==  csrrs a0, num, x0
  rv_csr_stub[1] = 0x00008067;
  // ret  ==  jalr x0, 0(ra)
  asm {
	fencei
  }
  fn = rv_csr_stub;
  return fn();
}
