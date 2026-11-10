/* tests/arm64/harness/exec_arm64.S — AArch64 half of the HolyC exec oracle harness.
 *
 * The AArch64 counterpart of tests/exec/harness/crt0.S and tests/x86/harness/exec_x86_64.S:
 * boot on `qemu-system-aarch64 -M virt`, hand control to a HolyC-compiled blob called as
 * `I64 (*)(void)`, and print its return value as an ORACLE line for the cross-ISA
 * differential to compare verbatim with rv64's.
 *
 * IT READS x0, NOT THE ACCUMULATOR, AND THAT IS THE POINT. On RISC-V `a0` is the
 * accumulator, the first argument and the return register all at once, and that single
 * coincidence hid four separate call bugs (docs/MULTIARCH.md §3j). x86-64 splits the argument
 * off but keeps ACC == RET0 == RAX. This arm's backend uses x9 as the accumulator and x0 as
 * the return register (host/backend/arm64/regs.h), so a lowering that returns "whatever I
 * just computed" instead of the ABI's return value prints garbage HERE and nowhere else.
 * This harness therefore follows AAPCS64 and reads x0, deliberately, rather than being
 * written to agree with whatever the backend happens to leave behind.
 *
 * NO MODE TRAMPOLINE. Unlike x86, there is nothing to set up: QEMU enters at EL1 (or above)
 * in 64-bit state with the MMU off, and a flat binary loaded at the base of RAM runs as-is.
 * `sp` is set 16-byte aligned and KEPT so -- see the SCTLR_EL1.SA note in
 * host/backend/arm64/be_arm64.c for why that is a correctness requirement on a real board
 * and unobservable under QEMU.
 */
  .set PL011_BASE, 0x09000000       /* -M virt UART0 (DR at +0x00, FR at +0x18)         */
  .set PL011_FR_TXFF, 0x20          /* transmit FIFO full                               */
  .set USER_BLOB, 0x40800000        /* fixed blob address; see link_exec_arm64.ld        */

  .section .text
  .globl _start
_start:
  ldr   x0, =stack_top              /* 16-byte aligned by the link script and .balign 16 */
  mov   sp, x0
  mov   x29, xzr                    /* no caller frame                                   */

  ldr   x1, =USER_BLOB
  blr   x1                          /* the HolyC blob: I64 (*)(void), result in x0        */

  bl    oracle_report               /* value already in x0 per AAPCS64                    */

hang:
  wfi
  b     hang

/* putc_pl011: byte in w0. Waits for the TX FIFO to have room -- QEMU is always ready, a
 * board is not, and this harness should also run on one. Clobbers x1, x2. */
putc_pl011:
  ldr   x1, =PL011_BASE
1:
  ldr   w2, [x1, #0x18]
  tst   w2, #PL011_FR_TXFF
  b.ne  1b
  str   w0, [x1]
  ret

/* oracle_report: value in x0. Prints exactly what tests/exec/harness/oracle_out.c prints --
 * "ORACLE " + 16 lowercase hex digits + '\n' -- because the oracle compares the lines
 * verbatim. Uses callee-saved registers for its own state and saves them, so this routine is
 * AAPCS64-correct rather than correct-by-luck. */
  .globl oracle_report
oracle_report:
  stp   x29, x30, [sp, #-48]!
  stp   x19, x20, [sp, #16]
  stp   x21, x22, [sp, #32]
  mov   x29, sp
  mov   x19, x0                     /* the value                                          */

  adr   x20, oracle_prefix
2:
  ldrb  w0, [x20], #1
  cbz   w0, 3f
  bl    putc_pl011
  b     2b
3:
  mov   x21, #60                    /* nibble shift, most significant first               */
4:
  lsr   x0, x19, x21
  and   x0, x0, #0xF
  cmp   x0, #10
  b.lo  5f
  add   w0, w0, #('a' - 10)
  b     6f
5:
  add   w0, w0, #'0'
6:
  bl    putc_pl011
  subs  x21, x21, #4
  b.ge  4b

  mov   w0, #'\n'
  bl    putc_pl011

  ldp   x21, x22, [sp, #32]
  ldp   x19, x20, [sp, #16]
  ldp   x29, x30, [sp], #48
  ret

  .section .rodata
oracle_prefix:
  .asciz "ORACLE "

  .section .bss
  .balign 16
  .space 16384
stack_top:
