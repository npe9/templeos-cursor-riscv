// B: `_extern _LBL` declaration whose _LBL:: asm label IS defined (the stock x86 shape).
asm {
	_LBL::
	addi	a0,a0,1
	ret
}
_extern _LBL I64 Thing(I64 x);
I64 main()
{
  return Thing(41);
}
