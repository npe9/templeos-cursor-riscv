// A GLOBAL MORE THAN 1 MiB FROM THE CODE THAT NAMES IT.
//
// The kernel REPL image is 3.5 to 5.7 MB, so its later globals sit megabytes from the code
// that addresses them. Every other case here is a few KiB, so on arm64 (whose `adr` reaches
// +-1 MiB) the high half of the PC-relative delta was zero in all of them: a far-address
// form with a broken high half or a dropped sign extension passed every case and failed
// only the image. The 1.5 MiB pad below puts `far` past that reach on every arm.
//
// The globals are assigned at run time, not initialised: a non-zero initialiser is refused on
// m68k (big-endian, docs/MULTIARCH.md M12), and that would hide this case from the arm whose
// PC-relative reach (+-32 KiB) is the shortest.
//
// Rows count distinct facts and never sum values, so a load from the wrong address cannot
// cancel against a store to it.
//
// A fully passing run returns 0x3F.
U8 pad[0x180000];
I64 far;
U8 *far_str;
I64 Early()
{
  return 7;
}

I64 main()
{
  I64 r = 0;
  I64 (*fp)();
  U8 *q;
  // A global past 1 MiB, stored and read back.
  far = 0x5A5A;
  r = r + (far == 0x5A5A) * 0x1;
  // A store to it and a load back.
  far = 0x1122334455667788;
  r = r + (far == 0x1122334455667788) * 0x2;
  // Its address is the pad's plus the pad's size or more: the two references agree.
  r = r + ((&far)(U8 *) - pad >= 0x180000) * 0x4;
  // Written through the pad's end, read by name: one object, not two.
  q = &far;
  *q(I64 *) = 0x77;
  r = r + (far == 0x77) * 0x8;
  // A pointer global past 1 MiB holding a string literal's address.
  far_str = "far";
  r = r + (far_str[0] == 'f' && far_str[2] == 'r') * 0x10;
  // A NEGATIVE delta: a function defined before the code that takes its address.
  fp = &Early;
  r = r + (fp() == 7) * 0x20;
  return r;
}
