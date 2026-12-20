// K2 (docs/SELF_HOST_PER_ISA.md 5.3), the ISA-NEUTRAL half: the kernel booted on this arm and
// HolyC drives the console. Each arm's tests/<arm>/kernel_boot.hc includes its own kernel_up.hc,
// which defines the two hooks, then this file:
//   KUp()         the bring-up: Adam task, arena, heap, per-CPU block, KBootRV, the banner
//   KTimerCheck() 0 if the board timer's frequency is the hardware's, else 32 (and it prints it)
//   KCpuCheck()   0 if CPUId reports a plausible identity for this ISA, else 256
// main()'s return is the harness's ORACLE line, and the smoke requires K2_PASS.
#define K2_PASS 0x4B32
I64 main()
{
  I64 fails = 0;
  KUp;
  // From here on, output is the kernel's own: Print -> KeyDev -> RVConsolePutS -> the board UART.
  // The timer: the board's frequency is the hardware's, and the counter advances.
  fails |= KTimerCheck;
  I64 t0 = GetTSC, t1;
  for (t1 = GetTSC; t1 == t0; t1 = GetTSC)
    ;
  if (t1 < t0)
    fails |= 64;
  Print("Timer: %d Hz, TSC %d -> %d\n", CONFIG_TIMEBASE_FREQ, t0, t1);
  // The heap: two allocations do not overlap, and MSize sees at least what was asked.
  // Two declarations, not `U8 *a = .., *b = ..;`: the second declarator of that form gets the
  // wrong pointee (HolyC limit #32), and b + 200 would scale by 8.
  U8 *a = MAlloc(100);
  U8 *b = MAlloc(200);
  if (!a || !b || (a < b && a + 100 > b) || (b < a && b + 200 > a))
    fails |= 1;
  if (MSize(a) < 100 || MSize(b) < 200)
    fails |= 2;
  // StrPrint: integer, hex, string and F64 conversions.
  U8 buf[128];
  StrPrint(buf, "%d %X %s %5.2f", -42, 0xBEEF, "ok", 3.25);
  if (StrCmp(buf, "-42 BEEF ok  3.25"))
    fails |= 4;
  Print("StrPrint: [%s]\n", buf);
  // %c takes the chars of a const from the low byte up, whatever the CPU's byte order.
  StrPrint(buf, "[%c] [%c] [%C]", 'A', 'BinModul', 'xy');
  if (StrCmp(buf, "[A] [BinModul] [XY]"))
    fails |= 4;
  Print("StrPrint: %s\n", buf);
  // A hash table: add, find, and miss.
  CHashTable *ht = HashTableNew(64);
  CHashGeneric *h = CAlloc(sizeof(CHashGeneric));
  h->str = StrNew("K2Key");
  h->type = HTT_FRAME_PTR;
  h->user_data0 = 0x1234;
  HashAdd(h, ht);
  CHashGeneric *g = HashFind("K2Key", ht, HTT_FRAME_PTR);
  if (!g || g->user_data0 != 0x1234)
    fails |= 8;
  if (HashFind("NoSuchKey", ht, HTT_FRAME_PTR))
    fails |= 16;
  // Floor / Trunc / Round, the ASP's bodies (Kernel/Arch/<arm>/ArchUtils.HC). In the I64 range
  // every arm must agree; out of range and NaN are per-arm, so not asked here. Round is ties AWAY
  // from zero, and 0.49999999999999994 (the double below 0.5) must not round up.
  if (Floor(2.5) != 2.0 || Floor(-2.5) != -3.0 || Floor(-3.0) != -3.0 || Floor(7.0) != 7.0)
    fails |= 128;
  if (Trunc(2.7) != 2.0 || Trunc(-2.7) != -2.0)
    fails |= 128;
  if (Round(2.5) != 3.0 || Round(-2.5) != -3.0 || Round(2.4999) != 2.0 || Round(-0.6) != -1.0)
    fails |= 128;
  // Its bits, not its decimal: the lexer reads 0.49999999999999994 as exactly 0.5 (a HolyC literal
  // defect), and Round(0.5) is rightly 1. A postfix cast relabels the bits, it does not convert.
  I64 below_half_bits = 0x3FDFFFFFFFFFFFFF;
  if (Round(below_half_bits(F64)) != 0.0)
    fails |= 128;
  Print("Floor/Trunc/Round: %5.1f %5.1f %5.1f %5.1f\n", Floor(-2.5), Trunc(-2.7), Round(2.5), Round(-2.5));
  // CPUId: this arm's identity, checked by the arm (KCpuCheck in kernel_up.hc).
  fails |= KCpuCheck;
  Free(a);
  Free(b);
  Print("K2: fails=%X\n", fails);
  if (fails)
    return fails;
  return K2_PASS;
}
