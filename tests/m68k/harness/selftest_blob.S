/* tests/m68k/harness/selftest_blob.S — a hand-assembled stand-in for a HolyC blob.
 *
 * Returns 0x12345678deadbeef as the SysV m68k register pair d0 (HIGH) : d1 (low) — the
 * opposite order from the arm32 twin, which returns the same value as r0 (low) : r1 (high).
 * `make arm-harness-check` requires both to print `ORACLE 12345678deadbeef`, so between them
 * they pin the pair order on each arm rather than assuming the two agree.
 */
  .text
  .globl _blob
_blob:
  move.l  #0x12345678, %d0
  move.l  #0xdeadbeef, %d1
  rts
