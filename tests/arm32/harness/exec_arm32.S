/* tests/arm32/harness/exec_arm32.S — ARM A32 half of the HolyC exec oracle harness.
 *
 * The ARM32 counterpart of tests/exec/harness/crt0.S: boot on `qemu-system-arm -M virt`, call
 * a HolyC-compiled blob as `I64 (*)(void)`, and print its return value as an ORACLE line for
 * the cross-ISA differential.
 *
 * IT READS THE PAIR (r0, r1), AND THAT IS WHY THIS ARM IS WORTH RUNNING. Every other arm in
 * the oracle holds an I64 in one register: a0 on RISC-V, RAX on x86-64, x0 on AArch64. Under
 * AAPCS an I64 return is the register PAIR r0 (low) : r1 (high), so this harness assembles
 * the 64-bit value from two registers. A lowering that only ever fills the low half -- the
 * natural mistake when the shared code assumes one value is one register -- prints a correct
 * low word and a wrong high word here, and agrees with everybody on the arms where the high
 * word does not exist. That is axis M8 in docs/MULTIARCH.md §3a, and the harness is written
 * to the ABI rather than to what the backend currently produces.
 *
 * The backend for this arm is a skeleton that refuses every IC (host/backend/arm32/be_arm32.c),
 * so nothing reaches this harness yet. It is here, and verified with a hand-assembled blob,
 * so that when a lowering does land the two halves cannot both be suspect at once.
 */
  .set PL011_BASE, 0x09000000       /* -M virt UART0 (DR at +0x00, FR at +0x18)         */
  .set PL011_FR_TXFF, 0x20
  .set USER_BLOB, 0x40800000        /* fixed blob address; see link_exec_arm32.ld        */

  .syntax unified
  .arch armv7-a                     /* `blx reg` and `wfi` are ARMv7; the default arm-none-eabi
                                       target is older and rejects both. Stated in the FILE so
                                       the runner needs no -march to assemble it. */
  .arm
  .section .text
  .globl _start
_start:
  ldr   sp, =stack_top              /* 8-byte aligned per AAPCS                          */
  mov   r11, #0                     /* no caller frame                                   */

  ldr   r1, =USER_BLOB
  blx   r1                          /* the HolyC blob: I64 (*)(void) -> r0 low, r1 high  */

  bl    oracle_report               /* value already in (r0, r1) per AAPCS               */

hang:
  wfi
  b     hang

/* putc_pl011: byte in r0. Clobbers r1, r2. */
putc_pl011:
  ldr   r1, =PL011_BASE
1:
  ldr   r2, [r1, #0x18]
  tst   r2, #PL011_FR_TXFF
  bne   1b
  str   r0, [r1]
  bx    lr

/* oracle_report: I64 in (r0 low, r1 high). Prints "ORACLE " + 16 lowercase hex digits + '\n',
 * byte for byte what tests/exec/harness/oracle_out.c prints, because the oracle compares the
 * lines verbatim. */
  .globl oracle_report
oracle_report:
  push  {r4, r5, r6, r7, lr}
  mov   r4, r0                      /* low  word                                         */
  mov   r5, r1                      /* high word                                         */

  ldr   r6, =oracle_prefix
2:
  ldrb  r0, [r6], #1
  cmp   r0, #0
  beq   3f
  bl    putc_pl011
  b     2b
3:
  mov   r7, #60                     /* nibble shift across the 64-bit value              */
4:
  cmp   r7, #32
  blt   5f
  sub   r0, r7, #32
  mov   r0, r5, lsr r0              /* high word supplies shifts 32..60                  */
  b     6f
5:
  mov   r0, r4, lsr r7
6:
  and   r0, r0, #0xF
  cmp   r0, #10
  blo   7f
  add   r0, r0, #('a' - 10)
  b     8f
7:
  add   r0, r0, #'0'
8:
  bl    putc_pl011
  subs  r7, r7, #4
  bge   4b

  mov   r0, #'\n'
  bl    putc_pl011
  pop   {r4, r5, r6, r7, lr}
  bx    lr

  .section .rodata
oracle_prefix:
  .asciz "ORACLE "

  .section .bss
  .balign 8
  .space 16384
stack_top:
