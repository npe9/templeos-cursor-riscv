/* THE SYSTEM-OP GROUP: PUSHFD POPFD CLI STI PAUSE HLT INT.
 *
 * Seven statements HolyC accepts spelled as x86 opcodes. The reference lowers them to CSR
 * work on mstatus.MIE; the other arms use DAIF (arm64), CPSR (arm32), the SR's three-bit
 * interrupt PRIORITY LEVEL (m68k) and the native instructions (x86).
 *
 * WHAT THIS CASE CAN ACTUALLY CHECK, WHICH IS LESS THAN IT LOOKS.
 *
 * PUSHFD parks the interrupt-mask word on the MACHINE stack and POPFD pops it. Neither is
 * counted in the frontend's eval-stack depth -- the parked slot is invisible to it. So the
 * pair's BALANCE is observable, and that is what every row below reads, with SpProbe: a
 * callee's frame begins at whatever `sp` held at the call, so two probes taken at the same
 * eval depth are equal exactly when the stack came back to where it started.
 *
 * The parked VALUE is NOT CHECKED HERE. There is no DIRECT route to it -- HolyC has no
 * sp-reading IC, only IC_RBP, which reads the FRAME pointer, so source cannot name the
 * parked word's address. A scanning probe WAS TRIED and does not work: over a 24-slot
 * window the noise between two IDENTICAL calls is 3-4 slots and the CLI/STI signal is only
 * 2-4, and the mask bit's position and SENSE are per-arm anyway (MULTIARCH 3al). So two
 * mutations pass every gate in this tree: swapping a backend's CLI and STI cases, and a POPFD that pops its slot and never
 * writes the status register. They are named in
 * docs/MULTIARCH.md 3al and in each backend, so that the next reader does not have to
 * rediscover that these rows stop short of the interrupt state itself.
 *
 * HLT and INT have no row at all: `wfi`/`stop`/`hlt` would hang the harness and a breakpoint
 * trap has no agreed answer to print. Their bytes are pinned by the encoder catalog on three
 * arms and by nothing on x86, which has no catalog.
 *
 * WHY A STATEMENT INSIDE THE WINDOW IS THE INTERESTING SHAPE. IC_END_EXP unwinds the eval
 * stack from the FRAME POINTER (`sp = fp - frame`) whenever one is live. That restore knows
 * nothing about a parked flags slot and discards it -- so a PUSHFD, any ordinary statement,
 * then POPFD pops the wrong word and leaves `sp` one slot high. The reference has guarded
 * this since Spawn/TaskExe hit it (FnParksFlags); the guard now runs once in the neutral
 * walk so every arm gets it. Rows 0x0002 and up are what fail without it -- and note that
 * the FUNCTION STILL RETURNS THE RIGHT ANSWER, because IC_LEAVE restores sp from fp on the
 * way out. Only a probe that reads sp INSIDE the function can see the leak at all.
 *
 * WHAT THE GUARD COSTS, AND WHY ROWS 0x2000 AND UP EXIST. Withdrawing the frame size forces
 * IC_END_EXP down its EVAL-STACK COUNTER path for the WHOLE of every flag-parking function,
 * and each backend's comment on that path warns it "diverges from the real depth whenever a
 * branch skips a push". The 223 occurrences of this group in the REPL image sit in kernel
 * functions full of `&&`, so that is not a theoretical shape. main() parks flags, so every
 * row here is already on the counter path; the rows below are the ones with a push the
 * fall-through makes and a branch SKIPS. SkipRows() runs the same four on the FRAME path, so
 * a loss is attributable to one path rather than to the rows.
 *
 * Expected: 0xFFFF */

I64 SpProbe()
{
  I64 x;
  x = 0;
  return (I64)(&x);
}

I64 Adder(I64 n)
{
  return n + 1;
}

I64 g_hit;
I64 Zero() { return 0; }
I64 One()  { return 1; }
I64 Bump() { g_hit = g_hit + 1; return 1; }

/* The four branch-skip rows on the FRAME-POINTER path: this function parks nothing, so its
 * IC_END_EXP keeps the frame size. The twin of the rows main() runs on the counter path. */
I64 SkipRows()
{
  I64 r;
  I64 a;
  I64 b;
  I64 x;
  r = 0;
  a = SpProbe();
  x = Zero() && Bump();
  b = SpProbe();
  if (a == b) r |= 0x1;
  a = SpProbe();
  x = One() || Bump();
  b = SpProbe();
  if (a == b) r |= 0x2;
  a = SpProbe();
  x = One() ? Zero() : Bump();
  b = SpProbe();
  if (a == b) r |= 0x4;
  a = SpProbe();
  x = 1 < 2 < 3;
  b = SpProbe();
  if (a == b) r |= 0x8;
  return r;
}

/* A CALLEE THAT PARKS FLAGS ITSELF: its own window has a statement in it, so this function
 * is the row 0x0002 shape one frame down. */
I64 Parker(I64 n)
{
  I64 v;
  PUSHFD;
  CLI;
  v = n + 1;
  POPFD;
  return v;
}

I64 main()
{
  I64 r;
  I64 a;
  I64 b;
  I64 x;
  I64 y;
  I64 i;
  r = 0;
  x = 0;
  y = 0;

  /* 0x0001 — the bare pair. Nothing between the two, so no IC_END_EXP runs inside the
   * window and nothing can discard the park: this row passes even unguarded. */
  a = SpProbe();
  PUSHFD;
  POPFD;
  b = SpProbe();
  if (a == b) r |= 0x0001;

  /* 0x0002 — ONE ORDINARY STATEMENT inside the window, which is all it takes. */
  a = SpProbe();
  PUSHFD;
  x = Adder(1);
  POPFD;
  b = SpProbe();
  if (a == b) r |= 0x0002;
  if (x == 2)  r |= 0x0004;

  /* 0x0008 — a wider window: CLI and STI around three statements, one of them a call whose
   * value is dropped. STI is executed rather than merely encoded; every harness here boots
   * with interrupts masked and none programs a timer, so the window stays quiet. */
  a = SpProbe();
  PUSHFD;
  CLI;
  x = Adder(10);
  y = x + 1;
  Adder(99);
  STI;
  POPFD;
  b = SpProbe();
  if (a == b)  r |= 0x0008;
  if (x == 11) r |= 0x0010;
  if (y == 12) r |= 0x0020;

  /* 0x0040 — NESTED pairs. Two parks are live at once, so a lowering that tracked "is a
   * flags slot parked" as a flag rather than as stack depth comes apart here. */
  a = SpProbe();
  PUSHFD;
  PUSHFD;
  x = Adder(5);
  POPFD;
  POPFD;
  b = SpProbe();
  if (a == b) r |= 0x0040;

  /* 0x0080 — a pair inside a LOOP. A one-slot drift per iteration is 64 slots by the end,
   * which is 1 KiB on arm64; a drift too small for a single row to notice accumulates here
   * into something no rounding can hide. */
  a = SpProbe();
  i = 0;
  while (i < 64) {
    PUSHFD;
    x = Adder(i);
    POPFD;
    i = i + 1;
  }
  b = SpProbe();
  if (a == b)   r |= 0x0080;
  if (x == 64)  r |= 0x0100;

  /* 0x0200 — a CALLEE that parks flags. Its leak is repaired by its own IC_LEAVE, so this
   * row is about the value surviving, not the balance. */
  a = SpProbe();
  x = Parker(7);
  b = SpProbe();
  if (a == b) r |= 0x0200;
  if (x == 8) r |= 0x0400;

  /* 0x0800 — PAUSE on its own: it asserts only that control continues past it, which is
   * the whole of what a spin hint means to a differential. */
  PAUSE;
  r |= 0x0800;

  /* 0x1000 — a deep expression after all of it: the eval stack is intact, not merely the
   * machine stack. 2 + 3 * 4 - 5 = 9. */
  x = Adder(1) + Adder(2) * Adder(3) - Adder(4);
  if (x == 9) r |= 0x1000;

  /* 0x2000 — THE FOUR BRANCH-SKIP SHAPES, here on the COUNTER path, because main parks
   * flags. Each right-hand operand is skipped, so the fall-through path's push is never
   * made; a counter that assumed it was would unwind past the frame base. */
  g_hit = 0;
  y = 0;
  a = SpProbe();
  x = Zero() && Bump();
  b = SpProbe();
  if (a == b) y |= 0x1;
  a = SpProbe();
  x = One() || Bump();
  b = SpProbe();
  if (a == b) y |= 0x2;
  a = SpProbe();
  x = One() ? Zero() : Bump();
  b = SpProbe();
  if (a == b) y |= 0x4;
  a = SpProbe();
  x = 1 < 2 < 3;
  b = SpProbe();
  if (a == b) y |= 0x8;
  if (y == 0xF) r |= 0x2000;

  /* 0x4000 — the same four on the FRAME path, so a loss above is attributable to the path
   * and not to the rows. */
  if (SkipRows() == 0xF) r |= 0x4000;

  /* 0x8000 — and the skips really were taken, or the rows above asserted nothing. */
  if (g_hit == 0) r |= 0x8000;

  return r;
}
