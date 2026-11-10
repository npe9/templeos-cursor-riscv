/* host/backend/arm32/regs.h — ARM A32 (AArch32, ARMv7-A) register numbers and the role map.
 *
 * WHY THIS ARM IS HERE AT ALL. AArch64 adds no axis that rv64 and x86-64 together do not
 * already cover (docs/MULTIARCH.md §3a): flags-based comparison and the absent zero register
 * come from x86, fixed 4-byte little-endian encoding from RV. ARM32 is the arm that adds a
 * real one — `I64` does not fit a register, so every 64-bit value is a PAIR. Running it next
 * to the 64-bit arms is what stops the shared code from quietly assuming one value lives in
 * one register.
 *
 * AND THE INTERFACE CANNOT SAY THAT YET. `RegFile` maps a role to ONE physical register.
 * ROLE_ACC can therefore name r4 but not the pair (r4,r5), and ROLE_RET0/ROLE_RET1 happen to
 * express the AAPCS `I64` return (r0,r1) only because two roles already existed for an
 * unrelated reason. This is a finding about the vtable, not a detail of this file: the
 * pair-expander milestone (M8) needs either paired roles or one shared expander above the
 * backends, and it is better to know that from the role map than from a wrong answer later.
 * The skeleton below therefore records the LOW register of each role and refuses every IC.
 *
 * ROLE CHOICES. ACC is r4, which is callee-saved under AAPCS — so a value in ACC survives a
 * call and the prologue pays for it, the opposite trade from x86 (ACC = RAX, caller-saved)
 * and a third again from AArch64 (ACC = x9). Four register files that disagree about which
 * role is which register is the cheapest insurance this port has against a lowering that
 * works for one reason on one arm.
 *
 * ARM32 genuinely has NO hardwired-zero register, so ROLE_ZERO = -1 here is the plain fact
 * (AArch64's -1 is a different situation; see host/backend/arm64/regs.h).
 */
#ifndef HOST_BACKEND_ARM32_REGS_H
#define HOST_BACKEND_ARM32_REGS_H
#include "backend/target_backend.h"

enum {
  M_R0 = 0, M_R1, M_R2,  M_R3,  M_R4,  M_R5,  M_R6,  M_R7,
  M_R8,     M_R9, M_R10, M_R11, M_R12, M_R13, M_R14, M_R15,
};

#define M_ACC   M_R4    /* accumulator LOW half; the high half is M_R5 when I64 lands (M8) */
#define M_ACCHI M_R5
#define M_SCR0  M_R6
#define M_SCR1  M_R7
#define M_SCR2  M_R12   /* ip — caller-saved scratch                                       */
/* A FOURTH scratch, which the role map cannot express: `RegFile` stops at ROLE_SCR2. A 64-bit
 * multiply needs two DISTINCT destination registers for `umull` plus both operand pairs, which
 * is five live registers at once, and r3 is the cheapest one to take: it is caller-saved, so no
 * prologue has to grow, and no value lives in r0-r3 BETWEEN ICs on this arm -- the argument
 * registers are loaded from the eval stack immediately before the branch that uses them. That
 * last sentence is the constraint M8 must not break. */
#define M_SCR3  M_R3
#define M_FP    M_R11
#define M_SP    M_R13
#define M_LR    M_R14
#define M_PC    M_R15   /* readable as a GPR, unlike every other arm here                  */

/* AAPCS: r0-r3 argument registers (four, against six on x86-64 and eight on AArch64 and RV),
 * further arguments on the stack; r0 or (r0,r1) returns; 8-byte stack alignment at public
 * interfaces, not 16.
 *
 * AND M8 USES NONE OF THEM. The argument block is the caller's eval stack and nothing travels
 * in a register, so ROLE_ARG* is -1 here -- a DEVIATION FROM AAPCS, recorded rather than
 * hidden, because the rows said r0-r3 while the backend passed on the stack and the next
 * reader would have believed the rows. AAPCS matters the day HolyC calls a C ABI function and
 * not before; it is then a per-arm refinement of this convention, not a different design.
 * m68k's ABI already passes everything on the stack, which is why stack-only is the shape the
 * two pair arms share.
 *
 * SETTING THEM TO -1 CHANGES NOTHING TODAY, and that was checked rather than assumed: ROLE_ARG*
 * is declared in backend/target_backend.h and read by NO neutral code -- every backend fills
 * the rows in and none of them, nor the shared emitter, looks one up. The value of the change
 * is that the file stops making a claim the code does not keep. */
static const RegFile a32_regfile = { .phys = {
  [ROLE_ACC]   = M_ACC,
  [ROLE_SCR0]  = M_SCR0, [ROLE_SCR1] = M_SCR1, [ROLE_SCR2] = M_SCR2,
  [ROLE_ARG0]  = -1,     [ROLE_ARG1] = -1,     [ROLE_ARG2] = -1,   [ROLE_ARG3] = -1,
  [ROLE_ARG4]  = -1,     [ROLE_ARG5] = -1,     [ROLE_ARG6] = -1,   [ROLE_ARG7] = -1,
                                   /* M8 passes every argument on the STACK -- see above  */
  [ROLE_SP]    = M_SP,   [ROLE_FP]   = M_FP,   [ROLE_LR]   = M_LR,
  [ROLE_RET0]  = M_R0,   [ROLE_RET1] = M_R1,              /* an I64 return IS the pair      */
  [ROLE_ZERO]  = -1,                                      /* the ISA has none               */
  [ROLE_FSCR0] = -1,     [ROLE_FSCR1] = -1,
} };

#endif /* HOST_BACKEND_ARM32_REGS_H */
