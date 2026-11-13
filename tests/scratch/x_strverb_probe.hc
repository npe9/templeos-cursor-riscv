// MEASUREMENT, not a gate: do the TWO EXISTING StrMatch/StrIMatch implementations agree?
//
// Kernel/KUtilsRV.HC defines StrMatch/StrIMatch as RISC-V asm (the X2a conversion candidates).
// bootstrap/seed/str.hc ALREADY defines the same names in portable HolyC. X2a was planned as
// "move 590 lines into HolyC"; if the HolyC already exists, the real work is reconciling two
// implementations -- and this asks where they differ instead of reading them.
//
// Each bit is set when the two AGREE on that input. A zero bit is a divergence.
//
// READ ONLY THE rv64 COLUMN. x86-64/arm64/arm32/m68k REFUSE (IC_RAW_RV: the asm half is RISC-V).
// rv32 does NOT refuse -- it runs and returns 0, i.e. it claims the two disagree on all nine
// inputs including the ordinary ones. That is UNEXPLAINED and was not chased; it is not a
// finding about StrMatch. The oracle therefore exits FAIL on this probe, by rv32 alone.
//
// MEASURED on rv64: 0x17F -- every bit but 0x080. Five definers of this name exist and give
// three different answers at the edges; see docs/MULTIARCH.md 3ao.

// --- the KUtilsRV.HC asm, copied verbatim, renamed so it cannot collide ---
asm {
	SMA::
	mv	t0,a1
	xm_outer:
	lbu	t1,0(t0)
	beq	t1,zero,xm_fail
	mv	t2,a0
	mv	t3,t0
	xm_inner:
	lbu	t4,0(t2)
	beq	t4,zero,xm_hit
	lbu	t5,0(t3)
	bne	t4,t5,xm_next
	addi	t2,t2,1
	addi	t3,t3,1
	j	xm_inner
	xm_next:
	addi	t0,t0,1
	j	xm_outer
	xm_hit:
	mv	a0,t0
	ret
	xm_fail:
	li	a0,0
	ret
}

U8 *SMA(U8 *needle, U8 *hay);

// --- the bootstrap/seed/str.hc HolyC, copied verbatim, renamed ---
U8 *SMH(U8 *needle, U8 *hay)
{
  U8 *h, *a, *b;   /* VERBATIM from seed/str.hc -- the comma declarator (limit #32) */
  if (!needle || !hay)
    return 0;
  if (!*needle)
    return hay;
  for (h = hay; *h; h++) {
    a = needle;
    b = h;
    while (*a && *a == *b) {
      a++;
      b++;
    }
    if (!*a)
      return h;
  }
  return 0;
}

I64 Same(U8 *needle, U8 *hay)
{
  U8 *x;
  U8 *y;
  x = SMA(needle, hay);
  y = SMH(needle, hay);
  return x == y;
}

I64 main()
{
  I64 r;
  U8 *empty;
  r = 0;
  empty = "";
  // 0x001 ordinary hit
  r = r + Same("lo", "hello") * 1;
  // 0x002 ordinary miss
  r = r + Same("zz", "hello") * 2;
  // 0x004 needle equals hay
  r = r + Same("abc", "abc") * 4;
  // 0x008 needle longer than hay
  r = r + Same("abcd", "abc") * 8;
  // 0x010 hit at the very end
  r = r + Same("c", "abc") * 16;
  // 0x020 repeated prefix: must find the FIRST occurrence
  r = r + Same("aab", "aaab") * 32;
  // 0x040 EMPTY NEEDLE, non-empty hay
  r = r + Same(empty, "abc") * 64;
  // 0x080 EMPTY NEEDLE, EMPTY HAY -- the edge the two were predicted to disagree on
  r = r + Same(empty, empty) * 128;
  // 0x100 non-empty needle, empty hay
  r = r + Same("a", empty) * 256;
  return r;
}
