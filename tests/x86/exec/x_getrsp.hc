// GetRSP AND GetRBP, ONE BODY PER ISA.
//
// The per-ISA functions the user decided stay functions (docs/SELF_HOST_PER_ISA.md, DECISION
// 2026-11-19) live in Kernel/Arch/<isa>/; this case includes the CURRENT target's file, so every
// arm runs its own body: RISC-V's assembly, and the other four arms' own assembly (`ISA <t>;`),
// whose host-assembled bytes raw-bytes-check holds against each ISA's GNU assembler.
//
// The contract (Kernel/Arch/riscv/ArchStack.HC): GetRSP is the CALLER's sp at the call, GetRBP
// the caller's frame pointer. A constant return passes nothing here, because every row is a
// RELATION between frames: a body that returned the wrong register, forgot to skip its return
// address in the wrong direction, or left a pair arm's high half unset fails one.
//
// What it CANNOT see: an off-by-one-slot GetRSP that is still below every local (lea rsp+0
// instead of rsp+8 on x86). No portable row knows the caller's exact sp; raw-bytes-check is what
// pins those bytes.
//
// A fully passing run returns 0x3F.
#include "/Kernel/Arch/Target/ArchStack"
I64 g_in_sp, g_in_fp, g_in_buf;
// Called right before each read, so on a pair arm (rv32 a0:a1, arm32 r0:r1, m68k d0:d1) the
// high-half register holds all ones when the body runs. A body that never sets the high half
// then returns a huge value and fails 0x04 -- rv32's shared rv64 body did exactly that, and
// passed while that register happened to hold 0.
I64 Ones()
{
  return -1;
}
// The read must come DIRECTLY after Ones(), with nothing between: rv32's caller materialises a
// store address with `li a1,0` before the call, so `x = GetRSP();` reached the body with a1
// already zero and the row passed rv64's body unchanged (measured). Returning the call's result
// straight up keeps the pair as the body left it.
I64 SpAfterOnes()
{
  Ones();
  return GetRSP();
}

I64 FpAfterOnes()
{
  Ones();
  return GetRBP();
}

I64 Inner(I64 k)
{
  U8 buf[4096];
  buf[k] = 1;
  g_in_buf = &buf[0];
  Ones();
  g_in_sp = GetRSP();
  Ones();
  g_in_fp = GetRBP();
  return buf[k];
}

I64 main()
{
  I64 n = 0, loc = 7;
  I64 pl = &loc;
  I64 sp, fp, r1, r2;
  Ones();
  sp = GetRSP();
  Ones();
  fp = GetRBP();
  // 0x01 the caller's sp is at or below its own locals, and 0x02 its frame pointer above them
  n = n + (sp <= pl) * 0x01;
  n = n + (pl < fp) * 0x02;
  Inner(0);
  // 0x04 both are real addresses in this harness's RAM: a pair arm's unset high half, or a
  // zero, fails here (every harness loads below 4 GiB)
  r1 = SpAfterOnes();
  r2 = FpAfterOnes();
  n = n + (sp > 0 && fp > 0 && sp < 0x100000000 && fp < 0x100000000 && r1 > 0 && r1 < 0x100000000 && r2 > 0 && r2 < 0x100000000) * 0x04;
  // 0x08 a callee holding 4096 bytes of locals reports an sp at least that much lower
  n = n + (sp - g_in_sp >= 4096) * 0x08;
  // 0x10 its frame pointer is below ours and above its own buffer
  n = n + (g_in_fp < fp && g_in_buf < g_in_fp) * 0x10;
  // 0x20 its sp is at or below its own buffer
  n = n + (g_in_sp <= g_in_buf) * 0x20;
  return n;
}
