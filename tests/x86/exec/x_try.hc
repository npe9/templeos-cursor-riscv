// try{} catch{} and throw() -- THE THREE ICs THAT UNWIND, on every arm at once.
//
// rv64 lowers these to no new instruction: IC_TRY_ENTER writes a four-field context record
// {prev, sp, fp, catch_pc} through the address IC_LEA just put in ACC and publishes it as
// __try_top; IC_TRY_LEAVE pops __try_top back to prev; IC_THROW stores the code, then loads
// the record, restores sp and fp from it and jumps to catch_pc. So every arm needs only loads,
// stores, a compare-and-branch and a NON-LINKING indirect jump.
//
// WHY RESTORING ONLY sp AND fp IS ENOUGH, and why that is incidental rather than designed:
// register promotion (host/compiler.c, the `lowers_reg_local` pass) bails out of any function
// that takes the address of a frame slot, and a try ALWAYS does -- the context record is a
// local, reached by IC_LEA. On top of that the four arms answer `lowers_reg_local` 0, so no
// callee-saved register ever holds a live local on them. Neither fact is stated at the throw,
// so an arm that starts promoting must revisit this file.
//
// A fully passing run returns 0xFFFFF.
//
// EVERY WRONG PATH HAS ITS OWN BIT, at 0x100000 and above, which the expected value leaves
// clear. A lowering that unwinds to a STALE handler therefore produces a value that is wrong
// in a way that names the mistake, instead of merely missing a bit -- the difference between
// "0xFFFFE, something in the first row failed" and "0x1FFFFF, the handler we had already left
// ran as well".
//
// IC_THROW MAKES TWO STORES THAT ARE THE SAME CELL UNTIL YOU SEPARATE THEM. It writes the
// code to the planted __task block AND through Fs->except_ch; kernel-free those are one
// address -- except_ch is __task's first field and the entry chunk emits Fs = &__task -- so
// each store repairs whatever half the other dropped and no early row can tell them apart.
// The last row separates both: it keeps a handle on __task (t0 = Fs, taken BEFORE Fs moves),
// repoints Fs at a local CTask, and reads the code back through each pointer. With Fs at ct,
// only the Fs store can write ct and only the __task store can write *t0.
//
// I FIRST WROTE THAT THE __task STORE WAS UNOBSERVABLE KERNEL-FREE and that no control aimed
// at it could ever fire. That was wrong, and it was wrong in the direction that costs
// coverage: nothing stops a fixture from keeping the pointer Fs already holds. The claim was
// published and is corrected here; the two bits it talked me out of are 0x20000 and 0x40000.
//
// The Fs store is still the one that MATTERS, and
// tests/exec/cases/e_throw_fs_except_ch.hc is why -- storing to __task alone is what left a
// HiFive Unmatched printing silence for a missing Print argument.

I64 Deep1(I64 n);
I64 Deep2(I64 n);
I64 Thrower();
I64 SpProbe();

I64 main()
{
  I64 r = 0;
  I64 tc;
  I64 code;
  I64 guard = 0;
  I64 keep;
  I64 aborted;
  I64 deep;
  I64 mid;
  I64 a;
  I64 b;
  CTask ct;
  CTask *t0;

  // ── the code itself, both halves ───────────────────────────────────────────────────────
  // 'ABCDEFGH' is eight chars, so its two 32-bit halves DIFFER (0x48474645 / 0x44434241).
  // They are read SEPARATELY on purpose: `Fs->except_ch == 'ABCDEFGH'` passes if the store
  // and the load drop the same half, which on the two arms that carry an I64 as a register
  // pair is exactly the mistake to expect.
  try { throw('ABCDEFGH'); } catch {
    code = Fs->except_ch;
    if ((code >> 32) == 0x48474645)        r |= 0x0001;
    if ((code & 0xFFFFFFFF) == 0x44434241) r |= 0x0002;
  }

  // ── the frame pointer: a throw two frames down ─────────────────────────────────────────
  // Deep2 throws, so two frames are discarded at once. Reading a local of THIS frame in the
  // catch is what proves fp came back; without it `keep` is read off whatever frame the
  // throw happened in.
  keep = 0x5A;
  try { Deep1(3); } catch { if (keep == 0x5A) r |= 0x0004; }
  r |= 0x0008;                                  // and control continues past the catch

  // ── the stack pointer: a throw with eval-stack items pending ───────────────────────────
  // `aborted = 0x11 + Thrower()` leaves the 0x11 on the eval stack and then throws from
  // inside the call. If sp is not restored the eval stack keeps that slot for the rest of
  // the function, so the deep expression below lands on the wrong slots.
  aborted = 0;
  try { aborted = 0x11 + Thrower(); } catch { r |= 0x0010; }
  if (aborted == 0)                            r |= 0x0020;   // the assignment never ran
  deep = ((1 + 2) * (3 + 4)) + ((5 + 6) * (7 + 8)) + ((2 + 3) * (4 + 5));
  if (deep == 231)                             r |= 0x0040;   // 3*7 + 11*15 + 5*9 = 21+165+45

  // ── IC_TRY_LEAVE: a try that COMPLETES must stop being the handler ─────────────────────
  // The inner try does not throw, so its TRY_LEAVE pops the record. The throw after it must
  // reach the OUTER catch. An arm that forgets to pop sends it to the inner catch instead,
  // which is still "a catch ran" -- hence the 0x100000 marker rather than a missing bit.
  try {
    try { r |= 0x0080; } catch { r |= 0x100000; }
    throw('Out');
  } catch { r |= 0x0100; }

  // ── a throw from inside a catch ────────────────────────────────────────────────────────
  // The inner catch rethrows; that must reach the OUTER handler, which means IC_THROW pops
  // the record it is unwinding past. `guard` is bounded so a lowering that loops back into
  // the same handler terminates with a wrong value instead of hanging.
  try {
    try { throw('In'); } catch { guard++; if (guard < 5) throw('Again'); }
    r |= 0x200000;                               // reached only if the rethrow vanished
  } catch { if (guard == 1) r |= 0x0200; }
  if (guard == 1)                              r |= 0x0400;

  // ── three deep: the MIDDLE handler, then the OUTERMOST ─────────────────────────────────
  // Three records on the stack at once, and two throws at DIFFERENT depths. The innermost try
  // completes first, so at `throw('Mid')` the middle handler is innermost-active and the one
  // that must run; then `throw('Last')` has to find the OUTER one. An arm whose TRY_LEAVE
  // leaves the inner record on top sends the first throw to the inner catch (0x400000).
  //
  // THE SECOND THROW IS GUARDED, and it has to be. An arm whose THROW fails to pop the record
  // it unwound past sends `throw('Last')` back into the middle catch -- which falls through to
  // that same throw, so the unguarded form is an INFINITE LOOP rather than a wrong answer. A
  // hang is a worse failure than a bad value: it reads as a timeout, which is also what a
  // broken emulator looks like. `mid == 1` bounds it to one extra pass, exactly as `guard < 5`
  // does in the row above.
  mid = 0;
  try {
    try {
      try { r |= 0x1000; } catch { r |= 0x400000; }   // completes; its catch must NOT run
      throw('Mid');
    } catch { mid++; }
    if (mid == 1) throw('Last');
  } catch { if (mid == 1) r |= 0x0800; }
  if (mid == 1)                                r |= 0x2000;

  // ── Fs repointed at a local CTask ──────────────────────────────────────────────────────
  // Kernel-free, `except_ch` IS the planted __task block's first field and the entry chunk
  // sets Fs = &__task, so both of IC_THROW's stores hit ONE cell and no row above can tell
  // them apart. Pointing Fs at a local separates them, and BOTH HALVES are read back here for
  // the same reason the first row reads them separately -- these two bits are the only place
  // in the file where a dropped half of the Fs store, the one a HolyC catcher actually reads,
  // is not repaired by the __task store landing on the same address.
  ct.except_ch = 0;
  t0 = Fs;                                     // &__task, kept BEFORE Fs is repointed
  t0->except_ch = 0;
  Fs = &ct;
  try { throw('IJKLMNOP'); } catch {
    code = ct.except_ch;                       // only the Fs store can have written this
    if ((code & 0xFFFFFFFF) == 0x4C4B4A49)     r |= 0x4000;
    if ((code >> 32)        == 0x504F4E4D)     r |= 0x10000;
    tc = t0->except_ch;                        // and only the __task store can have written THIS
    if ((tc & 0xFFFFFFFF) == 0x4C4B4A49)       r |= 0x20000;
    if ((tc >> 32)        == 0x504F4E4D)       r |= 0x40000;
  }

  // -- sp MUST COME BACK, and A LEAK IS A DIFFERENCE IN sp, so READ sp -------------------
  // A throw that does not restore sp -- or that reaches its handler with a CALL instead of a
  // jump, leaving a return address pushed -- leaks a few bytes per unwind and is otherwise
  // HARMLESS: the eval stack stays self-consistent at a constant offset, every local is
  // reached through fp, and so every expression after the catch still computes the right
  // answer. That is MEASURED. Three controls (a32-unw-no-sp-restore, x86-unw-jmp-is-call,
  // k-unw-jmp-is-jsr) each break exactly that, and all three PASSED every throw above.
  //
  // THE FIRST ATTEMPT AT A FIX WAS WRONG AND IS WORTH RECORDING. It threw 4096 times, meaning
  // to exhaust the stack. It did not fire, because NONE OF THESE FOUR IMAGES HAS A GUARD PAGE:
  // the stack is a `.space 16384` in .bss and what lies below it is more RAM. m68k's drift of
  // 4 bytes per `jsr` landed 16 KiB down, exactly on the trap stack, and nothing ever read it.
  // Scaling the count only moves the scribble into the harness's own .text, which corrupts the
  // thing doing the printing and can hang instead of answering -- a worse failure than a wrong
  // value, because a hang is indistinguishable from a broken emulator.
  //
  // So read sp directly. A callee's frame is placed at whatever sp held at the call, so the
  // address of a local inside one IS a reading of sp, and one leaked unwind is enough: no
  // iteration count, no dependence on what happens to sit below the stack. Only the EQUALITY
  // reaches the oracle line, so the per-arm addresses themselves never enter the comparison.
  a = SpProbe();
  try { Thrower(); } catch { }                 // FROM A CALLEE: a frame is discarded
  b = SpProbe();
  if (a == b)                                  r |= 0x8000;

  // THE SAME PROBE AROUND AN IN-FRAME THROW, which is here to MEASURE the sentence above
  // rather than let it stand as reasoning. Nothing is discarded by this one: the code is
  // pushed and IC_THROW pops it, so sp at the throw already equals the sp the record saved,
  // and a lowering that never restores sp leaks NOTHING here. A lowering that reaches its
  // handler with a CALL still pushes a return address, so it leaks here too. The two rows
  // therefore separate the two faults, and the control predictions say which bit each loses.
  a = SpProbe();
  try { throw('InFrame'); } catch { }
  b = SpProbe();
  if (a == b)                                  r |= 0x80000;

  return r;
}

I64 Deep1(I64 n) { return Deep2(n + 1); }
I64 Deep2(I64 n) { throw('Deep'); return n; }
I64 Thrower()    { throw('Ev');   return 1; }

/* A READING OF sp, spelled portably. The frame of a called function begins at whatever sp held
 * when it was called, so the address of one of its locals moves exactly as sp does. Returning
 * it is a dangling pointer the moment this returns, which is fine: nothing dereferences it,
 * the two readings are only ever compared with each other. */
I64 SpProbe()    { I64 x; x = 0; return (I64)(&x); }
