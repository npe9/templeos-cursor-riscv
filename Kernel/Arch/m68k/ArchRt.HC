// The m68k run-time names the stack back end's code calls and reads (Compiler/BackStk_m68k.HC
// M68Helper, BSAGetTsc). They are the KERNEL's, not the compiler's: a module the guest compiler
// writes imports them by name, and a guest-written kernel must find them in itself. The compiler
// in a host-built image uses these same definitions.
// The 68040 has no counter. As the host back end (be_m68k.c IC_GET_TSC), a 64-bit word that
// advances by one per read: monotonic, which a `GetTSC > stamp + delta` caller needs, but NOT
// time. The host keeps it at stmt_lock_addr + 8; this is the guest-compiled code's word, one per
// image. Not interrupt-atomic: a read that interrupts this one can repeat a value, never go back.
I64 bs_m68k_tsc = 0;
// THE HELPERS. Each keeps every register except A (d0:d1) and the FP registers. The host
// back end's sequences (be_m68k.c KDivMod, KConvertSlot), as text for host/asm_text.c.
//
// M68BsDivMod: A = A / B or A % B, 64-bit, by restoring division (one quotient bit per step).
// Its mode is the word pushed before the call, at 4(sp): bit 0 the remainder, bit 1 signed.
// Signed: both operands made non-negative first; `/` takes the XOR of the signs, `%` the
// DIVIDEND's (-17 % 5 = -2, 17 % -5 = 2).
asm {
	M68BsDivMod::
	ISA m68k;
	move.l d2,-(sp)
	move.l d3,-(sp)
	move.l d4,-(sp)
	move.l d5,-(sp)
	move.l d6,-(sp)
	move.l d7,-(sp)
	move.l 28(sp),d4
	move.l d0,d6
	eor.l d2,d6
	move.l d6,-(sp)
	move.l d0,-(sp)
	move.l d4,d7
	andi.l #2,d7
	beq.s nosign
	tst.l d0
	bpl.s apos
	neg.l d1
	negx.l d0
	apos:
	tst.l d2
	bpl.s nosign
	neg.l d3
	negx.l d2
	nosign:
	moveq #0,d5
	moveq #0,d6
	moveq #64,d7
	loop:
	lsl.l #1,d1
	roxl.l #1,d0
	roxl.l #1,d6
	roxl.l #1,d5
	sub.l d3,d6
	subx.l d2,d5
	bcs.s restore
	addq.l #1,d1
	bra.s next
	restore:
	add.l d3,d6
	addx.l d2,d5
	next:
	subq.l #1,d7
	bne.s loop
	move.l d4,d7
	andi.l #1,d7
	beq.s quo
	move.l d5,d0
	move.l d6,d1
	move.l (sp),d7
	bra.s fix
	quo:
	move.l 4(sp),d7
	fix:
	andi.l #2,d4
	beq.s done
	tst.l d7
	bpl.s done
	neg.l d1
	negx.l d0
	done:
	lea 8(sp),sp
	move.l (sp)+,d7
	move.l (sp)+,d6
	move.l (sp)+,d5
	move.l (sp)+,d4
	move.l (sp)+,d3
	move.l (sp)+,d2
	rts
}
// M68BsI2F: A = ToF64(A), signed. The high word converts exactly and is scaled by 2^32; the
// low word, UNSIGNED, in two 16-bit pieces (fmove.l is signed); one rounding, the last add.
asm {
	M68BsI2F::
	ISA m68k;
	move.l d2,-(sp)
	move.l d3,-(sp)
	move.l d4,-(sp)
	fmove.l d0,fp0
	fscale.l #32,fp0
	move.l d1,d3
	moveq #16,d4
	lsr.l d4,d3
	fmove.l d3,fp1
	fscale.l #16,fp1
	move.l d1,d2
	andi.l #0xffff,d2
	fmove.l d2,fp2
	fadd.x fp2,fp1
	fadd.x fp1,fp0
	fmove.d fp0,-(sp)
	move.l (sp)+,d0
	move.l (sp)+,d1
	move.l (sp)+,d4
	move.l (sp)+,d3
	move.l (sp)+,d2
	rts
}
// M68BsF2I: A = ToI64(A), toward zero. |A| is peeled sixteen bits at a time under round-toward-
// zero, four times (each piece fits a SIGNED fmove.l, even at |A| = 2^63), then the sign is put
// back with (v ^ m) - m. FPCR goes back to the harness's double precision, round to nearest.
asm {
	M68BsF2I::
	ISA m68k;
	move.l d2,-(sp)
	move.l d3,-(sp)
	move.l d4,-(sp)
	move.l d1,-(sp)
	move.l d0,-(sp)
	fmove.d (sp)+,fp0
	move.l d0,d2
	moveq #31,d4
	asr.l d4,d2
	fabs.x fp0,fp0
	fmove.l #0x90,%fpcr
	fmove.x fp0,fp1
	fscale.l #-48,fp1
	fmove.l fp1,d0
	fmove.l d0,fp1
	fscale.l #48,fp1
	fsub.x fp1,fp0
	fmove.x fp0,fp1
	fscale.l #-32,fp1
	fmove.l fp1,d3
	fmove.l d3,fp1
	fscale.l #32,fp1
	fsub.x fp1,fp0
	moveq #16,d4
	lsl.l d4,d0
	or.l d3,d0
	fmove.x fp0,fp1
	fscale.l #-16,fp1
	fmove.l fp1,d1
	fmove.l d1,fp1
	fscale.l #16,fp1
	fsub.x fp1,fp0
	fmove.l fp0,d3
	fmove.l #0x80,%fpcr
	lsl.l d4,d1
	or.l d3,d1
	eor.l d2,d1
	eor.l d2,d0
	sub.l d2,d1
	subx.l d2,d0
	move.l (sp)+,d4
	move.l (sp)+,d3
	move.l (sp)+,d2
	rts
}
