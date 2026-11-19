// RISC-V versions of the asm-callable print helpers TempleOS writes in x86 in Kernel/StrA.HC.
//
// Demo/Asm/AsmHelloWorld.HC calls these "many useful kernel routines intended to be called from
// asm", and they are the reason those demos exist: they let an asm{} block print without dropping
// back into HolyC. On x86 they are thin shims — PUSH_C_REGS, push the args, CALL the HolyC
// PutHex/PutChars/PutS, POP_C_REGS, RET — and that whole block is x86, so this assembler drops it
// and the names would be absent from every RISC-V image.
//
// The HolyC targets are all present and live: PutHex is Kernel/StrA.HC:12 (outside the dropped
// block), PutChars and PutS are Kernel/KeyDev.HC:21 and :31.
//
// They are HolyC, not asm. On RISC-V an asm caller's argument register IS the HolyC calling
// convention's first argument (a0), so a shim has nothing left to do but forward it. (Measured on
// RISC-V only. x86's asm contract is RAX/RSI with every register preserved, which a HolyC
// function does not give.) The asm versions were also BROKEN on return, measured 2026-11-18 by
// calling each through an `_extern` alias on virt: the digits printed, then the hart jumped to 0.
// An asm `call` lowers to IC_CALL, whose tail pushes the result (`addi sp,sp,-8; sd a0,0(sp)`), so
// the block's own `ld ra,8(sp)` read the wrong slot and returned with sp off by 8. That lowering
// is still how asm `call` behaves (docs/SELF_HOST_PER_ISA.md S0.1), which is also why
// Demo/Asm/AsmHelloWorld.HC, PutDec.HC and BuzzFizz.HC are still untranslated.
//
// Register discipline differs from the x86 original and callers must know it. x86 wrapped each
// shim in PUSH_C_REGS/POP_C_REGS so a caller could treat them as clobbering nothing. Here the
// ordinary RISC-V convention applies: a0-a7 and t0-t6 are caller-saved and a call through these
// may clobber them; s0-s11 survive. An asm{} block that keeps live values in t-registers across
// one of these must save them itself.
// 16 hex digits, via PutHex(num,16).
U0 PUT_HEX_U64(I64 num)
{
  PutHex(num, 16);
}
// 8 digits. The x86 twin of this one is the block the skip registry names as StrA.HC:20
// PUT_HEX_U32.
U0 PUT_HEX_U32(I64 num)
{
  PutHex(num, 8);
}
// 4 digits.
U0 PUT_HEX_U16(I64 num)
{
  PutHex(num, 4);
}
// 2 digits.
U0 PUT_HEX_U8(I64 num)
{
  PutHex(num, 2);
}
// Prints the bytes of a multi-byte char constant until a zero one.
U0 PUT_CHARS(U64 ch)
{
  PutChars(ch);
}
// x86 takes the string in RSI; on RISC-V it is simply the first argument.
U0 PUT_STR(U8 *st)
{
  PutS(st);
}
