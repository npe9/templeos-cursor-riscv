/* THE ATOMIC EXCHANGE: `_intern IC_XCHG_I64` XchgPrimI64, the body LXchgI64 moves to
 * (docs/SELF_HOST_PER_ISA.md S0.2). One source, five arms, one answer: 0x1FF.
 *
 * What each arm emits (all checked against its own GNU assembler):
 *   rv64    amoswap.d.aqrl
 *   x86-64  xchg [rdx], rax        -- a memory xchg is locked by the processor
 *   arm64   ldaxr / stlxr loop     -- the harness's Cortex-A57 has no LSE swpal
 *   arm32   ldrexd / strexd loop   -- the doubleword exclusive pair, ARMv7-A
 *   m68k    cas2.l loop            -- the 68040's two-location compare-and-swap
 *   rv32    two lw + two sw with mstatus.MIE cleared: rv32 has no 64-bit AMO
 *
 * NO ROW HERE CAN SEE ATOMICITY. On one hart a plain load-then-store passes every one of them.
 * That property is asserted on the BYTES instead (tests/scripts/check_xchg_atomic.sh), and
 * backend-controls swaps each arm's atomic form for a plain one to prove that gate can fail.
 * What these rows CAN see is everything else a wrong lowering gets wrong:
 *
 * BOTH HALVES, DIFFERENTLY. Every value has a high 32 bits unlike its low 32 bits. The rv32
 * lifter rewrites any `.d` AMO to `.w` without a word (host/rv32_lift.c), so an amoswap there
 * would exchange the LOW HALF ONLY -- rows 0x2 and 0x4 are the ones that catch it. On the two
 * big-endian-pair arms the same rows catch halves stored the wrong way round.
 *
 * ARITY. The IC stands where a call stood: it pops dst and d and pushes the old value. Row 0x10
 * puts an operand UNDER it in one expression, the only form that can see a leaked slot (see
 * x_portio.hc 0x0008 for why a later statement cannot). */
public _intern IC_XCHG_I64 I64 XchgPrimI64(I64 *dst, I64 d);
I64 g_xa[3];
I64 g_keep;
I64 main()
{
  I64 r;
  I64 old;
  I64 loc;
  I64 i;
  r = 0;
  g_xa[0] = 0x0123456789ABCDEF;
  g_xa[1] = 0x1122334455667788;
  g_xa[2] = 0x7EDCBA9876543210;
  /* 0x1 the old value comes back whole; 0x2 the new one is stored whole; 0x4 the HIGH half
   * of each is its own, so a low-half-only exchange cannot pass both. */
  old = XchgPrimI64(&g_xa[1], 0x99AABBCCDDEEFF00);
  if (old == 0x1122334455667788)
    r |= 0x1;
  if (g_xa[1] == 0x99AABBCCDDEEFF00)
    r |= 0x2;
  /* masked, because >> on an I64 is ARITHMETIC: 0x99AA.. >> 32 is 0xFFFFFFFF99AABBCC. */
  if ((old >> 32 & 0xFFFFFFFF) == 0x11223344 && (g_xa[1] >> 32 & 0xFFFFFFFF) == 0x99AABBCC)
    r |= 0x4;
  /* 0x8 the neighbours on both sides are untouched. */
  if (g_xa[0] == 0x0123456789ABCDEF && g_xa[2] == 0x7EDCBA9876543210)
    r |= 0x8;
  /* 0x10 two popped, one pushed: g_keep sits under the IC in one expression. */
  g_keep = 0x33;
  if (g_keep + XchgPrimI64(&g_xa[1], 0x5) == 0x33 + 0x99AABBCCDDEEFF00)
    r |= 0x10;
  /* 0x20 a LOCAL as dst: a frame address, not a global's. */
  loc = 0x0F0E0D0C0B0A0908;
  if (XchgPrimI64(&loc, 0x1716151413121110) == 0x0F0E0D0C0B0A0908 && loc == 0x1716151413121110)
    r |= 0x20;
  /* 0x40 chained: the second exchange returns what the first stored. */
  if (XchgPrimI64(&g_xa[1], 0x6) == 0x5 && g_xa[1] == 0x6)
    r |= 0x40;
  /* 0x80 all ones both ways -- no sign or zero extension sneaks into either half. */
  old = XchgPrimI64(&g_xa[1], -1);
  if (old == 0x6 && g_xa[1] == -1 && XchgPrimI64(&g_xa[1], 0) == -1 && !g_xa[1])
    r |= 0x80;
  /* 0x100 a COMPUTED address, not a constant one: &g_xa[i] with i only known at run time. */
  i = 2;
  if (XchgPrimI64(&g_xa[i], 0x42) == 0x7EDCBA9876543210 && g_xa[2] == 0x42 && g_xa[0] == 0x0123456789ABCDEF)
    r |= 0x100;
  return r;
}
