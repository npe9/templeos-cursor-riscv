/************************************************************************
 * NASA Docket No. GSC-19,200-1, and identified as "cFS Draco"
 *
 * Copyright (c) 2023 United States Government as represented by the
 * Administrator of the National Aeronautics and Space Administration.
 * All Rights Reserved.
 *
 * Licensed under the Apache License, Version 2.0 (the "License"); you may
 * not use this file except in compliance with the License. You may obtain
 * a copy of the License at http://www.apache.org/licenses/LICENSE-2.0
 *
 * Unless required by applicable law or agreed to in writing, software
 * distributed under the License is distributed on an "AS IS" BASIS,
 * WITHOUT WARRANTIES OR CONDITIONS OF ANY KIND, either express or implied.
 * See the License for the specific language governing permissions and
 * limitations under the License.
 ************************************************************************/
// COMMAND INGEST LAB'S CONFIGURATION CONSTANTS -- the 1:1 translation of NASA's config headers:
// fsw/inc/ci_lab_interface_cfg.h, fsw/inc/ci_lab_internal_cfg.h, fsw/inc/ci_lab_topicids.h,
// fsw/inc/ci_lab_fcncodes.h, config/default_ci_lab_msgids.h, config/default_ci_lab_perfids.h
// and fsw/src/ci_lab_version.h.
//
// ### THE SAME TWO-HOP PASTE AS FM AND DS, WITH ONE DIFFERENCE
//
// Every public config name goes through a token paste to a DEFAULT_ backer:
//
//     config/default_ci_lab_interface_cfg_values.h: #define CI_LAB_MISSION_CFGVAL(x) DEFAULT_CI_LAB_MISSION_##x
//     fsw/inc/ci_lab_interface_cfg.h:               #define CI_LAB_MISSION_BASE_UDP_PORT CI_LAB_MISSION_CFGVAL(BASE_UDP_PORT)
//     fsw/inc/ci_lab_interface_cfg.h:               #define DEFAULT_CI_LAB_MISSION_BASE_UDP_PORT 1234
//
// The difference from FM is that CI_lab's internal config has only FIVE names and one of them is
// not a number at all: DEFAULT_CI_LAB_PLATFORM_UPLINK_RECEIVE_TIMEOUT is `OS_CHECK`, the OSAL
// "poll, do not block" sentinel, which is 0. The comment below is the record that it is a
// SENTINEL and not a 0 millisecond timeout that happens to read the same.
//
// **check_constants PINS NONE OF THESE VALUES, AND THAT WAS MEASURED, NOT ASSUMED.** It compares
// a translated #define against NASA's only where NASA's is a literal, and every public config
// name here is a token paste -- so all five land in its "not a literal and so NOT compared"
// bucket, exactly as FM's and DS's do. Changing MAX_INGEST from 768 to 769 leaves check_constants
// GREEN. What catches it is the DIFFERENTIAL: the C half reads NASA's header and this half reads
// this file, so `cil_cfgv` and `cil_getbuf` both move. That mutation was run; both lines moved.
//
// ### THE COMMAND CODES ARE ENUMERATORS UPSTREAM, NOT #defines
//
// `CI_LAB_CCVAL(x)` expands to `CI_LAB_FunctionCode_##x`, an enum member in
// config/default_ci_lab_fcncode_values.h, so in NASA's own build neither CI_lab command code is
// visible to the preprocessor. Same hole FM's eighteen and DS's nineteen fell through:
// `check_constants` cannot pair these two with anything. Both numbers below are read out of that
// enum, and nothing in CI_lab writes an `#if` over them (which HolyC limit #15 would get wrong
// in the opposite direction).
//
// ### CMD AND HK_TLM SHARE A TOPIC ID -- AND THAT IS NOT A COLLISION
//
// DEFAULT_CI_LAB_MISSION_CMD_TOPICID and DEFAULT_CI_LAB_MISSION_HK_TLM_TOPICID are **both
// 0x84**. They do not collide because they go through different converters:
// CFE_PLATFORM_CMD_TOPICID_TO_MIDV ORs in 0x1800 and the TLM form ORs in 0x0800, so 0x84 becomes
// 0x1884 as a command and 0x0884 as telemetry. If the two ever rendered the same, CI_LAB_TaskInit
// would subscribe CI_lab's own housekeeping telemetry to its command pipe and CI_LAB_TaskPipe
// would route an HK packet as a ground command -- a failure BOTH halves of the differential
// would agree on, since both read these constants. The exercise therefore prints both MIDs.
#ifndef CI_LAB_CFG_HC
#define CI_LAB_CFG_HC

// --- fsw/inc/ci_lab_interface_cfg.h ------------------------------------------------------------
//
// The base UDP port the command uplink listens on. CI_LAB_TaskInit adds
// CFE_PSP_GetProcessorId() - 1 to it, so processor 1 gets 1234 itself.
#define CI_LAB_MISSION_BASE_UDP_PORT 1234

// --- fsw/inc/ci_lab_internal_cfg.h -------------------------------------------------------------
//
// MAX_INGEST is the size of the SB buffer CI_LAB_GetInputBuffer asks for and the length cap
// handed to OS_SocketRecvFrom. MAX_INGEST_PKTS is used as a LOOP BOUND by CI_LAB_ReadUpLink --
// and NASA writes `i <= CI_LAB_PLATFORM_MAX_INGEST_PKTS`, so the loop runs ELEVEN times, not ten.
// That is upstream and kept verbatim; the exercise asserts the receive count is 11.
#define CI_LAB_PLATFORM_MAX_INGEST      768
#define CI_LAB_PLATFORM_MAX_INGEST_PKTS 10

// Milliseconds CFE_SB_ReceiveBuffer waits in CI_LAB_AppMain.
#define CI_LAB_PLATFORM_SB_RECEIVE_TIMEOUT 500

// **A SENTINEL, NOT A DURATION.** Upstream this is the token `OS_CHECK`, which osapi-constants.h
// defines as (0): "return immediately, do not block". Writing 0 here would read identically and
// mean something different, so the sentinel is written as the sentinel.
#define CI_LAB_PLATFORM_UPLINK_RECEIVE_TIMEOUT OS_CHECK

// Depth of the single command pipe.
#define CI_LAB_PLATFORM_PIPE_DEPTH 32

// --- config/default_ci_lab_perfids.h -----------------------------------------------------------
#define CI_LAB_MAIN_TASK_PERF_ID  32
#define CI_LAB_SOCKET_RCV_PERF_ID 33

// --- fsw/inc/ci_lab_topicids.h -----------------------------------------------------------------
#define CI_LAB_MISSION_CMD_TOPICID         0x84
#define CI_LAB_MISSION_SEND_HK_TOPICID     0x85
#define CI_LAB_MISSION_READ_UPLINK_TOPICID 0x86
#define CI_LAB_MISSION_HK_TLM_TOPICID      0x84

// --- config/default_ci_lab_msgids.h ------------------------------------------------------------
//
// Three commands through CFE_PLATFORM_CMD_TOPICID_TO_MIDV (| 0x1800) and one telemetry through
// CFE_PLATFORM_TLM_TOPICID_TO_MIDV (| 0x0800). See the note above about 0x84 appearing twice.
#define CI_LAB_CMD_MID         0x1884
#define CI_LAB_SEND_HK_MID     0x1885
#define CI_LAB_READ_UPLINK_MID 0x1886
#define CI_LAB_HK_TLM_MID      0x0884

// --- fsw/inc/ci_lab_fcncodes.h -----------------------------------------------------------------
//
// enum CI_LAB_FunctionCode upstream; see the note above. There is no CI_LAB_NUM_COMMANDS.
#define CI_LAB_NOOP_CC           0
#define CI_LAB_RESET_COUNTERS_CC 1

// --- fsw/src/ci_lab_version.h ------------------------------------------------------------------
//
// CI_LAB_VERSION is NASA's three-token concatenation CI_LAB_BUILD_BASELINE "-rc"
// CI_LAB_STR(CI_LAB_BUILD_NUMBER) "-oss" -- with BASELINE "v7.0.2" and BUILD_NUMBER 1 that is
// "v7.0.2-rc1-oss", and it is pasted here as the single literal the HolyC lexer can take.
// CI_LAB_MISSION_REV is 0xFF and CI_LAB_NoopCmd prints it through a %d, so the NOOP event text
// ends in "255" and not "-1".
#define CI_LAB_MAJOR_VERSION 7
#define CI_LAB_MINOR_VERSION 0
#define CI_LAB_REVISION      2
#define CI_LAB_MISSION_REV   0xFF
#define CI_LAB_BUILD_CODENAME "Draco"
#define CI_LAB_LAST_OFFICIAL  "v7.0.1"
#define CI_LAB_VERSION        "v7.0.2-rc1-oss"

// Length of the VersionString local CI_LAB_TaskInit hands CFE_Config_GetVersionString.
#define CI_LAB_CFG_MAX_VERSION_STR_LEN 256
#endif
