// NS16550A UART (QEMU virt / DW8250-class). Selected via RVUartSelected.HH.
// CONFIG_UART_REG_SHIFT: 0 = byte regs (virt), 2 = word-spaced (JH7110 /
// Xiangshan / Icicle). Word-spaced maps often ignore byte MMIO — use U32
// in/out when shift >= 2 so THRE waits see real LSR.
// Software XON/XOFF (RVUartXonXoff): host Ctrl-S pauses PutS until Ctrl-Q.
// RTS/CTS: RVUartRtsCts soft stub — no-op on QEMU virt (stdio/PTY ignore
// modem lines). Soft RX ring (RVUartSoftOn): FC poll + WinMgr serial TTY keep
// keys; without the ring, non-FC RX during PutS FC poll is dropped.
#ifndef CONFIG_UART_REG_SHIFT
#define CONFIG_UART_REG_SHIFT 0
#endif
#define RV_UART_XON  0x11
#define RV_UART_XOFF 0x13
#define RV_UART_SOFT_CAP 1024 //power of 2; holds a whole RVLineEd line (RV_LED_MAX) typed during an eval
I64 RVUartFc = 1;
I64 RVUartTxPaused = 0;
I64 RVUartHwFc = 0;
I64 RVUartSoft = 0;
U8 RVUartSoftRx[RV_UART_SOFT_CAP];
I64 RVUartSoftHead = 0;
I64 RVUartSoftTail = 0;
// Bytes handed BACK (RVUartSoftUnget): a stack every reader serves before anything else. The
// front of the soft ring is not the front of the input here, because RVUartTryGet serves the
// runtime's IRQ ring first -- a byte "pushed to the front" of the soft ring came out after
// everything the ISR had queued meanwhile.
#define RV_UART_BACK_CAP 256
U8 RVUartBack[RV_UART_BACK_CAP];
I64 RVUartBackN = 0;
U8 *RVUartReg(I64 idx)
{
  return CONFIG_UART_BASE + (idx << CONFIG_UART_REG_SHIFT);
}

U32 RVUartIn(I64 idx)
{
  if (CONFIG_UART_REG_SHIFT >= 2)
    return *(U32 *)(CONFIG_UART_BASE + (idx << CONFIG_UART_REG_SHIFT));
  return *(U8 *)(CONFIG_UART_BASE + idx);
}

U0 RVUartOut(I64 idx, U32 v)
{
  if (CONFIG_UART_REG_SHIFT >= 2)
    *(U32 *)(CONFIG_UART_BASE + (idx << CONFIG_UART_REG_SHIFT)) = v;
  else
    *(U8 *)(CONFIG_UART_BASE + idx) = v;
}

U0 RVUartInit()
{
}

U0 RVUartXonXoff(I64 on)
{
  RVUartFc = on != 0;
  if (!on)
    RVUartTxPaused = 0;
}

I64 RVUartRtsCtsGet()
{
  return RVUartHwFc;
}
// Soft stub: records HW FC intent. Does not wait on MSR.CTS in PutS (virt
// chardev has no usable RTS/CTS). Independent of RVUartXonXoff.
U0 RVUartRtsCts(I64 on)
{
  RVUartHwFc = on != 0;
}

U0 RVUartSoftOn(I64 on = 1)
{
  RVUartSoft = on != 0;
  if (!on) {
    RVUartSoftHead = 0;
    RVUartSoftTail = 0;
  }
}

I64 RVUartSoftGet()
{
  return RVUartSoft;
}

U0 RVUartSoftEnqueue(I64 ch)
{
  I64 nh;
  nh = (RVUartSoftHead + 1) & (RV_UART_SOFT_CAP - 1);
  if (nh == RVUartSoftTail)
    return;
  RVUartSoftRx[RVUartSoftHead] = ch;
  RVUartSoftHead = nh;
}

U0 RVUartSoftUnget(I64 ch)
{ //Hand a byte back: the next read returns it. SoftEnqueue appends, so a key handed back after a
  // drain had already queued the rest of the line came out AFTER it (the fault debugger's foreign
  // key: `s\n` reached the REPL as `\n`, then `s`). Several bytes go back LAST first.
  I64 nt;
  if (RVUartBackN < RV_UART_BACK_CAP) {
    RVUartBack[RVUartBackN++] = ch;
    return;
  }
  nt = (RVUartSoftTail - 1) & (RV_UART_SOFT_CAP - 1);
  if (nt == RVUartSoftHead)
    return;
  RVUartSoftRx[nt] = ch;
  RVUartSoftTail = nt;
}
// Move what the RX interrupt already queued (the runtime's ring) into the soft ring. Called with
// interrupts masked, before every FIFO read that feeds the soft ring: those ISR bytes are OLDER
// than anything still in the FIFO. Without it two queues held one stream -- bytes polled during a
// pane repaint sat in the soft ring while later keys went to the runtime ring and were read FIRST
// ("aui<Tab> a1, 0x1" reached the asm REPL as "a" + Enter). Returns at once while the RX
// interrupt is off (RVUartGetBuffered answers -1).
U0 RVUartTakeIrqRing()
{
  I64 ch;
  while ((ch = RVUartGetBuffered()) >= 0)
    RVUartSoftEnqueue(ch & 0xFF);
}

U0 RVUartRxDrain()
{
  I64 ch;
  // Mask IRQs across LSR→RBR (same as seed uart.hc / C uart_hw_drain):
  // nested timer/UART IRQ can re-read stale RBR and soft-enqueue a duplicate.
  PUSHFD;
  CLI;
  if (RVUartSoft)
    RVUartTakeIrqRing;
  while (RVUartIn(5) & 1) {
    ch = RVUartIn(0) & 0xFF;
    if (RVUartFc) {
      if (ch == RV_UART_XOFF) {
        RVUartTxPaused = 1;
        continue;
      }
      if (ch == RV_UART_XON) {
        RVUartTxPaused = 0;
        continue;
      }
    }
    if (RVUartSoft)
      RVUartSoftEnqueue(ch);
  }
  POPFD;
}

U0 RVUartFcPoll()
{
  I64 ch;
  // Need soft ring to drain RX during PutS without dropping keys. With FC on
  // but Soft off, reading RBR here ate piped stdin (A2 GetLine saw one char then hung).
  if (!RVUartSoft)
    return;
  PUSHFD;
  CLI;
  RVUartTakeIrqRing;
  while (RVUartIn(5) & 1) {
    ch = RVUartIn(0) & 0xFF;
    if (RVUartFc) {
      if (ch == RV_UART_XOFF) {
        RVUartTxPaused = 1;
        continue;
      }
      if (ch == RV_UART_XON) {
        RVUartTxPaused = 0;
        continue;
      }
    }
    RVUartSoftEnqueue(ch);
  }
  POPFD;
}

Bool RVUartPutS(U8 *st)
{
  while (*st) {
    RVUartFcPoll;
    while (RVUartFc && RVUartTxPaused)
      RVUartFcPoll;
    while (!(RVUartIn(5) & 0x20))
      ;
    // THRE
    RVUartOut(0, *st++);
  }
  return TRUE;
}

Bool RVUartDataReady()
{
  if (RVUartBackN > 0)
    return TRUE;
  if (RVUartSoft) {
    RVUartRxDrain; //the IRQ ring and the FIFO, in arrival order
    return RVUartSoftHead != RVUartSoftTail;
  }
  return (RVUartIn(5) & 1) != 0;
}

I64 RVUartTryGet()
{
  I64 ch, nt;
  // When the 16550 RX interrupt is enabled (RVUartIrqInit — the REPL turns it on so ^C can
  // break a wedged evaluation), the ISR drains the FIFO into the RUNTIME's ring before any
  // poller sees it. Every consumer polls through here, so take from that ring first: without
  // this, keystrokes raced the ISR and simply vanished, and the more output the kernel wrote
  // the more often the ISR won. Returns -1 when the interrupt is off, so nothing changes for
  // builds/boards that never call RVUartIrqInit. Handed-back bytes come before both. With the soft
  // ring on, RVUartRxDrain moves the runtime's ring into it first, so one queue holds the stream.
  if (RVUartBackN > 0)
    return RVUartBack[--RVUartBackN];
  if (RVUartSoft) {
    RVUartRxDrain;
    if (RVUartSoftHead == RVUartSoftTail)
      return -1;
    ch = RVUartSoftRx[RVUartSoftTail];
    nt = (RVUartSoftTail + 1) & (RV_UART_SOFT_CAP - 1);
    RVUartSoftTail = nt;
    return ch & 0xFF;
  }
  ch = RVUartGetBuffered();
  if (ch >= 0)
    return ch & 0xFF;
  if (!(RVUartIn(5) & 1))
    return -1;
  ch = RVUartIn(0) & 0xFF;
  if (RVUartFc) {
    if (ch == RV_UART_XOFF) {
      RVUartTxPaused = 1;
      return -1;
    }
    if (ch == RV_UART_XON) {
      RVUartTxPaused = 0;
      return -1;
    }
  }
  return ch;
}

I64 RVUartGetC()
{
  I64 ch;
  while (1) {
    ch = RVUartTryGet;
    if (ch >= 0)
      return ch;
  }
  return 0;
}

I64 RVUartGetLine(U8 *buf, I64 max)
{
  I64 n = 0, ch;
  U8 erase[4];
  // Build rubout bytes numerically.  The guest Compiler_RV lexer does not
  // currently translate the C-style `\b` escape, which otherwise echoes the
  // literal letter 'b' on the compiler REPL.
  erase[0] = 8;
  erase[1] = ' ';
  erase[2] = 8;
  erase[3] = 0;
  while (n < max - 1) {
    ch = RVUartGetC;
    if (ch == '\r' || ch == '\n') {
      RVUartPutS("\n");
      break;
    }
    if (ch == 8 || ch == 127) {
      if (n > 0) {
        n--;
        RVUartPutS(erase);
      }
      continue;
    }
    buf[n++] = ch;
    U8 e[2];
    e[0] = ch;
    e[1] = 0;
    RVUartPutS(e);
  }
  buf[n] = 0;
  return n;
}
