// virtio-blk over virtio-mmio VERSION 2 (the "modern" device), polled. QEMU's m68k `-M virt` sets
// force-legacy=false on all 128 of its slots, so the legacy driver (DskVirtioRV.HC: guest page
// size, queue PFN, guest-endian rings) cannot drive them. Same names as that driver, so the
// kernel's BlkRead/BlkWrite (DskBlk.HC) need no change.
//
// Byte order: a version 2 device is LITTLE-ENDIAN everywhere -- registers, rings, request header
// and config space -- whatever the CPU is, so each of those is put together and taken apart by
// LEGet*/LEPut* (Kernel/ByteOrder.HC). Register offsets: include/uapi/linux/virtio_mmio.h; the
// order of the steps: virtio 1.2, 3.1.1 and 4.2.3.2.
//
// Addresses handed to the device are the CPU's own (no MMU). There is no cache maintenance: QEMU's
// 68040 keeps memory coherent, real hardware would need cpusha around each request.
#define VIO_MAGIC          0x74726976
#define VIO_ID_BLOCK       2
#define VIOR_MAGIC         0x000
#define VIOR_VERSION       0x004
#define VIOR_DEVICE_ID     0x008
#define VIOR_DEV_FEAT      0x010
#define VIOR_DEV_FEAT_SEL  0x014
#define VIOR_DRV_FEAT      0x020
#define VIOR_DRV_FEAT_SEL  0x024
#define VIOR_QUEUE_SEL     0x030
#define VIOR_QUEUE_NUM_MAX 0x034
#define VIOR_QUEUE_NUM     0x038
#define VIOR_QUEUE_READY   0x044
#define VIOR_QUEUE_NOTIFY  0x050
#define VIOR_STATUS        0x070
#define VIOR_DESC_LO       0x080
#define VIOR_AVAIL_LO      0x090
#define VIOR_USED_LO       0x0A0
#define VIOR_CONFIG        0x100
#define VIOS_ACK           1
#define VIOS_DRIVER        2
#define VIOS_DRIVER_OK     4
#define VIOS_FEATURES_OK   8
#define VIOS_FAILED        128
// Feature bit 32 (VERSION_1), as a bit of feature word 1.
#define VIOF1_VERSION_1    1
#define VIOD_NEXT          1
#define VIOD_WRITE         2
#define VIOA_NO_INTERRUPT  1
#define VIOB_T_IN          0
#define VIOB_T_OUT         1
#define VIOB_QSZ           8
#define VIOB_TIMEOUT_S     10
// The split ring (virtio 1.2, 2.7), by byte offset:
//   descriptor, 16 bytes: addr le64, len le32, flags le16, next le16
//   avail: flags le16, idx le16, ring[VIOB_QSZ] le16    used: flags le16, idx le16, ring[] (id, len)
// The request header, 16 bytes: type le32, reserved le32, sector le64.
#define VIO_DESC_SIZE 16
#define VIOB_HDR_SIZE 16
// The driver's RAM: each part 4 KiB apart, more than any of them needs to be aligned.
#define VIOB_DESC  CONFIG_VIRTIO_DRV_RAM_BASE
#define VIOB_AVAIL (CONFIG_VIRTIO_DRV_RAM_BASE + 0x1000)
#define VIOB_USED  (CONFIG_VIRTIO_DRV_RAM_BASE + 0x2000)
#define VIOB_HDR   (CONFIG_VIRTIO_DRV_RAM_BASE + 0x3000)
#define VIOB_STAT  (CONFIG_VIRTIO_DRV_RAM_BASE + 0x3100)
I64 virtio_blk_base;
// the device's registers; 0 until VirtioBlkInit succeeds, and again after a request timed out
I64 VioRegGet(I64 base, I64 ofs)
{
  U32 le = InU32(base + ofs);
  return LEGet32(&le);
}

U0 VioRegSet(I64 base, I64 ofs, I64 val)
{
  U32 le;
  LEPut32(&le, val);
  OutU32(base + ofs, le);
}
// A ring index is one 16-bit access: the other side may look at any moment, and half of an index
// that carries (0x00FF -> 0x0100) is an index nobody published.
I64 VioIdxGet(U16 *idx)
{
  U16 le = *idx;
  return LEGet16(&le);
}

U0 VioIdxSet(U16 *idx, I64 val)
{
  U16 le;
  LEPut16(&le, val);
  *idx = le;
}

U0 VioRegSetAddr(I64 base, I64 ofs, I64 addr)
{
  //A 64-bit address is a pair of registers, low word first.
  VioRegSet(base, ofs, addr & 0xFFFFFFFF);
  VioRegSet(base, ofs + 4, addr >> 32 & 0xFFFFFFFF);
}

I64 VirtioBlkFind()
{
  //The first version 2 block device among the board's slots, or 0.
  I64 i, base;
  for (i = 0; i < CONFIG_VIRTIO_MMIO_COUNT; i++) {
    base = CONFIG_VIRTIO_MMIO_BASE + i * CONFIG_VIRTIO_MMIO_STRIDE;
    if (VioRegGet(base, VIOR_MAGIC) == VIO_MAGIC && VioRegGet(base, VIOR_VERSION) == 2 && VioRegGet(base, VIOR_DEVICE_ID) == VIO_ID_BLOCK)
      return base;
  }
  return 0;
}

I64 VirtioBlkInit()
{
  //Bring the device up. 0: ready. -1: no device. -2: it refused the features. -3: no usable queue.
  I64 base = VirtioBlkFind, st;
  virtio_blk_base = 0;
  if (!base)
    return -1;
  VioRegSet(base, VIOR_STATUS, 0);
  while (VioRegGet(base, VIOR_STATUS))
    ;
  // the reset is done when Status reads 0
  st = VIOS_ACK;
  VioRegSet(base, VIOR_STATUS, st);
  st |= VIOS_DRIVER;
  VioRegSet(base, VIOR_STATUS, st);
  // VERSION_1 and nothing else.
  VioRegSet(base, VIOR_DEV_FEAT_SEL, 1);
  if (!(VioRegGet(base, VIOR_DEV_FEAT) & VIOF1_VERSION_1)) {
    VioRegSet(base, VIOR_STATUS, st | VIOS_FAILED);
    return -2;
  }
  VioRegSet(base, VIOR_DRV_FEAT_SEL, 0);
  VioRegSet(base, VIOR_DRV_FEAT, 0);
  VioRegSet(base, VIOR_DRV_FEAT_SEL, 1);
  VioRegSet(base, VIOR_DRV_FEAT, VIOF1_VERSION_1);
  st |= VIOS_FEATURES_OK;
  VioRegSet(base, VIOR_STATUS, st);
  if (!(VioRegGet(base, VIOR_STATUS) & VIOS_FEATURES_OK)) {
    VioRegSet(base, VIOR_STATUS, st | VIOS_FAILED);
    return -2;
  }
  VioRegSet(base, VIOR_QUEUE_SEL, 0);
  if (VioRegGet(base, VIOR_QUEUE_READY) || VioRegGet(base, VIOR_QUEUE_NUM_MAX) < VIOB_QSZ) {
    VioRegSet(base, VIOR_STATUS, st | VIOS_FAILED);
    return -3;
  }
  MemSet(VIOB_DESC, 0, 0x4000);
  LEPut16(VIOB_AVAIL, VIOA_NO_INTERRUPT);
  VioRegSet(base, VIOR_QUEUE_NUM, VIOB_QSZ);
  VioRegSetAddr(base, VIOR_DESC_LO, VIOB_DESC);
  VioRegSetAddr(base, VIOR_AVAIL_LO, VIOB_AVAIL);
  VioRegSetAddr(base, VIOR_USED_LO, VIOB_USED);
  VioRegSet(base, VIOR_QUEUE_READY, 1);
  VioRegSet(base, VIOR_STATUS, st | VIOS_DRIVER_OK);
  virtio_blk_base = base;
  return 0;
}

U0 VioDescSet(I64 i, I64 addr, I64 len, I64 flags)
{
  U8 *d = VIOB_DESC + i * VIO_DESC_SIZE;
  LEPut64(d, addr);
  LEPut32(d + 8, len);
  LEPut16(d + 12, flags);
  LEPut16(d + 14, i + 1);
}

I64 VirtioBlkReq(I64 type, I64 sector, U8 *buf)
{
  //One 512-byte sector: [header][data][status byte]. Returns the device's status (0 = OK, 1 = I/O
  //error), or -1 with no device or after a timeout.
  U8 *hdr = VIOB_HDR;
  U8 *stat = VIOB_STAT;
  I64 idx, t0, data_flags = VIOD_NEXT;
  if (!virtio_blk_base)
    return -1;
  LEPut32(hdr, type);
  LEPut32(hdr + 4, 0);
#ifdef VIOB_CPU_ORDER_SECTOR
  *(U64 *)(hdr + 8) = sector;
  // the control, tests/m68k/kernel/kernel_disk_control.hc
#else
  LEPut64(hdr + 8, sector);
#endif
  *stat = 0xFF;
  if (type == VIOB_T_IN)
    data_flags |= VIOD_WRITE;
  // the DEVICE writes the buffer on a read
  VioDescSet(0, VIOB_HDR, VIOB_HDR_SIZE, VIOD_NEXT);
  VioDescSet(1, buf, 512, data_flags);
  VioDescSet(2, VIOB_STAT, 1, VIOD_WRITE);
  // One request at a time, always chain 0 (every ring entry stays 0): publish it, then wait for
  // the used index to reach it.
  idx = VioIdxGet(VIOB_AVAIL + 2) + 1 & 0xFFFF;
  VioIdxSet(VIOB_AVAIL + 2, idx);
  VioRegSet(virtio_blk_base, VIOR_QUEUE_NOTIFY, 0);
  t0 = GetTSC;
  while (VioIdxGet(VIOB_USED + 2) != idx)
    if (GetTSC - t0 > VIOB_TIMEOUT_S * CONFIG_TIMEBASE_FREQ) {
      // The device still owns buf: a reset takes it back. Every later request answers -1.
      VioRegSet(virtio_blk_base, VIOR_STATUS, 0);
      virtio_blk_base = 0;
      return -1;
    }
  return *stat;
}

I64 VirtioBlkRead(I64 sector, U8 *buf)
{
  return VirtioBlkReq(VIOB_T_IN, sector, buf);
}

I64 VirtioBlkWrite(I64 sector, U8 *buf)
{
  return VirtioBlkReq(VIOB_T_OUT, sector, buf);
}

I64 VirtioBlkCapacity()
{
  //In 512-byte sectors; 0 with no device.
  if (!virtio_blk_base)
    return 0;
  return VioRegGet(virtio_blk_base, VIOR_CONFIG) | VioRegGet(virtio_blk_base, VIOR_CONFIG + 4) << 32;
}
