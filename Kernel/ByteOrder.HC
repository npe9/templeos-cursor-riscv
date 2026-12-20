// External integers -- on a disk, on a wire, in a device's rings and registers -- have ONE byte
// order by definition of the format, and the CPU's own order never enters into it. This is Plan 9's
// GBIT32/PBIT32 rule: assemble the value from bytes, take it apart into bytes, and there is no
// "swap if big-endian" to get wrong and no #ifdef to forget. Convert at the boundary; everything
// inside the kernel is a native integer. Every format here is little-endian.
//
// p[i] through a U8 * is storage order on every arm. Do not write these with x.u8[i]: those are the
// bytes of the VALUE, which the compiler mirrors on a big-endian arm (docs/MULTIARCH.md M12c).
//
// Something that must be read or written in ONE access (a device register, a ring index the device
// polls) goes through a local of that width: U32 t; LEPut32(&t, v); OutU32(addr, t);
I64 LEGet16(U8 *p)
{
  return p[0] | (p[1] << 8);
}

I64 LEGet32(U8 *p)
{
  return p[0] | (p[1] << 8) | (p[2] << 16) | (p[3] << 24);
}

I64 LEGet64(U8 *p)
{
  return LEGet32(p) | (LEGet32(p + 4) << 32);
}

U0 LEPut16(U8 *p, I64 v)
{
  p[0] = v;
  p[1] = v >> 8;
}

U0 LEPut32(U8 *p, I64 v)
{
  LEPut16(p, v);
  LEPut16(p + 2, v >> 16);
}

U0 LEPut64(U8 *p, I64 v)
{
  LEPut32(p, v);
  LEPut32(p + 4, v >> 32);
}
