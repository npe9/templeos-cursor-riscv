// A binary `*` between two names is a multiply, not a declarator (fmt bug: `y *y`).
public CDoc *DocPick(CDoc *doc, U8 **names, F64 y)
{
  F64 z = y * y, w;
  I64 *p, base, i, stride;
  w = (y * y);
  base = base + i * stride;
  p = (I64 *)base;
  z = Pow(y * y, 2);
  z = (F64)i * y;
  p[i * stride] = 0;
  return doc;
}
