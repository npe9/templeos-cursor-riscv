// Does the host compiler NARROW a scalar parameter at the callee?
// If it does, `Bool val` / `U32 pattern` would have truncated the values the stock
// asm tested with the whole register -- which is the claim 3aw makes. If it does not,
// the declaration's width is irrelevant and that claim is about nothing.
U64 TakeBool(Bool v)
{
  return v;
}

U64 TakeU8(U8 v)
{
  return v;
}

U64 TakeU32(U32 v)
{
  return v;
}

U64 TakeU64(U64 v)
{
  return v;
}

I64 iopaque(I64 v)
{
  return v;
}

I64 main()
{
  U64 r = 0;
  if (TakeBool(iopaque(0x100)) == 0)
    r = r | 0x1;                  // Bool NARROWS: 0x100 -> 0
  if (TakeBool(iopaque(0x100)) == 0x100)
    r = r | 0x2;                  // Bool does NOT narrow
  if (TakeU8(iopaque(0x1AB)) == 0xAB)
    r = r | 0x4;                  // U8 narrows
  if (TakeU8(iopaque(0x1AB)) == 0x1AB)
    r = r | 0x8;                  // U8 does not
  if (TakeU32(iopaque(0x1FFFFFFFF)) == 0xFFFFFFFF)
    r = r | 0x10;                 // U32 narrows
  if (TakeU32(iopaque(0x1FFFFFFFF)) == 0x1FFFFFFFF)
    r = r | 0x20;                 // U32 does not
  if (TakeU64(iopaque(0x1FFFFFFFF)) == 0x1FFFFFFFF)
    r = r | 0x40;                 // control: U64 keeps all 33 bits
  return r;
}
