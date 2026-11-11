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
 * THE MMU IS TURNED ON BEFORE THE BLOB RUNS, AND IT WAS MEASURED, NOT ASSUMED. With the MMU
 * off, ARMv7 treats all of memory as Strongly-ordered, and an unaligned access to
 * Strongly-ordered memory faults whatever `SCTLR.A` says. A hand-assembled blob doing
 * `ldr r0, [r2]` with r2 odd printed NOTHING; the same blob with r2 aligned printed
 * `ORACLE 0000000044332211`. HolyC packs classes with no padding, so unaligned accesses are
 * not hypothetical -- they are what the language's own layout rule produces. (The arm64
 * harness learned this the expensive way: two oracle cases printed nothing and it read like a
 * codegen bug. docs/MULTIARCH.md §3q.)
 *
 * So: a short-descriptor identity map of the whole 4 GiB -- Strongly-ordered-Device below
 * 0x40000000 where the peripherals are, Normal write-back from RAM up -- then `SCTLR.M`, with
 * `A` left CLEAR so unaligned access to Normal memory is permitted.
 *
 * AND A TRAP VECTOR, because a fault with `VBAR` unset jumps into whatever is at 0 and the
 * symptom is SILENCE -- which in a cross-ISA differential is indistinguishable from a refusal
 * that forgot to print. Each of the eight ARM vectors has its own stub so the printed line
 * names WHICH one fired, since the PC adjustment differs per vector and `lr` is printed raw.
 */
  .set PL011_BASE, 0x09000000       /* -M virt UART0 (DR at +0x00, FR at +0x18)         */
  .set PL011_FR_TXFF, 0x20
  .set USER_BLOB, 0x40800000        /* fixed blob address; see link_exec_arm32.ld        */

  /* Short-descriptor SECTION entries, 1 MiB each: PA | AP=0b11 (full) | type=0b10.
   * Normal WB adds C and B; Device adds B alone (TEX=000,C=0,B=1 = Shareable Device). */
  .set SEC_NORMAL, 0xC0E            /* (3<<10) | C | B | 2                                */
  .set SEC_DEVICE, 0xC06            /* (3<<10) |     B | 2                                */
  .set RAM_SECTION, 0x400           /* 0x40000000 >> 20: below this, peripherals          */

  .syntax unified
  .arch armv7-a                     /* `blx reg` and `wfi` are ARMv7; the default arm-none-eabi
                                       target is older and rejects both. Stated in the FILE so
                                       the runner needs no -march to assemble it. */
  .arm
  .fpu vfpv3-d16                    /* stated HERE for the same reason as .arch above: the
                                       default arm-none-eabi target has no FP unit at all and
                                       rejects vadd.f64/vmrs outright. -mfpu would put a
                                       harness fact in the runner. */
  .section .text
  .globl _start
_start:
  ldr   sp, =stack_top              /* 8-byte aligned per AAPCS                          */
  mov   r11, #0                     /* no caller frame                                   */

  ldr   r0, =vectors                /* a fault must PRINT, not jump into whatever is at 0 */
  mcr   p15, 0, r0, c12, c0, 0      /* VBAR                                               */
  isb

  bl    mmu_on
  bl    fpu_on

  ldr   r1, =USER_BLOB
  blx   r1                          /* the HolyC blob: I64 (*)(void) -> r0 low, r1 high  */

  bl    oracle_report               /* value already in (r0, r1) per AAPCS               */

hang:
  wfi
  b     hang

/* mmu_on: identity-map all 4 GiB with 1 MiB sections and enable translation. Clobbers r0-r4.
 * The table is filled at run time rather than assembled: 4096 entries is 16 KiB of image for
 * data that one loop writes, and a board's RAM is not guaranteed zero the way QEMU's is. */
mmu_on:
  ldr   r0, =pgtbl
  mov   r1, #0                      /* section index                                      */
1:
  cmp   r1, #RAM_SECTION
  blo   2f
  ldr   r3, =SEC_NORMAL
  b     3f
2:
  ldr   r3, =SEC_DEVICE
3:
  orr   r3, r3, r1, lsl #20         /* the section's physical base                        */
  str   r3, [r0, r1, lsl #2]
  add   r1, r1, #1
  cmp   r1, #4096
  blo   1b

  /* AND THEN THE TOP SECTION IS INVALIDATED ON PURPOSE. Nothing lives at 0xFFF00000 on
   * `-M virt`, and with every section mapped and domain 0 a MANAGER there would be no
   * address left that can produce a data abort -- so the trap printer's data-abort path
   * would have no control, which is how a printer comes to claim DFSR/DFAR it has never
   * actually shown. Written after the loop because 0xFFF is not an ARM immediate. */
  mov   r1, #0
  ldr   r3, =(4095 * 4)
  str   r1, [r0, r3]

  mov   r1, #0
  mcr   p15, 0, r1, c2, c0, 2       /* TTBCR = 0: TTBR0 covers the whole VA space         */
  mov   r1, #3                      /* domain 0 = MANAGER: no permission checks           */
  mcr   p15, 0, r1, c3, c0, 0       /* DACR                                               */
  mcr   p15, 0, r0, c2, c0, 0       /* TTBR0 = the table                                  */
  mov   r1, #0
  mcr   p15, 0, r1, c8, c7, 0       /* TLBIALL                                            */
  dsb
  isb

  mrc   p15, 0, r1, c1, c0, 0       /* SCTLR                                              */
  orr   r1, r1, #(1 << 0)           /* M: translation on                                  */
  orr   r1, r1, #(1 << 2)           /* C: data cacheable                                  */
  orr   r1, r1, #(1 << 12)          /* I: instruction cacheable                           */
  bic   r1, r1, #(1 << 1)           /* A: no strict alignment checking                    */
  mcr   p15, 0, r1, c1, c0, 0
  dsb
  isb
  bx    lr

/* fpu_on: TAKE VFP OUT OF TRAPPING, THEN PROVE ONE DOUBLE INSTRUCTION RAN.
 *
 * ARM needs TWO gates open, which is one more than any other arm here and the reason this one
 * is easiest to get half-right: CPACR (c1,c0,2) must grant cp10/cp11 access, and FPEXC.EN must
 * be set. Open only the first and the second still traps; open only the second and the `vmrs`
 * that opens it is itself an undefined instruction. `-cpu cortex-a15` reports VFPv4 either way
 * -- a unit that EXISTS and a unit that is USABLE are different questions.
 *
 * The failure this guards against is silent: a trapped FP instruction lands in trap_undef, and
 * before this check existed nothing would have told the reader that the arm never had its FPU
 * on -- it reads as a codegen bug in whatever F64 lowering landed last. 1.5 + 2.25 = 3.75 is
 * exact in binary, so the comparison is on bit patterns, in the (low, high) register pair this
 * harness already reads returns in. Clobbers r0-r3, d0, d1.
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
  mrc   p15, 0, r0, c1, c0, 2       /* CPACR                                              */
  orr   r0, r0, #(0xF << 20)        /* cp10 + cp11: full access from both PL0 and PL1     */
  mcr   p15, 0, r0, c1, c0, 2
  isb
  vmrs  r0, fpexc
  orr   r0, r0, #(1 << 30)          /* FPEXC.EN                                           */
  vmsr  fpexc, r0
  isb
  mov   r0, #0                      /* 1.5  = 0x3FF8000000000000                          */
  ldr   r1, =0x3FF80000
  vmov  d0, r0, r1
  mov   r0, #0                      /* 2.25 = 0x4002000000000000                          */
  ldr   r1, =0x40020000
  vmov  d1, r0, r1
  vadd.f64 d0, d0, d1
  vmov  r2, r3, d0                  /* (low, high), the pair this file reads returns in   */
  ldr   r1, =0x400E0000             /* 3.75                                               */
  cmp   r3, r1
  bne   fpu_bad
  cmp   r2, #0
  bne   fpu_bad
  mov   r0, #0                      /* 1.0           = 0x3FF0000000000000                 */
  ldr   r1, =0x3FF00000
  vmov  d0, r0, r1
  ldr   r0, =0x08000000             /* 2^-53+2^-78   = 0x3CA0000008000000                 */
  ldr   r1, =0x3CA00000
  vmov  d1, r0, r1
  vadd.f64 d0, d0, d1
  vmov  r2, r3, d0
  ldr   r1, =0x3FF00000             /* rounded ONCE to double: 0x3FF0000000000001         */
  cmp   r3, r1
  bne   fpu_round_bad
  cmp   r2, #1
  bne   fpu_round_bad
  bx    lr
fpu_round_bad:
  ldr   r0, =msg_fpu_round
  bl    puts_asciz
  b     hang
fpu_bad:
  ldr   r0, =msg_fpu
  bl    puts_asciz
  b     hang

/* ── the trap vector ──────────────────────────────────────────────────────────────────────
 *
 * Eight entries, each holding an INSTRUCTION rather than an address (that is the ARM table's
 * shape), and each stub records its own vector number: the printed line has to say which one
 * fired, because the `lr` offset is vector-dependent and only the reader can undo it. `r8` is
 * free to use here -- abort and undefined mode share r8-r12 with the mode we came from, and
 * the FIQ stub writes the FIQ bank's own copy, which the FIQ handler is the one reading. */
  .balign 32
vectors:
  b     trap_reset
  b     trap_undef
  b     trap_svc
  b     trap_pabt
  b     trap_dabt
  b     trap_resv
  b     trap_irq
  b     trap_fiq

trap_reset: mov r8, #0 ; b trap_common
trap_undef: mov r8, #1 ; b trap_common
trap_svc:   mov r8, #2 ; b trap_common
trap_pabt:  mov r8, #3 ; b trap_common
trap_dabt:  mov r8, #4 ; b trap_common
trap_resv:  mov r8, #5 ; b trap_common
trap_irq:   mov r8, #6 ; b trap_common
trap_fiq:   mov r8, #7 ; b trap_common

/* trap_common: prints
 *     TRAP vec=N cpsr=0x........ dfsr=0x........ dfar=0x........ lr=0x........ blob+0x........
 * and halts. `sp` is loaded first because it is BANKED per mode and this mode's copy has
 * never been set -- and because the faulting sp may be exactly what is broken. CPSR is
 * printed so an unexpected entry mode (a HYP-mode boot, say, where these CP15 writes would
 * describe the wrong regime) is visible rather than mysterious. */
trap_common:
  ldr   sp, =trap_stack_top
  mov   r9, lr                      /* RAW lr: the reader undoes the vector's offset       */
  mrs   r10, cpsr
  mrc   p15, 0, r11, c5, c0, 0      /* DFSR                                               */
  mrc   p15, 0, r12, c6, c0, 0      /* DFAR                                               */

  ldr   r0, =trap_prefix
  bl    puts_asciz
  add   r0, r8, #'0'
  bl    putc_pl011
  ldr   r0, =trap_cpsr
  bl    puts_asciz
  mov   r0, r10
  bl    puthex8
  ldr   r0, =trap_dfsr
  bl    puts_asciz
  mov   r0, r11
  bl    puthex8
  ldr   r0, =trap_dfar
  bl    puts_asciz
  mov   r0, r12
  bl    puthex8
  ldr   r0, =trap_lr
  bl    puts_asciz
  mov   r0, r9
  bl    puthex8

  /* ... and where in the BLOB it faulted, which is what names the IC. The adjustment is
   * PER VECTOR -- a data abort's lr is PC+8 and every other vector's is PC+4 -- so this
   * undoes the right one rather than printing an offset that is 4 out for seven of the
   * eight. The raw lr is printed above either way. */
  ldr   r0, =_binary_blob_bin_start
  ldr   r1, =_binary_blob_bin_end
  cmp   r8, #4                      /* vec 4 = data abort                                 */
  subeq r2, r9, #8
  subne r2, r9, #4
  cmp   r2, r0
  blo   9f
  cmp   r2, r1
  bhs   9f
  sub   r3, r2, r0
  ldr   r0, =trap_blob
  bl    puts_asciz
  mov   r0, r3
  bl    puthex8
9:
  ldr   r0, =trap_halted
  bl    puts_asciz
  b     hang

/* puts_asciz: NUL-terminated string at r0. Clobbers r0-r3. */
puts_asciz:
  push  {r3, lr}
  mov   r3, r0
10:
  ldrb  r0, [r3], #1
  cmp   r0, #0
  beq   11f
  bl    putc_pl011
  b     10b
11:
  pop   {r3, lr}
  bx    lr

/* puthex8: the 8 lowercase hex digits of r0, most significant first. Clobbers r0-r3. */
puthex8:
  push  {r3, r4, lr}
  mov   r3, r0
  mov   r4, #28
12:
  mov   r0, r3, lsr r4
  and   r0, r0, #0xF
  cmp   r0, #10
  blo   13f
  add   r0, r0, #('a' - 10)
  b     14f
13:
  add   r0, r0, #'0'
14:
  bl    putc_pl011
  subs  r4, r4, #4
  bge   12b
  pop   {r3, r4, lr}
  bx    lr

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
trap_prefix:
  .asciz "\nTRAP vec="
trap_cpsr:
  .asciz " cpsr=0x"
trap_dfsr:
  .asciz " dfsr=0x"
trap_dfar:
  .asciz " dfar=0x"
trap_lr:
  .asciz " lr=0x"
trap_blob:
  .asciz " blob+0x"
trap_halted:
  .asciz "\nTRAP halted\n"
msg_fpu:
  .asciz "\nHARNESS: FPU-FAIL -- 1.5 + 2.25 did not come back 3.75 after CPACR + FPEXC.EN\n"
msg_fpu_round:
  .asciz "\nHARNESS: FPU-ROUND-FAIL -- a double add rounded TWICE (1.0 + 2^-53 + 2^-78)\n"

  .section .bss
  .balign 16384                     /* the short-descriptor L1 table's alignment          */
pgtbl:
  .space 16384                      /* 4096 1 MiB sections = the whole 32-bit VA space    */
  .balign 8
  .space 4096
trap_stack_top:
  .balign 8
  .space 16384
stack_top:
