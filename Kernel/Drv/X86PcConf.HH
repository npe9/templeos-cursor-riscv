// Board configuration for a QEMU PC on x86-64 (qemu-system-x86_64 -M q35 -m 512M). Kernel_x86_64.PRJ
// includes it where Kernel_RV.PRJ includes RVAutoConf.HH, and it defines the same CONFIG_* / MEM_*
// names that the neutral kernel core and Drv/ read.
//
// HAND-WRITTEN, like Drv/Arm64VirtConf.HH: Kconfig knows only RISC-V platforms so far.
//
// The boot (tests/x86/harness/exec_x86_64.S) identity-maps the low 1 GiB and loads at 1 MiB, with
// the kernel image at 0x00800000 (link_exec_x86_64.ld). Everything the kernel carves out by address
// sits above 0x04000000, clear of an image up to 56 MiB.
#ifndef TOS_X86_PC_CONF_HH
#define TOS_X86_PC_CONF_HH
#define CONFIG_PLATFORM_X86_Q35 1
#define CONFIG_PLATFORM_NAME "x86-64-q35"
#define CONFIG_ARCH_X86_64 1
#define CONFIG_DRAM_BASE 0x00000000
#define CONFIG_DRAM_SIZE 0x20000000
#define CONFIG_KERNEL_LINK_ADDR 0x00800000
#define CONFIG_HEAP_BASE 0x04000000
#define CONFIG_HEAP_END 0x10000000
#define KBOOT_ARENA_CTRL CONFIG_HEAP_BASE
#define KBOOT_ARENA_NEXT (CONFIG_HEAP_BASE + 0x400)
#define KBOOT_ARENA_END CONFIG_HEAP_END
#define CONFIG_BLKPOOL_BASE 0x10800000
#define CONFIG_ADAM_TASK_BASE 0x10900000
#define CONFIG_CPU_BASE 0x10A00000
#define CONFIG_SYS_FIXED_AREA 0x11000000
#define CONFIG_MEMFS_BASE 0x11800000
// COM1: a 16550 in the PORT space (Drv/Uart16550Pio.HC), not memory-mapped.
#define CONFIG_UART_16550_PIO 1
#define CONFIG_UART_BASE 0x3F8
// The TSC has no architected frequency register, so the board header cannot state one. The
// neutral core reads CONFIG_TIMEBASE_FREQ at run time (tS, Busy), so here it names a variable
// that Drv/X86Tsc.HC's X86TscCalibrate measures against the PIT at boot. Until then it holds a
// nominal 1 GHz so that early arithmetic is not a division by zero.
I64 x86_tsc_freq = 1000000000;
#define CONFIG_TIMEBASE_FREQ x86_tsc_freq
#define MEM_UART CONFIG_UART_BASE
#define MEM_RAM CONFIG_DRAM_BASE
#define MEM_FIXED CONFIG_SYS_FIXED_AREA
#define MEM_HEAP CONFIG_HEAP_BASE
#define MEM_FS CONFIG_MEMFS_BASE
#define CONFIG_QEMU_SYSTEM "qemu-system-x86_64"
#define CONFIG_QEMU_MACHINE "q35"
#endif
