// STRING CONSTANTS. This case exists because a mutation that deleted IC_STR_CONST's eval-stack
// push landed here BY ACCIDENT (it was aimed at IC_CALL) and the whole suite still passed --
// which meant no case touched a string literal at all.
//
// The blob's string ADDRESS is not comparable across the two ISAs (different link layouts), so
// every assertion reads BYTES through the pointer: those agree, the address does not.
U8 *Pick(I64 i);
I64 Two(U8 *a, U8 *b);

I64 main()
{
  U8 *s = "ABCD";
  U8 *t;
  I64 r = 0;

  r = r + (s[0] == 'A') * 1;
  r = r + (s[3] == 'D') * 2;
  // the NUL the compiler must emit after the literal
  r = r + (s[4] == 0) * 4;

  // a second literal must be a DISTINCT object, not the same offset reused
  t = "wxyz";
  r = r + (t[0] == 'w') * 8;
  // ... and the first one must be undamaged by the second
  r = r + (s[0] == 'A') * 16;

  // a literal returned across a call boundary
  r = r + (Pick(0)[0] == 'z') * 32;
  r = r + (Pick(1)[0] == 'q') * 64;

  // TWO literals live AT ONCE, which is the only shape here that can tell a missing
  // IC_STR_CONST push from a present one. Every assertion above stores the literal into a
  // local first, so its address is only ever in the accumulator and the push is invisible:
  // the first version of this case ALSO passed with the push deleted. A 2-argument call loads
  // its arguments FROM EVAL-STACK SLOTS, so both addresses must be on the stack together.
  r = r + (Two("ab", "cd") == 'a' * 256 + 'c') * 128;

  // expect 0xff
  return r;
}

U8 *Pick(I64 i)
{
  if (i == 0)
    return "zed";
  return "qux";
}

I64 Two(U8 *a, U8 *b)
{
  return a[0] * 256 + b[0];
}
