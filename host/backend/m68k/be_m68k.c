/* host/backend/m68k/be_m68k.c — the Motorola 68000 TargetBackend: a PROBE.
 *
 * This arm is not scheduled and has no lowering. It was added as a sanity check: m68k is
 * big-endian, has two separate register files, and passes no arguments in registers, so
 * writing it down answers "does the shared code assume otherwise?" without waiting for anyone
 * to own the port. The answers are in docs/MULTIARCH.md §3n and in host/backend/m68k/regs.h.
 *
 * It refuses TWICE, for two different reasons, and the order matters:
 *
 *   1. host/compiler.c refuses any big-endian target BEFORE the IC walk, because the neutral
 *      AOT writer puts the import trailer and every initialised global into the blob in HOST
 *      byte order. That is axis M12 and it is unbuilt. Until it is, a big-endian blob would be
 *      silently wrong in its DATA while its code looked fine -- the worst available failure.
 *   2. If that guard were lifted, every IC here refuses by name, like the other skeletons.
 *
 * The first refusal is the one worth having: it is the compiler telling the truth about a
 * limitation that no test could have shown, since there is no lowering to run.
 */
#include "holyc_compiler.h"
#include "backend/target_backend.h"
#include "backend/emit.h"
#include "backend/m68k/regs.h"
#include <stdio.h>

#include "ic_names.inc"

const RegFile *m68k_regfile_get(void) { return &m68k_regfile; }

static void KBeginCompile(Compiler *cc) { (void)cc; }
static void KBeginPass(Compiler *cc)    { (void)cc; }

static int KRefuse(const char *why, U8 code) {
  fprintf(stderr, "holyc: --target m68k: %s -- %s (%#04x)\n", why, IcName(code), (unsigned)code);
  return 1;
}

static int KEmitExprPrologue(Compiler *cc, U8 *buf, U8 **pptr, I64 *prip) {
  (void)cc; (void)buf; (void)pptr; (void)prip;
  fprintf(stderr, "holyc: --target m68k: no frameless-expression prologue yet\n");
  return 1;
}

static int KEmitHelpers(Compiler *cc, U8 *buf, U8 **pptr, I64 *prip) {
  (void)cc; (void)buf; (void)pptr; (void)prip;
  return 0;
}

static int KEmitOneIC(Compiler *cc, CIntermediateCode *ic, U8 *buf, U8 **pptr, I64 *prip,
                      I64 *psd, I64 *pcf, I64 data_base, Bool is_function, Bool has_call) {
  (void)cc; (void)buf; (void)pptr; (void)prip; (void)psd; (void)pcf; (void)data_base;
  (void)is_function; (void)has_call;
  return KRefuse("no lowering yet for", ic->ic_code);
}

const TargetBackend m68k_backend = {
  /*name*/              "m68k",
  /*begin_compile*/     KBeginCompile,
  /*begin_pass*/        KBeginPass,
  /*emit_expr_prologue*/KEmitExprPrologue,
  /*emit_helpers*/      KEmitHelpers,
  /*emit_one_ic*/       KEmitOneIC,
};
