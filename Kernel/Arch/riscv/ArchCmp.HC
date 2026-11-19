// ASP (RISC-V): the guest compiler's call veneer and a fixed return-42 leaf, moved verbatim
// from Kernel/KCmpStubsRV.HC (which keeps the _extern bindings). Keep BOTH labels in this ONE
// block: RVPhase3 exports RVRet42 as &_RV_HC_CALL+28, so their distance is part of the contract.
/* Guest eval-SP is junk at CALL_IMPORT (SP>>28==0); FP ok.
 * SP=FP-2048 for HolyC ENTER; leave SP for caller to rebuild after RET. */
asm {
	_RV_HC_CALL::
	// Guest ra at FP-2040 (host SP=FP-2048 grows down; s-regs not preserved)
	SD	RA,-2040(S0)
	ADDI	SP,S0,-2048
	AUIPC	RA,0
	ADDI	RA,RA,12
	JALR	ZERO,0(T1)
	LD	RA,-2040(S0)
	RET
	_RV_RET42::
	LI	A0,42
	RET
}
