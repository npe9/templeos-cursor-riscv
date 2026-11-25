/* tests/tether/tether_arm64.S -- the AArch64 tethered asm stepper (docs/SELF_HOST_PER_ISA.md
 * section 9, T3). Linked as the BLOB of tests/arm64/harness/exec_arm64.S, so it inherits that
 * harness's boot: MMU on with Normal memory, 16-byte sp. It never returns to the harness.
 *
 * PROTOCOL (text, because QEMU's stdio mux interprets raw bytes):
 *   boot  ->  "TETHER arm64\n" "REGS <name>...\n" "S <hex>...\n"
 *   host  ->  "E<hex bytes>\n"   one assembled line (tools/asm_tether.py assembles it on the host
 *                                with `holyc-riscv --asm arm64`, the T2 encoder)
 *   stub  ->  "S <hex>...\n"     the context after running it, every slot, as numbers
 *        or   "F <esr> <pc - CODE>\n" "S <hex>...\n"   a fault; the context is the one BEFORE
 * THE REGISTER LIST IS HERE AND ONLY HERE: the REGS line is what the host names slots by.
 *
 * The bytes run at CODE with the context loaded into the real registers (x0..x30, sp, nzcv) and
 * a `b back` appended, so the line runs exactly as it would in a function body.
 */
  .set UART,    0x09000000
  .set CODE,    0x40880000
  .set CTX,     0x40890000        /* x0..x30, sp, nzcv: 33 slots of 8 bytes                  */
  .set SCRATCH, 0x40900000        /* x19 points here at boot: memory a line may load/store    */
  .set USTACK,  0x40a00000        /* the line's sp at boot                                    */
  .set NSLOT,   33

  .text
  .globl _start
_start:
  ldr   x0, =stubsp
  mov   x1, sp
  str   x1, [x0]
  ldr   x0, =vectors
  msr   vbar_el1, x0
  isb
  ldr   x0, =CTX
  mov   x1, #NSLOT
1:  str   xzr, [x0], #8
  subs  x1, x1, #1
  b.ne  1b
  ldr   x0, =CTX
  ldr   x1, =SCRATCH
  str   x1, [x0, #19*8]
  ldr   x1, =USTACK
  str   x1, [x0, #31*8]
  ldr   x5, =UART
  ldr   x0, =banner
  bl    puts
  bl    state

loop:
  bl    getc
  cmp   w0, #'E'
  b.ne  loop
  ldr   x6, =CODE
2:  bl    getc
  cmp   w0, #'\n'
  b.eq  3f
  bl    hexval
  lsl   w7, w0, #4
  bl    getc
  bl    hexval
  orr   w7, w7, w0
  strb  w7, [x6], #1
  b     2b
3:  /* trailer: b back */
  ldr   x1, =back
  sub   x1, x1, x6
  asr   x1, x1, #2
  and   x1, x1, #0x3ffffff
  movz  w2, #0x1400, lsl #16
  orr   w1, w1, w2
  str   w1, [x6]
  /* make the written bytes fetchable: clean D to PoU, invalidate I (unobservable in QEMU,
   * required on a board) -- the sequence Kernel/Arch/arm64/ArchCall.HC's Call uses */
  ldr   x1, =CODE
4:  dc    cvau, x1
  add   x1, x1, #64
  cmp   x1, x6
  b.ls  4b
  dsb   ish
  ic    iallu
  dsb   ish
  isb
  /* load the context and run */
  ldr   x0, =CTX
  ldr   x1, [x0, #32*8]
  msr   nzcv, x1
  ldr   x1, [x0, #31*8]
  mov   sp, x1
  ldp   x2, x3, [x0, #2*8]
  ldp   x4, x5, [x0, #4*8]
  ldp   x6, x7, [x0, #6*8]
  ldp   x8, x9, [x0, #8*8]
  ldp   x10, x11, [x0, #10*8]
  ldp   x12, x13, [x0, #12*8]
  ldp   x14, x15, [x0, #14*8]
  ldp   x16, x17, [x0, #16*8]
  ldp   x18, x19, [x0, #18*8]
  ldp   x20, x21, [x0, #20*8]
  ldp   x22, x23, [x0, #22*8]
  ldp   x24, x25, [x0, #24*8]
  ldp   x26, x27, [x0, #26*8]
  ldp   x28, x29, [x0, #28*8]
  ldr   x30, [x0, #30*8]
  ldr   x1, [x0, #1*8]
  ldr   x0, [x0]
  b     tether_code             /* = CODE, by ld --defsym (as cannot branch to an absolute) */
back:
  msr   tpidr_el1, x0           /* no flag-setting instruction until nzcv is read          */
  ldr   x0, =CTX
#ifdef CONTROL_SKIP_STORE
  str   x2, [x0, #2*8]          /* CONTROL: x1 is never stored, so its change is lost      */
#else
  stp   x1, x2, [x0, #1*8]
#endif
  stp   x3, x4, [x0, #3*8]
  stp   x5, x6, [x0, #5*8]
  stp   x7, x8, [x0, #7*8]
  stp   x9, x10, [x0, #9*8]
  stp   x11, x12, [x0, #11*8]
  stp   x13, x14, [x0, #13*8]
  stp   x15, x16, [x0, #15*8]
  stp   x17, x18, [x0, #17*8]
  stp   x19, x20, [x0, #19*8]
  stp   x21, x22, [x0, #21*8]
  stp   x23, x24, [x0, #23*8]
  stp   x25, x26, [x0, #25*8]
  stp   x27, x28, [x0, #27*8]
  stp   x29, x30, [x0, #29*8]
  mrs   x1, tpidr_el1
  str   x1, [x0]
  mov   x1, sp
  str   x1, [x0, #31*8]
  mrs   x1, nzcv
  str   x1, [x0, #32*8]
  ldr   x1, =stubsp
  ldr   x1, [x1]
  mov   sp, x1
  ldr   x5, =UART
  bl    state
  b     loop

/* A fault in the line: report it, put the stub's sp back, and carry on. The context is the
 * one from before the line, because `back` never ran. */
fault:
  ldr   x1, =stubsp
  ldr   x1, [x1]
  mov   sp, x1
  ldr   x5, =UART
  mov   w0, #'F'
  bl    tx
  mov   w0, #' '
  bl    tx
  mrs   x0, esr_el1
  bl    hex64
  mov   w0, #' '
  bl    tx
  mrs   x0, elr_el1
  ldr   x1, =CODE
  sub   x0, x0, x1
  bl    hex64
  mov   w0, #'\n'
  bl    tx
  bl    state
  b     loop

/* ── UART and printing. x5 = UART base throughout; these clobber x0..x4 only. ── */
getc:
  ldr   w2, [x5, #0x18]
  tbnz  w2, #4, getc            /* RXFE */
  ldr   w0, [x5]
  and   w0, w0, #0xff
  ret
tx:
  ldr   w2, [x5, #0x18]
  tbnz  w2, #5, tx              /* TXFF */
  str   w0, [x5]
  ret
hexval:                         /* '0'..'9' 'a'..'f' 'A'..'F' -> 0..15 */
  sub   w0, w0, #'0'
  cmp   w0, #10
  b.lo  1f
  orr   w0, w0, #0x20
  sub   w0, w0, #('a' - '0')
  add   w0, w0, #10
1:  and   w0, w0, #15
  ret
puts:                           /* x0 = NUL-terminated string */
  stp   x29, x30, [sp, #-16]!
  mov   x3, x0
1:  ldrb  w0, [x3], #1
  cbz   w0, 2f
  bl    tx
  b     1b
2:  ldp   x29, x30, [sp], #16
  ret
hex64:                          /* x0 as 16 hex digits */
  stp   x29, x30, [sp, #-16]!
  mov   x3, x0
  mov   x4, #16
1:  ror   x3, x3, #60
  and   w0, w3, #15
  cmp   w0, #10
  add   w1, w0, #'0'
  add   w0, w0, #('a' - 10)
  csel  w0, w1, w0, lo
  bl    tx
  subs  x4, x4, #1
  b.ne  1b
  ldp   x29, x30, [sp], #16
  ret
state:                          /* "S" then every slot, " %016x", then "\n" */
  stp   x29, x30, [sp, #-16]!
  stp   x19, x20, [sp, #-16]!
  mov   w0, #'S'
  bl    tx
  ldr   x19, =CTX
  mov   x20, #NSLOT
1:  mov   w0, #' '
  bl    tx
  ldr   x0, [x19], #8
  bl    hex64
  subs  x20, x20, #1
  b.ne  1b
  mov   w0, #'\n'
  bl    tx
  ldp   x19, x20, [sp], #16
  ldp   x29, x30, [sp], #16
  ret
  .ltorg

  .balign 2048
vectors:                        /* 16 entries, 0x80 apart: every exception is a fault here */
  .rept 16
  b     fault
  .balign 128
  .endr

  .data
  .balign 8
stubsp: .quad 0
banner:
  .ascii "\nTETHER arm64\nREGS"
  .ascii " x0 x1 x2 x3 x4 x5 x6 x7 x8 x9 x10 x11 x12 x13 x14 x15"
  .ascii " x16 x17 x18 x19 x20 x21 x22 x23 x24 x25 x26 x27 x28 x29 x30 sp nzcv\n"
  .byte 0
