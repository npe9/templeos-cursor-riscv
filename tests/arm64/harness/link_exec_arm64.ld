/* Link map for the AArch64 HolyC exec oracle (tests/arm64/harness/exec_arm64.S).
 *
 * Mirrors tests/exec/harness/link_exec.ld and tests/x86/harness/link_exec_x86_64.ld: harness
 * first, then the HolyC blob at a FIXED address so the image layout does not shift when the
 * blob's size changes.
 *
 * 0x40000000 is the base of RAM on `qemu-system-aarch64 -M virt` and where its -kernel loader
 * places a flat binary. The blob sits 8 MiB above it -- far enough that growing the harness
 * cannot reach it, close enough to stay in the first 128 MiB QEMU gives by default.
 */
OUTPUT_FORMAT(elf64-littleaarch64)
ENTRY(_start)

SECTIONS {
  . = 0x40000000;

  .text   : { *(.text .text.*) }
  .rodata : { *(.rodata .rodata.*) }
  .data   : { EXCLUDE_FILE(blob_in.o) *(.data .data.*) }
  .bss    : { *(.bss .bss.*) *(COMMON) }

  /* HolyC AOT machine code from `objcopy -I binary` (it lands in .data of blob_in.o). */
  .user_blob 0x40800000 : { blob_in.o(.data) }
}
