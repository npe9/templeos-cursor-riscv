// Board configuration for QEMU `-M virt` on AArch64 (qemu-system-aarch64 -M virt -cpu cortex-a57
// -m 512M). Kernel_arm64.PRJ includes it where Kernel_RV.PRJ includes the Kconfig-generated
// RVAutoConf.HH, and it defines the same CONFIG_* / MEM_* names that the neutral kernel core
// and Drv/ read.
//
// HAND-WRITTEN, for now. Kconfig (templeos-riscv/Kconfig) knows only RISC-V platforms; adding
// this board to it is a later rung (docs/SELF_HOST_PER_ISA.md 5.3). Until then, this file is the
// one place this board's addresses are written down.
//
// RAM is 0x40000000.. (512 MiB with -m 512M). The harness boot sits at its base and the kernel
// image at 0x40800000 (tests/arm64/harness/link_exec_arm64.ld). Everything the kernel carves
// out by address sits above 0x44000000, clear of an image up to 56 MiB.
#ifndef TOS_ARM64_VIRT_CONF_HH
#define TOS_ARM64_VIRT_CONF_HH
#define CONFIG_PLATFORM_ARM64_VIRT 1
#define CONFIG_PLATFORM_NAME "arm64-virt"
#define CONFIG_ARCH_ARM64 1
#define CONFIG_DRAM_BASE 0x40000000
#define CONFIG_DRAM_SIZE 0x20000000
#define CONFIG_KERNEL_LINK_ADDR 0x40800000
// The kernel's linear arena (KBootRV.HC MAlloc), then the fixed blocks main() places by address.
#define CONFIG_HEAP_BASE 0x44000000
#define CONFIG_HEAP_END 0x50000000
#define KBOOT_ARENA_CTRL CONFIG_HEAP_BASE
#define KBOOT_ARENA_NEXT (CONFIG_HEAP_BASE + 0x400)
#define KBOOT_ARENA_END CONFIG_HEAP_END
#define CONFIG_BLKPOOL_BASE 0x50800000
#define CONFIG_ADAM_TASK_BASE 0x50900000
#define CONFIG_CPU_BASE 0x50A00000
#define CONFIG_SYS_FIXED_AREA 0x51000000
#define CONFIG_MEMFS_BASE 0x51800000
// PL011 UART0 (DR +0x00, FR +0x18), in the Device-mapped first GiB.
#define CONFIG_UART_PL011 1
#define CONFIG_UART_BASE 0x09000000
// The GICv2 distributor and CPU interface (Drv/Arm64GicDog.HC).
#define CONFIG_GICD_BASE 0x08000000
#define CONFIG_GICC_BASE 0x08010000
// The generic timer's CNTFRQ_EL0 on QEMU virt; tests/arm64/kernel_boot.hc checks it against
// the register at boot.
#define CONFIG_TIMEBASE_FREQ 62500000
#define MEM_UART CONFIG_UART_BASE
#define MEM_RAM CONFIG_DRAM_BASE
#define MEM_FIXED CONFIG_SYS_FIXED_AREA
#define MEM_HEAP CONFIG_HEAP_BASE
#define MEM_FS CONFIG_MEMFS_BASE
#define CONFIG_QEMU_SYSTEM "qemu-system-aarch64"
#define CONFIG_QEMU_MACHINE "virt"
#endif
