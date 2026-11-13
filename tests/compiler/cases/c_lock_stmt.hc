// HolyC `lock` stmt: amoswap.d.aq spin + amoswap.d.rl release on this target's lock word.
// STMT_LOCK_ADDR is planted by the compiler from tgt->stmt_lock_addr. It used to be the
// literal 0x87001F00, which was right for rv64 and for nothing else, and which said nothing
// about where the address comes from -- see tests/x86/exec/x_lock.hc for the portable case.
I64 main()
{
  I64 x;
  *(I64 *)STMT_LOCK_ADDR = 0;
  // start unlocked (HolyLock word)
  x = 0;
  lock x = 42;
  return x;
}
