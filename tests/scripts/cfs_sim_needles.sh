#!/bin/bash
# The needles for the simulated-spacecraft transcript (tests/exec/cases/kernel_cfs_demo.hc).
#
# Shared by run_kernel_cfs_smoke.sh (virt, -kernel) and run_kernel_cfs_plat_smoke.sh (a real
# board profile, loaded at its own link address). They must assert the SAME scenario: the demo
# runs on simulated time -- a tick advances a fixed step -- so none of the counts below are
# wall-clock derived, and none of them may change because the image was linked for a different
# board. Two copies of this list would have let exactly that drift happen silently, which is
# why there is one.
#
# Sourced, not executed. Defines four arrays, each with the reason it is a separate group.
# shellcheck shell=bash

# --- the FDIR chain, each stage named so a failure says which link broke -------------
# ccsds_ok and cmdcsum_ok are the two that say the bus carries NASA's format and not a
# look-alike. The apps would keep working over any header at all, so "messages flow" proves
# nothing about the wire: ccsds_ok decodes a packet with the translated accessors AND by
# reading raw bytes and requires them to agree, and cmdcsum_ok requires a command's own
# checksum to validate -- which it only does if the payload is in the packet before the
# origination hook runs over it.
CFS_NEEDLES_CHAIN=(
  "cfs-sim: ccsds_ok"
  "cfs-sim: cmdcsum_ok"
  "cfs-sim: nominal_ok"
  "cfs-sim: capture_chain_ok"
  "cfs-sim: load_shed_ok"
  "cfs-sim: hs_detect_ok"
  "cfs-sim: safe_mode_ok"
  "cfs-sim: cs_detect_ok"
  "cfs-sim: queue_drop_ok"
  "cfs-sim: done"
)

# --- exact execution counts and the packet header, pinned to the byte ----------------
# Simulated time makes these deterministic: 2 s of mission time at a 10 ms IMU period is 200
# runs and nothing else. A drifting scheduler changes these before it breaks anything a
# boolean needle would notice. sbr_routes is how many routes the subscriptions created in
# NASA's route table -- a linear scan would have none at all. The ccsds_pri line asserts four
# things at once: the stream id (0x0901), the unsegmented flag (0xC0 in byte 2), the CCSDS
# length (21 = 28-7), and the SEQUENCE COUNT. That count is 201 -- IMU's 200 scheduled
# publishes plus the probe's one send -- which is only true because the counter is PER ROUTE,
# as CCSDS specifies. A single bus-wide counter reads 824 here.
CFS_NEEDLES_TIMING=(
  "cfs-sim: sbr_routes=5"
  "cfs-sim: sbr_collisions=0"
  "cfs-sim: ccsds_pri=9 1 192 201 0 21"
  "cfs-sim: imu_runs=200"
  "cfs-sim: nav_runs=100"
)

# --- DERIVED: what the scenario CONSTRUCTS, not merely what it printed once -----------
#   hs_deaths=1     exactly one app is injected as stopped, and the death path sets
#                   declared_dead and starts an RTS, so it cannot re-fire for that app.
#   cs_faults=1     exactly one checksum corruption is injected, and CfsAppCs re-baselines
#                   cfs_cs_ref on detection, so a second cycle does not count it again.
#   ccsds_terr_us=0 the packet timestamp must match the publish time EXACTLY; any nonzero
#                   value is a real defect, not drift.
#   met_sec=2       400 scheduler cycles at 5 ms of simulated MET each IS 2 seconds, so this is
#                   arithmetic and not an observation. It is pinned because it was WRONG and
#                   platform-dependent until 2026-10-30: CfsTimeSec divided microseconds by
#                   CONFIG_TIMEBASE_FREQ, printing 0 on virt (10 MHz) and 2 on the FU740 (1 MHz).
#                   It is the MET-seconds field of GNSS_TIME and NAV_STATE, so it is telemetry.
#                   A value that is right on one board and wrong on another must be asserted on
#                   every board, which is why it is here rather than in the platform smoke only.
CFS_NEEDLES_DERIVED=(
  "cfs-sim: hs_deaths=1"
  "cfs-sim: cs_faults=1"
  "cfs-sim: ccsds_terr_us=0"
  "cfs-sim: met_sec=2"
)

# --- CAPTURED: drift detectors, NOT independently derived ----------------------------
# These are what this deterministic scenario produces today, recorded so a change has to be
# deliberate. This comment is here so nobody later mistakes them for a specification. If one
# changes, the question is which commit changed the scenario, not whether the new number is
# "right".
CFS_NEEDLES_CAPTURED=(
  "cfs-sim: ds_records=158"
  "cfs-sim: sb_sent=1428"
  "cfs-sim: nav_dropped=57"
  "cfs-sim: evs_crit=4"
)

# The line every run must print identifying the board profile it was COMPILED for, so a
# transcript can never be attributed to the wrong platform. See kernel_cfs_demo.hc.
CFS_PLATFORM_PREFIX="cfs-sim: platform="

# Check one transcript against a group. Usage: cfs_check "<label>" "<transcript>" "${arr[@]}"
cfs_check() {
  local label="$1" out="$2" n miss=0
  shift 2
  for n in "$@"; do
    printf '%s\n' "$out" | grep -qF "$n" || { echo "FAIL $label — missing: $n" >&2; miss=1; }
  done
  return "$miss"
}
