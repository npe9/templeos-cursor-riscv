// A .BIN module on the m68k disk: packed here, written with FileWrite, read back and patched by the
// kernel's own Load (Kernel/KLoad.HC). The header and the patch table are a file format and
// little-endian; the code, the data and every patch into them are the 68040's. The host judges the
// file byte for byte: tests/kernel/redsea_img.py check-bin builds the same module from the format,
// because a writer and a reader that agree on the wrong order load it just as well.
// The header is written by the compiler's CmpBinHdr and the table by its CmpStore* (CMain.HC).
// Not from Cmp (kernel_aot.hc does that): this module has record kinds Cmp does not write here.
#include "kernel_up.hc"
#define CMP_ARCH_DIR "m68k"
#include "/Compiler/StkRegs.HH"
#include "/Compiler/CompilerFront.PRJ"
#include "/Compiler/BackStk_m68k.HC"
#include "/Compiler/BackStk.HC"
#define BIN_PASS 0x4B42
#define BIN_CODE 0x40
#define BIN_VAL  0x1122334455667788
#define BIN_HEAP 0x12345
I64 bin_main_ran = 0;
I64 BinHost()
{
  return 0x0300000000;
}

I64 BinMain()
{
  bin_main_ran++;
  return 0;
}

U0 BinPlant(U8 *name, I64 val)
{
  //A kernel symbol the module imports by name.
  CHashExport *e = CAlloc(sizeof(CHashExport));
  e->str = StrNew(name);
  e->type = HTT_EXPORT_SYS_SYM | HTF_IMM;
  e->val = val;
  HashAdd(e, Fs->hash_table);
}

U8 *BinRec(U8 *p, I64 type, I64 word, U8 *name)
{
  *p++ = type;
  p = CmpStoreU32(p, word);
  StrCpy(p, name);
  return p + StrLen(name) + 1;
}

I64 BinPack(U8 *bin)
{
  //The module into bin (zeroed); returns its size.
  CBinFile *bfh = bin;
  U8 *code = bin + sizeof(CBinFile), *p = code + BIN_CODE;
  U16 *w = code;
  I64 size, *q = code;
  //BinHello: movea.l #BinHost,a0; jsr (a0); add.l $20(pc),d1; rts
  w[0] = 0x207C;
  w[3] = 0x4E90;
  w[4] = 0xD2BA;
  w[5] = 0x0016;
  w[6] = 0x4E75;
  //at $10, IET_MAIN: movea.l #BinMain,a0; jsr (a0); rts
  w[8] = 0x207C;
  w[11] = 0x4E90;
  w[12] = 0x4E75;
  //data: $20 a U32, $24 &BinHost, $28 BinVal, $30 the address of $20, $38 a heap block + 8
  w[17] = 0x0102;
  q[6] = 0x20;
  q[7] = 8;
  p = BinRec(p, IET_ABS_ADDR, 1, "");
  p = CmpStoreU32(p, 0x30);
  p = BinRec(p, IET_DATA_HEAP, 1, "");
  p = CmpStoreI64(p, BIN_HEAP);
  p = CmpStoreU32(p, 0x38);
  p = BinRec(p, IET_REL32_EXPORT, 0, "BinHello");
  p = BinRec(p, IET_IMM32_EXPORT, 0x89ABCDEF, "BinConst");
  p = BinRec(p, IET_IMM_U32, 0x02, "BinHost");
  p = BinRec(p, IET_IMM_U32, 0x24, "");
  p = BinRec(p, IET_IMM_U32, 0x12, "BinMain");
  p = BinRec(p, IET_IMM_I64, 0x28, "BinVal");
  p = BinRec(p, IET_MAIN, 0x10, "");
  *p++ = IET_END;
  size = (p - bin + 15) & ~15;
  CmpBinHdr(bfh, INVALID_PTR, 4, BIN_CODE, size);
#ifdef BIN_CPU_ORDER
  bfh->bin_signature = BIN_SIGNATURE_VAL;
  bfh->patch_table_offset = sizeof(CBinFile) + BIN_CODE;
  bfh->file_size = size;
  bfh->org = INVALID_PTR;
#endif
  return size;
}

I64 BinRun()
{
  //BIN_PASS, or a mask of what failed.
  U8 *bin = CAlloc(0x400), *mod, *heap;
  I64 size, fails = 0;
  CBinFile *bfh = NULL;
  CHashExport *e;
  BinPlant("BinHost", &BinHost);
  BinPlant("BinMain", &BinMain);
  BinPlant("BinVal", BIN_VAL);
  size = BinPack(bin);
  if (FileWrite("A:/Mod.BIN", bin, size) <= 0)
    fails |= 1;
  Free(bin);
  DskChg('A'); //from the disk, not from what this mount remembers
  try {
    bfh = Load("A:/Mod.BIN");
  } catch {
    Print("BIN: Load threw %c\n", Fs->except_ch);
    Fs->catch_except = TRUE;
  }
  if (!bfh) {
    Print("BIN: not loaded, fails=%X\n", fails | 2);
    return fails | 2;
  }
  mod = bfh(U8 *) + sizeof(CBinFile);
  if (mod & 15 != 0)
    fails |= 4;
  e = HashFind("BinHello", Fs->hash_table, HTT_EXPORT_SYS_SYM);
  if (!e || e->val != mod || Call(e->val) != 0x0300000102)
    fails |= 8;
  e = HashFind("BinConst", Fs->hash_table, HTT_EXPORT_SYS_SYM);
  if (!e || e->val != 0x89ABCDEF)
    fails |= 16;
  if (bin_main_ran != 1)
    fails |= 32;
  if (mod(U32 *)[9] != &BinHost)
    fails |= 64;
  if (mod(I64 *)[5] != BIN_VAL)
    fails |= 128;
  if (mod(I64 *)[6] != mod + 0x20)
    fails |= 256;
  heap = mod(I64 *)[7] - 8;
  if (MSize(heap) < BIN_HEAP || MSize(heap) > BIN_HEAP + 64)
    fails |= 512;
  if (!HashFind("/Mod", Fs->hash_table, HTT_MODULE))
    fails |= 1024;
  Print("BIN: module at %X, %d bytes\n", mod, size);
  Print("BIN: fails=%X\n", fails);
  if (fails)
    return fails;
  return BIN_PASS;
}

I64 main()
{
  KUp;
  RVMountVirtioDisk('A');
  return BinRun;
}
