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
 *
 * NO MMU SETUP, AND THAT WAS MEASURED. The other two new arms both need translation on before
 * HolyC code can run: with the MMU off, AArch64 memory is Device and ARMv7 memory is
 * Strongly-ordered, and both require natural alignment, which HolyC's padding-free classes
 * violate by construction. The 68040 does not: a hand-assembled blob reading `move.l` from an
 * ODD address printed `ORACLE 0000000022334455` with no fault at all. Recorded because "all
 * three arms need an MMU" was the plausible generalisation and it is wrong.
 *
 * A TRAP VECTOR IS STILL NEEDED, for the reason the other arms show: a fault with nothing
 * installed produces SILENCE, and silence in a cross-ISA differential is indistinguishable
 * from a refusal that forgot to print. The 68000 vector table is 256 LONGS of addresses (not
 * instructions, as on ARM) at whatever VBR points to, so the table is built in .bss and VBR is
 * pointed at it. Every exception stack frame on 68020+ starts the same way -- SR at +0, PC at
 * +2, format/vector word at +6 -- so one handler can describe any of them.
 */
  .set TTY, 0xff008000              /* goldfish_tty, 32-bit accesses only (see above)    */
  .set USER_BLOB, 0x00080000        /* fixed blob address; see link_exec_m68k.ld          */

  .text
  .globl _start
_start:
  move.l  #stack_top, %sp           /* even by construction (.balign 4 below)             */

  /* The vector table: 256 longs, every one of them this harness's single handler. Filled at
   * run time rather than assembled as 256 `.long`s, because a board's RAM is not guaranteed
   * zero and because one loop is easier to read than a .rept. */
  move.l  #vectors, %a0
  move.l  %a0, %a1
  moveq   #0, %d0
  move.l  #255, %d1
1:
  move.l  #trap_entry, (%a1)+
  subq.l  #1, %d1
  bpl     1b
  movec   %a0, %vbr

  bsr     fpu_on

  move.l  #USER_BLOB, %a0
  jsr     (%a0)                     /* the HolyC blob: I64 (*)(void) -> d0 high, d1 low    */
  bsr     oracle_report
hang:
  bra     hang

/* fpu_on: SET THE ROUNDING PRECISION, THEN PROVE ONE DOUBLE INSTRUCTION RAN.
 *
 * This arm is the odd one out twice over. There is nothing to UN-TRAP: the 68040's FPU is
 * integrated and usable from supervisor mode with no enable bit, unlike CR4.OSFXSR on x86-64,
 * CPACR_EL1.FPEN on arm64, or ARM32's CPACR-plus-FPEXC pair. What it has instead is a knob
 * none of the others has: FPCR's rounding-precision field, which defaults to EXTENDED. Left
 * there, every intermediate result is rounded to 64 significand bits and then again to 53 on
 * the way to memory, and double rounding makes results that differ from every other arm in
 * the last bit -- a disagreement the oracle would report as a codegen bug with no trap, no
 * message and nothing to point at. 0x80 is round-to-nearest with precision DOUBLE.
 *
 * It is also why the runner now passes `-cpu m68040` explicitly rather than taking the virt
 * machine's default: which CPU the default names is the machine's business, and an FPU-less
 * one would make every F64 instruction here an F-line exception.
 *
 * The check itself is the same on all four arms: 1.5 + 2.25 = 3.75, exact in binary, compared
 * as a bit pattern. Clobbers d0, d1, a2, fp0.
 *
 * A SECOND CHECK, FOR A FAILURE THAT DOES NOT TRAP. `1.5 + 2.25` is exact, so it cannot tell
 * an arm that rounds the sum ONCE to double from one that rounds it to a wider format first
 * and then to double. `1.0 + (2^-53 + 2^-78)` can: rounded once it is 0x3FF0000000000001,
 * and rounded through a 64-bit significand first it lands exactly on the tie and comes back
 * 0x3FF0000000000000. Double rounding is the failure with no trap and no message -- an answer
 * that differs from the other arms in the last bit -- and it is REAL on at least one of them:
 * see the m68k harness, where deleting one FPCR write makes this exact row fail.
 */
fpu_on:
  moveq   #0, %d0
  move.w  #0x0080, %d0              /* round to nearest, rounding PRECISION = double      */
  fmove.l %d0, %fpcr
  fmove.d fp_one_half, %fp0         /* 1.5                                                */
  fadd.d  fp_two_quarter, %fp0      /* + 2.25                                             */
  lea     -8(%sp), %sp
  fmove.d %fp0, (%sp)               /* back out as a 64-bit IEEE pattern, big-endian      */
  move.l  (%sp)+, %d0               /* high word first -- this arm's eval slot order too  */
  move.l  (%sp)+, %d1
  cmp.l   #0x400E0000, %d0          /* 3.75                                               */
  bne     fpu_bad
  tst.l   %d1
  bne     fpu_bad
  fmove.d fp_one, %fp0              /* 1.0                                                */
  fadd.d  fp_tiny, %fp0             /* + (2^-53 + 2^-78)                                  */
  lea     -8(%sp), %sp
  fmove.d %fp0, (%sp)
  move.l  (%sp)+, %d0
  move.l  (%sp)+, %d1
  cmp.l   #0x3FF00000, %d0          /* rounded ONCE to double: 0x3FF0000000000001         */
  bne     fpu_round_bad
  cmp.l   #1, %d1
  bne     fpu_round_bad
  rts
fpu_round_bad:
  move.l  #msg_fpu_round, %a2
  bsr     puts_asciz
  bra     hang
fpu_bad:
  move.l  #msg_fpu, %a2
  bsr     puts_asciz
  bra     hang

/* trap_entry: prints
 *     TRAP vec=0x.... pc=0x........ sr=0x.... blob+0x........
 * and halts. The frame is read through a1 BEFORE sp is moved -- the frame lives on the old
 * stack, so switching first would read the new stack's garbage, and sp has to move because the
 * faulting sp may be exactly what is broken. The three fields read here are at the same
 * offsets in every 68020+ frame format, which is why no format decoding is needed. Note that
 * `move.l 2(%a1)` is itself an UNALIGNED long read: legal on this arm, and the measurement at
 * the top of this file is what says so. */
trap_entry:
  move.l  %sp, %a1                  /* the exception frame                                 */
  move.l  #trap_stack_top, %sp
  move.w  6(%a1), %d6               /* format/vector word                                  */
  move.l  2(%a1), %d7               /* PC                                                  */
  move.w  (%a1), %d5                /* SR                                                  */

  lea     trap_prefix, %a2
  bsr     puts_asciz
  move.l  %d6, %d0
  bsr     puthex4
  lea     trap_pc, %a2
  bsr     puts_asciz
  move.l  %d7, %d0
  bsr     puthex8
  lea     trap_sr, %a2
  bsr     puts_asciz
  move.l  %d5, %d0
  bsr     puthex4

  /* ... and where in the BLOB it faulted, which is what names the IC. */
  move.l  #_binary_blob_bin_start, %d3
  move.l  #_binary_blob_bin_end, %d4
  cmp.l   %d3, %d7
  blo     2f
  cmp.l   %d4, %d7
  bhs     2f
  lea     trap_blob, %a2
  bsr     puts_asciz
  move.l  %d7, %d0
  sub.l   %d3, %d0
  bsr     puthex8
2:
  lea     trap_halted, %a2
  bsr     puts_asciz
  bra     hang

/* puts_asciz: NUL-terminated string at a2. Clobbers d0, a0, a2. */
puts_asciz:
  move.l  %d1, -(%sp)
3:
  clr.l   %d0
  move.b  (%a2)+, %d0
  beq     4f
  bsr     putc
  bra     3b
4:
  move.l  (%sp)+, %d1
  rts

/* puthex4: the low 16 bits of d0 as 4 hex digits. The vector word and SR are 16-bit, and
 * printing them as 8 digits would invent four digits of leading zero that are not in the
 * register. Clobbers d0, d2-d4, a0. */
puthex4:
  move.l  %d0, %d3
  moveq   #3, %d4
5:
  move.l  %d4, %d2
  lsl.l   #2, %d2
  move.l  %d3, %d0
  lsr.l   %d2, %d0
  andi.l  #15, %d0
  cmpi.l  #10, %d0
  blt     6f
  addi.l  #('a' - 10), %d0
  bra     7f
6:
  addi.l  #'0', %d0
7:
  bsr     putc
  subq.l  #1, %d4
  bge     5b
  rts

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
trap_prefix:
  .asciz "\nTRAP vec=0x"
trap_pc:
  .asciz " pc=0x"
trap_sr:
  .asciz " sr=0x"
trap_blob:
  .asciz " blob+0x"
trap_halted:
  .asciz "\nTRAP halted\n"
msg_fpu:
  .asciz "\nHARNESS: FPU-FAIL -- 1.5 + 2.25 did not come back 3.75 with FPCR precision=double\n"
msg_fpu_round:
  .asciz "\nHARNESS: FPU-ROUND-FAIL -- a double add rounded TWICE (1.0 + 2^-53 + 2^-78)\n"
  .balign 4
fp_one_half:
  .long 0x3FF80000, 0x00000000      /* 1.5                                                */
fp_two_quarter:
  .long 0x40020000, 0x00000000      /* 2.25                                               */
fp_one:
  .long 0x3FF00000, 0x00000000      /* 1.0                                                */
fp_tiny:
  .long 0x3CA00000, 0x08000000      /* 2^-53 + 2^-78                                      */

  .section .bss
  .balign 4
vectors:
  .space 1024                       /* 256 exception vectors, each a LONG address          */
  .balign 4
  .space 4096
trap_stack_top:
  .balign 4
  .space 16384
stack_top:
