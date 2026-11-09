/* Link map for the x86-64 HolyC exec oracle (tests/x86/harness/exec_x86_64.S).
 *
 * Mirrors tests/exec/harness/link_exec.ld: harness first, then the HolyC blob at a FIXED
 * address so the image layout does not shift when the blob's size changes.
 *
 * Everything must sit inside the low 1 GiB that the trampoline identity-maps with 2 MiB
 * pages, and below 4 GiB so the 32-bit-mode `movl $sym, %reg` references the trampoline uses
 * stay representable in elf_i386 (the whole file is assembled -m32; see exec_x86_64.S).
 *
 * The load address is 1 MiB, which is where a multiboot image conventionally goes -- below it
 * is real-mode/BIOS territory that QEMU's -kernel loader will not place an image over.
 */
OUTPUT_FORMAT(elf32-i386)
ENTRY(_start)

SECTIONS {
  . = 0x00100000;

  /* The multiboot header must be 4-byte aligned within the first 8 KiB of the FILE. */
  .multiboot : { *(.multiboot) }

  .text    : { *(.text .text.*) }
  .rodata  : { *(.rodata .rodata.*) }
  .bootdata : { *(.bootdata) }
  .data    : { EXCLUDE_FILE(blob_in.o) *(.data .data.*) }
  .bss     : { *(.bss .bss.*) *(COMMON) }

  /* HolyC AOT machine code from `objcopy -I binary` (it lands in .data of blob_in.o). */
  .user_blob 0x00800000 : { blob_in.o(.data) }
}
