// The Goldfish TTY at CONFIG_UART_BASE (QEMU m68k `-M virt`: 0xff008000). It provides the
// board-UART interface KBootRV.HC's console calls, under the same names as Drv/Pl011.HC and the
// RISC-V drivers (RVUartInit / RVUartPutS / RVUartGetC / RVUartTryGet). Polled, no IRQ yet.
//
// Registers (32-bit, and ONLY 32-bit: a byte store is dropped without a word):
//   PUT_CHAR +0x00 (write a character), BYTES_READY +0x04 (received bytes waiting),
//   CMD +0x08 (3 = READ_BUFFER: copy DATA_LEN bytes to DATA_PTR), DATA_PTR +0x10, DATA_LEN +0x14.
// The device is a DMA reader, not a FIFO register: input is fetched one byte at a time into
// goldfish_tty_byte through READ_BUFFER.
// tests/m68k/kernel/kernel_boot_control.hc moves GOLDFISH_TTY_PUT, to prove the smoke reads HolyC.
#ifndef GOLDFISH_TTY_PUT
#define GOLDFISH_TTY_PUT 0x00
#endif
#define GOLDFISH_TTY_READY    0x04
#define GOLDFISH_TTY_CMD      0x08
#define GOLDFISH_TTY_DATA_PTR 0x10
#define GOLDFISH_TTY_DATA_LEN 0x14
#define GOLDFISH_TTY_CMD_READ 3
U8 goldfish_tty_byte[4];
U0 RVUartInit()
{
}

Bool RVUartPutS(U8 *st)
{
  U32 *put = CONFIG_UART_BASE + GOLDFISH_TTY_PUT;
  while (*st)
    *put = *st++;
  return TRUE;
}

Bool RVUartDataReady()
{
  U32 *ready = CONFIG_UART_BASE + GOLDFISH_TTY_READY;
  return uart_back_n || *ready != 0;
}

I64 RVUartTryGet()
{
  U32 *tty = CONFIG_UART_BASE;
  if (uart_back_n)
    return uart_back[--uart_back_n];
  if (!RVUartDataReady)
    return -1;
  tty[GOLDFISH_TTY_DATA_PTR / 4] = goldfish_tty_byte;
  tty[GOLDFISH_TTY_DATA_LEN / 4] = 1;
  tty[GOLDFISH_TTY_CMD / 4] = GOLDFISH_TTY_CMD_READ;
  return goldfish_tty_byte[0];
}

I64 RVUartGetC()
{
  I64 c;
  while ((c = RVUartTryGet) < 0)
    ;
  return c;
}

U0 RVUartSoftOn(I64 on = 1)
{
  no_warn on;
}

I64 RVUartSoftGet()
{
  return 0;
}
