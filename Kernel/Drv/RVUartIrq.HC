// The machine external interrupt: UART input into a ring, virtio completions acknowledged. It was
// HolyServiceExternal and its neighbours in bootstrap/holy_rt.h; the trap vector calls RVIrqExternal
// (Kernel/Arch/riscv/ArchTrap.HC). The C had QEMU virt's addresses unless the build passed others;
// these are the board's own (RVAutoConf.HH), through the selected PLIC driver.
#ifndef RV_DRV_UART_IRQ_HC
#define RV_DRV_UART_IRQ_HC
#include "/Kernel/Arch/Target/ArchIrq" // RvSetMEIE
#ifndef CONFIG_UART_IRQ
#define CONFIG_UART_IRQ 0
#endif
// The device itself, past the soft ring and the flow control: what the interrupt and the crash
// monitor need. A board whose UART is of another kind has no RX interrupt here.
I64 RVUartRawGet()
{
  //The next received byte, or -1.
#ifdef CONFIG_UART_SIFIVE
  U32 *u = CONFIG_UART_BASE;
  I64 v = u[1];
  if (v & 0x80000000)
    return -1;
  return v & 0xFF;
#else
#ifdef CONFIG_UART_16550
  if (!(RVUartIn(5) & 1))
    return -1;
  return RVUartIn(0) & 0xFF;
#else
  return RVUartTryGet;
#endif
#endif
}

U0 RVUartRawPut(I64 ch)
{
#ifdef CONFIG_UART_SIFIVE
  U32 *u = CONFIG_UART_BASE;
  while (u[0] & 0x80000000)
    ;
  u[0] = ch;
#else
#ifdef CONFIG_UART_16550
  while (!(RVUartIn(5) & 0x20))
    ;
  RVUartOut(0, ch);
#else
  U8 s[2];
  s[0] = ch;
  s[1] = 0;
  RVUartPutS(s);
#endif
#endif
}

U0 RVUartRxIntr(I64 on)
{
#ifdef CONFIG_UART_SIFIVE
  U32 *u = CONFIG_UART_BASE;
  if (on) {
    u[3] = 1; // rxctrl: enabled, watermark 0
    u[4] = 2; // ie.rxwm
  } else
    u[4] = 0;
#else
#ifdef CONFIG_UART_16550
  RVUartOut(1, on != 0);
#else
  no_warn on;
#endif
#endif
}
#define RV_URX_CAP 4096 //a pasted line is far longer than the 16-byte FIFO
U8 rv_urx[RV_URX_CAP];
I64 rv_urx_head = 0, rv_urx_tail = 0;
U0 (*rv_urx_sink)(I64 ch) = NULL;
I64 rv_break_req = 0; // Ctrl-C arrived while the recovery point was armed
I64 rv_virtio_irqs = 0;
#define RV_VIRTIO_PCI_ISR_MAX 8
I64 rv_virtio_pci_isr[RV_VIRTIO_PCI_ISR_MAX];
I64 rv_virtio_pci_isr_n = 0;
U0 RVUartIrqByte(I64 ch)
{
  I64 nh = (rv_urx_head + 1) & (RV_URX_CAP - 1);
  if (ch == 3 && RVTrapRecoverArmed) {
    rv_break_req = 1;
    return;
  }
  if (rv_urx_sink) {
    rv_urx_sink(ch);
    return;
  }
  if (nh == rv_urx_tail)
    return;
  rv_urx[rv_urx_head] = ch;
  rv_urx_head = nh;
}

U0 RVIrqExternal()
{
  I64 irq = RVPlicClaim, ch, i;
  U8 *isr;
  U32 *mmio;
  if (!irq)
    return;
  if (irq == CONFIG_UART_IRQ) {
    while ((ch = RVUartRawGet) >= 0)
      RVUartIrqByte(ch);
  }
#ifdef CONFIG_HAS_VIRTIO_MMIO
  else if(1 <= irq <= CONFIG_VIRTIO_MMIO_COUNT)
  {
    // Slot N interrupts on N, and holds the line until its status (0x60) is written back (0x64).
    mmio = CONFIG_VIRTIO_MMIO_BASE + (irq - 1) * CONFIG_VIRTIO_MMIO_STRIDE;
    mmio[0x64 / 4] = mmio[0x60 / 4];
    rv_virtio_irqs++;
  }
#endif
#ifdef CONFIG_HAS_VIRTIO_PCI
  else if(32 <= irq <= 35)
  {
    // The four INTx lines of QEMU virt, shared: reading a device's ISR byte clears its interrupt.
    for (i = 0; i < rv_virtio_pci_isr_n; i++) {
      isr = rv_virtio_pci_isr[i];
      if (*isr)
        rv_virtio_irqs++;
    }
  }
#endif
  RVPlicComplete(irq);
}

I64 RVVirtioIrqs()
{
  return rv_virtio_irqs;
}

I64 RVVirtioPciIsrReg(I64 a)
{
  //Name a virtio-pci ISR status byte for RVIrqExternal to read. -1 when it is 0 or the table is full.
  I64 i;
  if (!a)
    return -1;
  for (i = 0; i < rv_virtio_pci_isr_n; i++)
    if (rv_virtio_pci_isr[i] == a)
      return 0;
  if (rv_virtio_pci_isr_n >= RV_VIRTIO_PCI_ISR_MAX)
    return -1;
  rv_virtio_pci_isr[rv_virtio_pci_isr_n++] = a;
  return 0;
}

U0 RVUartIrqInit()
{
  RVUartRxIntr(1);
  RVPlicEnable(CONFIG_UART_IRQ, 1);
  RVPlicSetThreshold(0);
  RvSetMEIE;
}

U0 RVUartIrqOff()
{
  //The prompt has the interrupt on only while a command runs: with the poller running too, both
  //empty the same FIFO and keys are lost.
  RVUartRxIntr(0);
  RVPlicDisable(CONFIG_UART_IRQ);
}

I64 RVUartHasInput()
{
  return rv_urx_head != rv_urx_tail;
}

I64 RVUartGetBuffered()
{
  I64 ch;
  if (rv_urx_head == rv_urx_tail)
    return -1;
  ch = rv_urx[rv_urx_tail];
  rv_urx_tail = (rv_urx_tail + 1) & (RV_URX_CAP - 1);
  return ch;
}

I64 RVSetRxSink(I64 fn)
{
  //fn(ch) takes each received byte in place of the ring.
  rv_urx_sink = fn;
  return 0;
}
#endif
