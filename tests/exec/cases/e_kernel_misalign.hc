// The misaligned load/store emulation of the trap vector (Kernel/Arch/riscv/ArchMisalign.HC), called
// directly: QEMU never raises mcause 4 or 6, so no booted image runs it. The instructions and answers
// are those of tests/host/misaligned_emu_test.c, the test of the C form. Each check that holds sets a
// bit; the manifest has them all.
#include "/Kernel/Kernel_RV.PRJ"
I64 ok = 0, nth = 0;
I64 frame[32];
U16 code[4];
U8 mem[80];
U0 Chk(Bool c)
{
  if (c)
    ok |= 1 << nth;
  nth++;
}

U0 Dec(I64 insn, I64 len, I64 width, I64 rn, I64 flags)
{
  Chk(RVMisDecode(insn) == RVMisPack(len, width, rn, flags));
}

I64 Run(I64 insn, U8 *addr)
{
  code[0] = insn;
  code[1] = insn >> 16;
  return RVMisalignEmu(frame, code, addr);
}

I64 main()
{
  I64 i, *q, bits = 0xDEADBEEFCAFEF00D;
  for (i = 0; i < 80; i++)
    mem[i] = 0x10 + i;
  for (i = 0; i < 32; i++)
    frame[i] = 0;
  Dec(0x00053503, 4, 8, 10, 0); // ld a0,0(a0)
  Dec(0x0644A283, 4, 4, 5, RV_MIS_SEXT); // lw t0
  Dec(0x00275683, 4, 2, 13, 0); // lhu a3
  Dec(0xFFF80783, 4, 1, 15, RV_MIS_SEXT); // lb a5
  Dec(0x00B63423, 4, 8, 11, RV_MIS_STORE); // sd a1
  Dec(0x00452607, 4, 4, 12, RV_MIS_FP); // flw fa2
  Dec(0x6108, 2, 8, 10, 0); // c.ld a0
  Dec(0xE60C, 2, 8, 11, RV_MIS_STORE); // c.sd a1
  Dec(0x2908, 2, 8, 10, RV_MIS_FP); // c.fld fa0
  Dec(0xAD0C, 2, 8, 11, RV_MIS_FP | RV_MIS_STORE); // c.fsd fa1
  Dec(0x43D8, 2, 4, 14, RV_MIS_SEXT); // c.lw a4
  Dec(0xC188, 2, 4, 10, RV_MIS_STORE); // c.sw a0
  Dec(0x6542, 2, 8, 10, 0); // c.ldsp a0
  Dec(0xEC2E, 2, 8, 11, RV_MIS_STORE); // c.sdsp a1
  Chk(!RVMisDecode(0x00B6352F)); // amoadd.d
  Chk(!RVMisDecode(0x00000013)); // addi
  Chk(!RVMisDecode(0x0001)); // c.nop
  Chk(Run(0x00053503, mem + 4) == 4 && frame[10] == 0x1B1A191817161514);
  mem[4] = 0xFE;
  mem[5] = 0xFF;
  mem[6] = 0xFF;
  mem[7] = 0xFF;
  Chk(Run(0x0644A283, mem + 4) == 4 && frame[5] == -2);
  mem[9] = 0x80;
  Chk(Run(0xFFF80783, mem + 9) == 4 && frame[15] == -128);
  mem[11] = 0x34;
  mem[12] = 0xF2;
  Chk(Run(0x00275683, mem + 11) == 4 && frame[13] == 0xF234);
  frame[11] = 0x1122334455667788;
  Chk(Run(0x00B63423, mem + 17) == 4 && mem[17] == 0x88 && mem[24] == 0x11);
  Chk(mem[16] == 0x20 && mem[25] == 0x29); // the neighbours are as they were
  Chk(Run(0x00063423, mem + 33) == 4 && !mem[33] && !mem[40]); // sd zero
  frame[0] = 0x55;
  Chk(Run(0x00053003, mem + 4) == 4 && frame[0] == 0x55); // ld zero
  frame[12] = 0x0123456789ABCDEF;
  Chk(Run(0xE690, mem + 53) == 2 && mem[53] == 0xEF && mem[60] == 0x01); // c.sd a2
  Chk(!Run(0x00053103, mem + 4)); // ld sp: declined
  // The float file is the real one here: put bits at an odd address, load f10, store f11 elsewhere.
  for (i = 0; i < 8; i++)
    mem[61 + i] = bits >> (i * 8);
  q = RVMisFpBuf;
  Chk(Run(0x2188, mem + 61) == 2); // c.fld fa0
  RVTrapFpSave(q);
  Chk(q[10] == bits);
  Chk(Run(0x00452607, mem + 61) == 4); // flw fa2
  RVTrapFpSave(q);
  Chk(q[12] == 0xFFFFFFFFCAFEF00D);
  q[11] = bits;
  RVTrapFpLoad(q);
  Chk(Run(0xAD0C, mem + 1) == 2 && mem[1] == 0x0D && mem[8] == 0xDE); // c.fsd fa1
  Chk(rv_mis_count == 11);
  i = RVMisFpBuf;
  Chk(!(i & 7));
  return ok;
}
