// G: a BOTCHED conversion — the asm block survives AND a HolyC body is added.
// The bodies differ so the answer names the winner: 42 = asm (x+1), 38 = HolyC (7).
_extern _LBL I64 Thing(I64 x);
asm {
	Thing::
	addi	a0,a0,1
	ret
}
I64 Thing(I64 x)
{
  return 7;
}
I64 main()
{
  return Thing(41) + 31 - 30;
}
