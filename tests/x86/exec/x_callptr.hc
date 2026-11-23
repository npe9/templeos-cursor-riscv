// Call, ONE BODY PER ISA.
//
// Call(code) calls a code pointer with no arguments and returns its I64 result; NULL returns 0
// without calling. The kernel enters a freshly loaded module and runs just-compiled code through
// it (KLoad.HC, KTask.HC). This case includes the CURRENT target's Kernel/Arch/<isa>/ArchCall.HC,
// so every arm runs its own body: RISC-V's assembly, the other four arms' raw bytes.
//
// The results are wide and negative on purpose: the pair arms (arm32 r0:r1, m68k d0:d1) return
// the callee's pair unchanged, and a body that dropped or zeroed a half fails a row. The callee
// writes a global, so a row also sees that the call HAPPENED, and the NULL row sees it did not.
//
// What it CANNOT see: instruction-cache coherence. The callees are compiled code, not bytes this
// case writes, and QEMU models no caches.
//
// A fully passing run returns 0x7F.
// The kernel's own prototype, in scope BEFORE the body as it is in the image (KernelB.HH comes
// first in Kernel_RV.PRJ): the calls below are then made with a typed U8* argument, the shape
// KLoad/KTask use. Without it this case called Call untyped, which proves nothing about where the
// image's argument arrives.
_extern _CALL I64 Call(U8 *machine_code);
#include "/Kernel/Arch/Target/ArchCall"
I64 g_hits;
I64 Wide()
{
  g_hits = g_hits + 1;
  return 0x123456789A;
}

I64 Neg()
{
  g_hits = g_hits + 0x10;
  return -0x76543210FEDC;
}

I64 Deep()
{
  // A frame of its own and a nested call through Call, so Call's own saves are exercised
  I64 buf[64], i, s = 0;
  for (i = 0; i < 64; i++)
    buf[i] = i;
  for (i = 0; i < 64; i++)
    s = s + buf[i];
  return s + Call(&Wide);
}

I64 main()
{
  I64 n = 0, r;
  g_hits = 0;
  // 0x01 the result comes back whole, and 0x02 the callee ran once
  r = Call(&Wide);
  n = n + (r == 0x123456789A) * 0x01;
  n = n + (g_hits == 1) * 0x02;
  // 0x04 a negative result keeps its high half
  r = Call(&Neg);
  n = n + (r == -0x76543210FEDC) * 0x04;
  n = n + (g_hits == 0x11) * 0x08;
  // 0x10 NULL returns 0 and 0x20 calls nothing
  r = Call(NULL);
  n = n + (r == 0) * 0x10;
  n = n + (g_hits == 0x11) * 0x20;
  // 0x40 nested: a callee with a frame that itself goes through Call
  r = Call(&Deep);
  n = n + (r == 2016 + 0x123456789A && g_hits == 0x12) * 0x40;
  return n;
}
