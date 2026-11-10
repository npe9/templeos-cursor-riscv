// SEVEN AND EIGHT ARGUMENTS -- the counts x_call_args.hc cannot carry.
//
// x86-64's SysV ABI has SIX integer argument registers and this port's x86 backend refuses a
// seventh by name, so a seven-argument row inside the shared case would cost that arm all
// sixteen of its rows. It lives here instead: x86-64 refuses this case, the other four arms
// run it, and the refusal is a stated fact rather than a surprise in a tally.
//
// EIGHT IS THE LAST COUNT THE PAIR ARMS' LAYOUT HANDLES. The frontend gives parameters 0-7 one
// frame slot each and lays argument 9 onward in a SECOND block at positive fp offsets; arm32
// and m68k refuse n > 8 by name until that block is lowered too. So this case is also the
// boundary: it must pass at exactly 8 and the refusal above it must be visible, which is
// checked by hand rather than here, since a refusing row refuses the whole case.
//
// Asymmetric throughout, because a block read backwards is invisible to interchangeable
// arguments -- the same reason the shared case subtracts rather than adds.
//
// A fully passing run returns 0x7.
I64 Seven(I64 a, I64 b, I64 c, I64 d, I64 e, I64 f, I64 g);
I64 Eight(I64 a, I64 b, I64 c, I64 d, I64 e, I64 f, I64 g, I64 h);
I64 EightNarrow(I8 a, U8 b, I16 c, U16 d, I32 e, U32 f, I64 g, I64 h);

I64 main()
{
  I64 r = 0;

  r = r + (Seven(100000000, 7000000, 600000, 50000, 4000, 300, 20) == 92345680) * 0x1;
  r = r + (Eight(100000000, 7000000, 600000, 50000, 4000, 300, 20, 1) == 92345679) * 0x2;

  // EIGHT PARAMETERS OF SEVEN DIFFERENT WIDTHS. The widest row in the corpus for a big-endian
  // prologue: every slot needs its own width, and the values' low bytes differ from their sign
  // fill, so a copy that lands the wrong byte cannot return the right answer by accident.
  r = r + (EightNarrow(-128, 0x5A, -32768, 0x5A5A, -2147483648, 0x5A5A5A5A,
                       0x1122334455667788, -1) == 8) * 0x4;

  return r;
}

I64 Seven(I64 a, I64 b, I64 c, I64 d, I64 e, I64 f, I64 g)
{
  return a - b - c - d - e - f - g;
}

I64 Eight(I64 a, I64 b, I64 c, I64 d, I64 e, I64 f, I64 g, I64 h)
{
  return a - b - c - d - e - f - g - h;
}

I64 EightNarrow(I8 a, U8 b, I16 c, U16 d, I32 e, U32 f, I64 g, I64 h)
{
  // Counted, not summed: a sum lets two wrong parameters cancel.
  I64 n = 0;
  n = n + (a == -128);
  n = n + (b == 0x5A);
  n = n + (c == -32768);
  n = n + (d == 0x5A5A);
  n = n + (e == -2147483648);
  n = n + (f == 0x5A5A5A5A);
  n = n + (g == 0x1122334455667788);
  n = n + (h == -1);
  return n;
}
