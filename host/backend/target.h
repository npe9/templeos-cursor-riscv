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
  uint8_t     ptr_width;     /* pointer size in bytes: 8 | 4. Drives pointer
                              * TypeSize — NOT I64, which stays 8 everywhere. */
  uint8_t     slot_size;     /* eval-stack / frame GPR slot bytes. 8 for rv64, rv32 and
                              * x86-64; 16 on arm64, where SCTLR_EL1.SA faults any load or
                              * store based on an `sp` that is not 16-byte aligned, so an
                              * 8-byte push is not portable (host/backend/arm64/be_arm64.c
                              * records the measurement and why QEMU cannot show it). */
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
 * scheduled arm (docs/MULTIARCH.md §3n). CompileAOT refuses it before the IC walk, because
 * the neutral AOT writer emits the import trailer and every initialised global in HOST byte
 * order -- axis M12, unbuilt. It is registered so that limitation is stated by the compiler
 * rather than discovered by whoever tries a big-endian ISA first. */
extern const holyc_target holyc_target_m68k;

#endif /* HOLYC_TARGET_H */
