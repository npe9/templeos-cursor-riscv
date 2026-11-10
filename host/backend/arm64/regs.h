/* host/backend/arm64/regs.h — AArch64 (A64) register numbers and the role map.
 *
 * ROLE CHOICES ARE DELIBERATELY A THIRD ARRANGEMENT. On RISC-V `a0` is ACC, ARG0 and RET0 at
 * once, and that one coincidence hid four separate call bugs (docs/MULTIARCH.md §3j). x86-64
 * splits ARG0 off but still has ACC == RET0 == RAX, so a lowering that confuses "the value I
 * computed" with "the value I return" passes on both. AArch64 here splits all three: ACC is
 * x9, ARG0 is x0 and RET0 is x0. A backend that uses ACC where it means RET0 produces a wrong
 * answer on exactly one arm, which is the point of running the arms together.
 *
 * NO ROLE_ZERO, AND NOT BECAUSE THE ISA LACKS ONE. A64 register number 31 is `xzr` in
 * data-processing forms and `sp` in memory-addressing forms — the same five bits mean
 * different registers depending on the instruction. RegFile maps a role to one number with no
 * place to record that, so a neutral path that used ROLE_ZERO as a load/store base would
 * silently address the STACK. The role is therefore absent (-1) and this backend's own
 * encoders name `xzr` directly, where the form is known. A -1 costs an extra `mov`; a 31
 * would cost correctness, and this tree has paid for silent-wrongness often enough.
 */
#ifndef HOST_BACKEND_ARM64_REGS_H
#define HOST_BACKEND_ARM64_REGS_H
#include "backend/target_backend.h"

enum {
  A_X0 = 0,  A_X1,  A_X2,  A_X3,  A_X4,  A_X5,  A_X6,  A_X7,
  A_X8,      A_X9,  A_X10, A_X11, A_X12, A_X13, A_X14, A_X15,
  A_X16,     A_X17, A_X18, A_X19, A_X20, A_X21, A_X22, A_X23,
  A_X24,     A_X25, A_X26, A_X27, A_X28, A_X29, A_X30, A_XZR_SP = 31,
};

#define A_ACC   A_X9    /* accumulator / eval-stack top                                     */
#define A_SCR0  A_X10
#define A_SCR1  A_X11
#define A_SCR2  A_X12
#define A_FP    A_X29
#define A_LR    A_X30
#define A_SP    A_XZR_SP

/* AAPCS64: x0-x7 are the integer argument registers (eight, where x86-64 SysV has six and
 * RV has eight), x0-x1 return, x29 FP, x30 LR, sp 16-byte aligned at all times. */
static const RegFile a64_regfile = { .phys = {
  [ROLE_ACC]   = A_ACC,
  [ROLE_SCR0]  = A_SCR0, [ROLE_SCR1] = A_SCR1, [ROLE_SCR2] = A_SCR2,
  [ROLE_ARG0]  = A_X0,   [ROLE_ARG1] = A_X1,   [ROLE_ARG2] = A_X2,  [ROLE_ARG3] = A_X3,
  [ROLE_ARG4]  = A_X4,   [ROLE_ARG5] = A_X5,   [ROLE_ARG6] = A_X6,  [ROLE_ARG7] = A_X7,
  [ROLE_SP]    = A_SP,   [ROLE_FP]   = A_FP,   [ROLE_LR]   = A_LR,
  [ROLE_RET0]  = A_X0,   [ROLE_RET1] = A_X1,
  [ROLE_ZERO]  = -1,                                  /* see the header note — not absent in the ISA */
  [ROLE_FSCR0] = -1,     [ROLE_FSCR1] = -1,           /* F64 is M5; no soft-float bridge yet */
} };

#endif /* HOST_BACKEND_ARM64_REGS_H */
