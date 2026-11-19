// Native RISC-V ports of the low-level primitives TempleOS writes in x86 assembly (Kernel/KUtils.HC).
// On RISC-V the x86 asm blocks in KUtils.HC are not RISC-V, so they are skipped; these native RISC-V
// asm definitions self-resolve the SAME functions by name (Call, Bt, CPUId), so the kernel runs its
// OWN native RISC-V code rather than the C runtime overrides. Ordinary RISC-V calling convention:
// args in a0.., return in a0. Each is its own asm{} block (one function per block).
// MemSet / MemCpy moved to Kernel/KUtilsPortable.HC as portable HolyC (docs/MULTIARCH.md 3as),
// together with MemCmp, StrLen and MemSetI64 below. A PURE CONVERSION: each body returns what the
// asm returned, which for these two is dst+cnt -- stock x86 agrees and bootstrap/holy_rt.h did not,
// so the runtime was corrected rather than the body. Deleted rather than left beside the body: a
// surviving asm block still emits IC_RAW_RV, so the four non-RISC-V arms keep refusing while rv64
// silently uses the HolyC (3ap unit G).
// I64 Call(U8 *machine_code=a0); jump to freshly written code and return what it returns.
// Tier 1 of the platform seam (docs/ASM_PORTABILITY.md): this was HolyCall in bootstrap/holy_rt.h,
// so every image took it from the C runtime. It is load-bearing — Kernel/KLoad.HC:183 calls it to
// enter a freshly loaded module, KTask.HC:356 and KCmpStubsRV.HC:214 to run just-compiled code.
//
// The fence.i is the whole point: the caller has just WRITTEN these bytes as data, and RISC-V does
// not guarantee the instruction fetch sees them without one. The C could not write the mnemonic —
// -march=rv64imafdc leaves Zifencei out, so it emitted `.word 0x0000100f` by hand — but this
// assembler has `fencei` (host/parser.c:4787, same encoding).
//
// A real call, not a tail `jr`: `jalr a0` sets ra, so the callee returns HERE and the frame
// behaves exactly as the C version's indirect call did. Its result is already in a0.
asm {
	Call::
	beq	a0,zero,call_null
	addi	sp,sp,-16
	sd	ra,8(sp)
	fencei
	jalr	a0
	ld	ra,8(sp)
	addi	sp,sp,16
	ret
	call_null:
	li	a0,0
	ret
}
// SysHlt moved to Kernel/KUtilsPortable.HC as `HLT;` (docs/SELF_HOST_PER_ISA.md S0.2). Deleted, not
// orphaned (unit G).
// MemCmp moved to Kernel/KUtilsPortable.HC as portable HolyC (3as). It keeps the asm's UNSIGNED
// BYTE DIFFERENCE; stock `_MEMCMP` returns only -1/0/+1 and that divergence is recorded, not
// adopted. Deleted, not orphaned, for the reason above (3ap unit G).
// StrCat moved to Kernel/KUtilsPortable.HC as HolyC (docs/MULTIARCH.md 3ap). The asm block is
// DELETED rather than left beside the body: a surviving block still emits IC_RAW_RV, so the four
// non-RISC-V arms keep refusing while rv64 silently uses the HolyC -- measured as unit G.
// StrLen moved to Kernel/KUtilsPortable.HC as portable HolyC (3as). Deleted, not orphaned (unit G).
// StrCpy / StrCmp / StrNCmp moved to Kernel/KUtilsPortable.HC as portable HolyC (docs/MULTIARCH.md 3ar).
// Deleted rather than left beside the body: a surviving asm block still emits IC_RAW_RV, so the
// four non-RISC-V arms keep refusing while rv64 silently uses the HolyC (3ap unit G).
// MemSetI64 moved to Kernel/KUtilsPortable.HC as portable HolyC (3as). It keeps the asm's return of
// dst; stock's `_MEMSET_I64` returns dst+8*cnt. Deleted, not orphaned (unit G).
// Bt, Bts and Btr moved to PORTABLE HolyC in Kernel/KUtilsPortable.HC (MULTIARCH 3aw), with
// BEqu, Bsf, Bsr and the two BFieldU32 bodies. Bit n of a byte array is bit (n&7) of byte
// n>>3 -- BYTE addressing, which is why the group converts without an endian question; the
// blocks are DELETED, not left beside the bodies (unit G).
// LBts/LBtr/LBtc and LBEqu moved to Kernel/KUtilsPortable.HC as HolyC over the per-backend
// `_intern IC_LOCK_BT*` intrinsics (docs/SELF_HOST_PER_ISA.md S0.2). Deleted, not orphaned (unit G).
// ToUpper, AbsI64, MaxI64, MinI64, ClampI64, SqrI64, SwapI64 and ModU64 moved to PORTABLE HolyC
// in Kernel/KUtilsPortable.HC (MULTIARCH 3au). The blocks are DELETED, not left beside the bodies:
// rv64 silently prefers the body while an orphan keeps emitting IC_RAW_RV, so behaviour would
// change while the gap stayed put (unit G). ClampI64's answer when lo > hi differs from stock's
// and is pinned in tests/x86/exec/x_scalargroup.hc.
// MaxI64 had been here since the port began; MinI64 never was, and MinI64 is the one of the four
// that something actually calls — MaxU64 and MinU64 are declared in KernelB.HH but have no call
// site anywhere, which is why they never appear in the import trailer.

// StrICmp moved to Kernel/KUtilsPortable.HC as portable HolyC (docs/MULTIARCH.md 3ar).
// QueInit/QueIns/QueInsRev/QueRem moved to PORTABLE HolyC in Kernel/KUtilsPortable.HC
// (MULTIARCH 3ax). Pure pointer work on CQue {next@0, last@8}, so there was no endian question
// to settle the way 3aw's bit-field pair had one. Deleted, not orphaned: a surviving asm block
// still emits IC_RAW_RV, so the four non-RISC-V arms would keep refusing while rv64 silently
// used the HolyC -- behaviour changes, the gap does not move (3ap unit G).
//
// QueRem's guard came with it. This block tested BOTH pointers against zero and did nothing if
// either was null; the C runtime's HolyQueRem and BOTH guest lowerings (ICQueRemRV, ICQueRem)
// omit that test, so this was the OUTLIER one-of-four and the guard is carried as a pure
// conversion -- pinned at e_native_que.hc = 0xFFFF, measured here before deletion.
// ModU64 moved to PORTABLE HolyC in Kernel/KUtilsPortable.HC (MULTIARCH 3au). The block is
// DELETED, not left beside the body: rv64 would silently prefer the body while the orphan kept
// emitting IC_RAW_RV, so behaviour would change and the gap would not move (unit G).
// BFieldExtU32 and BFieldOrU32 moved to PORTABLE HolyC in Kernel/KUtilsPortable.HC (3aw).
// Their assembly used an unaligned `ld`/`sd` at bf + bit/8 and shifted by bit&7, which is
// LITTLE-ENDIAN bit numbering; the bodies compose the eight bytes explicitly so m68k gets
// the same answer. Third argument is a bit COUNT / a PATTERN, never a high bit index --
// KernelB.HH says so, Compress.HC depends on it, and the C runtime gets it wrong.
// Deleted, not orphaned (unit G).
// GetRSP/GetRBP: return the current stack / frame pointer. On RISC-V these are sp / fp(s0)
// directly (no x86 register file); used by KTask/KExcept to capture task context.
asm {
	GetRSP::
	mv	a0,sp
	ret
}

asm {
	GetRBP::
	mv	a0,fp
	ret
}
// LXchgI64 moved to Kernel/KUtilsPortable.HC over the `_intern IC_XCHG_I64` intrinsic (S0.2).
// StrMatch / StrIMatch moved to Kernel/KUtilsPortable.HC as portable HolyC (docs/MULTIARCH.md 3ar).
// Deleted rather than left beside the body: a surviving asm block still emits IC_RAW_RV, so the
// four non-RISC-V arms keep refusing while rv64 silently uses the HolyC (3ap unit G).
// RV64D float math (native RISC-V, replacing the x87 FPU asm of original TempleOS). F64 args/returns
// travel as raw bits in a0, so each moves bits->fa0, computes, moves fa0->a0.
asm {
	Sqrt::
	fmvdx	fa0,a0
	fsqrtd	fa0,fa0
	fmvxd	a0,fa0
	ret
}
// Sqr: d*d (replaces KMathA _SQR x87; needed by AMathODE MassFind / state_scale).
asm {
	Sqr::
	fmvdx	fa0,a0
	fmuld	fa0,fa0,fa0
	fmvxd	a0,fa0
	ret
}
// Abs: clear sign bit (RV64D fabs.d).
asm {
	Abs::
	fmvdx	fa0,a0
	fabsd	fa0,fa0
	fmvxd	a0,fa0
	ret
}
// Floor: round toward -inf (fcvt.l.d rdn), then back to double.
asm {
	Floor::
	fmvdx	fa0,a0
	fcvtld_rdn	t0,fa0
	fcvtdl	fa0,t0
	fmvxd	a0,fa0
	ret
}
// Trunc: round toward zero (rtz).
asm {
	Trunc::
	fmvdx	fa0,a0
	fcvtld_rtz	t0,fa0
	fcvtdl	fa0,t0
	fmvxd	a0,fa0
	ret
}
// Round: nearest, ties away from zero (rmm) — matches HolyRound's symmetric x>=0?(I64)(x+.5):-(I64)(-x+.5).
asm {
	Round::
	fmvdx	fa0,a0
	fcvtld_rmm	t0,fa0
	fcvtdl	fa0,t0
	fmvxd	a0,fa0
	ret
}
// GetTSC is a board function now: Kernel/Drv/RVTimer.HC, over the Kconfig-selected timer driver
// (docs/SELF_HOST_PER_ISA.md S0.2, BSP). Deleted, not orphaned (unit G).
// CPU status/introspection -> RISC-V CSR equivalents (replacing x86 RFLAGS/CPUID/INVLPG).
// GetRFlags/SetRFlags moved to Kernel/KUtilsPortable.HC over IC_GET_FLAGS/IC_SET_FLAGS
// (docs/SELF_HOST_PER_ISA.md S0.2). Deleted, not orphaned (unit G).
// InvlPg moved to Kernel/KUtilsPortable.HC over IC_INVLPG (docs/SELF_HOST_PER_ISA.md S0.2).
// CPUId(func,res): x86 CPUID has no RISC-V analog; fill the 32-byte res buffer with the RISC-V
// identity CSRs mvendorid/marchid/mimpid/misa (func in a0 is ignored, as in the runtime stub).
asm {
	CPUId::
	csrr	t0,0xF11
	sd	t0,0(a1)
	csrr	t0,0xF12
	sd	t0,8(a1)
	csrr	t0,0xF13
	sd	t0,16(a1)
	csrr	t0,0x301
	sd	t0,24(a1)
	li	a0,0
	ret
}
// Port I/O -> MMIO. The nine accessors that used to live HERE -- InU8/InU16/InU32,
// OutU8/OutU16/OutU32 and the repeaters RepInU16/RepInU32/RepOutU32 -- are portable HolyC in
// Kernel/KUtilsPortable.HC as of MULTIARCH 3bb (82 words of IC_RAW_RV removed). The threshold
// they dispatch on is unchanged and still in source: RISC-V has no separate I/O port space, so
// below 1<<16 the argument is a legacy x86 port number (ATA/VGA/8259 PIC/i8042/CMOS all address
// those) and above it the argument is a real MMIO address (Goldfish RTC 0x101000, etc.) that
// takes a genuine load or store. What changed is the LOW branch: it was inert here, and now
// calls an `_intern IC_PORT_*` intrinsic, which is still inert on RISC-V and is a real
// `in`/`out` on x86-64.
// Exp and Ln moved to Kernel/KUtilsPortable.HC as PORTABLE HolyC, the same algorithm in the same
// operation order (bit-identical to the asm on 9,601 inputs). Deleted, not orphaned (unit G).
// Log2/Log10/Pow10/Pow, Sin/Cos/Tan/ATan/Ceil and the RVF64* guest-JIT wrappers moved verbatim to
// Kernel/KMathPortable.HC, and LtU64 to Kernel/KUtilsPortable.HC: portable HolyC does not
// belong in an ASP every arm would have to copy.
// RVBpFence: make the instruction fetch see an EBREAK the breakpoint code (Kernel/RVDisasm.HC) just
// planted or removed as data. Moved verbatim from there: the fence is this ISA's; another arm's
// body is its own cache maintenance.
U0 RVBpFence()
{
  asm {
	FENCEI
  }
  ;
}
// mcause of the last trap, for the shared CSR decoder (bootstrap/seed/csr_decode.hc). It called a
// GetMcause() nothing defined, and the stub's 0 was displayed as the cause.
asm {
_GET_MCAUSE::
	csrr	a0,mcause
	ret
}
_extern _GET_MCAUSE I64 GetMcause();
