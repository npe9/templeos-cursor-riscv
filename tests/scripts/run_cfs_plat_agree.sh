#!/bin/bash
# The simulated spacecraft must produce the SAME MISSION TRANSCRIPT on every board profile.
#
# The demo runs on simulated time -- a scheduler tick advances a fixed step -- so not one line
# of mission output is derived from a real clock. Linking the image for a different board,
# at a different address, on a different boot hart, over a different UART must therefore
# change NOTHING except which board it says it is. That is a far stronger claim than "both
# runs passed their needles": two runs can both satisfy 22 needles and still disagree about a
# counter nobody pinned, and this catches the first platform-dependent behaviour to appear in
# the flight code -- which is exactly what a 1 MHz rtcclk vs virt's 10 MHz would introduce if
# anything in the scheduler ever read the timer instead of the tick.
#
# Usage: run_cfs_plat_agree.sh <machine> <machine> [machine ...]   (two or more)
#
# Takes N machines, not two, because the interesting third comparison is qb50 against
# hifive_unmatched: fu740-siblings-check proves those two platforms' .configs agree, and
# nothing proved their BEHAVIOUR does. Running all three in one invocation costs three smokes
# instead of the four that two separate pairwise targets would.
set -u
SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
SMOKE="$SCRIPT_DIR/run_kernel_cfs_plat_smoke.sh"
if [ "$#" -lt 2 ]; then
  echo "usage: $0 <machine> <machine> [machine ...]   (two or more)" >&2
  exit 2
fi
MACHINES=("$@")
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

# CFS_AGREE_NO_BUILD=1 compares the transcripts already on disk instead of regenerating
# them. It exists so the negative controls below can doctor a transcript and check that this
# script NOTICES -- each smoke run is minutes, and a gate nobody has watched fail is not a
# gate. It is never used by `make`: the real target always rebuilds, because a stale
# transcript pair would otherwise agree forever after the code that produced it changed.
if [ "${CFS_AGREE_NO_BUILD:-0}" = 1 ]; then
  echo "(CFS_AGREE_NO_BUILD=1 — comparing existing transcripts, NOT rebuilding)"
else
  chmod +x "$SMOKE"
  for m in "${MACHINES[@]}"; do
    echo "--- $m ---"
    "$SMOKE" "$m" || { echo "FAIL cfs plat agree — $m did not pass its own smoke" >&2; exit 1; }
  done
fi

# Normalisations, each named with what it removes and why it is not mission output. An
# identity-erasing normaliser is how two different things come to "agree", so this list is
# deliberately short and every entry is justified:
#
#   import unresolved   The HolyC linker reports symbols a payload references but the selected
#                       drivers do not define. It is a property of the DRIVER SET, not of the
#                       mission: virt has no Cadence GEM so RVSifiveGemRd is unresolved there,
#                       while the FU740 compiles the driver in and resolves it. A real
#                       platform difference, but in the build, not in the flight software.
#   terminating on signal  QEMU's own exit notice, which carries the killing process's PID.
#                       The demo is bare metal and never exits, so the timeout always ends it.
#   cfs-sim: platform=  The one line that is SUPPOSED to differ; checked separately below so
#                       that removing it here cannot hide its absence.
norm() {
  grep -vE '^\[import unresolved: |terminating on signal |^cfs-sim: platform=' "$1"
}

REF=""
REF_M=""
rc=0
n_lines=0
seen_platforms=""

for m in "${MACHINES[@]}"; do
  T="$ROOT/build/kernels-cfs/$m/transcript.txt"
  [ -f "$T" ] || { echo "FAIL cfs plat agree — missing transcript $T" >&2; exit 1; }

  # The platform line must be PRESENT, and DISTINCT from every other machine's. Without this
  # the normalisation would let transcripts that all forgot to print it agree perfectly, and
  # two builds that both silently got the same defconfig would compare a platform to itself.
  pl="$(grep -F 'cfs-sim: platform=' "$T" | head -1)"
  if [ -z "$pl" ]; then
    echo "FAIL cfs plat agree — $m's transcript has no platform line" >&2
    rc=1
  else
    if printf '%s\n' "$seen_platforms" | grep -qxF "$pl"; then
      echo "FAIL cfs plat agree — '$pl' claimed by two different machines; one build did" >&2
      echo "  not get the defconfig it asked for, so this compares a platform to itself." >&2
      rc=1
    fi
    seen_platforms="$seen_platforms
$pl"
    echo "  $m: $pl"
  fi

  norm "$T" > "$WORK/$m.txt"

  if [ -z "$REF" ]; then
    REF="$WORK/$m.txt"; REF_M="$m"
    # The normalised transcript must still CONTAIN the mission. A normaliser that stripped
    # everything would make any set of runs agree, so require the chain and a real line count.
    n_lines="$(wc -l < "$REF" | tr -d ' ')"
    if [ "$n_lines" -lt 40 ]; then
      echo "FAIL cfs plat agree — only $n_lines lines survived normalisation (expected 40+);" >&2
      echo "  the filter is eating mission output, so an agreement here would be vacuous." >&2
      rc=1
    fi
    for n in "cfs-sim: done" "cfs-sim: safe_mode_ok" "cfs-sim: imu_runs=200"; do
      grep -qF "$n" "$REF" || { echo "FAIL cfs plat agree — '$n' not in the normalised $m transcript" >&2; rc=1; }
    done
  elif ! diff -u "$REF" "$WORK/$m.txt" > "$WORK/d.$m.txt"; then
    echo "FAIL cfs plat agree — $REF_M and $m disagree about the mission transcript:" >&2
    sed 's/^/  /' "$WORK/d.$m.txt" >&2
    echo "  Every line above is platform-dependent behaviour in code that runs on simulated" >&2
    echo "  time and must not be. Suspect anything reading the CLINT instead of the tick." >&2
    rc=1
  fi
done

[ "$rc" = 0 ] || exit 1
echo "cfs plat agree: OK — ${#MACHINES[@]} platforms agree on all $n_lines mission lines"
echo "  (${MACHINES[*]}); each named itself distinctly"
