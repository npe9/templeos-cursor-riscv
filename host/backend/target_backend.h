/* host/backend/target_backend.h — portable code-generation backend interface (NEUTRAL).
 *
 * The architecture-neutral contract between the IC walker and a per-ISA backend (see
 * host/backend/README.md). This header defines ABSTRACT concepts only — register ROLES, the
 * register file mapping roles to an ISA's physical numbers, and (added as the extraction
 * proceeds) the `Em` context and the `TargetBackend` primitive vtable. It must name no ISA's
 * opcodes or register numbers; each backend supplies those.
 *
 * Populated incrementally by milestone M4: M4b = RegRole/RegFile (here) + the RISC-V RegFile
 * (host/backend/riscv/be_riscv.c); M4c = the `TargetBackend` vtable; M4d = the `Em` context
 * (carrying all per-compile state so the compiler is reentrant — required for the concurrent/
 * heterogeneous guest JIT); M4e = the neutral walker addresses registers by role.
 */
#ifndef HOST_BACKEND_TARGET_BACKEND_H
#define HOST_BACKEND_TARGET_BACKEND_H
#include <stdint.h>
#include "holyc_compiler.h"   /* U8 / I64 / Bool (resolved via -Ihost) */

/* Semantic register roles the neutral codegen reasons about. A backend's RegFile maps each to
 * a physical register for its ISA (or marks it absent). The eval-stack machine keeps the
 * working value in ROLE_ACC; ROLE_SCR* are scratch; ROLE_ARG* / ROLE_RET* are the call ABI;
 * ROLE_ZERO is a hardwired-zero register where the ISA has one (RISC-V x0), else absent (x86/
 * ARM) and the neutral path must materialize a zero instead. */
typedef enum {
  ROLE_ACC = 0,                                  /* accumulator / top-of-eval-stack           */
  ROLE_SCR0, ROLE_SCR1, ROLE_SCR2,               /* scratch temporaries                        */
  ROLE_ARG0, ROLE_ARG1, ROLE_ARG2, ROLE_ARG3,    /* integer argument registers                 */
  ROLE_ARG4, ROLE_ARG5, ROLE_ARG6, ROLE_ARG7,
  ROLE_SP, ROLE_FP, ROLE_LR,                      /* stack pointer, frame pointer, link register */
  ROLE_RET0, ROLE_RET1,                           /* return-value register(s)                   */
  ROLE_ZERO,                                      /* hardwired-zero reg, or absent (phys == -1) */
  ROLE_FSCR0, ROLE_FSCR1,                         /* float scratch (soft-float bridge regs)     */
  ROLE_N
} RegRole;

/* Role → physical register number for one ISA. phys[role] == -1 means the ISA has no register
 * for that role (e.g. x86/ARM have no ROLE_ZERO; a 4-arg-register ABI leaves ARG4..7 == -1). */
typedef struct RegFile {
  int8_t phys[ROLE_N];
} RegFile;

/* Resolve a role to its physical register; -1 if the ISA lacks it (callers handle absence). */
static inline int regfile_phys(const RegFile *rf, RegRole role) {
  return (role >= 0 && role < ROLE_N) ? rf->phys[role] : -1;
}

/* ── M4c: the TargetBackend vtable ─────────────────────────────────────────────────────
 *
 * The seam between the IC walker (host/compiler.c's CompileAOT) and a per-ISA backend.
 *
 * WHY THIS SHAPE. host/backend/target.h is a DESCRIPTOR: width/ABI data plus two RISC-V
 * funct3 fields. It was designed as "mostly DATA + a few op hooks, NOT a 93-entry vtable",
 * and for the RISC-V family (rv64/rv32, same encodings, same registers) that was right.
 * It does not reach a second ISA: x86-64 shares no encoding, no register numbers, and not
 * even the notion of a hardwired-zero register. What a second ISA needs is not more data
 * fields, it is its own LOWERING. So the vtable is deliberately COARSE: one entry point per
 * IC, not one per machine operation. Each ISA's lowering of an IC genuinely differs, and a
 * fine-grained interface would have to presuppose an instruction repertoire — which is the
 * mistake that makes `ld_funct3` un-fillable for x86.
 *
 * WHY ONLY FIVE HOOKS. CompileAOT's two emit loops (the sizing loop and the final emit
 * pass) are nearly all neutral: string-literal layout, the global data section, the import
 * directory trailer and the convergence check name no ISA. Exactly five things in that
 * driver did, and they are the five hooks below — found by reading the whole function, not
 * guessed. Everything after the final emit pass is neutral; that was checked, not assumed.
 *
 * RV64 BYTE-IDENTITY. `rv_backend` does not reimplement anything: its hooks are thin
 * adapters that call the existing code in host/compiler.c in place. No RISC-V lowering
 * moved to write this interface, so rv64's emitted bytes cannot change — and `make
 * codegen-bytediff` (981 outputs across the optimizer-env matrix) proves it rather than
 * assuming it. Relocating the RISC-V emitters into host/backend/riscv/ is cosmetic debt
 * tracked in docs/MULTIARCH.md; the BOUNDARY is the milestone, the file move is not.
 *
 * REENTRANCY. These hooks still reach host/compiler.c module statics (g_xlen, the peephole
 * window, the rv32 lift state), so ONE backend is active per compiler invocation. That is
 * enough for `--target <isa>` AOT cross-compilation, which is what booting a REPL on a new
 * ISA needs. Two live backends in one process (the heterogeneous guest JIT) additionally
 * needs that state moved into a per-compile context — milestone M4d, deliberately NOT a
 * prerequisite here.
 */

/* Opaque to this header: the walker's types live in holyc_compiler.h, which includes
 * backend/target.h (not this file), so naming them here would invert the dependency. */
struct Compiler;
struct CIntermediateCode;

struct AsmText;   /* host/asm_text.h */
typedef struct TargetBackend {
  const char *name;            /* "rv64"/"rv32" (shared) or "x86-64" — for diagnostics */

  /* Per-COMPILE reset, once at the top of CompileAOT: target width, the optimizer knobs
   * that depend on it, and any per-ISA lowering state. */
  void (*begin_compile)(struct Compiler *cc);

  /* Per-PASS reset, at the top of EVERY sizing pass and again before the final emit pass.
   * Separate from begin_compile on purpose: the peephole window and the O1 slot cache are
   * per-pass. Folding them into begin_compile lets a window carry across passes, which
   * changes emitted bytes — the sizing loop and the emit loop would disagree. */
  void (*begin_pass)(struct Compiler *cc);

  /* Prologue for a frameless EXPRESSION that nevertheless makes a call (the REPL/JIT path:
   * no IC_ENTER, but the link register must be saved). Emitted identically in both loops.
   *
   * Returns 0 on success, nonzero to ABORT — same contract as emit_one_ic, and for the same
   * reason. This hook runs BEFORE the IC walk, so a backend that cannot emit it yet while
   * its ICs DO lower would produce precisely the blob-with-a-hole this interface exists to
   * prevent: a REPL expression that compiles clean having never saved the return address. */
  int (*emit_expr_prologue)(struct Compiler *cc, U8 *buf, U8 **pptr, I64 *prip);

  /* Out-of-line helper routines appended after the last IC (e.g. rv32's divmod thunk).
   * Called in both loops so the sizing and emit passes agree on their size.
   *
   * Returns 0 on success, nonzero to ABORT — same contract as the other two emitters. This
   * is also the only hook that runs AFTER the whole IC stream, which makes it the place a
   * backend can report on the unit as a whole and then decline to produce an artifact. */
  int (*emit_helpers)(struct Compiler *cc, U8 *buf, U8 **pptr, I64 *prip);

  /* Lower ONE IC. Returns 0 on success, nonzero to ABORT the compile.
   *
   * The return value is the refusal channel, and it exists so an incomplete backend fails
   * LOUDLY. A backend that silently emitted nothing for an IC it does not implement would
   * produce a blob that links, boots, and is wrong — and this tree has already paid for
   * that shape twice (a declared-but-undefined call that jalr's through a zeroed import
   * slot; a swallowed compiler failure that staged a stale artifact). On nonzero the
   * driver returns NULL, which is the failure path CompileAOT's callers already handle.
   * A refusing backend must print the IC's NAME, not just its code. */
  int (*emit_one_ic)(struct Compiler *cc, struct CIntermediateCode *ic, U8 *buf, U8 **pptr,
                     I64 *prip, I64 *psd, I64 *pcf, I64 data_base,
                     Bool is_function, Bool has_call);

  /* SELF-DESCRIBING ENCODER CATALOG, or NULL where a backend has none.
   *
   * Prints one row per line to stdout: `<hex bytes>\t<GNU as source>`, where the bytes are
   * what THIS backend's encoder emits and the text is the same instruction as the ISA's own
   * assembler spells it. `tests/scripts/check_encoder_catalog.sh` assembles the text with
   * that arm's `as` and fails on any row whose bytes differ.
   *
   * WHY IT IS A HOOK AND NOT A `strcmp(name)` IN main_stub. Picking a catalog by target name
   * would be the §3m hack in a new place (and `make arch-neutral-check` rejects that shape in
   * neutral code). It dispatches through the table that already exists, so an arm either has a
   * catalog or does not.
   *
   * WHY IT EXISTS AT ALL: three encoders were about to be written from recall at once --
   * AArch64, ARM32 and m68k -- and a wrong opcode bit is indistinguishable from a wrong
   * lowering once a blob fails to print. The ISA's assembler is the only oracle at hand that
   * is independent of this compiler, which is the same role tests/asm/ plays for the RISC-V
   * assembler. Rows are cheap, so a row goes in for every encoder AND for each boundary that
   * has historically been got wrong: a branch's PC bias in both directions, a PC-relative
   * address, register 31 meaning `sp`, an offset too large for the scaled form, and (on m68k)
   * a data-register operand against an address-register one. */
  int (*emit_catalog)(void);

  /* THE TARGET'S OWN ASSEMBLY TEXT, ONE STATEMENT, or NULL where a backend has none
   * (docs/SELF_HOST_PER_ISA.md section 9, T2; the driver is host/asm_text.c).
   *
   * `stmt` is one instruction in the syntax the ISA's GNU `as` reads, already stripped of
   * comments and labels, writable. Write its bytes to `out` (32 bytes of room) and return the
   * count, or return -1 with a reason in `err`. An unknown mnemonic or an operand form the hook
   * does not encode is -1, never 0 bytes and never a guess.
   *
   * Encode through the SAME helpers the code generator uses, which `emit_catalog` checks against
   * GNU `as`: the assembler then has no byte the backend lacks, and an encoder bug shows in the
   * catalog, the ISA table's parity leg, and the exec oracle at once. Branch and address operands
   * resolve through AsmTextTarget(); the driver repeats passes until labels settle, so the hook
   * just picks the shortest form that reaches. */
  int (*asm_stmt)(struct AsmText *a, char *stmt, U8 *out, char *err, int errcap);
} TargetBackend;

extern const TargetBackend rv_backend;      /* rv64 and rv32 (one lowering, xlen-switched) */
extern const TargetBackend x86_64_backend;  /* host/backend/x86/be_x86.c */
extern const TargetBackend arm64_backend;   /* host/backend/arm64/be_arm64.c — skeleton */
extern const TargetBackend arm32_backend;   /* host/backend/arm32/be_arm32.c — skeleton */
extern const TargetBackend m68k_backend;    /* host/backend/m68k/be_m68k.c — big-endian probe */

/* ── The target table ─────────────────────────────────────────────────────────────────────
 *
 * A target NAME, its descriptor and its backend, in one row. Defined in host/compiler.c and
 * NULL-terminated. Everything that used to pick a target from a string goes through
 * HolyTargetFind, so a name cannot be accepted in one place and unknown in another — the
 * failure that shape produced was a `--target` that silently compiled RISC-V. */
typedef struct HolyTargetEntry {
  const holyc_target  *tgt;
  const TargetBackend *be;
} HolyTargetEntry;

extern const HolyTargetEntry holyc_targets[];              /* [0] is rv64, the default */
const HolyTargetEntry *HolyTargetFind(const char *name);   /* NULL if unknown          */
const char *HolyTargetNames(void);                         /* "rv64, rv32, …" for messages */

#endif /* HOST_BACKEND_TARGET_BACKEND_H */
