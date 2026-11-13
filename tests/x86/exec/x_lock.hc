/* THE HolyC `lock` STATEMENT: IC_LOCK_ENTER / IC_LOCK_LEAVE on five arms.
 *
 * `lock stmt;` and `lock {…}` wrap the statement in a spin acquire and a release of ONE
 * word, whose address this target's descriptor carries as `stmt_lock_addr` and plants here
 * as the constant STMT_LOCK_ADDR (host/backend/target.h says at length why it is an address
 * and not a planted global: the compiler lays planted globals out in EVERY UNIT, so
 * `__stmt_lock` would be one lock per unit and per JIT eval, and every single-unit test --
 * including this one -- would still pass).
 *
 * WHY THIS CASE IS WORTH HAVING, unlike most of the system group: the lock word has an
 * address, so portable source can READ it. Rows 0x002/0x010/0x040 read it from INSIDE a
 * locked region and 0x004/0x020/0x080 read it after, which is a direct observation of the
 * instruction's effect rather than an inference from a balance.
 *
 * EVERY BYTE, NEVER A WORD. LockWord() ORs the eight bytes at the address one U8 at a time.
 * That is not fastidiousness -- it is the only read that means the same thing on all five
 * arms, because they do not agree on which bytes a taken lock occupies:
 *
 *   rv64/rv32  amoswap.d / amoswap.w  writes 1 into the low 8 (or 4) bytes
 *   x86-64     lock xchgq             writes 1 into all 8
 *   arm64      stlxr (64-bit)         writes 1 into all 8
 *   arm32      strex (32-bit)         writes 1 into the low 4 -- the only width it has
 *   m68k       tas                    sets BIT 7 OF ONE BYTE, and the arm is BIG-ENDIAN,
 *                                     so the cell reads 0x8000000000000000
 *
 * An `== 1` row would therefore be right on three arms and wrong on two, and an I64 read
 * would additionally depend on how each ILP32 arm halves a 64-bit load. A byte OR depends on
 * neither. The rows ask "taken" and "clear", which is what the statement promises.
 *
 * EVERY ACQUIRE AFTER THE FIRST IS GUARDED by `if (LockWord() == 0)`. With IC_LOCK_LEAVE
 * lowered to nothing the word stays taken, and an unguarded second ENTER would spin
 * forever: the run would fail as a harness TIMEOUT, which says "something hung" and not
 * which row. Guarded, a dead LEAVE fails rows 0x004 and up as VALUES.
 *
 * WHAT THESE ROWS CANNOT SEE, as a list rather than a count:
 *
 *   - WHETHER THE ACQUIRE IS ATOMIC. The harness is single-hart. An ENTER that is a plain
 *     store of 1, with no exchange and no retry loop, passes every row here, and so does one
 *     that omits the acquire/release barriers. The bytes are pinned instead by the encoder
 *     catalog on arm32, arm64 and m68k; x86 has no catalog, so on x86 nothing pins them.
 *   - MUTUAL EXCLUSION ACROSS UNITS. One unit is compiled, so a per-unit lock word -- the
 *     defect that keeps this a fixed address -- is invisible here by construction.
 *   - THE OTHER TWO EMITTERS OF `lock` IN THIS TREE. bootstrap/holy_rt.h's HolyLock() spins
 *     on the same word for the C-runtime path (published as the runtime import `Lock`), and
 *     the GUEST compiler does something else entirely: Compiler/PrsLib.HC sets ICF_LOCK and
 *     only the x86 backends (BackA/BackB/BackC.HC) consume it, as an x86 LOCK PREFIX, which
 *     is TempleOS's own semantics. No *_RV backend reads ICF_LOCK at all, so guest-compiled
 *     `lock` on RISC-V is silently dropped. Neither is exercised from here.
 *   - SELF-DEADLOCK. One global word means a nested `lock`, or a `lock` in an interrupt
 *     handler that interrupted a locked region (Demo/Lectures/PCIInterrupts.HC does exactly
 *     that), deadlocks. That is inherent to substituting one spinlock for a per-access
 *     prefix; no row here nests, so no row here can see it.
 *
 * Expected: 0x1FF */

I64 g_body;
I64 g_held3;
I64 g_loops;

/* The lock word, read as eight independent BYTES: 1 if any is set, 0 if all are clear.
 * A byte load has no endianness and no width question (see the header). */
I64 LockWord()
{
  I64 i;
  I64 v;
  U8 *p;
  p = (U8 *)STMT_LOCK_ADDR;
  v = 0;
  i = 0;
  while (i < 8) {
    if (p[i])
      v = 1;
    i = i + 1;
  }
  return v;
}

U0 LockClear()
{
  I64 i;
  U8 *p;
  p = (U8 *)STMT_LOCK_ADDR;
  i = 0;
  while (i < 8) {
    p[i] = 0;
    i = i + 1;
  }
}

I64 main()
{
  I64 r;
  I64 held;
  I64 after;
  I64 held2;
  I64 n;
  r = 0;

  /* The harness does not zero this word for us -- QEMU's RAM happens to start clear, which
   * is a property of the emulator and not of the program. Clear it so row 0x001 reports the
   * fixture's own state rather than the machine's. */
  LockClear();

  /* 0x001 — the word is clear before any `lock`. */
  if (LockWord() == 0)
    r |= 0x001;

  /* 0x002 — inside a locked block the word is TAKEN.
   * 0x004 — and after the block it is clear again.
   * 0x008 — and the block's body actually ran, or the two rows above describe an empty
   *         region and assert nothing about a statement being wrapped. */
  held = 0;
  g_body = 0;
  lock {
    held = LockWord();
    g_body = 7;
  }
  after = LockWord();
  if (held != 0)
    r |= 0x002;
  if (after == 0)
    r |= 0x004;
  if (g_body == 7)
    r |= 0x008;

  /* 0x010 / 0x020 — a SECOND acquire, which is the row a dead LEAVE cannot reach. Guarded:
   * with the word still taken an ENTER would spin forever and the failure would arrive as a
   * timeout instead of as these two rows. */
  held2 = 0;
  if (LockWord() == 0) {
    lock {
      held2 = LockWord();
    }
    if (held2 != 0)
      r |= 0x010;
    if (LockWord() == 0)
      r |= 0x020;
  }

  /* 0x040 / 0x080 — the BRACELESS form, `lock stmt;`, which is a different path through
   * host/parser.c (it calls ParseStatement once rather than parsing a block) and is the form
   * Demo/MultiCore/Lock.HC uses. */
  g_held3 = 0;
  if (LockWord() == 0) {
    lock g_held3 = LockWord();
    if (g_held3 != 0)
      r |= 0x040;
    if (LockWord() == 0)
      r |= 0x080;
  }

  /* 0x100 — three acquires in a LOOP, each taken and each released. A lowering that works
   * once and leaves the word in a state the next ENTER cannot use fails here and nowhere
   * above. Each iteration is guarded for the same reason as 0x010. */
  g_loops = 0;
  n = 0;
  while (n < 3) {
    if (LockWord() == 0) {
      held = 0;
      lock {
        held = LockWord();
      }
      if (held != 0 && LockWord() == 0)
        g_loops = g_loops + 1;
    }
    n = n + 1;
  }
  if (g_loops == 3)
    r |= 0x100;

  return r;
}
