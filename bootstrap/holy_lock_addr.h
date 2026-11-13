/* bootstrap/holy_lock_addr.h — the ONE definition of the HolyC `lock` word's address.
 *
 * `lock stmt;` / `lock {…}` is lowered by the host compiler to a spin on a single word
 * (IC_LOCK_ENTER / IC_LOCK_LEAVE).  That word had TWO independent definitions of its
 * address, one in host/holyc_compiler.h and one in bootstrap/holy_rt.h, in different
 * translation units, each `#ifndef`-guarded so neither could see the other.  They agreed
 * only because somebody typed 0x87001F00 twice:
 *
 *   - host/compiler.c's EmitLockEnter/EmitLockLeave emit the amoswap spin, and
 *   - bootstrap/holy_rt.h's HolyLock()/HolyUnlock() do __atomic_exchange_n on the same
 *     address for the C-runtime path.  Those two are published to compiled code as the
 *     runtime imports `Lock` and `Unlock` (bootstrap/holy_rt_names.h), so they are REPL
 *     surface even though nothing in the tree calls them.
 *
 * Two literals for one lock is the worst shape a lock can have: edit one and the two halves
 * silently stop excluding each other, with no gate able to see it — the same class as an
 * import quietly filled by the C runtime.  So the literal lives here, once, and both halves
 * include this file.
 *
 * It is 0x87001F00 because that is RISC-V kernel RAM near SYS_FIXED_AREA on the transitional
 * REPL (templeos-riscv/PLATFORM.md).  It is unmapped on every other arm, which is why the
 * compiler carries the address PER TARGET (`stmt_lock_addr` in host/backend/target.h) and
 * only the two RISC-V descriptors take the value from here.
 */
#ifndef HOLY_LOCK_ADDR_H
#define HOLY_LOCK_ADDR_H

/* `UL` and not `ULL`, so that the constant is pointer-width wherever this header lands: under
 * ILP32 `ULL` would make a 64-bit constant that then has to be cast down to a 32-bit pointer.
 * The value fits in 32 bits, so `UL` is right in both widths, and the compiler side widens it
 * into a `uint64_t` field at no cost.
 *
 * MEASURED, so that the reason above is not mistaken for a description of the build: NOTHING
 * compiles this header for ILP32 today. rv32's exec-oracle harness is crt0_rv32.S, which does
 * not include bootstrap/holy_rt.h, and the tree's only `-mabi=ilp32` compile is opentitan's
 * bare .S (tests/scripts/build_kernel_plat.sh). `UL` is therefore a choice made for the rv32
 * image that ARCH_RISCV32 will build, not one any current gate exercises. */
#ifndef HOLYC_STMT_LOCK_ADDR
#define HOLYC_STMT_LOCK_ADDR 0x87001F00UL
#endif

#endif /* HOLY_LOCK_ADDR_H */
