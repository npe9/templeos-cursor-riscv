/* tests/x86/harness/exec_x86_64.S — x86-64 half of the HolyC exec oracle harness.
 *
 * The x86 counterpart of tests/exec/harness/crt0.S: boot, hand control to a HolyC-compiled
 * blob called as `I64 (*)(void)`, and print its return value as an ORACLE line. Pairing that
 * line with the rv64 harness's makes the oracle a cross-ISA DIFFERENTIAL -- see
 * tests/x86/harness/oracle_out_x86.c for why that matters.
 *
 * The long-mode trampoline below is the same as boot_x86_64.S's and is assembled by
 * x86_64-elf-gcc ON PURPOSE: every instruction in it is 32-bit or a mode transition, and the
 * encoder's mode=32 path has no oracle coverage (docs/MULTIARCH.md §3e). What this harness
 * exists to exercise is the 64-bit code the COMPILER emitted, linked in as a blob.
 *
 * Unlike RISC-V, the return address needs no arranging: RISC-V's crt0 must `la ra,
 * after_user` by hand because `jalr zero` would discard it, whereas x86's CALL pushes the
 * return address itself and the blob's own RET -- emitted by be_x86.c's IC_LEAVE -- comes
 * straight back here. The blob is linked at a fixed address inside the identity-mapped low
 * 1 GiB (see link_exec_x86_64.ld).
 */
  .set MB_MAGIC,  0x1BADB002
  .set MB_FLAGS,  0x00000000

  .section .multiboot, "a"
  .align 4
  .long MB_MAGIC
  .long MB_FLAGS
  .long -(MB_MAGIC + MB_FLAGS)

  /* Identity-map the low 1 GiB with 2 MiB pages: one PML4, one PDPT, one PD. */
  .section .bootdata, "aw", @progbits
  .align 4096
pml4:         .skip 4096
pdpt:         .skip 4096
pd:           .skip 4096
stack_bottom: .skip 16384
stack_top:
  .align 16
idt:          .skip 4096            /* 256 gate descriptors, 16 bytes each, filled at run time */
idtr:         .skip 16              /* the 10-byte pseudo-descriptor, built at run time too    */
trap_stack:   .skip 4096
trap_stack_top:

  .section .rodata
  .align 16
gdt64:
  .quad 0                            /* null                                          */
  .quad 0x00209A0000000000           /* 0x08: 64-bit code, present, DPL0, exec, L=1   */
  .quad 0x0000920000000000           /* 0x10: data, present, DPL0, rw                 */
gdt64_end:
gdt64_ptr:
  .word gdt64_end - gdt64 - 1
  .long gdt64

  .section .text
  .code32
  .globl _start
_start:
  cli
  movl $stack_top, %esp

  /* PD[i] = i*2MiB | present | rw | PS */
  movl $pd, %edi
  movl $0x83, %eax
  movl $512, %ecx
1:
  movl %eax, (%edi)
  movl $0, 4(%edi)
  addl $0x200000, %eax
  addl $8, %edi
  loop 1b

  movl $pd, %eax
  orl  $3, %eax
  movl %eax, pdpt
  movl $0, pdpt+4
  movl $pdpt, %eax
  orl  $3, %eax
  movl %eax, pml4
  movl $0, pml4+4

  movl $pml4, %eax
  movl %eax, %cr3

  movl %cr4, %eax
  orl  $0x620, %eax                  /* CR4.PAE | OSFXSR | OSXMMEXCPT                 */
  movl %eax, %cr4

  movl $0xC0000080, %ecx             /* IA32_EFER                                     */
  rdmsr
  orl  $0x100, %eax                  /* EFER.LME                                      */
  wrmsr

  movl %cr0, %eax
  andl $0xFFFFFFFB, %eax             /* ~CR0.EM: SSE must not be emulated             */
  orl  $0x80000003, %eax             /* CR0.PG | CR0.PE | CR0.MP                      */
  movl %eax, %cr0

  lgdt gdt64_ptr
  ljmp $0x08, $long_mode

  .code64
long_mode:
  movw $0x10, %ax
  movw %ax, %ds
  movw %ax, %es
  movw %ax, %ss
  /* `movl $imm, %esp` not `movq`: the whole file is assembled as ELF32 (-m32), where a
   * 64-bit absolute needs BFD_RELOC_X86_64_32S, which elf_i386 cannot represent. Writing
   * %esp zero-extends into %rsp and the stack lives below 4 GiB anyway. */
  movl $stack_top, %esp
  /* MASK BOTH 8259 PICs. SeaBIOS leaves the PIT ticking on IRQ0 with the master PIC based at
   * vector 8, and several cases (x_sysops, x_rflags) execute `sti` on purpose. Unmasked, a
   * tick that lands inside that window is delivered as vector 8 -- the #DF slot, whose stub
   * expects an error code -- and the run HANGS with no ORACLE line. Measured 2026-11-24 with
   * `-d int`: v=08 at the blob's IP, in about 1 run in 4 under load and rarely when idle, which
   * is why it read as a flaky "x86 printed no ORACLE line" on a different case each time. */
  movb $0xFF, %al
  outb %al, $0x21                   /* master PIC: all eight lines masked */
  outb %al, $0xA1                   /* slave PIC                          */
  call idt_on                       /* a fault must PRINT, not triple-fault into a reset */
  call fpu_on

  /* The HolyC blob, called as I64 (*)(void). Its RET returns here -- no `la ra` dance. */
  call _binary_blob_bin_start
  movq %rax, %rdi                   /* the blob's return value is the oracle result    */
  call oracle_report

  cli
hang:
  hlt
  jmp hang

/* ── the ORACLE reporter, in 64-bit assembly ───────────────────────────────────────────────
 *
 * This was first written as a freestanding C file, which was WRONG in a way worth recording:
 * the whole image is assembled/linked as ELF32 (multiboot1 wants an ELF32 kernel), so a C
 * file has to be compiled -m32 -- and -m32 emits genuinely 32-bit instructions, while this
 * code runs AFTER the long-mode jump. Assembly can say `.code64` inside an ELF32 object; C
 * has no way to. The symptom was no ORACLE line at all, which reads identically to "the blob
 * crashed", so it would have been blamed on the compiler under test.
 *
 * Addresses are taken as `movl $sym, %reg` (absolute, zero-extended) rather than
 * RIP-relative, because an ELF32 object cannot carry a 64-bit PC-relative relocation; the
 * image lives below 4 GiB. The same reason boot_x86_64.S uses `movl $stack_top, %esp`.
 *
 * Prints exactly what tests/exec/harness/oracle_out.c prints -- "ORACLE " + 16 lowercase hex
 * digits + newline -- because the x86 exec oracle compares the two lines verbatim.
 */
  .section .rodata
oracle_prefix:
  .asciz "ORACLE "
hex_digits:
  .ascii "0123456789abcdef"
trap_prefix:
  .asciz "\nTRAP vec=0x"
trap_err:
  .asciz " err=0x"
trap_rip:
  .asciz " rip=0x"
trap_blob:
  .asciz " blob+0x"
trap_halted:
  .asciz "\nTRAP halted\n"

/* Vector i's stub address. `.long <symbol>` is an ordinary 32-bit relocation, which this
 * ELF32 object can represent -- the same constraint that makes idt_on build the IDT pointer
 * through a register instead of writing `movl $idt, idtr+2`. */
  .balign 4
stub_tbl:
  .long .Lstub0,  .Lstub1,  .Lstub2,  .Lstub3,  .Lstub4,  .Lstub5,  .Lstub6,  .Lstub7
  .long .Lstub8,  .Lstub9,  .Lstub10, .Lstub11, .Lstub12, .Lstub13, .Lstub14, .Lstub15
  .long .Lstub16, .Lstub17, .Lstub18, .Lstub19, .Lstub20, .Lstub21, .Lstub22, .Lstub23
  .long .Lstub24, .Lstub25, .Lstub26, .Lstub27, .Lstub28, .Lstub29, .Lstub30, .Lstub31
msg_fpu:
  .asciz "\nHARNESS: FPU-FAIL -- 1.5 + 2.25 did not come back 3.75 after CR4.OSFXSR\n"
msg_fpu_round:
  .asciz "\nHARNESS: FPU-ROUND-FAIL -- a double add rounded TWICE (1.0 + 2^-53 + 2^-78)\n"

  .section .text
  .code64

/* ── the interrupt descriptor table ────────────────────────────────────────────────────────
 *
 * EVERY OTHER ARM IN THIS ORACLE PRINTS ITS FAULTS. rv64's crt0.S installs mtvec before
 * anything else and says why: with no handler a fault jumps to 0, faults again fetching
 * there, and loops forever -- a silent hang indistinguishable from an infinite loop. arm64
 * sets VBAR_EL1, arm32 sets VBAR, m68k fills 256 vectors. x86-64 had nothing, and x86-64 is
 * the one where "nothing" is worst: with no IDT a fault is a double fault, then a TRIPLE
 * fault, which on q35 is a CPU RESET -- the image starts over from the multiboot header and
 * prints nothing, forever.
 *
 * That was measured, not assumed: with CR4.OSFXSR cleared, `addsd` is #UD and this harness
 * produced NO OUTPUT AT ALL -- not even the FPU-FAIL line two functions below, whose whole
 * job is to name that failure. The check could not report its own subject. Three other arms
 * printed a TRAP line for the same mutation.
 *
 * 256 entries filled from one loop rather than 256 assembled descriptors, for the reason the
 * m68k harness gives: a board's RAM is not guaranteed zero and one loop is easier to read.
 * The first 32 get their own stub so the printed line can say WHICH vector fired; 32..255
 * share one that reports -1. Nothing here enables an interrupt source, and the PICs the BIOS
 * left running are masked in long_mode before this runs (see there).
 */
idt_on:
  movl $idt, %edi
  movl $stub_tbl, %ebx              /* an ADDRESS TABLE, not a stride: see the stubs below */
  movl $32, %ecx
1:
  movl (%rbx), %esi
  addq $4, %rbx
  call idt_set
  addq $16, %rdi
  decl %ecx
  jnz  1b
  movl $stub_other, %esi
  movl $224, %ecx
2:
  call idt_set
  addq $16, %rdi
  decl %ecx
  jnz  2b
  /* Build the pseudo-descriptor through a REGISTER. `movl $idt, idtr+2` would be a 64-bit
   * instruction with a disp32 memory operand, which needs BFD_RELOC_X86_64_32S -- and this
   * object is ELF32, which cannot represent it. Same reason boot_x86_64.S writes
   * `movl $stack_top, %esp`: an immediate is an ordinary 32-bit relocation, a displacement
   * is not. */
  movl $idtr, %eax
  movw $4095, (%rax)                /* limit = 256*16 - 1                                 */
  movl $idt, %edx
  movl %edx, 2(%rax)
  movl $0, 6(%rax)                  /* the image lives below 4 GiB (see the %esp note)    */
  lidt (%rax)
  ret

/* idt_set: write one 64-bit interrupt gate. Entry at %rdi, handler at %rsi. Clobbers %rax. */
idt_set:
  movw %si, (%rdi)                  /* offset 15:0                                        */
  movw $0x08, 2(%rdi)               /* selector: the 64-bit code segment from gdt64        */
  movb $0, 4(%rdi)                  /* IST 0: the handler runs on the faulting stack and   */
  movb $0x8E, 5(%rdi)               /*   switches itself (present, DPL0, interrupt gate)   */
  movl %esi, %eax
  shrl $16, %eax
  movw %ax, 6(%rdi)                 /* offset 31:16                                        */
  movl $0, 8(%rdi)                  /* offset 63:32                                        */
  movl $0, 12(%rdi)                 /* reserved                                            */
  ret

/* The stubs. Each pushes a DUMMY error code when its vector does not push one, so that
 * trap_common sees one frame shape; the ten that do push one are 8, 10-14, 17, 21, 29, 30.
 *
 * THE STUBS ARE REACHED THROUGH AN ADDRESS TABLE RATHER THAN A FIXED STRIDE. The first draft
 * padded each to 16 bytes with `.balign` and had idt_on walk them with `addq $16` -- which
 * makes "16 bytes each" an invariant that one extra instruction in one stub would break
 * SILENTLY, aiming every later vector at the middle of its neighbour. The obvious guard,
 * `.if (stub_other - trap_stubs) != 512`, cannot be written: a difference of two labels
 * separated by `.balign` is not an assembly-time constant, and gas says so. Rather than
 * assert an invariant that cannot be checked where it is stated, the table removes it --
 * each entry is a relocation the linker fills, so a stub may be any length. */
  .macro STUB n, err
.Lstub\n:
  .if \err == 0
  pushq $0
  .endif
  pushq $\n
  jmp   trap_common
  .endm

trap_stubs:
  STUB 0,0  ; STUB 1,0  ; STUB 2,0  ; STUB 3,0
  STUB 4,0  ; STUB 5,0  ; STUB 6,0  ; STUB 7,0
  STUB 8,1  ; STUB 9,0  ; STUB 10,1 ; STUB 11,1
  STUB 12,1 ; STUB 13,1 ; STUB 14,1 ; STUB 15,0
  STUB 16,0 ; STUB 17,1 ; STUB 18,0 ; STUB 19,0
  STUB 20,0 ; STUB 21,1 ; STUB 22,0 ; STUB 23,0
  STUB 24,0 ; STUB 25,0 ; STUB 26,0 ; STUB 27,0
  STUB 28,0 ; STUB 29,1 ; STUB 30,1 ; STUB 31,0
stub_other:
  pushq $0
  pushq $-1
  jmp   trap_common

/* trap_common: print
 *     TRAP vec=0x... err=0x... rip=0x... blob+0x...
 * and halt, which mirrors rv64's `TRAP mcause=... mepc=... mtval=... blob+...`. The three
 * fields are read BEFORE the stack is switched, because they live on the faulting stack --
 * the same ordering the m68k handler explains.
 *
 * THE STACK SWITCH DOES NOT COVER A BROKEN %rsp, and saying otherwise would be the more
 * comfortable comment to write. Every gate here is IST 0, so the CPU pushes the exception
 * frame on the FAULTING stack before this code runs: a bad %rsp is a double fault, and the
 * three reads above never happen. What the switch buys is that the printer's own call chain
 * -- puts_com1 and puthex64, both of which push -- does not run on a stack that was merely
 * nearly exhausted. Covering a bad %rsp properly needs a TSS with an IST entry, which this
 * harness does not set up.
 *
 * `blob+` is the offset into the compiled HolyC, which is the number a fault-localisation
 * lookup wants; a fault in the HARNESS prints it as a huge wrapped value, which is how to
 * tell the two apart. The error-code flag in each stub is what keeps these three fields
 * aligned: marking vector 14 as pushing none makes the whole frame slide and `rip` reads
 * back 0, which is the negative control that proves the flags are right. */
trap_common:
  movq (%rsp), %r14                 /* vector                                             */
  movq 8(%rsp), %r15                /* error code (0 if this vector pushes none)          */
  movq 16(%rsp), %rbx               /* faulting %rip                                      */
  movl $trap_stack_top, %esp
  movl $trap_prefix, %esi
  call puts_com1
  movq %r14, %rdi
  call puthex64
  movl $trap_err, %esi
  call puts_com1
  movq %r15, %rdi
  call puthex64
  movl $trap_rip, %esi
  call puts_com1
  movq %rbx, %rdi
  call puthex64
  movl $trap_blob, %esi
  call puts_com1
  movq %rbx, %rdi
  movl $_binary_blob_bin_start, %eax
  subq %rax, %rdi
  call puthex64
  movl $trap_halted, %esi
  call puts_com1
  cli
  jmp  hang

/* fpu_on: PROVE SSE2 ACTUALLY RUNS, having taken it out of trapping above.
 *
 * Three bits decide whether an `addsd` computes or faults, and none of them is on at reset:
 * CR0.EM must be CLEAR (set means "no FPU, emulate it" -- an SSE instruction then takes #UD),
 * CR0.MP set, and CR4.OSFXSR set to say this OS has somewhere to save the register file
 * (without it SSE is #UD too). `-cpu qemu64` reports SSE2 in CPUID either way: the unit being
 * PRESENT and the unit being USABLE are different questions, and only the second one matters.
 *
 * The check is unconditional and at boot, because the alternative to a named failure here is
 * a trap inside the blob -- which looks exactly like a codegen bug in whatever F64 lowering
 * landed most recently. MEASURED: on its own this line is nearly vacuous, because clearing
 * OSFXSR makes `addsd` itself fault and the comparison below never runs. What makes the
 * failure legible is the IDT above, which turns that into `TRAP vec=...0006` (#UD). The two
 * belong together: the check names a WRONG ANSWER, the IDT names a TRAPPED ONE, and before
 * the IDT existed this arm produced neither. 1.5 + 2.25 = 3.75 is exact in binary, so this
 * compares bit patterns and needs no tolerance. Clobbers %rax, %rcx, %xmm0, %xmm1.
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
  movabs $0x3FF8000000000000, %rax  /* 1.5                                             */
  movq %rax, %xmm0
  movabs $0x4002000000000000, %rax  /* 2.25                                            */
  movq %rax, %xmm1
  addsd %xmm1, %xmm0
  movq %xmm0, %rax
  movabs $0x400E000000000000, %rcx  /* 3.75                                            */
  cmpq %rcx, %rax
  jne  fpu_bad
  movabs $0x3FF0000000000000, %rax  /* 1.0                                             */
  movq %rax, %xmm0
  movabs $0x3CA0000008000000, %rax  /* 2^-53 + 2^-78                                   */
  movq %rax, %xmm1
  addsd %xmm1, %xmm0
  movq %xmm0, %rax
  movabs $0x3FF0000000000001, %rcx  /* rounded ONCE to double                          */
  cmpq %rcx, %rax
  jne  fpu_round_bad
  ret
fpu_round_bad:
  movl $msg_fpu_round, %esi
  call puts_com1
  jmp  hang
fpu_bad:
  movl $msg_fpu, %esi
  call puts_com1
  jmp  hang

/* putc_com1: byte in %rdi. Clobbers %rax, %rdx. Waits for the 16550 THR to be empty (LSR
 * bit 5) -- QEMU is always ready, but a board is not, and this harness should also run there. */
putc_com1:
  movw $0x3FD, %dx                  /* COM1 + 5: line status register                  */
1:
  inb  %dx, %al
  testb $0x20, %al
  jz   1b
  movw $0x3F8, %dx                  /* COM1: transmit holding register                 */
  movl %edi, %eax
  outb %al, %dx
  ret

/* puts_com1: NUL-terminated string in %rsi. */
puts_com1:
  movzbl (%rsi), %edi
  testl %edi, %edi
  jz   2f
  incq %rsi
  pushq %rsi
  call putc_com1
  popq %rsi
  jmp  puts_com1
2:
  ret

/* oracle_report: value in %rdi. */
  .globl oracle_report
oracle_report:
  movq %rdi, %r12                   /* the value survives the calls below              */
  movl $oracle_prefix, %esi
  call puts_com1
  movq %r12, %rdi
  call puthex64
  movl $10, %edi                    /* '\n'                                            */
  call putc_com1
  ret

/* puthex64: 16 lowercase hex digits for %rdi, most significant first. Factored out of
 * oracle_report when trap_common needed the same printer -- a second copy is a second thing
 * to keep correct, and the copy not under test is the one that rots. Clobbers %rax, %rcx,
 * %rdx, %rdi, %r12, %r13. */
puthex64:
  movq %rdi, %r12
  movl $60, %ecx                    /* nibble shift: 60, 56, ... 0 (most significant first) */
3:
  movq %r12, %rax
  movq %rcx, %r13                   /* putc_com1 clobbers neither, but the shift needs CL */
  shrq %cl, %rax
  andq $15, %rax
  movl $hex_digits, %edx
  addq %rax, %rdx
  movzbl (%rdx), %edi
  call putc_com1
  movq %r13, %rcx
  subq $4, %rcx
  jns  3b
  ret
