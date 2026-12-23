// An NS16550 UART in the x86 PORT space (COM1 at CONFIG_UART_BASE = 0x3F8 on a PC). It provides
// the board-UART interface KBootRV.HC's console calls, under the same names as Drv/Pl011.HC and
// the RISC-V drivers (RVUartInit / RVUartPutS / RVUartGetC / RVUartTryGet). Polled, no IRQ yet.
// Drv/RVUart16550.HC is the memory-mapped sibling; the registers are the same, only the access
// differs, and PortInU8/PortOutU8 are the raw `in`/`out` intrinsics (Kernel/KernelB.HH).
//
// Registers: THR/RBR +0 (data), LSR +5 (bit 0 DR = data ready, bit 5 THRE = transmit empty).
// SeaBIOS leaves COM1 programmed (115200 8N1), so Init has nothing to do. A board without a
// BIOS that does that needs LCR/DLL/DLM set here.
// tests/x86/kernel/kernel_boot_control.hc moves UART16550_THR, to prove the smoke reads HolyC.
#ifndef UART16550_THR
#define UART16550_THR 0
#endif
#define UART16550_LSR      5
#define UART16550_LSR_DR   0x01
#define UART16550_LSR_THRE 0x20
U0 RVUartInit()
{
}

Bool RVUartPutS(U8 *st)
{
  while (*st) {
    while (!(PortInU8(CONFIG_UART_BASE + UART16550_LSR) & UART16550_LSR_THRE))
      ;
    PortOutU8(CONFIG_UART_BASE + UART16550_THR, *st++);
  }
  return TRUE;
}

Bool RVUartDataReady()
{
  return uart_back_n || PortInU8(CONFIG_UART_BASE + UART16550_LSR) & UART16550_LSR_DR;
}

I64 RVUartGetC()
{
  if (uart_back_n)
    return uart_back[--uart_back_n];
  while (!RVUartDataReady)
    ;
  return PortInU8(CONFIG_UART_BASE);
}

I64 RVUartTryGet()
{
  if (uart_back_n)
    return uart_back[--uart_back_n];
  if (!RVUartDataReady)
    return -1;
  return PortInU8(CONFIG_UART_BASE);
}

U0 RVUartSoftOn(I64 on = 1)
{
  no_warn on;
}

I64 RVUartSoftGet()
{
  return 0;
}
