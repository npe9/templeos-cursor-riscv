/* host/backend/m68k/be_m68k.c — the Motorola 68000 TargetBackend: a PROBE.
 *
 * This arm is not scheduled and has no lowering. It was added as a sanity check: m68k is
 * big-endian, has two separate register files, and passes no arguments in registers, so
 * writing it down answers "does the shared code assume otherwise?" without waiting for anyone
 * to own the port. The answers are in docs/MULTIARCH.md §3n and in host/backend/m68k/regs.h.
 *
 * IT REFUSES IN TWO PLACES, and what each one means has NARROWED since this arm was added:
 *
 *   1. host/compiler.c refuses a unit that has a non-zero MULTI-BYTE INITIALISED GLOBAL,
 *      naming the global and its byte count, because the neutral AOT writer still lays the
 *      globals data section out in HOST byte order (axis M12, open). It is no longer a
 *      blanket big-endian refusal: the import trailer's words now go out in the target's
 *      order (PutTargetU64), so a unit with no such global passes this point. The narrowing
 *      was forced by measurement -- `data_total` is ~2.3 KB even for a source that declares
 *      nothing, because the compiler's own runtime globals live there, so the original
 *      "any data at all" guard refused every unit for a reason that was not true of most.
 *   2. Every IC here refuses by name, like the other skeletons. That is where any real
 *      `--target m68k` compile stops today.
 *
 * The first refusal is the one worth having: it is the compiler telling the truth about a
 * limitation that no test could have shown, since there is no lowering to run. The HARNESS,
 * by contrast, IS exercised -- `make arm-harness-check` boots this arm's harness under
 * qemu-system-m68k and reads a hand-assembled blob's d0:d1 back as an ORACLE line, so when
 * the first lowering lands only one half of the pair is new.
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
