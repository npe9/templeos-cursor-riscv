// `Fn()+k` where Fn returns a pointer to a CLASS must step by the class size. The host compiler
// knew only the pointee's raw type for a call result, so the step was 8 bytes. The guest
// compiler builds every function-pointer type as `PrsFunJoin(..)+ptr_stars_cnt`
// (Compiler/PrsVar.HC PrsType) into a slab of CHashFun, so the type landed 8 bytes into slot 0
// and every guest call through a function pointer read a garbage arg_cnt (a NULL member walk
// in PrsFunCall: on rv64 a load fault at CMemberLst.flags, 0x4C). This mirrors that shape:
// a slab whose slot i records i, reached through a call and an integer.
class CFq
{
  I64 a, b, c;
  U8 stars;
};
CFq fq_slab[4];
CFq *FqBase();
I64 main()
{
  I64 i, n = 2, r = 0;
  for (i = 0; i < 4; i++)
    fq_slab[i].stars = i;
  CFq *p = FqBase() + n;
  CFq *q = FqBase + n;
  if (p->stars == 2)
    r += 1;
  if (q->stars == 2)
    r += 2;
  if (p - p->stars == &fq_slab[0])
    r += 4;
  if ((FqBase() + 3)->stars == 3)
    r += 8;
  return r + 0x30;
}

CFq *FqBase()
{
  return &fq_slab[0];
}
