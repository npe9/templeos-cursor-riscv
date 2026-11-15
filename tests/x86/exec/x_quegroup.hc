// The Que group as portable HolyC, on every arm: QueInit, QueIns, QueInsRev, QueRem
// (MULTIARCH 3ax). One source, five arms, compared against rv64.
//
// ROWS 0x01..0x20 ARE THE LAYOUT PREMISE, not padding. The bodies are spelled `I64 *` with
// slots [0] and [1] because this file includes KUtilsPortable alone and so cannot name `CQue`
// (Kernel/KernelA.HH). That spelling IS CQue's layout only while a pointer is 8 bytes and the
// two members sit at 0 and 8 -- on the 32-bit arms too. HolyC keeps 8-byte pointers everywhere,
// but that is a property worth a row rather than a comment: if it ever stops holding on rv32 or
// arm32, these rows say so instead of the queue quietly describing a different structure.
//
// A CLASS POINTER IS WHAT THE KERNEL PASSES, so that is what this case passes. KernelB.HH:65-72
// declares all six parameters `CQue *`, and the kernel hands them two shapes: a real CQue
// pointer (`QueInit(res)` in QueCopy) and the ADDRESS of a next/last pair embedded in a larger
// class -- `QueInit(&ctrl->next_waiting)` from `JobCtrlInit(CJobCtrl *ctrl)`, where CJobCtrl
// declares `CJob *next_waiting,*last_waiting`, a pair not even typed as its container.
// HolyC casts relabel, so passing `CQ *` into this file's `I64 *` parameter is that same
// relabelling in the other direction -- the `I64 *` spelling is forced by the include rule
// above, not by the call sites.
// The class below is spelled the way KernelA.HH spells CQue, comma declarator included.
//
// TWO NON-HEAD NODES MINIMUM, AND WALK ORDER. In a ring of head plus one node `next == last`
// everywhere, so swapped slots and QueIns-implemented-as-QueInsRev both pass. That is not
// hypothetical here: e_kernel_queue.hc's header records the two having been swapped in this
// port's runtime, "masked whenever only one item is queued, e.g. a lone keydev sink".
//
// ROWS 0x1000000 UP ARE QueRem's GUARD, which the assembly had and which the C runtime and
// BOTH guest lowerings omit -- carried as a pure conversion, pinned at e_native_que.hc = 0xFFFF
// against the assembly before deletion. Each guard is observed on a real NEIGHBOUR, never by
// "it did not trap": unguarded code writes the neighbour's field through the entry, and a store
// to address 0 need not fault on m68k or arm32.
#include "/Kernel/KUtilsPortable"

class CQ
{
  CQ *next, *last;
  I64 v;
};

I64 iopaque(I64 v)
{
  return v;
}

I64 walk(CQ *head)
{
  I64 s = 0;
  CQ *p = head->next;
  while (p != head) {
    s = s * 10 + p->v;
    p = p->next;
  }
  return s;
}

I64 main()
{
  CQ h, a, b, c;
  CQ z, n;
  I64 r = 0;

  if (sizeof(U8 *) == 8)
    r = r | 0x0000001;
  if (sizeof(CQ *) == 8)
    r = r | 0x0000002;
  if (offset(CQ.next) == 0)
    r = r | 0x0000004;
  if (offset(CQ.last) == 8)
    r = r | 0x0000008;
  if (offset(CQ.v) == 16)
    r = r | 0x0000010;
  if (sizeof(CQ) == 24)
    r = r | 0x0000020;

  a.v = iopaque(1);
  b.v = iopaque(2);
  c.v = iopaque(3);

  QueInit(&h);
  if (h.next == &h)
    r = r | 0x0000040;
  if (h.last == &h)
    r = r | 0x0000080;

  QueIns(&a, &h);
  // h <-> a
  if (h.next == &a)
    r = r | 0x0000100;
  if (a.next == &h)
    r = r | 0x0000200;
  if (a.last == &h)
    r = r | 0x0000400;
  if (h.last == &a)
    r = r | 0x0000800;

  QueIns(&b, &h);
  // AFTER head: h -> b -> a -> h
  if (h.next == &b)
    r = r | 0x0001000;
  if (b.next == &a)
    r = r | 0x0002000;
  if (a.last == &b)
    r = r | 0x0004000;
  if (h.last == &a)
    r = r | 0x0008000;
  if (walk(&h) == 21)
    r = r | 0x0010000;

  QueInsRev(&c, &h);
  // BEFORE head, i.e. the tail: h -> b -> a -> c -> h
  if (h.last == &c)
    r = r | 0x0020000;
  if (c.next == &h)
    r = r | 0x0040000;
  if (c.last == &a)
    r = r | 0x0080000;
  if (walk(&h) == 213)
    r = r | 0x0100000;

  QueRem(&b);
  // h -> a -> c -> h
  if (walk(&h) == 13)
    r = r | 0x0200000;
  if (h.next == &a)
    r = r | 0x0400000;
  if (a.last == &h)
    r = r | 0x0800000;

  // GUARD 1: last == 0, next valid. Unguarded, `e->next->last = e->last` sets n.last to 0.
  n.next = &n;
  n.last = &n;
  z.next = &n;
  z.last = NULL;
  QueRem(&z);
  if (n.last == &n)
    r = r | 0x1000000;
  if (z.next == &n && z.last == NULL)
    r = r | 0x2000000;

  // GUARD 2: next == 0, last valid. Unguarded, `e->last->next = e->next` sets n.next to 0.
  n.next = &n;
  n.last = &n;
  z.next = NULL;
  z.last = &n;
  QueRem(&z);
  if (n.next == &n)
    r = r | 0x4000000;
  if (n.last == &n)
    r = r | 0x8000000;

  return r;
}
