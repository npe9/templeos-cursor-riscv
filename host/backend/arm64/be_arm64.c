/* host/backend/arm64/be_arm64.c — the AArch64 TargetBackend (host/backend/target_backend.h).
 *
 * WHAT THIS IS AT THIS MILESTONE: a registered arm with a role map, a measured decision about
 * the eval stack, and NO IC LOWERING. Every IC is refused by name. `--target arm64` therefore
 * fails loudly and writes no artifact, which is the only honest state for a backend that is
 * not finished (see the refusal note in host/backend/x86/be_x86.c for the two bugs this tree
 * has already paid for in the other direction).
 *
 * WHY IT EXISTS BEFORE IT WORKS. The arms are being brought up TOGETHER, so that nothing is
 * bent into shape for one ISA: a lowering written against x86 alone can be x86-shaped without
 * anyone noticing, and the shared code can grow an `if (arch == ...)` escape that looks local.
 * Registering every scheduled arm first — with a role file that disagrees with the others on
 * purpose (see regs.h) and a refusal for every IC — makes the per-arm demand MEASURABLE
 * (`HOLYC_IC_SURVEY=1`) and makes the next lowering land on all arms or on none.
 *
 * THE EVAL STACK IS 16 BYTES PER SLOT ON THIS ARM, AND THAT IS NOT A STYLE CHOICE.
 * rv64 and x86-64 both keep the eval stack as 8-byte slots on `sp`. AArch64 cannot: with
 * SCTLR_EL1.SA set, using `sp` as the base of a load or store while it is not 16-byte aligned
 * raises an SP alignment fault. So a slot is 16 bytes with the value in the low 8 and `sp`
 * stays 16-aligned at every instruction boundary. The descriptor records it
 * (`holyc_target_arm64.slot_size == 16`).
 *
 * AND THAT FIELD HAS NO READER YET, WHICH IS A BLOCKER AND NOT A DETAIL. An earlier version of
 * this comment said this file "reads it from there"; nothing does -- grep `slot_size` and every
 * hit is a definition or a comment. The reason it is not a one-line fix: IC operands arriving
 * here are eval-stack BYTES already computed at 8 per slot by the neutral walker (x86's last
 * case does `*psd -= adj / 8` to get back to slots), so a 16-byte slot is not a fact this
 * backend can keep to itself. Before the first arm64 lowering lands, every IC whose operand is
 * eval-stack bytes or a slot offset has to be enumerated, and then one of two things chosen:
 * this backend rescales on the way in, or arm64 keeps its own eval-stack pointer in a register
 * and leaves `sp` alone. Choosing by writing the first lowering and seeing what breaks is how
 * the 8-per-slot assumption gets baked in a second time.
 *
 * MEASURED, AND MEASURED TO BE UNMEASURABLE HERE: on `qemu-system-aarch64 -M virt` with
 * -cpu cortex-a57/a72/max, SCTLR_EL1 reads 0x00c50838 at harness entry — SA (bit 3) is SET,
 * and SA0 (bit 4) with it — and an 8-mod-16 `sp` used as a load/store base does NOT fault.
 * QEMU does not raise this check; whether it omits it or implements it differently was not
 * verified here, and it makes no difference, because either way a passing QEMU run is not
 * evidence about this constraint. The 16-byte slot follows the ARM ARM, not the emulator,
 * because the arm that would disagree is a real board (docs/MULTIARCH.md: the board-only bug
 * classes QEMU cannot show).
 */
#include "holyc_compiler.h"
#include "backend/target_backend.h"
#include "backend/emit.h"
#include "backend/arm64/regs.h"
#include <stdio.h>

#include "ic_names.inc"

/* Silence the unused-object warning while the role map has no consumer: it is read by the
 * lowering as it lands, and deleting it until then would lose the reasoning in regs.h. */
const RegFile *arm64_regfile(void) { return &a64_regfile; }

static void A64BeginCompile(Compiler *cc) { (void)cc; }   /* no per-compile state yet */
static void A64BeginPass(Compiler *cc)    { (void)cc; }   /* no per-pass state yet    */

static int A64Refuse(const char *why, U8 code) {
  fprintf(stderr, "holyc: --target arm64: %s -- %s (%#04x)\n", why, IcName(code), (unsigned)code);
  return 1;
}

/* The frameless-expression prologue (the REPL/JIT path). Refusing is REQUIRED, not lazy: this
 * hook runs before the IC walk, so a backend that skipped it while its ICs lowered would emit
 * an expression that never saved the link register. x86-64 has this implemented and still
 * unreachable by any host entry point; see docs/MULTIARCH.md §3l. */
static int A64EmitExprPrologue(Compiler *cc, U8 *buf, U8 **pptr, I64 *prip) {
  (void)cc; (void)buf; (void)pptr; (void)prip;
  fprintf(stderr, "holyc: --target arm64: no frameless-expression prologue yet\n");
  return 1;
}

static int A64EmitHelpers(Compiler *cc, U8 *buf, U8 **pptr, I64 *prip) {
  (void)cc; (void)buf; (void)pptr; (void)prip;
  return 0;   /* no out-of-line helpers on this arm */
}

static int A64EmitOneIC(Compiler *cc, CIntermediateCode *ic, U8 *buf, U8 **pptr, I64 *prip,
                        I64 *psd, I64 *pcf, I64 data_base, Bool is_function, Bool has_call) {
  (void)cc; (void)buf; (void)pptr; (void)prip; (void)psd; (void)pcf; (void)data_base;
  (void)is_function; (void)has_call;
  return A64Refuse("no lowering yet for", ic->ic_code);
}

const TargetBackend arm64_backend = {
  /*name*/              "arm64",
  /*begin_compile*/     A64BeginCompile,
  /*begin_pass*/        A64BeginPass,
  /*emit_expr_prologue*/A64EmitExprPrologue,
  /*emit_helpers*/      A64EmitHelpers,
  /*emit_one_ic*/       A64EmitOneIC,
};
