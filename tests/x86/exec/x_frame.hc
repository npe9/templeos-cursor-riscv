// FRAME SIZES THAT ARE NOT ENCODABLE IMMEDIATES.
//
// Every arm's prologue adjusts `sp` by the frame size and sets `fp` from it, and two arms used
// to REFUSE when that number had no immediate form:
//
//   arm64  `add/sub #imm12` plus the `LSL #12` form, so 0..4095 and then only multiples of
//          4096. Measured: a 2048-byte frame compiled, a 4096-byte one did not -- while the
//          refusal's own text said "24-bit immediate".
//   arm32  an A32 data-processing immediate is an 8-bit value ROTATED RIGHT BY AN EVEN AMOUNT,
//          so this was not a boundary but a HOLE. Measured one I64 at a time: 1008 ok, 1016
//          refused, 1024 ok, 1032 refused, 1040 ok, 2400 ok, 4096 refused. Adding a single
//          local could make a function uncompilable and removing it could fix it.
//
// The sizes below are picked FROM that measurement rather than chosen to be large: 129 I64s is
// 1032 bytes, which is the second hole, and 600 is 4800, which is past arm64's imm12 and not a
// multiple of 4096. A test using a round 4096 or 8192 would sail through both bugs.
//
// IT HAS TO RUN, NOT JUST COMPILE -- and WHICH part of it does the catching was MEASURED, not
// assumed. Against one mutation (arm64's `LSL #12` half dropped, so a 4848-byte frame is
// allocated as 752 -- the a64-frame-no-lsl12 control), five versions of this file were run:
//
//   two leaves, each checking the two ENDS of its pad            arm64 ok     -- invisible
//   + pad[512], exactly 4096 bytes from pad[0]                   arm64 ok     -- invisible
//   + a deep frame that CALLS, still checking only the ends      arm64 ok     -- invisible
//   + a 600-element SWEEP and NO call                            arm64 SILENT -- caught
//   + the sweep AND the call (what is committed)                 arm64 SILENT -- caught
//
// The one thing that catches it is the WIDE SWEEP -- the call is not needed, as row four shows
// -- and the reason two slots 4096 bytes apart cannot alias is in the generated code: an
// ELEMENT INDEX NEVER ENTERS THE FRAME OFFSET. `pad[512] = 0x88` is
//
//     sub x9, x29, #0x1, lsl #12   \  &pad: the ARRAY BASE, frame offset -4808,
//     sub x9, x9, #0x2c8           /  the same for every element
//     mov x9, #0x1000                 512*8, an ordinary integer
//     add x9, x9, x11                 &pad + 4096
//     str x9, [x10]
//
// so a truncated frame offset shifts the WHOLE array uniformly. Three scattered writes landing
// 4 KiB above where they belong fall in stack nothing reads; six hundred of them walk off the
// end of the frame.
//
// The two that caught nothing are KEPT, with their real justification, because a witness
// measured to be dead is worth more than one assumed to be alive:
//
//   pad[512]    nothing, for this mutation. Recorded so the "two slots exactly one truncation
//               unit apart" idea is not re-derived: on this compiler it cannot fire, because
//               the index is added to the base and never folded into the frame offset.
//   the call    not the witness either. It is kept because it is the only thing in the corpus
//               that reaches arm64's IC_END_EXP `sp` re-aim with a frame needing BOTH
//               immediate halves -- six `mov sp, x11` in Deep -- and no control covers it.
//
// What IS witnessed throughout: the SCRATCH. Every function takes an argument and returns a
// value computed from both ends of its frame, so a prologue that clobbers an incoming argument
// or an epilogue that clobbers the return value shows up as a wrong answer, not just a crash.
//
// A fully passing run returns 0xFF.
I64 Hole(I64 p, I64 q);
I64 Past12(I64 p, I64 q);
I64 Scribble(I64 n);
I64 Deep(I64 p);

I64 main()
{
  I64 r = 0;

  r = r + (Hole(0x100, 0x200) == 0x377) * 1;
  r = r + (Past12(0x100, 0x200) == 0x3FF) * 2;

  // Again, so a prologue that works once and corrupts something for the NEXT call is visible
  r = r + (Hole(1, 2) == 0x7A) * 4;
  r = r + (Past12(1, 2) == 0x102) * 8;

  // Nested: the inner call's prologue runs while the outer frame is live
  r = r + (Hole(Past12(1, 2), 0x200) == 0x379) * 0x10;

  // The arguments must still be the ones the caller passed, after a deep-frame prologue
  r = r + (Hole(0, 0) == 0x77) * 0x20;

  // A deep frame that CALLS: `sp` must be at the frame base, not merely `fp` above it
  r = r + (Deep(0) == 0x2E14B) * 0x40;
  r = r + (Deep(0x100) == 0x2E24B) * 0x80;

  return r;
}

// 129 I64s = 1032 bytes: the measured A32 immediate hole.
I64 Hole(I64 p, I64 q)
{
  I64 lo;
  I64 pad[129];
  I64 hi;
  lo = 0x11;
  hi = 0x22;
  pad[0] = 0x44;
  pad[128] = 0x00;
  return lo + hi + pad[0] + pad[128] + p + q;
}

// 600 I64s = 4800 bytes: past arm64's imm12 and not a multiple of 4096, so neither form fits.
I64 Past12(I64 p, I64 q)
{
  I64 lo;
  I64 pad[600];
  I64 hi;
  lo = 0x11;
  hi = 0x22;
  pad[0] = 0x44;
  pad[512] = 0x88;        // EXACTLY 4096 bytes from pad[0]: a truncated address aliases them
  pad[599] = 0x00;
  return lo + hi + pad[0] + pad[512] + pad[599] + p + q;
}

// Writes 2 KiB of its own frame out of wherever its caller left `sp`. Returns 0x1000 + 0x10FF
// + n. Measured NOT to be what catches a short allocation -- see the header -- but it is a real
// callee under a deep frame, which the `sp` re-aim after a call needs in order to be run.
I64 Scribble(I64 n)
{
  I64 s[256];
  I64 i;
  i = 0;
  while (i < 256) {
    s[i] = 0x1000 + i;
    i = i + 1;
  }
  return s[0] + s[255] + n;
}

// 4800 bytes, sweeping every element, and a call. Sum of 1..600 is 180300 (0x2C04C) and
// Scribble returns 0x20FF + p, so Deep(p) = 0x2E14B + p. The SWEEP is the measured witness
// (see the header); the call is coverage of the post-expression `sp` re-aim, not a witness.
I64 Deep(I64 p)
{
  I64 pad[600];
  I64 i;
  I64 s;
  i = 0;
  while (i < 600) {
    pad[i] = i + 1;
    i = i + 1;
  }
  s = Scribble(p);
  i = 0;
  while (i < 600) {
    s = s + pad[i];
    i = i + 1;
  }
  return s;
}
