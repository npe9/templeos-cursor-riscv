/* tests/tether/tether_arm32.S -- the ARM A32 tethered asm stepper (docs/SELF_HOST_PER_ISA.md
 * section 9, T3). Linked as the BLOB of tests/arm32/harness/exec_arm32.S (MMU on, SVC mode).
 * Same protocol as tether_arm64.S; see that file. Slots: r0..r12, sp, lr, apsr (N Z C V Q
 * only: the mode bits are the stub's, not the line's). ARM mode only; Thumb is out of scope.
 * A fault prints "F <vector> <pc - CODE>", vector being the VBAR slot (1 undef, 3 prefetch
 * abort, 4 data abort), pc the instruction that faulted.
 */
  .set UART,    0x09000000
  .set CODE,    0x40880000
  .set CTX,     0x40890000        /* r0..r12, sp, lr, apsr: 16 slots of 4 bytes              */
  .set SCRATCH, 0x40900000        /* r8 points here at boot                                  */
  .set USTACK,  0x40a00000
  .set NSLOT,   16

  .syntax unified
  .arch armv7-a
  .arm
  .text
  .globl _start
_start:
  ldr   r0, =stubsp
  str   sp, [r0]
  ldr   r0, =vectors
  mcr   p15, 0, r0, c12, c0, 0  /* VBAR */
  isb
  ldr   r0, =CTX
  mov   r1, #NSLOT
  mov   r2, #0
1:  str   r2, [r0], #4
  subs  r1, r1, #1
  bne   1b
  ldr   r0, =CTX
  ldr   r1, =SCRATCH
  str   r1, [r0, #8*4]
  ldr   r1, =USTACK
  str   r1, [r0, #13*4]
  ldr   r5, =UART
  ldr   r0, =banner
  bl    puts
  bl    state

loop:
  bl    getc
  cmp   r0, #'E'
  bne   loop
  ldr   r6, =CODE
2:  bl    getc
  cmp   r0, #'\n'
  beq   3f
  bl    hexval
  lsl   r7, r0, #4
  bl    getc
  bl    hexval
  orr   r7, r7, r0
  strb  r7, [r6], #1
  b     2b
3:  /* trailer: b back (imm24 = (back - (pc + 8)) / 4) */
  ldr   r1, =back
  sub   r1, r1, r6
  sub   r1, r1, #8
  asr   r1, r1, #2
  bic   r1, r1, #0xff000000
  orr   r1, r1, #0xea000000
  str   r1, [r6]
  /* clean D by line to PoU, then invalidate all I (QEMU does not need it; a board does) */
  ldr   r1, =CODE
4:  mcr   p15, 0, r1, c7, c11, 1  /* DCCMVAU */
  add   r1, r1, #32
  cmp   r1, r6
  bls   4b
  dsb
  mcr   p15, 0, r0, c7, c5, 0   /* ICIALLU */
  dsb
  isb
  /* load the context and run */
  ldr   r0, =stubsp
  str   sp, [r0]
  ldr   r0, =CTX
  ldr   r1, [r0, #15*4]
  msr   APSR_nzcvq, r1
  ldm   r0, {r0-r14}            /* r0 is the base AND loaded: no writeback, so it is legal */
  b     tether_code             /* = CODE, by ld --defsym */
back:
  mcr   p15, 0, r0, c13, c0, 4  /* TPIDRPRW: a scratch that is not a register the line owns */
  ldr   r0, =CTX
#ifdef CONTROL_SKIP_STORE
  stm   r0, {r0}                /* CONTROL: only slot 0 (overwritten below); r1.. are lost  */
  add   r0, r0, #8
  stm   r0, {r2-r14}
  sub   r0, r0, #8
#else
  stm   r0, {r0-r14}
#endif
  mrc   p15, 0, r1, c13, c0, 4
  str   r1, [r0]
  mrs   r1, APSR
  and   r1, r1, #0xf8000000
  str   r1, [r0, #15*4]
  ldr   r1, =stubsp
  ldr   sp, [r1]
  ldr   r5, =UART
  bl    state
  b     loop

/* vector n -> r4 = n, r3 = the faulting pc; back to SVC mode, the stub's sp, and the loop */
fault:
  cps   #0x13
  ldr   r1, =stubsp
  ldr   sp, [r1]
  ldr   r5, =UART
  mov   r0, #'F'
  bl    tx
  mov   r0, #' '
  bl    tx
  mov   r0, r4
  bl    hex32
  mov   r0, #' '
  bl    tx
  ldr   r1, =CODE
  sub   r0, r3, r1
  bl    hex32
  mov   r0, #'\n'
  bl    tx
  bl    state
  b     loop
f_undef: sub r3, lr, #4      /* undef: lr = pc + 4 */
  mov   r4, #1
  b     fault
f_pabt: sub r3, lr, #4       /* prefetch abort: lr = pc + 4 */
  mov   r4, #3
  b     fault
f_dabt: sub r3, lr, #8       /* data abort: lr = pc + 8 */
  mov   r4, #4
  b     fault
f_other: sub r3, lr, #4
  mov   r4, #0
  b     fault

/* ── UART and printing. r5 = UART base; these clobber r0..r3 only (not r4/r6/r7). ── */
getc:
  ldr   r2, [r5, #0x18]
  tst   r2, #0x10               /* RXFE */
  bne   getc
  ldr   r0, [r5]
  and   r0, r0, #0xff
  bx    lr
tx:
  ldr   r2, [r5, #0x18]
  tst   r2, #0x20               /* TXFF */
  bne   tx
  str   r0, [r5]
  bx    lr
hexval:
  sub   r0, r0, #'0'
  cmp   r0, #10
  blo   1f
  orr   r0, r0, #0x20
  sub   r0, r0, #('a' - '0')
  add   r0, r0, #10
1:  and   r0, r0, #15
  bx    lr
puts:
  push  {r3, lr}
  mov   r3, r0
1:  ldrb  r0, [r3], #1
  cmp   r0, #0
  beq   2f
  bl    tx
  b     1b
2:  pop   {r3, pc}
hex32:                          /* r0 as 8 hex digits */
  push  {r4, r6, lr}
  mov   r6, r0
  mov   r4, #8
1:  ror   r6, r6, #28
  and   r0, r6, #15
  cmp   r0, #10
  addlo r0, r0, #'0'
  addhs r0, r0, #('a' - 10)
  bl    tx
  subs  r4, r4, #1
  bne   1b
  pop   {r4, r6, pc}
state:
  push  {r4, r6, r7, lr}
  mov   r0, #'S'
  bl    tx
  ldr   r6, =CTX
  mov   r7, #NSLOT
1:  mov   r0, #' '
  bl    tx
  ldr   r0, [r6], #4
  bl    hex32
  subs  r7, r7, #1
  bne   1b
  mov   r0, #'\n'
  bl    tx
  pop   {r4, r6, r7, pc}
  .ltorg

  .balign 32
vectors:
  b     f_other                 /* 0 reset */
  b     f_undef                 /* 1 undefined instruction */
  b     f_other                 /* 2 svc */
  b     f_pabt                  /* 3 prefetch abort */
  b     f_dabt                  /* 4 data abort */
  b     f_other                 /* 5 */
  b     f_other                 /* 6 irq */
  b     f_other                 /* 7 fiq */

  .data
  .balign 4
stubsp: .word 0
banner:
  .ascii "\nTETHER arm32\nREGS"
  .ascii " r0 r1 r2 r3 r4 r5 r6 r7 r8 r9 r10 r11 r12 sp lr apsr\n"
  .byte 0
