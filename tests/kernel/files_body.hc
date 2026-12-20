// The kernel's own RedSea file system on a real virtio disk: the ISA-NEUTRAL half, run on m68k
// (tests/m68k/kernel/kernel_files.hc) and rv64 (tests/exec/cases/kernel_virtiofs_demo.hc). The
// image is written and judged on the host by tests/kernel/redsea_img.py, which has the same names,
// sizes and contents: a guest that agreed only with itself could have any byte order on the disk.
// A seeded image is mounted as it is; a blank one is formatted by the kernel.
#define FILES_PASS 0x4B46
#define FILES_DATE 0x0102030405060708
#define FILES_MANY 20
U8 FilesByte(I64 seed, I64 i)
{
  return seed * 31 + i * 7 + (i >> 8) * 3;
}

I64 FilesPut(U8 *name, I64 size, I64 seed)
{
  //0, or 1 if FileWrite gave no cluster.
  U8 *buf = MAlloc(size);
  I64 i, c;
  for (i = 0; i < size; i++)
    buf[i] = FilesByte(seed, i);
  c = FileWrite(name, buf, size, FILES_DATE);
  Free(buf);
  if (c > 0)
    return 0;
  Print("FILES: write %s gave cluster %d\n", name, c);
  return 1;
}

I64 FilesChk(U8 *name, I64 size, I64 seed)
{
  //0, or 1 after printing what differed.
  I64 got = -1, i;
  U8 *buf = FileRead(name, &got);
  if (!buf || got != size) {
    Print("FILES: read %s size %d want %d\n", name, got, size);
    return 1;
  }
  for (i = 0; i < size; i++)
    if (buf[i] != FilesByte(seed, i)) {
      Print("FILES: %s byte %d is %02X\n", name, i, buf[i]);
      Free(buf);
      return 1;
    }
  Free(buf);
  return 0;
}

I64 FilesRun()
{
  //After RVMountVirtioDisk('A'). Returns FILES_PASS or a mask of what failed.
  I64 fails = 0, i;
  U8 name[64];
  CDirEntry de;
  Bool seeded = FileFind("A:/Top.BIN", &de, FUF_JUST_FILES);
  if (seeded) {
    Free(de.full_name);
    Print("FILES: seeded disk\n");
    // What the host wrote, at the root and two directories down (137 clusters).
    if (FilesChk("A:/Top.BIN", 700, 1))
      fails |= 1;
    if (FilesChk("A:/Sub/Deep/Big.BIN", 70000, 2))
      fails |= 2;
    if (!Del("A:/Sub/Gone.BIN"))
      fails |= 4;
  } else {
    Print("FILES: blank disk\n");
    if (!RedSeaValidate('A'))
      fails |= 8;
  }
  if (FilesPut("A:/Top.BIN", 1500, 5) || FilesPut("A:/New.BIN", 5000, 3))
    fails |= 16;
  if (!DirMk("A:/Made"))
    fails |= 32;
  // More files than a directory block holds: the directory is reallocated, and its parent's entry
  // and its own "." follow it.
  for (i = 0; i < FILES_MANY; i++) {
    StrPrint(name, "A:/Made/F%02d.BIN", i);
    if (FilesPut(name, 100 + i * 60, 10 + i))
      fails |= 64;
  }
  // From the disk again, not from what this mount remembers.
  DskChg('A');
  for (i = 0; i < FILES_MANY; i++) {
    StrPrint(name, "A:/Made/F%02d.BIN", i);
    if (FilesChk(name, 100 + i * 60, 10 + i))
      fails |= 128;
  }
  if (FilesChk("A:/Top.BIN", 1500, 5) || FilesChk("A:/New.BIN", 5000, 3))
    fails |= 256;
  if (seeded && FilesChk("A:/Sub/Deep/Big.BIN", 70000, 2))
    fails |= 512;
  Print("FILES: fails=%X\n", fails);
  if (fails)
    return fails;
  return FILES_PASS;
}
