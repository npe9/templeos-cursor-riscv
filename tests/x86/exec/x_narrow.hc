// NARROW RETURN TYPES. Every function in every other case returns I64, so the declared-return-
// type conversion was unreachable -- and it was MISSING from the x86 backend, reproducing on a
// second ISA the exact bug the RISC-V backend's own comment records: HolyC takes its narrowing
// from typed stores and the sign-extending loads that follow, so a value that never visits
// memory is never converted. An I32 status came back zero-extended and `f() < 0` was false for
// a negative code.
//
// Each value is chosen so TRUNCATION ALONE is not enough: bits above the narrow width are set,
// so a backend that forgets to truncate differs; and the low bits have the sign bit set, so one
// that truncates without extending correctly differs too. Signed and unsigned of the same width
// are handed the SAME argument and must disagree with each other.
I8 N_I8(I64 v);
U8 N_U8(I64 v);
I16 N_I16(I64 v);
U16 N_U16(I64 v);
I32 N_I32(I64 v);
U32 N_U32(I64 v);
I32 Status();

I64 main()
{
  I64 r = 0;

  r = r + (N_I8(0x1FF) == -1) * 1;
  r = r + (N_U8(0x1FF) == 255) * 2;
  r = r + (N_I16(0x1FFFF) == -1) * 4;
  r = r + (N_U16(0x1FFFF) == 65535) * 8;
  r = r + (N_I32(0x1FFFFFFFF) == -1) * 16;
  r = r + (N_U32(0x1FFFFFFFF) == 4294967295) * 32;

  // a POSITIVE value must not become negative: catches a conversion applied with the wrong
  // signedness, which the assertions above cannot distinguish from a correct one
  r = r + (N_I8(0x7E) == 126) * 64;
  r = r + (N_I16(0x7FFE) == 32766) * 128;
  r = r + (N_I32(0x7FFFFFFE) == 2147483646) * 256;

  // the shape the RISC-V comment names: a negative status compared against zero, with the
  // value never visiting memory. This is the assertion that fails when the conversion is absent
  r = r + (Status() < 0) * 512;

  // expect 0x3ff
  return r;
}

I8 N_I8(I64 v)
{
  return v;
}

U8 N_U8(I64 v)
{
  return v;
}

I16 N_I16(I64 v)
{
  return v;
}

U16 N_U16(I64 v)
{
  return v;
}

I32 N_I32(I64 v)
{
  return v;
}

U32 N_U32(I64 v)
{
  return v;
}

I32 Status()
{
  return 0xFFFFFFFF;
}
