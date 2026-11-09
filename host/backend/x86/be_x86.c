/* host/backend/x86/be_x86.c — the x86-64 TargetBackend (host/backend/target_backend.h).
 *
 * WHAT THIS IS AT THIS MILESTONE. The x86-64 side of the M4c vtable, implementing NO IC
 * lowering yet: every IC is refused by name. That is the deliverable, not a placeholder.
 * It makes `--target x86-64` a real selection with a real backend behind it, and it proves
 * the seam carries a non-RISC-V target end to end, while the compiler cannot yet emit a
 * single wrong x86 byte.
 *
 * WHY REFUSE RATHER THAN EMIT NOTHING. An unimplemented IC that silently emitted zero
 * bytes would produce a blob that assembles, links, boots and is wrong — and this tree has
 * paid for that exact shape twice: a declared-but-undefined call that `jalr`s through an
 * import slot left at 0 (absent from the import trailer, so no gate saw it), and a
 * swallowed compiler failure that staged a stale artifact and was then mistaken for a
 * relocation bug. So an incomplete backend fails the compile, and names the IC it could
 * not lower. As lowering lands, codes move out of the refusal one at a time, and the
 * refusal itself is the TODO list.
 *
 * The encoder (x86_enc.c / x86_asm.c, generated from Compiler/OpCodes.DD) is deliberately
 * NOT linked in yet: nothing here needs it until the first IC is lowered, and keeping it
 * out keeps this slice's blast radius at zero. It is exercised standalone by
 * `make x86-asm-stress` and on QEMU by `make x86-p0-smoke`.
 */
#include "holyc_compiler.h"
#include "backend/target_backend.h"
#include <stdio.h>

/* IC code -> name, generated from the header that defines them. A refusal that printed
 * only `0x92` would send the reader to count defines; see tools/ic/gen_ic_names.py. */
#include "ic_names.inc"

/* No per-compile or per-pass state yet — there is no lowering to reset. These are not
 * optional: the driver calls every hook unconditionally, and a NULL hook would be a crash
 * rather than a diagnostic. */
static void X86BeginCompile(Compiler *cc) { (void)cc; }
static void X86BeginPass(Compiler *cc) { (void)cc; }

/* Runs BEFORE the IC walk, so this is the FIRST thing to refuse for a frameless expression
 * that makes a call -- the REPL/JIT shape. It refuses rather than returning silently: once
 * ICs do lower, a silent prologue would emit an expression that never saved the return
 * address, which is the blob-with-a-hole this interface exists to prevent. */
static int X86EmitExprPrologue(Compiler *cc, U8 *buf, U8 **pptr, I64 *prip) {
  (void)cc; (void)buf; (void)pptr; (void)prip;
  fprintf(stderr,
          "holyc: --target x86-64: no frameless-expression prologue (the return address\n"
          "  would go unsaved). Not implemented yet; the compile stops here.\n");
  return 1;
}

static void X86EmitHelpers(Compiler *cc, U8 *buf, U8 **pptr, I64 *prip) {
  (void)cc; (void)buf; (void)pptr; (void)prip;   /* no out-of-line helpers on x86-64 yet */
}

static int X86EmitOneIC(Compiler *cc, CIntermediateCode *ic, U8 *buf, U8 **pptr,
                        I64 *prip, I64 *psd, I64 *pcf, I64 data_base,
                        Bool is_function, Bool has_call) {
  (void)cc; (void)buf; (void)pptr; (void)prip; (void)psd; (void)pcf;
  (void)data_base; (void)is_function; (void)has_call;
  fprintf(stderr,
          "holyc: --target x86-64: no lowering for %s (%#04x).\n"
          "  The x86-64 backend selects, sizes and refuses; IC lowering is not implemented\n"
          "  yet, so the compile stops here rather than emitting a blob with a hole in it.\n",
          IcName(ic->ic_code), (unsigned)ic->ic_code);
  return 1;
}

const TargetBackend x86_64_backend = {
  /*name*/              "x86-64",
  /*begin_compile*/     X86BeginCompile,
  /*begin_pass*/        X86BeginPass,
  /*emit_expr_prologue*/X86EmitExprPrologue,
  /*emit_helpers*/      X86EmitHelpers,
  /*emit_one_ic*/       X86EmitOneIC,
};
