// UNREACHABLE CODE after a `return`, a `break` and a `goto`: it must compile to nothing that runs,
// and must not take the reachable code with it.
//
// The host drops IC after an unconditional jump up to the next label (compiler.c
// IcOptDeadAfterJmp) by unlinking the range through each IC's ->last back-link. Fourteen
// hand-linked ICs in parser.c (ICNew leaves ->last NULL) had none, and a NULL back-link reads as
// "this is the list head": the unlink set ic_head past the dead range and dropped the whole
// function before it, prologue included. `I64 main(){return 4; return g_x == 2;}` compiled main
// to its bare epilogue, which restored sp from a garbage frame pointer and returned to 0.
// IcUnlinkRange now refuses a NULL back-link that is not the head (internal error, exit 3).
//
// Each function's dead tail uses a different hand-linked IC: a global's auto-deref, a local
// array of pointers, a struct copy, an assignment through a call.
//
// Expected: 0xF
class Pt
{
  I64 x, y;
};
I64 g_x = 2;
Pt g_a, g_b;

I64 DeadGlobal()
{
  return 4;
  return g_x == 2;
}

I64 DeadLocalArr()
{
  U8 *l_p[2];
  l_p[0] = "a";
  return 5;
  return **l_p == 'a';
}

I64 DeadStructCopy()
{
  g_a.x = 6;
  return g_a.x;
  g_b = g_a;
  return 0;
}

I64 DeadInLoop()
{
  I64 i, n = 0;
  for (i = 0; i < 10; i++) {
    n += i;
    if (i == 3)
      break;
    continue;
    g_x = g_x == 2;
  }
  return n;
}

I64 main()
{
  I64 r = 0;
  if (DeadGlobal == 4)
    r |= 1;
  if (DeadLocalArr == 5)
    r |= 2;
  if (DeadStructCopy == 6 && g_b.x == 0)
    r |= 4;
  if (DeadInLoop == 6 && g_x == 2)
    r |= 8;
  return r;
}
