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
  orl  $0x20, %eax                   /* CR4.PAE                                       */
  movl %eax, %cr4

  movl $0xC0000080, %ecx             /* IA32_EFER                                     */
  rdmsr
  orl  $0x100, %eax                  /* EFER.LME                                      */
  wrmsr

  movl %cr0, %eax
  orl  $0x80000001, %eax             /* CR0.PG | CR0.PE                               */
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

  .section .text
  .code64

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
  movl $10, %edi                    /* '\n'                                            */
  call putc_com1
  ret
