/* tests/arm64/harness/selftest_blob.S — a hand-assembled stand-in for a HolyC blob.
 *
 * Returns 0x12345678deadbeef in x0, the AAPCS64 return register. `make arm-harness-check`
 * pushes this through exactly the link-and-run recipe that `make cross-exec-oracle` uses for a
 * compiled blob, and requires the harness to print `ORACLE 12345678deadbeef`.
 *
 * WHY THIS EXISTS. This arm's backend refuses every IC, so no case ever reaches the arm64
 * link or QEMU invocation -- that whole path is dead code the gate reports nothing about, and
 * the first lowering to land would make two halves suspect at once: a wrong ORACLE line could
 * be the lowering, the link map, the UART, or the hex printer. With this, the harness is
 * gated now and only the lowering is new later.
 *
 * The value is deliberately not symmetric and not a repeated byte, so a half-swapped or
 * byte-swapped read prints something visibly different (the arm32 twin returns the same value
 * as a register pair, which is how the pair order is checked).
 */
  .section .text
  .globl _blob
_blob:
  movz  x0, #0xbeef
  movk  x0, #0xdead, lsl #16
  movk  x0, #0x5678, lsl #32
  movk  x0, #0x1234, lsl #48
  ret
