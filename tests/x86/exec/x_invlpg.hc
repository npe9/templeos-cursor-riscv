/* THE PAGE INVALIDATE: `_intern IC_INVLPG` InvlPgPrim, the body InvlPg moves to
 * (docs/SELF_HOST_PER_ISA.md S0.2). One source, five arms, one answer: 0x1F.
 *
 * What each arm emits (checked against its own GNU assembler where it has a catalog):
 *   rv64/rv32 sfence.vma t0 | x86-64 invlpg (%rax) | arm64 ubfx + tlbi vaae1is + dsb/isb
 *   arm32 mcr p15 TLBIMVAAIS + dsb/isb | m68k pflush (a1) under DFC 5 then 1, 68040
 * Every form is the all-ASID one, so row 0x08's unaligned addresses are not read as ASIDs.
 *
 * NO ROW HERE CAN SEE AN INVALIDATION: no harness maps a page whose translation it could change
 * under the instruction. What a row CAN see is that the instruction is legal at the harness's
 * privilege level and executes (a privileged-instruction trap prints no ORACLE line), that it
 * consumes exactly its one operand (the eval stack stays balanced across it), and that memory
 * around it is untouched. xchg-atomic-check's invlpg suite counts the instruction once per call
 * site, which is the part no value row can check. */
public _intern IC_INVLPG U0 InvlPgPrim(U8 *a);
I64 g_page[4];
I64 Sum()
{
  return g_page[0] + g_page[1] + g_page[2] + g_page[3];
}

I64 main()
{
  I64 r = 0, i, x = 5;
  for (i = 0; i < 4; i++)
    g_page[i] = i + 1;
  /* 0x01 one invalidate executes and returns. */
  InvlPgPrim(g_page);
  r |= 0x01;
  /* 0x02 memory around it is untouched. */
  if (Sum() == 10)
    r |= 0x02;
  /* 0x04 between two halves of a computation: the operand is consumed and nothing else, so a
   * value live across it in a register or on the eval stack survives. */
  x = x + Sum();
  InvlPgPrim(&g_page[2]);
  x = x - 3;
  if (x == 12)
    r |= 0x04;
  /* 0x08 a computed and an unaligned address. */
  for (i = 0; i < 3; i++)
    InvlPgPrim(g_page(U8 *) + i * 3);
  if (Sum() == 10)
    r |= 0x08;
  /* 0x10 a stack address. */
  InvlPgPrim(&x);
  if (x == 12)
    r |= 0x10;
  return r;
}
