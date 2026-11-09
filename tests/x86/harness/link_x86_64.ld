/* P0 link map for x86-64 (docs/MULTIARCH.md §6: the 0x80000000 virt map is RV-shaped).
 * 1 MiB is the conventional multiboot load address: below it is BIOS/VGA/legacy space.
 * The multiboot header must land in the first 8 KiB of the FILE, so it is placed first. */
ENTRY(_start)
SECTIONS
{
  . = 0x00100000;
  .multiboot : { *(.multiboot) }
  .text      : { *(.text*) }
  .rodata    : { *(.rodata*) }
  .data      : { *(.data*) }
  .bootdata  : { *(.bootdata) }
  /DISCARD/  : { *(.comment) *(.note*) *(.eh_frame*) }
}
