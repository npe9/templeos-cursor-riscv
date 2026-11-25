/* tests/tether/tether_m68k.S -- the m68k (68040) tethered asm stepper (docs/SELF_HOST_PER_ISA.md
 * section 9, T3). Linked as the BLOB of tests/m68k/harness/exec_m68k.S (supervisor mode).
 * Same protocol as tether_arm64.S; see that file. Slots: d0..d7, a0..a7 (a7 = the line's sp),
 * ccr: 17 longs. The stub prints NUMBERS, so the host never sees this arm's byte order.
 * A fault prints "F <vector number> <pc - CODE>" from the exception frame (SR, PC, format/vector).
 * The console is the goldfish TTY: 32-bit accesses only, and a byte is READ by DMA
 * (READ_BUFFER into memory), not from a data register.
 */
  .set TTY,     0xff008000        /* +0 PUT_CHAR, +4 BYTES_READY, +8 CMD, +0x10 DATA_PTR, +0x14 LEN */
  .set CODE,    0x00100000
  .set CTX,     0x00110000        /* d0..d7, a0..a7, ccr                                      */
  .set SCRATCH, 0x00120000        /* a2 points here at boot                                   */
  .set USTACK,  0x00140000
  .set NSLOT,   17

  .text
  .globl _start
_start:
  move.l  %sp, stubsp
  move.l  #vtab, %a0
  move.l  #255, %d1
1:  move.l  #fault, (%a0)+
  subq.l  #1, %d1
  bpl     1b
  move.l  #vtab, %a0
  movec   %a0, %vbr
  move.l  #CTX, %a0
  moveq   #NSLOT-1, %d1
2:  clr.l   (%a0)+
  dbra    %d1, 2b
  move.l  #SCRATCH, CTX+10*4      /* a2 */
  move.l  #USTACK, CTX+15*4       /* a7 */
  move.l  #banner, %a0
  bsr     puts
  bsr     state

loop:
  bsr     getc
  cmp.b   #'E', %d0
  bne     loop
  move.l  #CODE, %a4
3:  bsr     getc
  cmp.b   #10, %d0
  beq     4f
  bsr     hexval
  move.l  %d0, %d7
  lsl.l   #4, %d7
  bsr     getc
  bsr     hexval
  or.l    %d0, %d7
  move.b  %d7, (%a4)+
  bra     3b
4:  move.w  #0x4ef9, (%a4)+         /* trailer: jmp back.l */
  move.l  #back, (%a4)
  cpusha  %bc                     /* push D, invalidate I: a no-op in QEMU, needed on a board */
  /* load the context and run. Nothing between the ccr load and the jmp sets flags:
   * movem and movea do not. */
  move.l  %sp, stubsp
  move.w  CTX+16*4+2, %ccr
  movem.l CTX, %d0-%d7/%a0-%a6
  movea.l CTX+15*4, %sp
  jmp     tether_code             /* = CODE, by ld --defsym */
back:
  move.w  %ccr, CTX+16*4+2        /* first: nothing below may change it, but say so anyway */
#ifdef CONTROL_SKIP_STORE
  move.l  CTX+1*4, %d1            /* CONTROL: d1's change is lost (ccr is already saved) */
#endif
  movem.l %d0-%d7/%a0-%a6, CTX
  move.l  %sp, CTX+15*4
  movea.l stubsp, %sp
  bsr     state
  bra     loop

/* Every vector lands here. The frame (68040): SR.w, PC.l, format/vector.w. */
fault:
  move.l  2(%sp), %d6             /* faulting pc */
  move.w  6(%sp), %d5
  andi.l  #0xfff, %d5
  lsr.l   #2, %d5                 /* vector number */
  movea.l stubsp, %sp
  moveq   #'F', %d0
  bsr     tx
  moveq   #' ', %d0
  bsr     tx
  move.l  %d5, %d0
  bsr     hex32
  moveq   #' ', %d0
  bsr     tx
  move.l  %d6, %d0
  sub.l   #CODE, %d0
  bsr     hex32
  moveq   #10, %d0
  bsr     tx
  bsr     state
  bra     loop

/* ── console. These clobber d0..d3/a0 only (not a4, d5..d7). ── */
getc:
  move.l  TTY+4, %d1
  tst.l   %d1
  beq     getc
  move.l  #rxbuf, TTY+0x10
  move.l  #1, TTY+0x14
  move.l  #3, TTY+0x08            /* CMD_READ_BUFFER */
  moveq   #0, %d0
  move.b  rxbuf, %d0
  rts
tx:
  move.l  %d0, TTY                /* a 32-bit store; a byte store is silently dropped */
  rts
hexval:
  sub.l   #'0', %d0
  cmp.l   #10, %d0
  bcs     1f
  or.l    #0x20, %d0
  sub.l   #('a' - '0' - 10), %d0
1:  and.l   #15, %d0
  rts
puts:
  move.l  %a0, %a1
1:  moveq   #0, %d0
  move.b  (%a1)+, %d0
  beq     2f
  bsr     tx
  bra     1b
2:  rts
hex32:                            /* d0 as 8 hex digits */
  move.l  %d0, %d2
  moveq   #7, %d3
1:  rol.l   #4, %d2
  move.l  %d2, %d0
  and.l   #15, %d0
  cmp.l   #10, %d0
  bcs     2f
  add.l   #('a' - 10 - '0'), %d0
2:  add.l   #'0', %d0
  bsr     tx
  dbra    %d3, 1b
  rts
state:
  moveq   #'S', %d0
  bsr     tx
  move.l  #CTX, %a3
  moveq   #NSLOT-1, %d4
1:  moveq   #' ', %d0
  bsr     tx
  move.l  (%a3)+, %d0
  bsr     hex32
  dbra    %d4, 1b
  moveq   #10, %d0
  bsr     tx
  rts

  .data
  .balign 4
stubsp: .long 0
rxbuf:  .long 0
banner:
  .ascii "\nTETHER m68k\nREGS"
  .ascii " d0 d1 d2 d3 d4 d5 d6 d7 a0 a1 a2 a3 a4 a5 a6 sp ccr\n"
  .byte 0
  .balign 1024
vtab:   .space 1024
