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
 * THE PARKED VALUE IS CHECKED TOO, by rows 0x10000, 0x20000 and 0x40000. There is no DIRECT
 * route to it -- HolyC has no sp-reading IC, only IC_RBP, which reads the FRAME pointer, so
 * source cannot name the parked word's address -- but SpProbe sits a FIXED distance below the
 * park, so a window above the probe can be compared across snapshots. FlagTrack takes FOUR
 * from ONE call site (entry, after CLI, after STI, after CLI again) and counts slots rather
 * than naming an index, which is what makes it portable: DAIF is a MASK where mstatus.MIE is
 * an ENABLE, and m68k's is a three-bit LEVEL.
 *
 * An earlier version of this comment said a scanning probe had been tried and did not work,
 * quoting a 3-4 slot noise floor against a 2-4 slot signal. That probe used two buffers, two
 * call sites and read-loop temporaries holding buffer-derived addresses, which is three
 * independent sources of per-call variation -- it measured its own confounds. With one call
 * site and one buffer the signal is a single isolated slot (MULTIARCH 3al has the indices).
 *
 * WHAT IS KNOWN TO PASS ANYWAY -- a list, because a COUNT of these has been wrong five times
 * and the next reader should not have to trust one:
 *
 *   - HLT, INT and PAUSE have no value row at all (see below), so a dead PAUSE, or HLT and
 *     INT swapped for each other, pass. Their bytes are pinned by the encoder catalog on
 *     three arms and by nothing on x86.
 *   - A CLI/STI pair that consistently masks the WRONG bit -- arm64 `daifset/daifclr #1`
 *     (FIQ) rather than `#2` (IRQ), say. The rows compare snapshots against each other, so
 *     any bit that is masked at entry and toggled consistently scores exactly as the right
 *     one does. NOT MEASURED; stated as expected, which is the honest register for it.
 *   - And the one with a measured reason: a POPFD that pops its slot and never
 * writes the status register. Catching it needs snapshots from DIFFERENT code paths, and on
 * arm32, x86 and m68k the CONDITION flags share the word with the interrupt bit, so the mask
 * that isolates it is per-arm. It is named in docs/MULTIARCH.md 3al and in each backend, so
 * that the next reader does not have to rediscover where these rows stop.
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
 * AND THE MASK WORD ITSELF IS READABLE AFTER ALL (rows 0x10000/0x20000/0x40000). Source cannot NAME
 * the parked word's address, but SpProbe() sits a FIXED distance below it -- fixed because it
 * is the same call from the same place -- so a window above the probe can be compared across
 * snapshots. Take FOUR from ONE call site: entry, after CLI, after STI, after CLI again. A
 * slot that tracks the interrupt mask satisfies `entry == afterCLI && entry != afterSTI`,
 * which names no bit index and no per-arm layout. Exactly one slot does, on every arm; none
 * satisfies the reverse. That closes the CLI/STI-swap blind spot this fixture used to
 * disclaim, and it doubles as proof that every harness enters with interrupts MASKED.
 *
 * THE FOURTH SNAPSHOT EXISTS BECAUSE THE FIRST THREE PASS A CLI THAT DOES NOTHING. Entering
 * MASKED is what the first two rows prove, and it is also what makes CLI idempotent there:
 * `entry == afterCLI` holds for a CLI lowered to nothing exactly as it does for a working
 * one, so the count stays 1. Only re-masking from the UNMASKED state demands the instruction
 * have an effect, which is row 0x40000's job -- and the a64-/x86-sys-cli-noop controls fail
 * that row alone, confirming it is the only one that asks.
 *
 * AND EVERY SNAPSHOT MUST SEE THE SAME CONDITION FLAGS, which is why the loop ends with the
 * `g_zero == 0` compare above. The last compare used to be `if (i == 2)`, true at exactly the
 * STI snapshot -- and since the condition flags share the parked word with the interrupt bit
 * on arm32, x86 and m68k, the rows could have been reporting the loop rather than STI. The
 * a32-/k-sys-sti-noop controls settle it: a dead STI gives 0x2FFFF, so rows 0x10000 and
 * 0x40000 BOTH lose their signal when STI is removed. Had the loop's compare been moving that
 * slot, removing STI would have left it moving and row 0x10000 would have SURVIVED. (0x2FFFF
 * is also what all-snapshots-equal scores, since 0x20000 asks for a count of ZERO -- which is
 * why the discriminator is row 0x10000 surviving or not, and not some third value.)
 *
 * WHAT IS STILL NOT CHECKED, AND NOW FOR A MEASURED REASON. A POPFD that pops its slot and
 * never writes the status register has no row, because detecting it means comparing
 * snapshots taken from DIFFERENT code paths -- and on three of the five arms the condition
 * flags ride in the same word as the interrupt bit (arm32's NZCV in CPSR, x86's ZF/CF in
 * RFLAGS, m68k's CCR in SR), so the slots differ for reasons that have nothing to do with the
 * restore. Isolating the bit needs a mask, and the mask is per-arm: 0xFF suffices for rv64
 * (MIE bit 3), arm32 and arm64 (I bit 7), but x86's IF is bit 9 and m68k's IPL is bits 10..8.
 * Measured: with no mask arm32 reports the restore as broken; with 0xFF arm32 and arm64 pass
 * and x86 and m68k report it broken. A single reference cannot state a per-arm answer, which
 * is the limit docs/MULTIARCH.md 3u already names.
 *
 * Expected: 0x7FFFF */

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
I64 g_win[24];
I64 g_e[24];
I64 g_a[24];
I64 g_b[24];
I64 g_d[24];

/* The last FLAG-SETTING operation before every snapshot, made identical on every iteration.
 * Without it the last compare is `if (i == 2)`, whose outcome differs at exactly the STI
 * snapshot -- and on arm32, x86 and m68k the CONDITION flags share the parked word with the
 * interrupt bit, so the row would report a difference that the compare, not STI, produced.
 * g_zero is a global and HolyC re-loads a global on every reference, so this is a real
 * load-and-compare at runtime rather than a folded constant.
 *
 * A COMPARE IS NOT ENOUGH ON m68k: its X (extend) flag is set only by ARITHMETIC, never by
 * cmp, tst or move, so it carried in from whichever add or subtract ran last -- and that
 * differed at the fourth snapshot. Measured on the guest compiler's m68k code, the parked SR
 * read 0x2714 / 0x2714 / 0x2014 / 0x2704 (entry, CLI, STI, CLI again): the IPL right every
 * time, X lost at the last, so row 0x40000 failed on a flag CLI never touches. Hence the
 * `g_sink = g_zero + 1` after the compare: an add with the same operands on every pass, which
 * leaves X (and every arm's carry) the same before each Snap(). */
I64 g_zero;
I64 g_sink;

/* Copies the 24 slots above the probe. No parameters, so every call is identical code with
 * an identical return address -- the caller has already chosen the interrupt state, and this
 * PUSHFD parks whatever it chose. */
I64 Snap()
{
  I64 p;
  I64 i;
  PUSHFD;
  p = SpProbe();
  i = 0;
  while (i < 24) {
    g_win[i] = *(I64 *)(p + i * 8);
    i = i + 1;
  }
  POPFD;
  return p;
}

/* Three snapshots from ONE call site. Returns (c1 << 8) | c2, where c1 counts the slots that
 * track the mask and c2 the slots that track it backwards. The loop's own variables change on
 * every pass, so they differ in BOTH comparisons and fall out of either count. */
I64 FlagTrack()
{
  I64 i;
  I64 j;
  I64 *dst;
  I64 c1;
  I64 c2;
  I64 c3;
  PUSHFD;
  g_zero = 0;
  i = 0;
  while (i < 4) {
    if (i == 1) {
      CLI;
    }
    if (i == 2) {
      STI;
    }
    if (i == 3) {
      CLI;
    }
    if (g_zero == 0) {
      g_sink = 1;
    }
    g_sink = g_zero + 1;
    Snap();
    if (i == 0) {
      dst = g_e;
    }
    if (i == 1) {
      dst = g_a;
    }
    if (i == 2) {
      dst = g_b;
    }
    if (i == 3) {
      dst = g_d;
    }
    j = 0;
    while (j < 24) {
      dst[j] = g_win[j];
      j = j + 1;
    }
    i = i + 1;
  }
  POPFD;
  c1 = 0;
  c2 = 0;
  c3 = 0;
  j = 0;
  while (j < 24) {
    if (g_e[j] == g_a[j] && g_e[j] != g_b[j]) c1 = c1 + 1;
    if (g_e[j] == g_b[j] && g_e[j] != g_a[j]) c2 = c2 + 1;
    if (g_e[j] == g_d[j] && g_e[j] != g_b[j]) c3 = c3 + 1;
    j = j + 1;
  }
  return (c1 << 16) | (c2 << 8) | c3;
}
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

  /* 0x10000 — EXACTLY ONE slot tracks the interrupt mask: equal to the entry snapshot after
   * CLI, different after STI. Swap a backend's CLI and STI cases and this becomes zero while
   * 0x20000's count becomes one, so the pair catches the swap without naming a bit.
   * 0x20000 — and nothing tracks it backwards.
   * 0x40000 — and a SECOND CLI, after the STI, puts that slot back where it started. The
   * first two rows alone do NOT need CLI to do anything: the harness enters MASKED, so a CLI
   * that is a no-op leaves the entry snapshot equal to the post-CLI one exactly as a working
   * one does, and the pair stays 1/0. Only re-masking from the UNMASKED state demands that
   * the instruction have an effect. */
  x = FlagTrack();
  if ((x >> 16) == 1)         r |= 0x10000;
  if (((x >> 8) & 0xFF) == 0) r |= 0x20000;
  if ((x & 0xFF) == 1)        r |= 0x40000;

  return r;
}
