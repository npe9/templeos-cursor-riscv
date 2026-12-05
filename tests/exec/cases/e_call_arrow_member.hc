// `fn(args)->member` WORKS: the arrow applies to the call's RESULT. docs/HOLYC_STRUCT_LIMITS.md #17.
//
// It used to be refused (the arrow resolved against the first ARGUMENT's class), then -- once a
// class-pointer return set the class -- it compiled with one load too many: the returned pointer
// was dereferenced before the member offset was added, as if the call had returned the ADDRESS of
// a pointer. A NULL first word trapped at the member offset (stock Psalmody's
// `DocPut->flags|=DOCF_FORM` faulted at mtval 0x58); any other first word read a different
// object SILENTLY. `(fn())->m` was always right, and the two now compile byte-identically.
//
// So every struct here has a DECOY in its first word: a stray extra load reads `decoy`, whose
// fields differ, and the byte comes out wrong instead of trapping. Offset-0 members are included
// on purpose: there no offset is added, and the call's pushed result has to be dropped before the
// load (DerefDroppingAddressSlot), which is a separate path from the offset>0 one.
I64 main();
class A
{
  A *first;
  U32 x;
  U32 y;
};

class B
{
  U32 p;
};

class Q
{
  U16 State;
  U16 Extra;
  U32 Tail;
};
A GA, decoy;
B gb;
Q qtab[4];
// The original refusal shape: a class pointer IN (of an unrelated class), a different one OUT.
A *GetA(B *b, U16 k)
{
  if (k == 1)
    return &GA;
  return &decoy;
}
// The cFS accessor shape: a scalar in, a class pointer out (e_call_arrow_int_arg.hc hoists it).
Q *by_index(U16 i)
{
  if (i < 4)
    return &qtab[i];
  return NULL;
}
// Called bare, the way stock code writes `DocPut->flags`: every parameter has a default.
A *Cur(I64 unused = 0)
{
  no_warn unused;
  return &GA;
}

I64 main()
{
  I64 r;
  GA.first = &decoy;
  decoy.first = &GA;
  GA.x = 7;
  GA.y = 9;
  decoy.x = 0xE;
  decoy.y = 0xD;
  qtab[0].State = 0xC;
  qtab[2].State = 0x33;
  qtab[2].Extra = 0x44;
  // Byte 7: the original file's expression. 9.
  r = GetA(&gb, 1)->y;
  // Byte 6: a scalar-arg accessor, offset-0 member. 0x33.
  r = r << 8 | by_index(2)->State;
  // Byte 5: the same accessor, offset-2 member. 0x44.
  r = r << 8 | by_index(2)->Extra;
  // Byte 4: a BARE call (no parentheses) then the arrow. 7.
  r = r << 8 | Cur->x;
  // Byte 3: chained through an offset-0 pointer member. decoy.y = 0xD.
  r = r << 8 | GetA(&gb, 1)->first->y;
  // Byte 2: a compound store through the call. GA.x 7 | 0x10 = 0x17.
  Cur->x |= 0x10;
  r = r << 8 | GA.x;
  // Byte 1: a plain store through the call, offset 0 of a U16. 0x5C.
  by_index(0)->State = 0x5C;
  r = r << 8 | qtab[0].State;
  // Byte 0: the parenthesised form, which was always right, agrees. 9.
  r = r << 8 | (GetA(&gb, 1))->y;
  return r;
}
