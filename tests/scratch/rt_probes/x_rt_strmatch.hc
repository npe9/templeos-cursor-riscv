// Measures bootstrap/holy_rt.h's HolyStrMatch -- definer #5 of StrMatch (docs/MULTIARCH.md 3ao).
// It is reachable by DECLARING the name and never defining it: the blob keeps an unresolved
// import and tests/exec/harness/oracle_out.c resolves it to the C runtime (see 3ap, unit E).
// rv64 only, for that reason -- no other harness has an import resolver.
//
//   0x1  an ordinary hit            (the runtime is really the one answering)
//   0x2  StrMatch("","") != 0       -- STOCK says hay; the C runtime said 0 before this probe
//   0x4  StrMatch("","abc") != 0    -- every definer agrees here
//   0x8  StrMatch(NULL,"abc") == 0  -- stock guards both args
U8 *StrMatch(U8 *needle, U8 *hay, I64 flags);

I64 main()
{
  I64 r;
  U8 *empty;
  r = 0;
  empty = "";
  if (StrMatch("lo", "hello", 0))
    r = r + 1;
  if (StrMatch(empty, empty, 0))
    r = r + 2;
  if (StrMatch(empty, "abc", 0))
    r = r + 4;
  if (!StrMatch(NULL, "abc", 0))
    r = r + 8;
  return r;
}
