// The m68k disk: Kernel/BlkDev/DskVirtioMmio2.HC against an image the HOST wrote and the host reads
// back (tests/m68k/kernel/disk_img.py holds the same DiskPat and the same constants). A guest that
// only reads what it wrote would pass with the sector number in the wrong byte order.
#include "kernel_up.hc"
#define DISK_PASS     0x4B44
#define DISK_SECTORS  3001
#define DISK_WR       515
U8 DiskPat(I64 sector, I64 i)
{
  //Even bytes carry the sector's low byte, odd bytes its high byte too: no two sectors are equal.
  return sector * 167 + (i & 1) * (sector >> 8) * 59 + i * 13 + (i >> 8) * 5;
}

I64 DiskSectorChk(I64 sector, U8 *buf, I64 flip)
{
  //0, or 1 after printing what differed.
  I64 i, st;
  MemSet(buf, 0, 512);
  st = VirtioBlkRead(sector, buf);
  if (st) {
    Print("DISK: sector %d status %d\n", sector, st);
    return 1;
  }
  for (i = 0; i < 512; i++)
    if (buf[i] != DiskPat(sector, i) ^ flip) {
      Print("DISK: sector %d byte %d is %02X\n", sector, i, buf[i]);
      return 1;
    }
  return 0;
}

I64 main()
{
  I64 fails = 0, i, st, cap;
  U8 *buf;
  KUp;
  buf = MAlloc(512 + 16);
  // Where each byte goes, not only that Get undoes Put.
  LEPut64(buf, 0x81020304050607F8);
  if (buf[0] != 0xF8 || buf[1] != 7 || buf[6] != 2 || buf[7] != 0x81)
    fails |= 1;
  if (LEGet64(buf) != 0x81020304050607F8 || LEGet32(buf) != 0x050607F8 || LEGet16(buf + 6) != 0x8102)
    fails |= 1;
  st = VirtioBlkInit;
  cap = VirtioBlkCapacity;
  Print("DISK: init %d, %d sectors, registers at %X\n", st, cap, virtio_blk_base);
  if (st)
    return 1;
  if (cap != DISK_SECTORS)
    fails |= 2;
  // Every sector as the host wrote it. 3001 requests also wrap the 8-entry rings many times.
  // The bytes past the buffer must survive: a wrong descriptor length would reach them.
  for (i = 0; i < 16; i++)
    buf[512 + i] = 0xA5;
  for (i = 0; i < DISK_SECTORS; i++)
    if (DiskSectorChk(i, buf, 0)) {
      fails |= 4;
      break;
    }
  for (i = 0; i < 16; i++)
    if (buf[512 + i] != 0xA5)
      fails |= 8;
  // One past the end is an I/O error, not a hang and not data.
  st = VirtioBlkRead(DISK_SECTORS, buf);
  if (st != 1)
    fails |= 16;
  // One sector written, complemented. The host checks it, and that no other sector changed.
  for (i = 0; i < 512; i++)
    buf[i] = DiskPat(DISK_WR, i) ^ 0xFF;
  if (VirtioBlkWrite(DISK_WR, buf))
    fails |= 32;
  if (DiskSectorChk(DISK_WR, buf, 0xFF) || DiskSectorChk(DISK_WR + 1, buf, 0))
    fails |= 64;
  Print("DISK: fails=%X\n", fails);
  if (fails)
    return fails;
  return DISK_PASS;
}
