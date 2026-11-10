/* host/backend/arm32/be_arm32.c — the ARM A32 TargetBackend (host/backend/target_backend.h).
 *
 * WHAT THIS IS AT THIS MILESTONE: a registered arm with a role map and NO IC LOWERING. Every
 * IC is refused by name, so `--target arm32` fails loudly and writes no artifact. See
 * host/backend/arm64/be_arm64.c for why the arms are registered together before any of them
 * is finished.
 *
 * THIS IS THE ARM THAT COSTS SOMETHING. The other three (rv64, rv32, x86-64) and AArch64 all
 * hold an `I64` in one register. ARM32 does not: every 64-bit value is a register PAIR, which
 * is axis M8 in docs/MULTIARCH.md §3a and the one axis none of the admitted arms covers. Two
 * consequences are already visible without writing a single instruction:
 *
 *   1. `RegFile` cannot express a pair (host/backend/arm32/regs.h records why, and which
 *      register is the low half of each role). That is a finding about the vtable.
 *   2. rv32 is in the same position and has been registered since M0 — it reaches `P0` and
 *      refuses wide `I64` by construction (`holyc_target_rv32`), so the pair expander, when
 *      it is written, is SHARED work between two arms and not an ARM detail. Writing it
 *      inside this file would be exactly the kind of per-ISA hack these arms exist to catch.
 *
 * So this arm stays a skeleton on purpose until the expander exists above the backends, and
 * `HOLYC_IC_SURVEY=1` plus the refusal are what order that work.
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
