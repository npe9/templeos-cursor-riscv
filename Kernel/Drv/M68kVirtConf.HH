// Board configuration for QEMU `-M virt` on m68k (qemu-system-m68k -M virt -cpu m68040 -m 512M).
// Kernel_m68k.PRJ includes it where Kernel_RV.PRJ includes RVAutoConf.HH, and it defines the same
// CONFIG_* / MEM_* names that the neutral kernel core and Drv/ read.
//
// HAND-WRITTEN, like Drv/Arm64VirtConf.HH: Kconfig knows only RISC-V platforms so far.
//
// RAM is 0x00000000.. (`info mtree`: m68k_virt.ram). The harness boot sits at 64 KiB and the
// kernel image at 0x00080000 (tests/m68k/harness/link_exec_m68k.ld). Everything the kernel carves
// out by address sits above 0x04000000, clear of an image up to 63 MiB.
// The board's devices are Goldfish ones at 0xff000000.. (`info mtree`, not recalled): the TTY at
// 0xff008000 (Drv/GoldfishTty.HC) and the RTC at 0xff006000 (Drv/GoldfishRtc.HC). Every access to
// them is 32 bits: a byte store to the TTY is silently dropped (tests/m68k/harness/exec_m68k.S).
#ifndef TOS_M68K_VIRT_CONF_HH
#define TOS_M68K_VIRT_CONF_HH
#define CONFIG_PLATFORM_M68K_VIRT 1
#define CONFIG_PLATFORM_NAME "m68k-virt"
#define CONFIG_ARCH_M68K 1
// Big-endian: the guest compiler front end mirrors byte views by it (Compiler/PrsExp.HC, M12b-d).
#define CONFIG_BIG_ENDIAN 1
#define CONFIG_DRAM_BASE 0x00000000
#define CONFIG_DRAM_SIZE 0x20000000
#define CONFIG_KERNEL_LINK_ADDR 0x00080000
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
#define CONFIG_UART_GOLDFISH_TTY 1
#define CONFIG_UART_BASE 0xFF008000
#define CONFIG_RTC_BASE 0xFF006000
// Goldfish PIC 6: the RTC is its input 0, and it interrupts at level 6 (Drv/GoldfishDog.HC)
#define CONFIG_RTC_PIC_BASE 0xFF005000
// The Goldfish RTC counts nanoseconds, so the board timer ticks at 1 GHz by definition of the
// device; tests/m68k/kernel/kernel_up.hc checks it against the PIC-free wall clock it advances by.
#define CONFIG_TIMEBASE_FREQ 1000000000
// 128 virtio-mmio slots, version 2 (`info mtree`, `info qtree`: force-legacy = false). QEMU fills
// them from the LAST: the first -device is at 0xff01fe00 (BlkDev/DskVirtioMmio2.HC).
#define CONFIG_VIRTIO_MMIO_BASE 0xFF010000
#define CONFIG_VIRTIO_MMIO_STRIDE 0x200
#define CONFIG_VIRTIO_MMIO_COUNT 128
#define CONFIG_VIRTIO_DRV_RAM_BASE 0x12000000
#define BLKDEV_VIRTIO 1
#define MEM_UART CONFIG_UART_BASE
#define MEM_RAM CONFIG_DRAM_BASE
#define MEM_FIXED CONFIG_SYS_FIXED_AREA
#define MEM_HEAP CONFIG_HEAP_BASE
#define MEM_FS CONFIG_MEMFS_BASE
#define CONFIG_QEMU_SYSTEM "qemu-system-m68k"
#define CONFIG_QEMU_MACHINE "virt"
#endif
