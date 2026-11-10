/* Link map for the m68k HolyC exec oracle (tests/m68k/harness/exec_m68k.S).
 *
 * `qemu-system-m68k -M virt` gives 128 MiB of RAM at 0x00000000 (`info mtree`:
 * 0x00000000-0x07ffffff m68k_virt.ram) and enters an ELF at its own entry point. The harness
 * is placed at 64 KiB -- clear of the low vectors -- and the blob at 512 KiB, at a FIXED
 * address so the image layout does not shift when the blob's size changes.
 */
OUTPUT_FORMAT(elf32-m68k)
ENTRY(_start)

SECTIONS {
  . = 0x00010000;

  .text   : { *(.text .text.*) }
  .rodata : { *(.rodata .rodata.*) }
  .data   : { EXCLUDE_FILE(blob_in.o) *(.data .data.*) }
  .bss    : { *(.bss .bss.*) *(COMMON) }

  .user_blob 0x00080000 : { blob_in.o(.data) }
}
