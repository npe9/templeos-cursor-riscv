#!/bin/bash
# Run tools/cfs/check_psp_reserve.py for EVERY platform, not just whichever one is on disk.
#
# WHY THIS WRAPPER EXISTS. check_psp_reserve.py reads Kernel/RVAutoConf.HH, the GENERATED
# header for the currently applied defconfig. Invoked once from `ci` it therefore checks
# exactly one platform -- whatever the last defconfig left, which in a clean tree is virt --
# and prints OK with no hint that the other twelve were never examined. That is the same
# "a pass means the one input I happened to get" shape as the two coverage checks in
# check_unwired_gates.sh, and the placement being wrong on ONE board is precisely the failure
# mode: the arenas are packed completely differently on a 128 MiB virt and a 16 GiB FU740.
#
# Applying thirteen defconfigs rewrites eleven TRACKED files (Kernel/RVAutoConf.HH, every
# Kernel/Drv/*Selected.HH, templeos-riscv/include/generated/*, bootstrap/seed/MemMapSelected.hc),
# so this restores only the files IT dirtied and leaves pre-existing modifications strictly
# alone -- bootstrap/ holds someone else's work. Deliberately not `git stash`: whole-tree write.
set -u
SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
TOS="$ROOT/templeos-riscv"
CHECK="$ROOT/tools/cfs/check_psp_reserve.py"
WORK="$(mktemp -d)"
rc=0

MACHINES="virt sifive_u spike shakti_c sifive_e microchip_icicle xiangshan amd_microblaze_v
          opentitan visionfive2 milkv_mars hifive_unmatched qb50"

SAVE=""
if [ -f "$TOS/.config" ]; then SAVE="$WORK/saved.config"; cp "$TOS/.config" "$SAVE"; fi
git -C "$ROOT" status --porcelain --untracked-files=no 2>/dev/null \
  | sed -E 's/^.{3}//' | sort > "$WORK/dirty.before"

restore() {
  if [ -n "$SAVE" ]; then cp "$SAVE" "$TOS/.config"
  else make -C "$TOS" defconfig-virt >/dev/null 2>&1 || true; fi
  git -C "$ROOT" status --porcelain --untracked-files=no 2>/dev/null \
    | sed -E 's/^.{3}//' | sort > "$WORK/dirty.after"
  comm -13 "$WORK/dirty.before" "$WORK/dirty.after" | while IFS= read -r f; do
    [ -n "$f" ] && git -C "$ROOT" checkout -- "$f" 2>/dev/null || true
  done
  rm -rf "$WORK"
}
trap restore EXIT

n=0
have=0
for m in $MACHINES; do
  if ! make -C "$TOS" "defconfig-$m" >/dev/null 2>&1; then
    echo "FAIL psp-reserve-all - defconfig-$m does not apply" >&2
    rc=1
    continue
  fi
  n=$((n + 1))
  if out="$(python3 "$CHECK" 2>&1)"; then
    printf '  %-18s %s\n' "$m" "$(printf '%s' "$out" | head -1 | sed 's/psp-reserve: //')"
    printf '%s' "$out" | grep -q 'no cFS PSP region' || have=$((have + 1))
  else
    printf '%s\n' "$out" | sed "s/^/  $m: /" >&2
    rc=1
  fi
done

# A pass must mean the loop ran. Thirteen is the matrix; fewer means a defconfig vanished and
# the platforms it covered went unchecked while this still printed OK.
if [ "$n" -lt 13 ]; then
  echo "FAIL psp-reserve-all - only $n of 13 platforms were checked" >&2
  rc=1
fi
# And at least one platform must actually DECLARE a region, or every check above was the
# trivial base==0 path and nothing about a real placement was asserted.
if [ "$have" -lt 1 ]; then
  echo "FAIL psp-reserve-all - no platform declares a CFS_PSP_RESERVE region, so every" >&2
  echo "  check above took the 'no store' path and asserted nothing about a placement." >&2
  rc=1
fi

[ "$rc" = 0 ] || exit 1
echo "psp-reserve-all: OK ($n platforms checked, $have with a real region)"
