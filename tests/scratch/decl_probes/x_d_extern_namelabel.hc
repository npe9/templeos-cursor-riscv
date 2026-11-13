// D: `_extern _LBL` declaration, _LBL never defined, and an asm label under the NAME —
// today's Kernel/KUtilsRV.HC shape (declaration says _STRMATCH, asm defines StrMatch::).
_extern _LBL I64 Thing(I64 x);
asm {
	Thing::
	addi	a0,a0,1
	ret
}
I64 main()
{
  return Thing(41);
}
