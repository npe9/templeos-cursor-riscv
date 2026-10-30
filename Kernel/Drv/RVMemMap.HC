// RVMemMap.HC — MEM/MMIO region ↔ HolyC driver legend (Kconfig-driven).
// Include after RVAutoConf.HH + Drv selects. Dig-down: RVMemMap;
// REPL MemMap (bootstrap/seed/MemMapSelected.hc) tracks the same Kconfig bases;
// this file is the Kernel/Drv legend after defconfig*.
#ifndef RV_DRV_MEMMAP_HC
#define RV_DRV_MEMMAP_HC
#ifdef CONFIG_UART_16550
#define RV_MEMMAP_DRV_UART "RVUart16550"
#else
#ifdef CONFIG_UART_SIFIVE
#define RV_MEMMAP_DRV_UART "RVSifivePlat"
#else
#ifdef CONFIG_UART_HTIF
#define RV_MEMMAP_DRV_UART "RVUartHtif"
#else
#ifdef CONFIG_UART_SHAKTI
#define RV_MEMMAP_DRV_UART "RVUartShakti"
#else
#ifdef CONFIG_UART_UARTLITE
#define RV_MEMMAP_DRV_UART "RVUartUartlite"
#else
#ifdef CONFIG_UART_IBEX
#define RV_MEMMAP_DRV_UART "RVUartIbex"
#else
#define RV_MEMMAP_DRV_UART "RVUartStub"
#endif
#endif
#endif
#endif
#endif
#endif
#ifdef CONFIG_UART_SIFIVE
#define RV_MEMMAP_DRV_CLINT "RVSifivePlat / RVTimer"
#else
#ifdef CONFIG_HAS_CLINT
#define RV_MEMMAP_DRV_CLINT "RVTimer / CLINT"
#else
#ifdef CONFIG_HAS_IBEX_TIMER
#define RV_MEMMAP_DRV_CLINT "RVTimerIbex"
#else
#define RV_MEMMAP_DRV_CLINT "RVTimerStub (no CLINT)"
#endif
#endif
#endif
#ifdef CONFIG_HAS_PLIC
#ifdef CONFIG_UART_SIFIVE
#define RV_MEMMAP_DRV_PLIC "RVSifivePlat / RVPlicHw"
#else
#define RV_MEMMAP_DRV_PLIC "RVPlicHw"
#endif
#define RV_MEMMAP_PLIC_BASE CONFIG_PLIC_BASE
#else
#ifdef CONFIG_HAS_APLIC
#define RV_MEMMAP_DRV_PLIC "RVPlicAplic"
#define RV_MEMMAP_PLIC_BASE CONFIG_APLIC_BASE
#else
#define RV_MEMMAP_DRV_PLIC "RVPlicStub"
#define RV_MEMMAP_PLIC_BASE 0
#endif
#endif
#ifdef CONFIG_HAS_VIRTIO_MMIO
#ifdef CONFIG_HAS_VIRTIO_PCI
#define RV_MEMMAP_DRV_VIRTIO "DskVirtioRV / VirtioNet / VirtioInput / Virtio9p / VirtioConsole / VirtioBalloon / VirtioScsi / VirtioSnd / VirtioPciBlk / VirtioPciNet"
#else
#define RV_MEMMAP_DRV_VIRTIO "DskVirtioRV / VirtioNet / VirtioInput / Virtio9p / VirtioConsole / VirtioBalloon / VirtioScsi / VirtioSnd"
#endif
#define RV_MEMMAP_VIRTIO_BASE CONFIG_VIRTIO_MMIO_BASE
#else
#ifdef CONFIG_HAS_VIRTIO_PCI
#define RV_MEMMAP_DRV_VIRTIO "VirtioPci / VirtioPciBlk / VirtioPciNet / NinePVirtioPci"
#define RV_MEMMAP_VIRTIO_BASE CONFIG_PCI_ECAM_BASE
#else
#define RV_MEMMAP_DRV_VIRTIO "RVVirtioMmioNo"
#define RV_MEMMAP_VIRTIO_BASE 0
#endif
#endif
#ifdef CONFIG_FB_PRESENT_RAMFB
#define RV_MEMMAP_DRV_FB "RVFb / ramfb"
#else
#ifdef CONFIG_FB_PRESENT_SIMPLEFB
#define RV_MEMMAP_DRV_FB "RVFb / simplefb"
#else
#define RV_MEMMAP_DRV_FB "RVFb / none"
#endif
#endif
#ifdef CONFIG_HAS_FW_CFG
#define RV_MEMMAP_DRV_FW_CFG "RVFwCfgYes"
#define RV_MEMMAP_FW_CFG_BASE CONFIG_FW_CFG_BASE
#else
#define RV_MEMMAP_DRV_FW_CFG "RVFwCfgNo"
#define RV_MEMMAP_FW_CFG_BASE 0
#endif
#ifdef CONFIG_HAS_GOLDFISH_RTC
#define RV_MEMMAP_DRV_RTC "RVRtcGoldfish"
#define RV_MEMMAP_RTC_BASE CONFIG_RTC_BASE
#else
#define RV_MEMMAP_DRV_RTC "RVRtcNo"
#define RV_MEMMAP_RTC_BASE 0
#endif
#ifndef CONFIG_SMP_MAILBOX_BASE
#define CONFIG_SMP_MAILBOX_BASE 0
#endif
#ifndef CONFIG_SIFIVE_TEST_BASE
#define CONFIG_SIFIVE_TEST_BASE 0
#endif
#ifndef CONFIG_SIFIVE_AON_BASE
#define CONFIG_SIFIVE_AON_BASE 0
#endif
#ifndef CONFIG_SIFIVE_GPIO_BASE
#define CONFIG_SIFIVE_GPIO_BASE 0
#endif
#ifndef CONFIG_SIFIVE_UART1_BASE
#define CONFIG_SIFIVE_UART1_BASE 0
#endif
#ifndef CONFIG_SIFIVE_PRCI_BASE
#define CONFIG_SIFIVE_PRCI_BASE 0
#endif
#ifndef CONFIG_SIFIVE_ETH_BASE
#define CONFIG_SIFIVE_ETH_BASE 0
#endif
// RVMemMap -- RVMemMap()
// NAME
//   RVMemMap - print platform MMIO bases with owning Kernel/Drv drivers
// SYNOPSIS
//   U0 RVMemMap();
// DESCRIPTION
//   Kconfig addresses (CONFIG_*_BASE) plus the selected HolyC driver flavor.
//   Mirrors REPL MemMap's driver column for non-virt boards after defconfig*.
//   Base 0 means the feature is stubbed / absent on this machine.
U0 RVMemMap()
{
  "RVMemMap (%s) — region → Kernel/Drv:\n", CONFIG_PLATFORM_NAME;
  "  UART     0x%X  %s\n", CONFIG_UART_BASE, RV_MEMMAP_DRV_UART;
#ifdef CONFIG_HAS_IBEX_TIMER
  "  TIMER    0x%X  %s\n", CONFIG_IBEX_TIMER_BASE, RV_MEMMAP_DRV_CLINT;
#else
  "  CLINT    0x%X  %s\n", CONFIG_CLINT_BASE, RV_MEMMAP_DRV_CLINT;
#endif
  "  PLIC/APLIC 0x%X  %s\n", RV_MEMMAP_PLIC_BASE, RV_MEMMAP_DRV_PLIC;
#ifdef CONFIG_HAS_APLIC
  "  IMSIC_M  0x%X  RVPlicAplic (mtopei / eithreshold; 4 KiB/hart)\n", CONFIG_IMSIC_BASE;
#endif
  // Only if the board HAS them. These three printed unconditionally, so a HiFive Unmatched -- which
  // has no virtio, no fw_cfg and no goldfish RTC -- showed "VIRTIO 0x0 RVVirtioMmioNo" and invited
  // the reader to wonder where its virtio went. A map should not list absent hardware.
  if (RV_MEMMAP_VIRTIO_BASE)
    "  VIRTIO   0x%X  %s\n", RV_MEMMAP_VIRTIO_BASE, RV_MEMMAP_DRV_VIRTIO;
  "  FB soft 0x%X  %s\n", CONFIG_FB_SOFT_BASE, RV_MEMMAP_DRV_FB;
  if (RV_MEMMAP_FW_CFG_BASE)
    "  FW_CFG   0x%X  %s\n", RV_MEMMAP_FW_CFG_BASE, RV_MEMMAP_DRV_FW_CFG;
  if (RV_MEMMAP_RTC_BASE)
    "  RTC      0x%X  %s\n", RV_MEMMAP_RTC_BASE, RV_MEMMAP_DRV_RTC;
  if (CONFIG_SMP_MAILBOX_BASE)
    "  SMP mbx  0x%X  RVSmp\n", CONFIG_SMP_MAILBOX_BASE;
  if (CONFIG_SIFIVE_TEST_BASE)
    "  TEST     0x%X  RVSifivePlat test finisher\n", CONFIG_SIFIVE_TEST_BASE;
  if (CONFIG_SIFIVE_AON_BASE)
    "  AON      0x%X  RVSifivePlat AON/WDT\n", CONFIG_SIFIVE_AON_BASE;
  if (CONFIG_SIFIVE_GPIO_BASE)
    "  GPIO     0x%X  RVSifiveGpio — Gpio/GpioRd/GpioWr (16 named lines)\n", CONFIG_SIFIVE_GPIO_BASE;
  if (CONFIG_SIFIVE_UART1_BASE)
    "  UART1    0x%X  RVSifivePlat (legend)\n", CONFIG_SIFIVE_UART1_BASE;
  if (CONFIG_SIFIVE_PRCI_BASE)
    "  PRCI     0x%X  RVSifivePlat (legend)\n", CONFIG_SIFIVE_PRCI_BASE;
  if (CONFIG_SIFIVE_ETH_BASE)
    "  ETH/GEM  0x%X  RVSifiveGem — Eth (read-only; DMA needs L2 flushes)\n", CONFIG_SIFIVE_ETH_BASE;
  // Everything below was missing from this map for as long as the port only spoke to QEMU's virt:
  // the map listed what the kernel drove, so a device with no driver had no line, and a device whose
  // Kconfig base was 0 was silently skipped. A map that omits the hardware is worse than no map, so
  // these print whenever the board defines them, driver or not, and say which verb reaches them.
#ifdef CONFIG_PCIE_ECAM_BASE
  if (CONFIG_PCIE_ECAM_BASE)
    "  PCIe cfg 0x%X  RVPcie — Pci (needs the iATU for buses below 0)\n", CONFIG_PCIE_ECAM_BASE;
#endif
#ifdef CONFIG_PCIE_DBI_BASE
  if (CONFIG_PCIE_DBI_BASE)
    "  PCIe dbi 0x%X  DesignWare regs; aliases the root port at +0\n", CONFIG_PCIE_DBI_BASE;
#endif
#ifdef CONFIG_SIFIVE_QSPI0_BASE
  if (CONFIG_SIFIVE_QSPI0_BASE)
    "  QSPI0    0x%X  RVSifiveQspi — FlashMap (SPI-NOR controller)\n", CONFIG_SIFIVE_QSPI0_BASE;
#endif
#ifdef CONFIG_SIFIVE_QSPI0_MAP_BASE
  if (CONFIG_SIFIVE_QSPI0_MAP_BASE)
    "  QSPI0 map 0x%X  flash as memory once fctrl.en sets (it does not, yet)\n", CONFIG_SIFIVE_QSPI0_MAP_BASE;
#endif
#ifdef CONFIG_SIFIVE_I2C0_BASE
  if (CONFIG_SIFIVE_I2C0_BASE)
    "  I2C0     0x%X  no driver — TMP451 0x4c, DA9063 PMIC 0x58, EEPROM 0x50\n", CONFIG_SIFIVE_I2C0_BASE;
#endif
#ifdef CONFIG_SIFIVE_PWM0_BASE
  if (CONFIG_SIFIVE_PWM0_BASE)
    "  PWM0     0x%X  no driver\n", CONFIG_SIFIVE_PWM0_BASE;
#endif
#ifdef CONFIG_SIFIVE_L2_BASE
  if (CONFIG_SIFIVE_L2_BASE)
    "  L2 ctrl  0x%X  no driver — its flush regs are what DMA will need\n", CONFIG_SIFIVE_L2_BASE;
#endif
#ifdef CONFIG_SOC_FU740
  // CONFIG_SOC_FU740, not the platform: this table is the CHIP's, so every FU740 board gets it.
  // The whole SoC, from FU740-C000 Manual v1p6 Table 15 -- not from memory, and not guessed. Where
  // this port has SEEN a region work, it says so; those are the lines you can trust twice.
  "  -- the FU740 itself (manual v1p6, Table 15) ------------------------\n";
  "  0x00000000  debug            (seen: the DM every JTAG takeover goes through)\n";
  "  0x00001000  reset-vector ROM  r-x\n";
  "  0x00004000  test status      rw\n";
  "  0x00006000  chip select      rw\n";
  "  0x00010000  mask ROM  32 KiB  r-x  (seen: the ZSBL — dpc landed at 0x101D8, and its\n";
  "                                      'Error 0x5' is an SD CMD0 with no reply, printed at 57600)\n";
  "  0x01000000  S7 DTIM   8 KiB   rwx  hart 0's tightly-integrated memory\n";
  "  0x01700000  bus error units   rw   one per hart: S7 at +0, U74 harts 1-4 at +0x1000 each\n";
  "  0x02000000  CLINT            (seen: mtimecmp[hart1] at +0x4008 is what made the timer fire)\n";
  "  0x02010000  L2 cache ctrl    rw   its flush registers are what non-coherent DMA needs\n";
  "  0x02020000  MSI              rw   message-signalled interrupts, for PCIe\n";
  "  0x03000000  PDMA  1 MiB      rw   a DMA engine this port has never touched\n";
  "  0x08000000  L2 LIM  2 MiB    rwx  the L2 as addressable memory; the SPL runs from here\n";
  "  0x09000000  ROM   2 MiB      rwx\n";
  "  0x0A000000  ROM  32 MiB      rwxca\n";
  "  0x0C000000  PLIC             (seen: hart 1 M-mode is context 1, enable +0x2080)\n";
  "  0x10000000  PRCI             clocks and resets; firmware owns these\n";
  "  0x10070000  OTP              one-time programmable\n";
  "  0x10080000  pin control      the IOF mux — which pad belongs to GPIO, PWM, SPI or UART\n";
  "  0x100A0000  GEMGXL mgmt      (the ethernet driver does not use it yet)\n";
  "  0x100B0000  memory ctrl 16K  the DDR controller proper\n";
  "  0x100B8000  physical filter  rw\n";
  "  0x100C0000  DDR mgmt         rw\n";
  "  0x100D0000  PCIe mgmt        rw\n";
  "  0x100E0000  order ogler      rw   (SiFive's name, not a typo of ours)\n";
  "  0x14000000  error device 0   rwxca\n";
  "  0x18000000  error device 1   rwxca\n";
  "  0x20000000  SPI0 XIP 256 MiB r-x  (seen: reads zeros until QSPI0 fctrl.en sets, and it will not)\n";
  "  0x30000000  SPI1 XIP 256 MiB r-x  nothing attached on this board\n";
  "  0x60000000  PCIe   512 MiB   rw   I/O at +0x80000, memory above it\n";
  "  0x80000000  DRAM up to 32 GiB rwxca  (16 GiB fitted here)\n";
  "  0xDF0000000 PCIe config 256M rw   (seen: all-ones until the iATU maps config cycles)\n";
  "  0xE00000000 PCIe dbi   4 GiB rwx  (seen: aliases the root port at +0 — 0xF15E:0x0000)\n";
  "  0x2000000000 PCIe prefetch 128 GiB\n";
  // The three core-complex PORTS are not rows in Table 15; they are how the core reaches those
  // rows, so they are described rather than given invented address ranges. An earlier version of
  // this map claimed a "peripheral port" at 0x20000000-0x3FFFFFFF and a "system port" at
  // 0x60000000-0x7FFFFFFF: those ranges are real, but the manual calls them SPI XIP and PCIe.
  "  -- ports (how the core reaches the above; manual v1p6) -------------\n";
  "  memory port   cacheable DRAM; atomics are implemented in the data cache here\n";
  "  system port   non-cacheable regions such as PCIe; speculative icache refill can be fenced\n";
  "                off it with PMP plus Feature Disable bit 3\n";
  "  peripheral port  the 0x1000xxxx device block and the SPI XIP windows\n";
  "  front port    INBOUND only: external masters reach the full map through it, and the manual\n";
  "                is explicit that PMP cannot police them. PCIe is an IO/one-way-coherent master\n";
  "                into the L2 this way, which is why its DMA needs no flushes and GEM's does.\n";
#endif
}

U8 *RVMemMapDrvUart()
{
  return RV_MEMMAP_DRV_UART;
}

U8 *RVMemMapDrvClint()
{
  return RV_MEMMAP_DRV_CLINT;
}

U8 *RVMemMapDrvPlic()
{
  return RV_MEMMAP_DRV_PLIC;
}

U8 *RVMemMapDrvVirtio()
{
  return RV_MEMMAP_DRV_VIRTIO;
}

U8 *RVMemMapDrvFb()
{
  return RV_MEMMAP_DRV_FB;
}

U8 *RVMemMapDrvFwCfg()
{
  return RV_MEMMAP_DRV_FW_CFG;
}

U8 *RVMemMapDrvRtc()
{
  return RV_MEMMAP_DRV_RTC;
}
#endif
