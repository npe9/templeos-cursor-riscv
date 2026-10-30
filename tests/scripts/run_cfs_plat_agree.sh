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
# Usage: run_cfs_plat_agree.sh [machine_a] [machine_b]   (default virt qb50)
set -u
SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
SMOKE="$SCRIPT_DIR/run_kernel_cfs_plat_smoke.sh"
A="${1:-virt}"
B="${2:-qb50}"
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
  for m in "$A" "$B"; do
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

TA="$ROOT/build/kernels-cfs/$A/transcript.txt"
TB="$ROOT/build/kernels-cfs/$B/transcript.txt"
for f in "$TA" "$TB"; do
  [ -f "$f" ] || { echo "FAIL cfs plat agree — missing transcript $f" >&2; exit 1; }
done
norm "$TA" > "$WORK/a.txt"
norm "$TB" > "$WORK/b.txt"

rc=0

# The platform line must be PRESENT and DIFFERENT. Without this the normalisation above would
# let two transcripts that both forgot to print it agree perfectly.
pa="$(grep -F 'cfs-sim: platform=' "$TA" | head -1)"
pb="$(grep -F 'cfs-sim: platform=' "$TB" | head -1)"
if [ -z "$pa" ] || [ -z "$pb" ]; then
  echo "FAIL cfs plat agree — a transcript has no platform line ($A='$pa' $B='$pb')" >&2
  rc=1
elif [ "$pa" = "$pb" ]; then
  echo "FAIL cfs plat agree — both transcripts claim the same platform ($pa)." >&2
  echo "  One of the two builds did not get the defconfig it asked for, so this is" >&2
  echo "  comparing a platform against itself and proves nothing." >&2
  rc=1
fi

# The normalised transcript must still CONTAIN the mission. A normaliser that stripped
# everything would make any two runs agree; require the end-to-end chain and a real line count.
n_lines="$(wc -l < "$WORK/a.txt" | tr -d ' ')"
if [ "$n_lines" -lt 40 ]; then
  echo "FAIL cfs plat agree — only $n_lines lines survived normalisation (expected 40+);" >&2
  echo "  the filter is eating mission output, so an agreement here would be vacuous." >&2
  rc=1
fi
for n in "cfs-sim: done" "cfs-sim: safe_mode_ok" "cfs-sim: imu_runs=200"; do
  grep -qF "$n" "$WORK/a.txt" || { echo "FAIL cfs plat agree — '$n' not in the normalised $A transcript" >&2; rc=1; }
done

if ! diff -u "$WORK/a.txt" "$WORK/b.txt" > "$WORK/d.txt"; then
  echo "FAIL cfs plat agree — $A and $B disagree about the mission transcript:" >&2
  sed 's/^/  /' "$WORK/d.txt" >&2
  echo "  Every line above is platform-dependent behaviour in code that runs on simulated" >&2
  echo "  time and must not be. Suspect anything reading the CLINT instead of the tick." >&2
  rc=1
fi

[ "$rc" = 0 ] || exit 1
echo "cfs plat agree: OK — $A and $B agree on all $n_lines mission lines"
echo "  $A: $pa"
echo "  $B: $pb"
