// UNSIGNED COMPARISON AND SHIFT -- where the signedness lives in the OPERATION, not in the
// operand.
//
// Every eval-stack slot is a raw 64-bit word; nothing about it says how to read the top bit.
// x86 spells the distinction in the condition code (setb/seta vs setl/setg) and RISC-V in
// the instruction (sltu vs slt), and the two families AGREE for every value whose top bit is
// clear. So the only values that can tell them apart are the ones below: one operand at
// least 2^63, which is "negative" to a signed comparison and "huge" to an unsigned one.
//
// The same holds for the shifts: >> is arithmetic for a signed left operand (sar) and
// logical for an unsigned one (shr), and the two differ only when the top bit is set.
I64 main()
{
  I64 r = 0, n;
  U64 big, one, all;

  big = 0x8000000000000000;
  one = 1;
  all = 0xFFFFFFFFFFFFFFFF;

  // A signed comparison answers every one of these the OTHER way
  r = r + (big > one) * 1;
  r = r + (one < big) * 2;
  r = r + (big >= one) * 4;
  r = r + (one <= big) * 8;

  // Equal operands: the boundary that separates < from <= and > from >=
  r = r + (big <= big) * 0x10;
  r = r + (big >= big) * 0x20;
  r = r + ((one > big) == 0) * 0x40;
  r = r + ((big < one) == 0) * 0x80;

  // Both top bits set, so a signed comparison agrees about the ORDER but not the magnitudes
  r = r + (all > big) * 0x100;
  r = r + (big < all) * 0x200;

  // Unsigned >> is LOGICAL: sar would fill with the sign bit and give 0xC000000000000000
  r = r + ((big >> 1) == 0x4000000000000000) * 0x400;

  // ... and signed >> is ARITHMETIC: -16 >> 2 is -4, not a huge positive number
  n = -16;
  r = r + ((n >> 2) == -4) * 0x800;

  // -1 as an unsigned value is the largest 64-bit number, not less than zero
  all = -1;
  one = 0;
  r = r + (all > one) * 0x1000;

  return r;
}
