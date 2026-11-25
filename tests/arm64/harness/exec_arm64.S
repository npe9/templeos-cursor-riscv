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
 * THE MMU IS TURNED ON BEFORE THE BLOB RUNS, AND THAT IS NOT OPTIONAL. This file used to say
 * there was nothing to set up because QEMU enters at EL1 with the MMU off and a flat binary
 * runs as-is. That is true of every instruction the backend emits and false of the memory
 * model: with the MMU off, AArch64 treats ALL of memory as Device-nGnRnE, and a Device access
 * must be naturally aligned. HolyC packs classes with no padding, so `class CPair { U32 lo;
 * I64 hi; }` puts an I64 at offset 4 and `p.hi` is an 8-byte access to a 4-aligned address --
 * which faults (ESR 0x96000061, DFSC 0x21 = alignment) rather than returning a value. rv64
 * and x86-64 do not care, so the cross-ISA differential sees arm64 print NOTHING for the two
 * cases with a packed class in them and nothing else, which reads exactly like a codegen bug.
 *
 * So: an identity map of the low 4 GiB -- the first GiB Device (the PL011 is at 0x09000000),
 * the rest Normal write-back -- then SCTLR_EL1.M. Unaligned access to Normal memory is
 * permitted when SCTLR_EL1.A is clear, which is the state this leaves. This is a REAL
 * PORTING CONSTRAINT and not a harness detail: a TempleOS kernel on AArch64 must have the
 * MMU on with Normal memory before it runs HolyC code at all (docs/MULTIARCH.md §3q).
 *
 * `sp` is set 16-byte aligned and KEPT so -- see the SCTLR_EL1.SA note in
 * host/backend/arm64/be_arm64.c for why that is a correctness requirement on a real board
 * and unobservable under QEMU. SCTLR_EL1.SA stays SET below for that reason: the alignment
 * rule this relaxes is the one for DATA, not the one for the stack pointer.
 *
 * AND A TRAP VECTOR, for the same reason crt0.S installs one on RISC-V: without it a fault
 * jumps to VBAR 0, which is not code, and the symptom is silence. A silent arm is the one
 * failure shape this differential cannot interpret -- it looks like a refusal that forgot to
 * print. The vector prints ESR/ELR/FAR and, when the faulting PC is inside the blob, the
 * blob-relative offset, which is what names the IC that went wrong.
 */
  .set PL011_BASE, 0x09000000       /* -M virt UART0 (DR at +0x00, FR at +0x18)         */
  .set PL011_FR_TXFF, 0x20          /* transmit FIFO full                               */
  .set USER_BLOB, 0x40800000        /* fixed blob address; see link_exec_arm64.ld        */

  /* L1 block descriptors, 1 GiB each (4 KiB granule, T0SZ=25 => the walk starts at L1).
   * AF | SH=inner-shareable | AttrIndx | valid-block. AP=00 is RW at EL1, PXN/UXN clear
   * because the blob is executed from Normal memory here. */
  .set BLK_NORMAL, 0x701            /* AttrIndx=0 -> MAIR attr0 = Normal WB RWA          */
  .set BLK_DEVICE, 0x405            /* AttrIndx=1 -> MAIR attr1 = Device-nGnRnE          */
  .set MAIR_VAL,   0x00FF           /* attr0 = 0xFF Normal WB, attr1 = 0x00 Device       */
  /* T0SZ=25 (39-bit VA) | IRGN0=WB | ORGN0=WB | SH0=inner | TG0=4K | EPD1 (no TTBR1) */
  .set TCR_VAL,    0x803519

  .section .text
  .globl _start
_start:
  ldr   x0, =stack_top              /* 16-byte aligned by the link script and .balign 16 */
  mov   sp, x0
  mov   x29, xzr                    /* no caller frame                                   */

  ldr   x0, =vectors                /* a fault must print, not jump into nothing         */
  msr   vbar_el1, x0
  isb

  /* Only EL1 is handled. QEMU -M virt without virtualization enters there, and the fault
   * log above was taken "from EL1 to EL1" -- but an EL2 entry would make every system
   * register write below describe a translation regime that is not the one in use, and the
   * blob would then fault for a reason this harness had already claimed to have fixed. Say
   * so out loud instead. */
  mrs   x0, CurrentEL
  lsr   x0, x0, #2
  and   x0, x0, #3
  cmp   x0, #1
  b.ne  not_el1

  bl    mmu_on
  bl    fpu_on

  ldr   x1, =USER_BLOB
  blr   x1                          /* the HolyC blob: I64 (*)(void), result in x0        */

  bl    oracle_report               /* value already in x0 per AAPCS64                    */

hang:
  wfi
  b     hang

not_el1:
  adr   x0, msg_not_el1
  bl    puts_asciz
  b     hang

/* fpu_on: TAKE THE FP UNIT OUT OF TRAPPING, THEN PROVE ONE DOUBLE INSTRUCTION RAN.
 *
 * `-cpu cortex-a57` says the unit EXISTS. CPACR_EL1.FPEN decides whether using it traps, and
 * its reset value traps at EL1 -- so every FP instruction this harness's blob might contain
 * would take an exception instead of computing. That is the same shape as the MMU note at the
 * top of this file: not a codegen bug, a porting constraint, and invisible until the first
 * lowering lands and gets blamed for it.
 *
 * The self-check is here rather than in a test case for the same reason: the arm that cannot
 * do FP must say so with a MESSAGE, not by printing nothing. 1.5 + 2.25 = 3.75 exactly in
 * binary, so the comparison is a bit pattern and not a tolerance. Clobbers x0-x2, d0, d1.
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
  mrs   x0, cpacr_el1
  orr   x0, x0, #(3 << 20)          /* FPEN = 0b11: no trap at EL0 or EL1                  */
  msr   cpacr_el1, x0
  isb
  ldr   x1, =0x3FF8000000000000     /* 1.5                                                 */
  fmov  d0, x1
  ldr   x1, =0x4002000000000000     /* 2.25                                                */
  fmov  d1, x1
  fadd  d0, d0, d1
  fmov  x1, d0
  ldr   x2, =0x400E000000000000     /* 3.75                                                */
  cmp   x1, x2
  b.ne  fpu_bad
  ldr   x1, =0x3FF0000000000000     /* 1.0                                                 */
  fmov  d0, x1
  ldr   x1, =0x3CA0000008000000     /* 2^-53 + 2^-78                                       */
  fmov  d1, x1
  fadd  d0, d0, d1
  fmov  x1, d0
  ldr   x2, =0x3FF0000000000001     /* rounded ONCE to double                              */
  cmp   x1, x2
  b.ne  fpu_round_bad
  ret
fpu_round_bad:
  adr   x0, msg_fpu_round
  bl    puts_asciz
  b     hang
fpu_bad:
  adr   x0, msg_fpu
  bl    puts_asciz
  b     hang

/* mmu_on: identity-map the low 4 GiB and enable the MMU. Clobbers x0-x5. */
mmu_on:
  ldr   x2, =pgtbl
  mov   x3, xzr
pt_loop:
  mov   x4, xzr                     /* default: an invalid descriptor above 4 GiB         */
  cmp   x3, #4
  b.hs  pt_store
  cbnz  x3, pt_normal
  mov   x4, #BLK_DEVICE             /* 0 .. 1 GiB: the PL011 lives here                   */
  b     pt_store
pt_normal:
  lsl   x5, x3, #30                 /* the block's physical address                       */
  mov   x4, #BLK_NORMAL
  orr   x4, x4, x5
pt_store:
  str   x4, [x2, x3, lsl #3]
  add   x3, x3, #1
  cmp   x3, #512
  b.lo  pt_loop

  mov   x4, #MAIR_VAL
  msr   mair_el1, x4
  ldr   x4, =TCR_VAL
  msr   tcr_el1, x4
  msr   ttbr0_el1, x2
  dsb   sy
  tlbi  vmalle1
  ic    iallu
  dsb   sy
  isb

  mrs   x4, sctlr_el1
  orr   x4, x4, #(1 << 0)           /* M: translation on                                  */
  orr   x4, x4, #(1 << 2)           /* C: data cacheable                                  */
  orr   x4, x4, #(1 << 12)          /* I: instruction cacheable                           */
  bic   x4, x4, #(1 << 1)           /* A: no strict ALIGNMENT checking for data            */
  orr   x4, x4, #(1 << 3)           /* SA: keep stack-pointer alignment CHECKED            */
  msr   sctlr_el1, x4
  isb
  ret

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

/* puts_asciz: NUL-terminated string at x0. Clobbers x0-x3, x9. */
puts_asciz:
  mov   x9, x30
  mov   x3, x0
2:
  ldrb  w0, [x3], #1
  cbz   w0, 3f
  bl    putc_pl011
  b     2b
3:
  mov   x30, x9
  ret

/* put_hex64: 16 lowercase hex digits of x0, most significant first. Clobbers x0-x3, x9,
 * x10, x11. The ORACLE line is compared VERBATIM with rv64's, so the width is fixed. */
put_hex64:
  mov   x9, x30
  mov   x10, x0
  mov   x11, #60
4:
  lsr   x0, x10, x11
  and   x0, x0, #0xF
  cmp   x0, #10
  b.lo  5f
  add   w0, w0, #('a' - 10)
  b     6f
5:
  add   w0, w0, #'0'
6:
  bl    putc_pl011
  subs  x11, x11, #4
  b.ge  4b
  mov   x30, x9
  ret

/* oracle_report: value in x0. Prints exactly what tests/exec/harness/oracle_out.c prints --
 * "ORACLE " + 16 lowercase hex digits + '\n' -- because the oracle compares the lines
 * verbatim. Uses callee-saved registers for its own state and saves them, so this routine is
 * AAPCS64-correct rather than correct-by-luck. */
  .globl oracle_report
oracle_report:
  stp   x29, x30, [sp, #-32]!
  stp   x19, x20, [sp, #16]
  mov   x29, sp
  mov   x19, x0                     /* the value                                          */

  adr   x0, oracle_prefix
  bl    puts_asciz
  mov   x0, x19
  bl    put_hex64
  mov   w0, #'\n'
  bl    putc_pl011

  ldp   x19, x20, [sp, #16]
  ldp   x29, x30, [sp], #32
  ret

/* ── the trap vector ────────────────────────────────────────────────────────────────────
 *
 * Every entry lands in one handler: this harness has nothing to service, so the only useful
 * thing any exception can do is describe itself. It prints
 *
 *   TRAP esr=0x... elr=0x... far=0x... blob+0x...
 *
 * which mirrors the rv64 harness's `TRAP mcause=... mepc=... mtval=... blob+...` line
 * (tests/exec/harness/oracle_out.c) so one reflex reads both. It runs on its OWN stack,
 * because the faulting sp may be exactly what is broken, and it does not return. */
  .balign 2048
vectors:
  .balign 128
  b trap_entry                      /* 0x000  sync,   current EL with SP_EL0              */
  .balign 128
  b trap_entry                      /* 0x080  irq                                         */
  .balign 128
  b trap_entry                      /* 0x100  fiq                                         */
  .balign 128
  b trap_entry                      /* 0x180  serror                                      */
  .balign 128
  b trap_entry                      /* 0x200  sync,   current EL with SP_ELx  <-- ours     */
  .balign 128
  b trap_entry                      /* 0x280  irq                                         */
  .balign 128
  b trap_entry                      /* 0x300  fiq                                         */
  .balign 128
  b trap_entry                      /* 0x380  serror                                      */
  .balign 128
  b trap_entry                      /* 0x400  sync,   lower EL, AArch64                   */
  .balign 128
  b trap_entry                      /* 0x480  irq                                         */
  .balign 128
  b trap_entry                      /* 0x500  fiq                                         */
  .balign 128
  b trap_entry                      /* 0x580  serror                                      */
  .balign 128
  b trap_entry                      /* 0x600  sync,   lower EL, AArch32                   */
  .balign 128
  b trap_entry                      /* 0x680  irq                                         */
  .balign 128
  b trap_entry                      /* 0x700  fiq                                         */
  .balign 128
  b trap_entry                      /* 0x780  serror                                      */

trap_entry:
  mov   x24, x30                    /* the faulting code's lr, before the first bl below  */
  ldr   x20, =trap_stack_top
  mov   sp, x20
  mrs   x19, esr_el1
  mrs   x21, elr_el1
  mrs   x22, far_el1

  adr   x0, trap_prefix
  bl    puts_asciz
  mov   x0, x19
  bl    put_hex64
  adr   x0, trap_elr
  bl    puts_asciz
  mov   x0, x21
  bl    put_hex64
  adr   x0, trap_far
  bl    puts_asciz
  mov   x0, x22
  bl    put_hex64

  /* ... and where in the BLOB it faulted, which is what names the IC. */
  ldr   x0, =_binary_blob_bin_start
  ldr   x1, =_binary_blob_bin_end
  cmp   x21, x0
  b.lo  7f
  cmp   x21, x1
  b.hs  7f
  sub   x23, x21, x0
  adr   x0, trap_blob
  bl    puts_asciz
  mov   x0, x23
  bl    put_hex64
7:
  /* lr names the CALLER when elr is 0 -- a call through an undefined import lands at 0, and
   * only the link register still says who made it. */
  adr   x0, trap_lr
  bl    puts_asciz
  mov   x0, x24
  bl    put_hex64
  ldr   x0, =_binary_blob_bin_start
  ldr   x1, =_binary_blob_bin_end
  cmp   x24, x0
  b.lo  8f
  cmp   x24, x1
  b.hs  8f
  sub   x23, x24, x0
  adr   x0, trap_blob_lr
  bl    puts_asciz
  mov   x0, x23
  bl    put_hex64
8:
  adr   x0, trap_halted
  bl    puts_asciz
  b     hang

  .section .rodata
oracle_prefix:
  .asciz "ORACLE "
trap_prefix:
  .asciz "\nTRAP esr=0x"
trap_elr:
  .asciz " elr=0x"
trap_far:
  .asciz " far=0x"
trap_blob:
  .asciz " blob+0x"
trap_lr:
  .asciz " lr=0x"
trap_blob_lr:
  .asciz " lr-blob+0x"
trap_halted:
  .asciz "\nTRAP halted\n"
msg_not_el1:
  .asciz "\nHARNESS: not entered at EL1 -- the MMU setup would describe the wrong regime\n"
msg_fpu:
  .asciz "\nHARNESS: FPU-FAIL -- 1.5 + 2.25 did not come back 3.75 after CPACR_EL1.FPEN\n"
msg_fpu_round:
  .asciz "\nHARNESS: FPU-ROUND-FAIL -- a double add rounded TWICE (1.0 + 2^-53 + 2^-78)\n"

  .section .bss
  .balign 4096
pgtbl:
  .space 4096                       /* 512 L1 block descriptors = the low 512 GiB of VA   */
  .balign 16
  .space 4096
trap_stack_top:
  .balign 16
  .space 16384
stack_top:
