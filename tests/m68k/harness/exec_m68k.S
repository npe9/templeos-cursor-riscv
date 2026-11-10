/* tests/m68k/harness/exec_m68k.S — Motorola 68040 half of the HolyC exec oracle harness.
 *
 * Boots on `qemu-system-m68k -M virt`, calls a HolyC-compiled blob as `I64 (*)(void)`, and
 * prints its return value as an ORACLE line for the cross-ISA differential.
 *
 * THE PAIR ORDER HERE IS THE OPPOSITE OF arm32's, AND THAT IS THE POINT. Both are 32-bit arms
 * where an I64 is a register pair, so both assemble the ORACLE value from two registers -- but
 * AAPCS puts the LOW word in r0 while SysV m68k puts the HIGH word in d0. Taken from the
 * compiler, not from memory: `m68k-elf-gcc -O2 -S` on a function returning
 * 0x1122334455667788 emits `move.l #287454020,%d0` (0x11223344) and
 * `move.l #1432778632,%d1` (0x55667788). So a lowering that learned the pair order on one
 * 32-bit arm and applied it to the other prints a half-swapped value on exactly one of them,
 * and agrees with every 64-bit arm.
 *
 * THE CONSOLE NEEDS 32-BIT STORES, AND A BYTE STORE IS SILENTLY DROPPED. The goldfish TTY sits
 * at 0xff008000 (confirmed from `info mtree`, not recalled), and its first register takes a
 * character. `move.b #65,(%a0)` produced NOTHING -- the device's MMIO region rejects a 1-byte
 * access and QEMU discards it without a word, which reads exactly like "the blob never ran".
 * `move.l #65,(%a0)` prints. A harness bug of that shape would be blamed on the backend under
 * test, so it is written down here rather than remembered.
 *
 * The register file is split: d0-d7 hold data, a0-a7 addresses (a7 is sp), and they are not
 * interchangeable -- see host/backend/m68k/regs.h, where that costs the role map something.
 */
  .set TTY, 0xff008000              /* goldfish_tty, 32-bit accesses only (see above)    */
  .set USER_BLOB, 0x00080000        /* fixed blob address; see link_exec_m68k.ld          */

  .text
  .globl _start
_start:
  move.l  #stack_top, %sp           /* even by construction (.balign 4 below)             */
  move.l  #USER_BLOB, %a0
  jsr     (%a0)                     /* the HolyC blob: I64 (*)(void) -> d0 high, d1 low    */
  bsr     oracle_report
hang:
  bra     hang

/* putc: character in d0. Clobbers a0 and d0 only -- both are scratch under SysV m68k, so no
 * caller has to save anything around it. */
putc:
  move.l  #TTY, %a0
  move.l  %d0, (%a0)                /* 32-bit: a byte store here is dropped in silence     */
  rts

/* puthex8: prints the low 32 bits of d0 as 8 hex digits, most significant first. Uses d2-d4,
 * which oracle_report has already saved (they are callee-saved under SysV m68k). */
puthex8:
  move.l  %d0, %d3                  /* the value                                           */
  moveq   #7, %d4                   /* digit index, 7 down to 0                            */
1:
  move.l  %d4, %d2
  lsl.l   #2, %d2                   /* d2 = 4 * digit index                                */
  move.l  %d3, %d0
  lsr.l   %d2, %d0                  /* register shift count -- an immediate maxes out at 8 */
  andi.l  #15, %d0
  cmpi.l  #10, %d0
  blt     2f
  addi.l  #('a' - 10), %d0
  bra     3f
2:
  addi.l  #'0', %d0
3:
  bsr     putc
  subq.l  #1, %d4
  bge     1b
  rts

/* oracle_report: I64 in (d0 high, d1 low). Prints "ORACLE " + 16 lowercase hex digits + '\n',
 * byte for byte what tests/exec/harness/oracle_out.c prints, because the oracle compares the
 * lines verbatim. */
  .globl oracle_report
oracle_report:
  movem.l %d2-%d7/%a2, -(%sp)       /* d2-d7 and a2-a6 are callee-saved under SysV m68k    */
  move.l  %d0, %d6                  /* high word                                           */
  move.l  %d1, %d7                  /* low word                                            */

  lea     oracle_prefix, %a2
1:
  clr.l   %d0
  move.b  (%a2)+, %d0
  beq     2f
  bsr     putc
  bra     1b
2:
  move.l  %d6, %d0
  bsr     puthex8
  move.l  %d7, %d0
  bsr     puthex8
  move.l  #10, %d0
  bsr     putc

  movem.l (%sp)+, %d2-%d7/%a2
  rts

  .section .rodata
oracle_prefix:
  .asciz "ORACLE "

  .section .bss
  .balign 4
  .space 16384
stack_top:
