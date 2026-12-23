// UartBack.HC -- bytes handed BACK to the input (RVUartSoftUnget), for the polled console drivers
// that have no receive ring of their own: GoldfishTty.HC, Pl011.HC, Uart16550Pio.HC. The
// terminal size probe (Kernel/RVVtWire.HC RVVtProbeSize) reads whatever arrives while it waits
// for the terminal's answer, and what was not the answer is typing somebody did: it goes back.
// Several bytes go back LAST first, so the next read returns the first of them, as with
// RVUart16550.HC's own RVUartSoftUnget.
//
// Include before the driver, whose RVUartDataReady and RVUartTryGet serve these bytes first.
#define UART_BACK_CAP 256
U8 uart_back[UART_BACK_CAP];
I64 uart_back_n = 0;
U0 RVUartSoftUnget(I64 ch)
{
  if (uart_back_n < UART_BACK_CAP)
    uart_back[uart_back_n++] = ch;
}
