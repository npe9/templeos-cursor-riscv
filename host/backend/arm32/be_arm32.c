/* host/backend/arm32/be_arm32.c — the ARM A32 TargetBackend (host/backend/target_backend.h).
 *
 * WHAT THIS IS AT THIS MILESTONE: a registered arm with a role map and NO IC LOWERING. Every
 * IC is refused by name, so `--target arm32` fails loudly and writes no artifact. See
 * host/backend/arm64/be_arm64.c for why the arms are registered together before any of them
 * is finished.
 *
 * THIS IS THE ARM THAT COSTS SOMETHING, AND rv32 IS NOT THE PRECEDENT IT LOOKS LIKE.
 * rv64, x86-64 and AArch64 hold an `I64` in one register. ARM32 does not: every 64-bit value
 * is a register PAIR, which is axis M8 in docs/MULTIARCH.md §3a. rv32 is ILP32 too and solves
 * it ALREADY — it agrees with rv64 on all 14 cross-ISA oracle cases — but it solves it in a
 * way this arm cannot borrow:
 *
 *   rv32 lifts PER WORD, below the IC walker. host/compiler.c still lowers ICs to rv64 words;
 *   `Rv32Lift` rewrites each word into rv32 words with lo/hi register pairs (a0:a1, t0:t3,
 *   t1:t4, t2:t5) and keeps the 8-byte slot stride as {lo @+0, hi @+4}. That trick exists
 *   only because rv32 and rv64 ARE THE SAME ISA: there is a 64-bit word stream to rewrite.
 *   ARM32 has no 64-bit sibling stream, so its pairs have to be produced at the IC level —
 *   which is exactly where `RegFile`'s one-physical-register-per-role bites (see regs.h).
 *
 * What DOES transfer from rv32 is convention, not code: the slot layout {lo @+0, hi @+4}, call
 * arguments as pairs, and the sizing invariant that an expansion's WORD COUNT may depend only
 * on opcode/registers/shift amount, never on an immediate — break that and the AOT sizing pass
 * and the emit pass disagree. Writing an ARM-shaped pair expander inside this file is still the
 * wrong move; the point is that it is not rv32's expander either.
 *
 * So this arm stays a skeleton on purpose, and `HOLYC_IC_SURVEY=1` plus the refusal are what
 * order the work.
 */
#include "holyc_compiler.h"
#include "backend/target_backend.h"
#include "backend/emit.h"
#include "backend/arm32/regs.h"
#include <stdio.h>

#include "ic_names.inc"

const RegFile *arm32_regfile(void) { return &a32_regfile; }

static void A32BeginCompile(Compiler *cc) { (void)cc; }
static void A32BeginPass(Compiler *cc)    { (void)cc; }

static int A32Refuse(const char *why, U8 code) {
  fprintf(stderr, "holyc: --target arm32: %s -- %s (%#04x)\n", why, IcName(code), (unsigned)code);
  return 1;
}

static int A32EmitExprPrologue(Compiler *cc, U8 *buf, U8 **pptr, I64 *prip) {
  (void)cc; (void)buf; (void)pptr; (void)prip;
  fprintf(stderr, "holyc: --target arm32: no frameless-expression prologue yet\n");
  return 1;
}

static int A32EmitHelpers(Compiler *cc, U8 *buf, U8 **pptr, I64 *prip) {
  (void)cc; (void)buf; (void)pptr; (void)prip;
  return 0;
}

static int A32EmitOneIC(Compiler *cc, CIntermediateCode *ic, U8 *buf, U8 **pptr, I64 *prip,
                        I64 *psd, I64 *pcf, I64 data_base, Bool is_function, Bool has_call) {
  (void)cc; (void)buf; (void)pptr; (void)prip; (void)psd; (void)pcf; (void)data_base;
  (void)is_function; (void)has_call;
  return A32Refuse("no lowering yet for", ic->ic_code);
}

const TargetBackend arm32_backend = {
  /*name*/              "arm32",
  /*begin_compile*/     A32BeginCompile,
  /*begin_pass*/        A32BeginPass,
  /*emit_expr_prologue*/A32EmitExprPrologue,
  /*emit_helpers*/      A32EmitHelpers,
  /*emit_one_ic*/       A32EmitOneIC,
};
