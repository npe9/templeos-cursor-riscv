// The kernel's doubly-linked circular queue: QueInit/QueIns/QueInsRev/QueRem.
//
// These were four asm{} blocks in Kernel/Arch/riscv/ArchUtils.HC and are portable HolyC in
// Kernel/KUtilsPortable.HC as of MULTIARCH 3ax. The layout is CQue {next@0, last@8} and the
// operations are pure pointer work, so there is no endian question here -- unlike the bit-field
// pair in 3aw, nothing about these encodes a word order.
//
// WHAT THIS CASE IS FOR that tests/x86/exec/x_quegroup.hc is not: it runs against the REAL
// CQue through the whole kernel closure, so it says the bodies bind for the kernel's own type
// and not only for a fixture's copy of its shape.
//
// ROWS 0x40..0x200 ARE THE GUARD. QueRem's assembly tested BOTH pointers against zero and did
// nothing if either was null; the C runtime's HolyQueRem and BOTH guest lowerings
// (ICQueRemRV, ICQueRem) omit that test, so the assembly was the outlier 1-of-4 and the guard
// is carried here as a PURE CONVERSION -- what the kernel does today, pinned as a number.
// Each guard is observed on a real NEIGHBOUR rather than by not trapping: unguarded code would
// write the neighbour's field through the entry, and a store to address 0 need not fault.
#include "/Kernel/Kernel_RV.PRJ"
class QN
{
  QN *next, *last;
  I64 val;
};

I64 main()
{
  QN h, a, b;
  QN z, n;
  QN *p;
  I64 r = 0;
  QueInit(&h);
  QueIns(&a, &h);
  // h <-> a
  QueIns(&b, &h);
  // h -> b -> a -> h
  p = h.next;
  r += (p == &b) * 1;
  r += (p->next == &a) * 2;
  r += (p->next->next == &h) * 4;
  r += (h.last == &a) * 8;
  QueRem(&b);
  // h -> a -> h
  r += (h.next == &a) * 16;
  r += (a.last == &h) * 32;
  // GUARD 1: last == 0, next valid. Unguarded, `e->next->last = e->last` sets n.last to 0.
  n.next = &n;
  n.last = &n;
  z.next = &n;
  z.last = NULL;
  QueRem(&z);
  r += (n.last == &n) * 64;
  r += (n.next == &n) * 128;
  // and the entry's own pointers are left alone
  r += (z.next == &n) * 256;
  r += (z.last == NULL) * 512;
  // GUARD 2: next == 0, last valid. Unguarded, `e->last->next = e->next` sets n.next to 0.
  n.next = &n;
  n.last = &n;
  z.next = NULL;
  z.last = &n;
  QueRem(&z);
  r += (n.next == &n) * 1024;
  r += (n.last == &n) * 2048;
  // QueInsRev inserts BEFORE: into h -> a -> h it lands between a and h (the tail).
  QueInsRev(&b, &h);
  r += (h.last == &b) * 4096;
  r += (b.next == &h) * 8192;
  r += (b.last == &a) * 16384;
  r += (a.next == &b) * 32768;
  return r;
}
