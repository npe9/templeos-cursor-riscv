/* host/backend/target.h — code-generation target descriptor (portable).
 *
 * Lives in host/backend/ — the ARCHITECTURE-NEUTRAL codegen root (see README.md).
 * Per-ISA backends live in host/backend/<isa>/ and must not leak into neutral files.
 *
 * The HolyC AOT backend emits RISC-V rv64 today. To retarget it (rv32, then
 * AArch64/ARM32 — bare-metal; see docs/MULTIARCH.md and templeos-riscv/RV32.md)
 * without forking host/compiler.c, the compiler carries ONE of these descriptors
 * (Compiler.tgt) and reads width/ABI facts from it instead of hardcoding rv64.
 *
 * Design (per plan): mostly DATA + a few op hooks, NOT a 93-entry vtable. rv64
 * stays the literal existing code under `if (tgt->xlen == 64)`, so any byte
 * regression bisects to a single branch. compiler.c reads xlen and sd_funct3
 * into module statics (g_xlen/g_wd3) per compile. rv32 emits the P0 subset
 * (32-bit values; wide I64 is later) — see `make rv32-uart-smoke`.
 */
#ifndef HOLYC_TARGET_H
#define HOLYC_TARGET_H

#include <stdint.h>

typedef enum {
  HOLYC_ARCH_RV64 = 0,
  HOLYC_ARCH_RV32 = 1,
  HOLYC_ARCH_X86_64 = 2,
  HOLYC_ARCH_ARM64 = 3,
  HOLYC_ARCH_ARM32 = 4,
  HOLYC_ARCH_M68K = 5,
} HolyArch;

/* NOTHING OUTSIDE host/backend/<isa>/ MAY TEST THIS ENUM. It exists to identify a target in
 * a diagnostic, not to branch on. Neutral code that needs to behave differently per target
 * reads a FIELD below (or calls a vtable hook); `make arch-neutral-check` fails the build on
 * a new `tgt->arch ==` in neutral code, because the one that existed — an x86 escape in the
 * register-promotion pass — would have become an `||` chain the moment a third arm landed. */

typedef struct holyc_target {
  HolyArch    arch;
  const char *name;          /* "rv64", "rv32" — matches --target / HOLYC_ARCH */
  uint8_t     xlen;          /* 64 | 32 */
  uint8_t     ptr_width;     /* pointer size in bytes: 8 | 4.
                              * IT SAID "Drives pointer TypeSize". IT DOES NOT: this field has
                              * ZERO readers, and PrimitiveTypeSize (host/parser.c) takes no
                              * target -- a pointer is 8 bytes on every target, rv32 included.
                              * rv32 still agrees with rv64 on every exec-oracle case because
                              * the model the port actually implements is an 8-byte SLOT whose
                              * low 4 bytes are the address. A new ILP32 arm must follow that,
                              * not this number (and on a BIG-ENDIAN arm the significant half is
                              * at +4, not +0). Kept, not deleted: real 4-byte pointers are a
                              * legitimate future model and this is where it would be said.
                              * docs/MULTIARCH.md §3p. */
  uint8_t     slot_size;     /* EVAL-STACK slot bytes. 8 for rv64, rv32, x86-64 and m68k;
                              * 16 on arm64, where SCTLR_EL1.SA faults any load or store based
                              * on an `sp` that is not 16-byte aligned, so an 8-byte push is
                              * not portable (host/backend/arm64/be_arm64.c records the
                              * measurement and why QEMU cannot show it).
                              *
                              * IT SAID "eval-stack / frame GPR slot bytes" AND THAT CONFLATED
                              * TWO DIFFERENT NUMBERS. A frame slot is pinned at 8 by things
                              * that have nothing to do with `sp` alignment: HolyC varargs
                              * collect the extra arguments into a caller FRAME temp at 8 bytes
                              * each and hand the callee an `I64 *argv` that guest HolyC source
                              * indexes, so that stride is sizeof(I64) and is the same on every
                              * target. Widening it to 16 on arm64 would silently break every
                              * varargs call in the image. This field is therefore the EVAL
                              * stack's stride only; a frame-slot fact needs its own field, and
                              * neither of them is the stack-argument stride (a third number,
                              * set by each ABI). docs/MULTIARCH.md §3o. */
  uint8_t     stack_align;   /* stack alignment in bytes (16 both) */
  uint8_t     little_endian; /* 1 = LE (all current targets) */
  /* RISC-V ONLY. These two are an ISA's instruction-encoding field, not a portable
   * fact, and they are the reason this struct is a DESCRIPTOR and not the backend
   * interface: a non-RISC-V target has nothing to put in them. They are read only by
   * host/backend/riscv/ and by compiler.c's RV emitters (as g_wd3). A new backend sets
   * them to 0 and must never read them. Anything a second ISA genuinely needs belongs
   * in the TargetBackend vtable (host/backend/target_backend.h), not here. */
  uint8_t     ld_funct3;     /* pointer/word LOAD funct3: rv64=3 (ld), rv32=2 (lw) */
  uint8_t     sd_funct3;     /* pointer/word STORE funct3: rv64=3 (sd), rv32=2 (sw) */

  /* Does this target's backend lower ICF_REG_LOCAL (the O1 register-promotion form)?
   *
   * This replaces an `arch == HOLYC_ARCH_X86_64` test in host/compiler.c's promotion pass.
   * The promotion map is RISC-V s1-s8 by construction (g_o1_reg holds RISC-V register
   * numbers), so promoting for any other arm hands its backend an IC it must refuse. As an
   * arch test that was already wrong in shape — a third arm turns it into an `||` chain, and
   * a fourth into a list someone forgets to extend — and the pass has no business knowing
   * which ISA it is compiling for. It asks the target a QUESTION instead, and a new arm that
   * forgets to answer gets 0, which is the safe answer. */
  uint8_t     lowers_reg_local;

  /* Address of the one word the HolyC `lock` statement spins on (IC_LOCK_ENTER /
   * IC_LOCK_LEAVE).  An ADDRESS and not a planted global, which is the opposite of how
   * `__try_top`/`__task`/`Fs`/`Gs` are done, and the reason is measured rather than
   * aesthetic: host/compiler.c lays its planted globals out IN EVERY UNIT (see the note
   * before the big-endian refusal, which exists because `data_total` is 2352 bytes for a
   * unit with no declarations at all).  A planted `__stmt_lock` would therefore be one word
   * PER COMPILATION UNIT -- so a win-AOT image would hold one per unit and the REPL's JIT
   * one per eval -- and `lock` would stop excluding anything across those boundaries while
   * every single-unit test still passed.  A fixed address is one word per MACHINE by
   * construction, which is the property a lock needs.
   *
   * It is also why this is a per-target field rather than one constant: the constant WAS
   * one, `HOLYC_STMT_LOCK_ADDR` in host/holyc_compiler.h, and its value 0x87001F00 is a
   * RISC-V kernel RAM address that is unmapped on all four of the other arms.  rv64 and
   * rv32 keep that value because a SECOND live implementation of the same lock derives from
   * it: bootstrap/holy_rt.h's HolyLock()/HolyUnlock(), published to compiled code as the
   * runtime imports `Lock` and `Unlock` (bootstrap/holy_rt_names.h).  Nothing in the tree
   * calls them -- but they are reachable from the REPL, so the two must not drift.  They
   * used to agree only because the literal was typed in two headers; it now has exactly one
   * definition, bootstrap/holy_lock_addr.h, which both halves include.
   *
   * The four non-RISC-V values are each that arm's exec-harness blob address plus 4 MiB
   * (tests/<arm>/harness/link_exec_*.ld).  That is a HARNESS fact, not a board fact: when
   * one of those arms gets a board this becomes a board property, exactly as 0x87001F00 is
   * the transitional REPL's slot and is documented as such in templeos-riscv/PLATFORM.md.
   * The compiler also plants `STMT_LOCK_ADDR` as a #define holding this value, so one
   * portable HolyC source can read the lock word on every arm (tests/x86/exec/x_lock.hc).
   *
   * What a single-hart test CANNOT see: whether the acquire is ATOMIC.  A plain store of 1
   * with no exchange and no retry passes every row x_lock.hc can write.  The encoder
   * catalogs pin the chosen instruction's bytes on arm32/arm64/m68k; x86 has no catalog. */
  uint64_t    stmt_lock_addr;
  /* The ASP directory under Kernel/Arch/ that `#include "…/Arch/Target/…"` resolves to
   * (host/lexer.c). Per-ARCH whole-file selection keys on the compiler's own --target, never on a
   * Kconfig header: cross-exec-oracle compiles one tree for every arm with --target alone, and a
   * generated header can name only one of them (docs/SELF_HOST_PER_ISA.md S0.1). rv64 and rv32
   * share "riscv". A target with no ASP yet still names its directory; an include that reaches a
   * missing file fails like any other missing include. */
  const char *arch_dir;
  /* CODE alignment in bytes: what a raw-byte asm{} block (`BYTES;`, host/parser.c) must be a
   * multiple of, so the code after it stays on an instruction boundary. 1 on x86-64, 2 on m68k,
   * 4 on rv64/rv32 (no compressed forms are emitted), arm64 and arm32. */
  uint8_t     insn_align;
  /* 1 when the callee finds its arguments counted from the END of a stack block (m68k: the
   * caller pushes argument 0 first). There a prototype and a definition that disagree on the
   * parameter count shift EVERY argument (host/parser.c refuses such a pair on every target;
   * here it would be silent corruption, elsewhere a trailing extra is merely ignored). */
  uint8_t     args_from_end;

  /* Op hooks for forms that are irreducibly different per target (register-pair
   * wide-I64 on ILP32, etc.) land at RV32 P1 — NULL on rv64. Declared later so
   * the scaffolding PRs need not commit to a signature. */
} holyc_target;

extern const holyc_target holyc_target_rv64;
extern const holyc_target holyc_target_rv32;
/* x86-64: xlen/ptr_width/slot_size match rv64 deliberately, so the frontend's two
 * `xlen == 32` guards (host/compiler.c promote path, host/parser.c) take their rv64
 * side unchanged. The *_funct3 fields are 0 — see the note on them above. */
extern const holyc_target holyc_target_x86_64;
/* arm64: slot_size 16 (see the field note). arm32: ILP32 like rv32, 8-byte stack alignment
 * per AAPCS rather than 16, and the only admitted arm on which an I64 needs a register pair. */
extern const holyc_target holyc_target_arm64;
extern const holyc_target holyc_target_arm32;
/* m68k: the ONE registered target with little_endian == 0, and a PROBE rather than a
 * scheduled arm (docs/MULTIARCH.md §3n), kept because the shared code's byte-order
 * assumptions are invisible without it. Two of the three it found are fixed: the import
 * trailer's words now go out in the TARGET's order (host/compiler.c, PutTargetU64) and
 * host/aot_link.c says out loud that it reads and writes that directory little-endian only.
 * The third is open and is what CompileAOT still refuses: the initialised-globals data
 * section is written in HOST byte order, so a unit with a non-zero multi-byte global is
 * refused BY NAME (axis M12). A unit without one compiles -- the refusal is a property of
 * the unit's data, not a blanket "big-endian unsupported", which is why it names the
 * offending global and its byte count. */
extern const holyc_target holyc_target_m68k;

#endif /* HOLYC_TARGET_H */
