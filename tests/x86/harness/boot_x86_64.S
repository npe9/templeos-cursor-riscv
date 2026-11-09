/* tests/x86/harness/boot_x86_64.S — x86-64 P0 boot shim: multiboot1 + long-mode trampoline.
 *
 * This is x86's crt0, the same role tests/exec/harness/crt0.S plays for RISC-V, and it is
 * assembled by x86_64-elf-gcc ON PURPOSE. It must NOT come from host/backend/x86/x86_enc.c:
 * every instruction here is 32-bit (or a mode transition), and the encoder's `mode=32` path
 * has no oracle coverage at all (docs/MULTIARCH.md §3e). The 64-BIT payload is the part the
 * encoder emits, linked in as a blob below.
 *
 * Boot story (docs/MULTIARCH.md §7): QEMU's -kernel takes a multiboot ELF32, so the header
 * must sit 4-byte aligned in the first 8 KiB of the FILE. Firmware hands us 32-bit protected
 * mode with paging off, so reaching the payload means: identity-map memory, turn on PAE,
 * set EFER.LME, turn on paging, load a 64-bit GDT and far-jump.
 *
 * Page tables and stack live in an ALLOCATED PROGBITS section, not .bss. .bss is NOBITS, so
 * nothing in the file zeroes it and the multiboot loader is not required to; `.skip` in a
 * progbits section puts real zero bytes in the image. ~28 KiB of zeros is a cheap way not to
 * depend on that.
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
  /* The payload takes the string in RDI: it is a position-independent blob linked in by
   * .incbin, so reaching its own data would need a RIP-relative operand the encoder does
   * not emit yet. The shim knows the address, so the shim passes it. */
  .globl x86_p0_msg
x86_p0_msg:
  .asciz X86_P0_MARKER "\r\n"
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

  movl $x86_p0_msg, %edi            /* arg: the marker string (below 4 GiB)           */
  call x86_p0_payload               /* the encoder's bytes                            */

  cli
hang:
  hlt
  jmp hang

  /* The payload: raw bytes emitted by host/backend/x86/x86_enc.c via tests/x86/p0_emit.c.
   * Linked in as a blob so that what RUNS on the board is the encoder's output, not the
   * system assembler's -- otherwise this smoke would only prove the toolchain works. */
  .globl x86_p0_payload
  .align 16
x86_p0_payload:
  .incbin X86_P0_PAYLOAD
