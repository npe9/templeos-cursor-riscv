// ARM PrimeCell PL011 UART at CONFIG_UART_BASE (QEMU arm64/arm32 `-M virt`: 0x09000000).
// It provides the board-UART interface KBootRV.HC's console calls, under the same names as
// the RISC-V drivers in Drv/RVUart*.HC (RVUartInit / RVUartPutS / RVUartGetC / RVUartTryGet).
// The names are legacy; the interface is the board's. Polled, with no interrupts yet.
//
// Registers (32-bit): DR +0x00 (data; a read returns the received byte in bits 7:0),
//                     FR +0x18 (flags: bit 5 TXFF = transmit FIFO full,
//                                      bit 4 RXFE = receive FIFO empty).
// QEMU's PL011 comes out of reset enabled with its FIFOs on, so Init has nothing to program.
// A board whose firmware leaves the UART disabled needs CR (+0x30) set here.
// tests/arm64/kernel_boot_control.hc moves PL011_DR, to prove the smoke reads HolyC's output.
#ifndef PL011_DR
#define PL011_DR 0x00
#endif
#define PL011_FR 0x18
#define PL011_FR_RXFE 0x10
#define PL011_FR_TXFF 0x20
U0 RVUartInit()
{
}

Bool RVUartPutS(U8 *st)
{
  U32 *dr = CONFIG_UART_BASE + PL011_DR;
  U32 *fr = CONFIG_UART_BASE + PL011_FR;
  while (*st) {
    while (*fr & PL011_FR_TXFF)
      ;
    *dr = *st++;
  }
  return TRUE;
}

Bool RVUartDataReady()
{
  U32 *fr = CONFIG_UART_BASE + PL011_FR;
  return uart_back_n || !(*fr & PL011_FR_RXFE);
}

I64 RVUartGetC()
{
  U32 *dr = CONFIG_UART_BASE + PL011_DR;
  if (uart_back_n)
    return uart_back[--uart_back_n];
  while (!RVUartDataReady)
    ;
  return *dr & 0xFF;
}

I64 RVUartTryGet()
{
  U32 *dr = CONFIG_UART_BASE + PL011_DR;
  if (uart_back_n)
    return uart_back[--uart_back_n];
  if (!RVUartDataReady)
    return -1;
  return *dr & 0xFF;
}

U0 RVUartSoftOn(I64 on = 1)
{
  no_warn on;
}

I64 RVUartSoftGet()
{
  return 0;
}
