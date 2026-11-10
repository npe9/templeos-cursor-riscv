/* Link map for the ARM A32 HolyC exec oracle (tests/arm32/harness/exec_arm32.S).
 *
 * 0x40000000 is the base of RAM on `qemu-system-arm -M virt`, the same base AArch64's virt
 * uses, and the blob sits 8 MiB above the harness at a FIXED address so the image layout does
 * not shift when the blob's size changes.
 */
OUTPUT_FORMAT(elf32-littlearm)
ENTRY(_start)

SECTIONS {
  . = 0x40000000;

  .text   : { *(.text .text.*) }
  .rodata : { *(.rodata .rodata.*) }
  .data   : { EXCLUDE_FILE(blob_in.o) *(.data .data.*) }
  .bss    : { *(.bss .bss.*) *(COMMON) }

  .user_blob 0x40800000 : { blob_in.o(.data) }
}
