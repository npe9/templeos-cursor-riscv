// ASP (Kernel/Arch/riscv/): misaligned loads and stores, done byte by byte (mcause 4 and 6).
// ArchTrap.HC includes this. The HolyC form of bootstrap/holy_misaligned.h.
//
// QEMU does misaligned accesses itself, so there NOTHING here runs from a trap. A SiFive U74 traps
// them, OpenSBI emulates them only below M-mode, and TempleOS classes are packed, so on that board the
// kernel needs this all the time. tests/exec/cases/e_kernel_misalign.hc calls it directly with the
// instructions of tests/host/misaligned_emu_test.c. Atomics are declined: bytes cannot be atomic.
#ifndef ARCH_RISCV_MISALIGN_HC
#define ARCH_RISCV_MISALIGN_HC
#define RV_MIS_STORE 1
#define RV_MIS_FP    2
#define RV_MIS_SEXT  4
I64 rv_mis_count = 0; // accesses emulated
I64 rv_mis_fp[33];
I64 RVMisPack(I64 len, I64 width, I64 rn, I64 flags)
{
  return len | (width << 8) | (rn << 16) | (flags << 24);
}

I64 RVMisDecode(I64 insn)
{
  //RVMisPack(...) of a plain load or store, 32-bit or compressed; 0 for anything else.
  I64 op = insn & 0x7F, f3, rd = (insn >> 7) & 31, fl = 0;
  if ((insn & 3) == 3) {
    f3 = (insn >> 12) & 7;
    if (op == 0x03) {
      if (f3 == 7)
        return 0;
      if (f3 < 3)
        fl = RV_MIS_SEXT;
      return RVMisPack(4, 1 << (f3 & 3), rd, fl);
    }
    if (op == 0x07) {
      if (f3 != 2 && f3 != 3)
        return 0;
      return RVMisPack(4, 1 << f3, rd, RV_MIS_FP);
    }
    if (op == 0x23 || op == 0x27) {
      fl = RV_MIS_STORE;
      if (op == 0x27)
        fl = RV_MIS_STORE | RV_MIS_FP;
      if (f3 > 3 || (op == 0x27 && f3 < 2))
        return 0;
      return RVMisPack(4, 1 << f3, (insn >> 20) & 31, fl);
    }
    return 0;
  }
  // Compressed: quadrant 0 names x8..x15 in bits 4:2, quadrant 2 is the sp-relative forms.
  f3 = (insn >> 13) & 7;
  if ((insn & 3) == 1 || f3 == 0 || f3 == 4)
    return 0;
  if (f3 >= 5)
    fl = RV_MIS_STORE;
  if (f3 == 1 || f3 == 5)
    fl |= RV_MIS_FP;
  if (f3 == 2)
    fl |= RV_MIS_SEXT;
  if ((insn & 3) == 0)
    rd = 8 + ((insn >> 2) & 7);
  else if (f3 >= 5)
    rd = (insn >> 2) & 31;
  else if (!rd && f3 != 1)
    return 0;
  if (f3 == 2 || f3 == 6)
    return RVMisPack(2, 4, rd, fl);
  return RVMisPack(2, 8, rd, fl);
}

I64 *RVMisFpBuf()
{
  //8-aligned by hand: a misaligned buffer would trap inside the trap.
  I64 a = &rv_mis_fp;
  return (a + 7) & ~7;
}

I64 RVMisalignEmu(I64 *frame, I64 epc, I64 addr)
{
  //Do the access at epc that trapped on addr. The instruction's length, or 0 when it is not ours.
  U16 *code = epc;
  U8 *p = addr;
  I64 *f;
  I64 insn, d, width, rn, fl, v = 0, i;
  insn = code[0];
  if ((insn & 3) == 3)
    insn |= code[1] << 16;
  d = RVMisDecode(insn);
  if (!d)
    return 0;
  width = (d >> 8) & 0xFF;
  rn = (d >> 16) & 0xFF;
  fl = d >> 24;
  if (!(fl & RV_MIS_FP) && rn == 2)
    return 0; // sp is not in the frame
  if (fl & RV_MIS_FP) {
    f = RVMisFpBuf;
    RVTrapFpSave(f);
  }
  if (fl & RV_MIS_STORE) {
    if (fl & RV_MIS_FP)
      v = f[rn];
    else if (rn)
      v = frame[rn];
    for (i = 0; i < width; i++)
      p[i] = v >> (i * 8);
  } else {
    for (i = width - 1; i >= 0; i--)
      v = (v << 8) | p[i];
    if (fl & RV_MIS_SEXT) {
      i = 64 - width * 8;
      v = (v << i) >> i;
    }
    if (fl & RV_MIS_FP) {
      if (width == 4)
        v |= 0xFFFFFFFF << 32; // a 32-bit float sits NaN-boxed in its 64-bit register
      f[rn] = v;
      RVTrapFpLoad(f);
    } else if (rn)
      frame[rn] = v;
  }
  rv_mis_count++;
  return d & 0xFF;
}
#endif
