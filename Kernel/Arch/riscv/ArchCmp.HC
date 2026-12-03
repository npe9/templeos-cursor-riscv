// ASP (RISC-V): the guest compiler's call veneer and a fixed return-42 leaf, moved verbatim
// from Kernel/KCmpStubsRV.HC (which keeps the _extern bindings). RVPhase3 exports RVRet42 as
// &_RV_RET42 (it used to be &_RV_HC_CALL+28, a distance this veneer no longer has).
/* IC_CALL_IMPORT: t1 = host callee, a0.. = args, the arg block is live at sp. The veneer
 * keeps sp (limit #42): it aligns to 16 for the host ABI, saves ra and the caller's sp, and
 * puts sp back exactly, so the caller's ADD_RSP pops the arg block it pushed. The old veneer
 * set sp = fp-2048 and the caller rebuilt sp from fp, discarding the rest of its eval stack. */
asm {
	_RV_HC_CALL::
	ADDI	T2,SP,0
	ANDI	SP,SP,-16
	ADDI	SP,SP,-16
	SD	RA,8(SP)
	SD	T2,0(SP)
	AUIPC	RA,0
	ADDI	RA,RA,12
	JALR	ZERO,0(T1)
	LD	RA,8(SP)
	LD	SP,0(SP)
	RET
	_RV_RET42::
	LI	A0,42
	RET
}
