#!/bin/bash
# FU740 sibling agreement: hifive_unmatched and qb50 run the SAME die, so every
# per-chip symbol must resolve to the same value in both, and the two .configs may
# differ ONLY in the handful of lines that name the platform.
#
# WHY THIS EXISTS. qb50's first build got sixteen per-chip symbols wrong -- UART_IRQ
# 39 -> 0, CLINT_MTIMECMP_OFF 0x4008 -> 0x4000, the PLIC offsets silently replaced by
# virt's, every SiFive/PCIe base zeroed -- because nineteen Kconfig defaults keyed on
# `PLATFORM_HIFIVE_UNMATCHED` and a sibling platform matches none of them. The plat
# smoke PASSED anyway: the console is UART0 by polled MMIO, which needs none of those
# symbols. The only tell was a 5,608-byte plat.bin difference noticed by hand. This
# script is that hand-check, made standing.
#
# The symbols below are asserted POSITIVELY -- present AND equal AND equal to the
# expected literal -- not merely "the two files agree". Two symbols that are both
# absent agree perfectly, and that is the exact shape of the bug being gated: the
# broken build had CONFIG_SIFIVE_PRCI_BASE=0x0 on one side, which a pure diff of a
# grep that finds nothing on either side would have called a match.
set -u
SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
TOS="$ROOT/templeos-riscv"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT
rc=0

# Per-chip symbols, with the FU740 value each MUST have. Sourced from the FU740-C000
# manual v1p6 Table 15 and the board measurements in docs/HIFIVE_UNMATCHED.md.
CHIP_SYMS="
CONFIG_SOC_FU740=y
CONFIG_UART_BASE=0x10010000
CONFIG_UART_IRQ=39
CONFIG_UART_SIFIVE=y
CONFIG_SIFIVE_UART1_BASE=0x10011000
CONFIG_SIFIVE_GPIO_BASE=0x10060000
CONFIG_SIFIVE_PRCI_BASE=0x10000000
CONFIG_SIFIVE_ETH_BASE=0x10090000
CONFIG_GEM_IRQ=55
CONFIG_CLINT_BASE=0x02000000
CONFIG_CLINT_MTIMECMP_OFF=0x4008
CONFIG_PLIC_BASE=0x0C000000
CONFIG_PLIC_ENABLE_OFF=0x2080
CONFIG_PLIC_THRESHOLD_OFF=0x201000
CONFIG_PLIC_CLAIM_OFF=0x201004
CONFIG_SIFIVE_QSPI0_BASE=0x10040000
CONFIG_SIFIVE_QSPI0_MAP_BASE=0x20000000
CONFIG_SIFIVE_QSPI2_BASE=0x10050000
CONFIG_SIFIVE_I2C0_BASE=0x10030000
CONFIG_SIFIVE_PWM0_BASE=0x10020000
CONFIG_SIFIVE_PWM1_BASE=0x10021000
CONFIG_SIFIVE_L2_BASE=0x02010000
CONFIG_PCIE_DBI_BASE=0xE00000000
CONFIG_PCIE_ECAM_BASE=0xDF0000000
CONFIG_TIMEBASE_FREQ=1000000
CONFIG_DRAM_BASE=0x80000000
CONFIG_ENTRY_POINT=0x80200000
CONFIG_CFS_PSP_RESERVE_BASE=0x90000000
"
# CFS_PSP_RESERVE_BASE is the one line above that is NOT from the manual: it is our own
# memory-map choice (Kconfig `default 0x90000000 if SOC_FU740`), 256 MiB into DRAM with 16 GiB
# behind it. It belongs here for the same reason as the rest -- it is keyed on SOC_FU740, so a
# third sibling that matches no PLATFORM_* default silently gets 0, and a PSP base of 0 is the
# documented "this platform carries no cFS PSP" value. That reads as a configuration choice,
# not as a bug. Check 3 below is what demanded it: the symbol arrived in 6f3fb946, which
# added a SOC_FU740-keyed default without touching this list, and this gate -- and so
# kernel-plat-matrix, which runs it first -- has been RED from that commit until this one.

# Lines allowed to differ: the platform identity itself. Anything else is a finding.
ALLOWED_PREFIXES="
CONFIG_PLATFORM_HIFIVE_UNMATCHED
CONFIG_PLATFORM_QB50
CONFIG_PLATFORM_EXPERIMENTAL
CONFIG_PLATFORM_NAME
CONFIG_BOARD_UNMATCHED_WIRING
"

# Applying a defconfig does not only write .config: templeos-riscv/scripts/kconfig.py
# REGENERATES tracked files from it -- Kernel/RVAutoConf.HH, every Kernel/Drv/*Selected.HH,
# templeos-riscv/include/generated/*, and bootstrap/seed/MemMapSelected.hc. So this gate
# cannot just save and restore .config the way build_kernel_plat.sh does: it would exit
# leaving eleven tracked files in qb50 flavour, a state matching neither platform, in a
# tree where bootstrap/ holds someone else's uncommitted work.
#
# So record which tracked files are ALREADY dirty, and afterwards restore only the ones
# THIS SCRIPT dirtied. A file that was dirty before is left exactly alone -- restoring it
# would destroy work this gate has no business touching -- and a file that was clean
# before matched HEAD by definition, so checkout is the correct restore and loses nothing.
# Deliberately not `git stash`: that is a whole-tree write and this tree is shared.
SAVE=""
if [ -f "$TOS/.config" ]; then SAVE="$WORK/saved.config"; cp "$TOS/.config" "$SAVE"; fi
git -C "$ROOT" status --porcelain --untracked-files=no 2>/dev/null \
  | sed -E 's/^.{3}//' | sort > "$WORK/dirty.before"

restore() {
  if [ -n "$SAVE" ]; then cp "$SAVE" "$TOS/.config"
  else make -C "$TOS" defconfig-virt >/dev/null 2>&1 || true; fi
  git -C "$ROOT" status --porcelain --untracked-files=no 2>/dev/null \
    | sed -E 's/^.{3}//' | sort > "$WORK/dirty.after"
  mine="$(comm -13 "$WORK/dirty.before" "$WORK/dirty.after")"
  if [ -n "$mine" ]; then
    printf '%s\n' "$mine" | while IFS= read -r f; do
      [ -n "$f" ] && git -C "$ROOT" checkout -- "$f" 2>/dev/null || true
    done
  fi
}

for m in hifive_unmatched qb50; do
  if ! make -C "$TOS" "defconfig-$m" >/dev/null 2>&1; then
    echo "FAIL — defconfig-$m does not exist or failed to apply" >&2
    restore; exit 1
  fi
  cp "$TOS/.config" "$WORK/$m.config"
done
restore

# --- 1. every per-chip symbol present and exactly right in BOTH -------------
for pair in $CHIP_SYMS; do
  sym="${pair%%=*}"
  want="${pair#*=}"
  for m in hifive_unmatched qb50; do
    got="$(grep -E "^${sym}=" "$WORK/$m.config" | head -1 | cut -d= -f2-)"
    if [ -z "$got" ]; then
      echo "FAIL — $m: $sym is ABSENT (expected $want)" >&2
      echo "       an absent symbol agrees with an absent symbol; that is the bug." >&2
      rc=1
    elif [ "$got" != "$want" ]; then
      echo "FAIL — $m: $sym=$got, expected $want" >&2
      rc=1
    fi
  done
done

# --- 2. the two .configs differ ONLY in platform-identity lines -------------
changed="$(diff "$WORK/hifive_unmatched.config" "$WORK/qb50.config" \
           | grep -E '^[<>]' | sed -E 's/^[<>] //' | sed -E 's/^# (CONFIG_[A-Z0-9_]+) is not set$/\1/' \
           | sed -E 's/=.*$//' | sed -E 's/^#.*$//' | grep -E '^CONFIG_' | sort -u)"
for sym in $changed; do
  ok=0
  for pfx in $ALLOWED_PREFIXES; do [ "$sym" = "$pfx" ] && ok=1; done
  if [ "$ok" -eq 0 ]; then
    echo "FAIL — $sym differs between hifive_unmatched and qb50, but it is not a" >&2
    echo "       platform-identity symbol. Same die: either it is a per-chip value" >&2
    echo "       that must agree (add it to CHIP_SYMS), or qb50 has really diverged" >&2
    echo "       from the Unmatched and that divergence belongs in ALLOWED_PREFIXES" >&2
    echo "       with a board measurement beside it." >&2
    rc=1
  fi
done

# --- 3. CHIP_SYMS must COVER every SOC_FU740-keyed default in Kconfig -------
# Without this the list goes stale silently. Nine SiFive/PCIe bases were re-keyed to
# SOC_FU740 and then left out of CHIP_SYMS: check 1 never looked at them, and check 2
# could only have caught them if the two platforms DISAGREED -- but both being wrong
# in the same direction is the entire failure mode here. So derive what must be
# asserted from Kconfig rather than trusting the literal list above.
keyed="$(grep -nE '^[[:space:]]*default .*SOC_FU740' "$TOS/Kconfig" | cut -d: -f1 | while read -r n; do
           sed -n "1,${n}p" "$TOS/Kconfig" | grep -E '^config [A-Z0-9_]+$' | tail -1
         done | sed 's/^config /CONFIG_/' | sort -u)"
asserted="$(printf '%s\n' $CHIP_SYMS | sed -E 's/=.*$//' | grep -E '^CONFIG_' | sort -u)"
for sym in $keyed; do
  if ! printf '%s\n' "$asserted" | grep -qx "$sym"; then
    echo "FAIL - $sym has a 'default ... if SOC_FU740' in Kconfig but is absent from" >&2
    echo "       CHIP_SYMS, so nothing asserts its value. Add it with the FU740" >&2
    echo "       literal from the manual: otherwise the re-key can zero it on BOTH" >&2
    echo "       platforms at once and every check in this file still passes." >&2
    rc=1
  fi
done
if [ -z "$keyed" ]; then
  echo "FAIL - found no 'default ... if SOC_FU740' line in Kconfig at all, so the" >&2
  echo "       coverage check above demanded nothing. Wrong file or wrong pattern." >&2
  rc=1
fi

# --- 4. the gate must be able to SEE something ------------------------------
# A pass above is worthless if the diff found nothing at all: the two platforms are
# supposed to differ in their identity. Zero changed lines means the configs are the
# same file, which means one defconfig did not apply.
n_changed="$(printf '%s\n' "$changed" | grep -cE '^CONFIG_')"
if [ "$n_changed" -eq 0 ]; then
  echo "FAIL — the two .configs are identical, so neither defconfig distinguished" >&2
  echo "       the platforms and every check above compared a file to itself." >&2
  rc=1
fi

if [ "$rc" -eq 0 ]; then
  n_syms="$(printf '%s\n' $CHIP_SYMS | grep -cE '^CONFIG_')"
  echo "FU740 siblings: OK ($n_syms per-chip symbols agree and are correct in both;"
  echo "  $n_changed symbol(s) differ, all platform-identity)"
fi
exit "$rc"
