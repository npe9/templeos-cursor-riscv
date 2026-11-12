/* host/backend/m68k/regs.h — Motorola 68000 register numbers and the role map.
 *
 * WHY THIS ARM EXISTS: IT IS A SANITY CHECK, NOT A SCHEDULED TARGET. Every arm admitted so
 * far is little-endian, holds its arithmetic in one undifferentiated register file, and passes
 * at least four arguments in registers. m68k is none of those things, so writing its role map
 * answers a question the other arms cannot: does the seam ASSUME any of that? It does, in
 * three measured places -- see docs/MULTIARCH.md §3n. It is registered so `--target m68k`
 * refuses for a stated structural reason instead of being a target nobody has tried.
 *
 * TWO REGISTER FILES, AND THE ROLE MAP CANNOT SAY WHICH. m68k has d0-d7 (data: arithmetic,
 * logic, shifts) and a0-a7 (address: memory bases, with a7 the stack pointer). The two are
 * NOT interchangeable -- `add.l d1,d0` and `move.l (a1),d0` need different KINDS of register
 * -- and in the instruction encoding each file is numbered 0-7 in its own field. So
 * `RegFile` CANNOT SAY WHICH FILE A ROLE IS IN. It stores one number per role and nothing
 * else, so `phys[ROLE_SCR0] == 1` carries no answer to "d1 or a1?" -- and the ISA needs that
 * answer to pick an OPCODE, not merely to fill a field. A neutral path that took ROLE_SCR0 as
 * an addend and ROLE_SCR1 as a memory base would be right about one and wrong about the other,
 * and nothing in the type would object.
 *
 * The table below does disambiguate, by writing address-bearing roles as 8+n -- but that is a
 * convention THIS FILE INVENTS, known to no neutral reader and to no other backend, and a
 * number that means something different per arm is exactly what `phys` was supposed to stop
 * being. So the encoding below is a WITNESS to the gap, not a fix for it: the fix is a class
 * alongside the number (or per-class role sets), and it is the NEW AXIS absent from §3a's
 * table before this arm: "split register classes" (M15).
 *
 * NO ARGUMENT REGISTERS AT ALL. The System V m68k ABI passes every argument on the stack and
 * returns in d0 (d0:d1 for a 64-bit value). ARG0..ARG7 are therefore all absent, where rv64
 * and arm64 have eight, x86-64 six and arm32 four. An admitted arm has never had zero.
 *
 * NO LINK REGISTER, like x86: `bsr`/`jsr` push the return address on the stack.
 * NO HARDWIRED ZERO, like x86 and ARM.
 */
#ifndef HOST_BACKEND_M68K_REGS_H
#define HOST_BACKEND_M68K_REGS_H
#include "backend/target_backend.h"

/* Data registers 0-7; address registers as 8+n, a local convention (see the header note). */
enum {
  K_D0 = 0, K_D1, K_D2, K_D3, K_D4, K_D5, K_D6, K_D7,
  K_A0 = 8, K_A1, K_A2, K_A3, K_A4, K_A5, K_A6, K_A7,
};

/* THE ACCUMULATOR IS A PAIR, AND IT ATE WHAT SCR0 USED TO BE. An `I64` needs two data
 * registers, and the SysV m68k 64-bit return is specifically (d0 HIGH, d1 LOW) -- so d1 is
 * not available as a scratch, and the role map's first draft had `ROLE_SCR0 = K_D1` sitting
 * on top of the accumulator's own high half. Nothing in `RegFile` could have objected: it
 * maps a role to ONE register and has no way to say that ROLE_ACC occupies two (M15's sibling
 * finding, docs/MULTIARCH.md §3m). The pairs are therefore named here, and the role map keeps
 * only the halves it can express.
 *
 * NOTE THE ORDER, which is the opposite of arm32's. m68k: d0 = high, d1 = low. AAPCS: r0 =
 * low, r1 = high. Two 32-bit arms in the same differential that disagree about pair order is
 * what makes a pair-order bug fail on exactly one of them. */
#define K_ACCHI K_D0    /* the ABI's 64-bit return is (d0 high, d1 low)               */
#define K_ACCLO K_D1
#define K_ACC   K_ACCHI /* the role map's single-register view of the pair             */
#define K_SCR0HI K_D2   /* the scratch PAIR, for a binary op's right-hand operand     */
#define K_SCR0LO K_D3
#define K_SCR0  K_SCR0HI
#define K_SCR1  K_D4
#define K_SCR2  K_A1    /* an ADDRESS scratch -- a different kind from SCR0/SCR1      */
/* A THIRD PAIR, which `RegFile` cannot name: its roles stop at ROLE_SCR2 and each row holds
 * ONE register, so a pair needs two rows the table does not have (the M15 finding again, this
 * time about arity rather than class). A chained comparison needs its middle operand to
 * survive a comparison that subtracts in place, which is five live pairs at once. d5 and d6
 * are the cheapest: no role claims them, and this arm has eight data registers where arm32
 * had to take its spare pair out of r0-r3. */
#define K_SCR3HI K_D5
#define K_SCR3LO K_D6
/* A SECOND ADDRESS SCRATCH, which RegFile cannot name either -- its roles stop at ROLE_SCR2
 * and that one is already an address register (K_A1). The unwind needs TWO live addresses at
 * once: the handler context record and the address of __try_top, and on this arm a store
 * through either has to go via an address register because there is no data-register
 * addressing mode. a2 is free -- a0 appears only in catalog rows and in lowerings that finish
 * with it, a3-a5 are untouched -- and taking a2 rather than a0 keeps the unwind clear of
 * IC_LEA and IC_DEREF, which both use a0 as their working address. */
#define K_SCR4  K_A2

#define K_FP    K_A6
#define K_SP    K_A7

static const RegFile m68k_regfile = { .phys = {
  [ROLE_ACC]   = K_ACC,
  [ROLE_SCR0]  = K_SCR0, [ROLE_SCR1] = K_SCR1,
  [ROLE_SCR2]  = K_SCR2,                              /* address class, unlike SCR0/SCR1 */
  [ROLE_ARG0]  = -1,     [ROLE_ARG1] = -1, [ROLE_ARG2] = -1, [ROLE_ARG3] = -1,
  [ROLE_ARG4]  = -1,     [ROLE_ARG5] = -1, [ROLE_ARG6] = -1, [ROLE_ARG7] = -1,
                                                      /* SysV m68k: ALL arguments on the stack */
  [ROLE_SP]    = K_SP,   [ROLE_FP]   = K_FP,
  [ROLE_LR]    = -1,                                  /* bsr/jsr push the return address  */
  [ROLE_RET0]  = K_D0,   [ROLE_RET1] = K_D1,          /* a 64-bit return is the pair      */
                                                      /* ... and so is ROLE_ACC: see above */
  [ROLE_ZERO]  = -1,
  [ROLE_FSCR0] = -1,     [ROLE_FSCR1] = -1,
} };

#endif /* HOST_BACKEND_M68K_REGS_H */
