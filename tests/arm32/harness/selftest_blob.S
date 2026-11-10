/* tests/arm32/harness/selftest_blob.S — a hand-assembled stand-in for a HolyC blob.
 *
 * Returns 0x12345678deadbeef as the AAPCS register PAIR r0 (low) : r1 (high). `make
 * arm-harness-check` pushes it through the same link-and-run recipe `make cross-exec-oracle`
 * uses, and requires `ORACLE 12345678deadbeef` -- so it checks the halves are read in the
 * right ORDER, which is the one thing this arm's harness does that no other arm's does.
 *
 * See the arm64 twin for why a hand-assembled blob is gated at all: this arm's backend
 * refuses every IC, so nothing else exercises the link map, the pl011 writes or the hex
 * printer.
 */
  .syntax unified
  .arch armv7-a
  .arm
  .section .text
  .globl _blob
_blob:
  ldr   r0, =0xdeadbeef
  ldr   r1, =0x12345678
  bx    lr
