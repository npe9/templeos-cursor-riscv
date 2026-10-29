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
// TELEMETRY OUTPUT LAB'S CONFIGURATION CONSTANTS -- the 1:1 translation of NASA's config headers:
// fsw/inc/to_lab_interface_cfg.h, fsw/inc/to_lab_internal_cfg.h, fsw/inc/to_lab_topicids.h,
// fsw/inc/to_lab_fcncodes.h, config/default_to_lab_msgids.h, config/default_to_lab_perfids.h
// and fsw/src/to_lab_version.h.
//
// ### TO_lab IS THE ONE APP WHOSE COMMAND CODES ARE PREPROCESSOR LITERALS
//
// Every other app in this port reaches its command codes through a token paste to an ENUM:
// `FM_CCVAL(x)` -> `FM_FunctionCode_##x`, so check_constants can pair none of them. TO_lab ships
// `TO_LAB_CCVAL` and `enum TO_LAB_FunctionCode_` in config/default_to_lab_fcncode_values.h --
// AND fsw/inc/to_lab_fcncodes.h does not include that header. It writes the seven codes as plain
// `#define`s with literal values, so in this configuration they ARE visible to the preprocessor
// and check_constants compares all seven. The enum is for the EDS build.
//
// ### THE CONFIG VALUES THEMSELVES STILL REACH A LITERAL THROUGH A PASTE
//
// `TO_LAB_MISSION_CFGVAL`, `TO_LAB_PLATFORM_CFGVAL` and `TO_LAB_MISSION_TIDVAL` have the shape
// CI_lab's and FM's do, so check_constants compares NONE of the seven config values or the four
// topic ids -- measured for CI_lab, where changing MAX_INGEST from 768 to 769 left the gate
// green. What catches a wrong one is the DIFFERENTIAL: the C half reads NASA's header and this
// half reads this file. See Kernel/Cfs/ci_lab/ci_lab_cfg.HC for that measurement.
//
// **AND TWO OF THEM ARE NOT NUMBERS.** DEFAULT_TO_LAB_PLATFORM_MAX_TLM_PKTS and
// DEFAULT_TO_LAB_PLATFORM_TLM_PIPE_DEPTH are both the token `OS_QUEUE_MAX_DEPTH`, which
// osconfig.h sets to 50. Writing 50 here would read identically and mean something different --
// it is the OS's queue limit, so if OSAL's depth ever changed TO_lab's pipe would follow. The
// token is kept as the token, the same way CI_lab's UPLINK_RECEIVE_TIMEOUT keeps `OS_CHECK`.
//
// ### FOUR TOPIC IDS, TWO VALUES -- AND BOTH PAIRS ARE DELIBERATE
//
// CMD and HK_TLM are both 0x80; SEND_HK and DATA_TYPES are both 0x81. CI_lab had ONE such pair;
// TO_lab has two. They do not collide because CFE_PLATFORM_CMD_TOPICID_TO_MIDV ORs in 0x1800 and
// the TLM form ORs in 0x0800, so 0x80 becomes 0x1880 as a command and 0x0880 as telemetry. If a
// pair ever rendered the same, TO_lab would subscribe its own housekeeping telemetry to its
// command pipe. The exercise prints all four message ids and asserts the two pairs differ.
#ifndef TO_LAB_CFG_HC
#define TO_LAB_CFG_HC

// --- fsw/inc/to_lab_interface_cfg.h ------------------------------------------------------------
//
// The UDP port telemetry is sent TO. CI_lab listens on 1234; TO_lab sends to 2234, so the two
// halves of the ground link do not share a port.
#define TO_LAB_MISSION_TLM_PORT 2234

// The size of both the subscription TABLE and the ActiveSubs array in the global. Every loop in
// TO_lab that walks subscriptions is bounded by this, and TO_LAB_AddPacketCmd refuses when
// ActiveSubCount reaches it.
#define TO_LAB_MISSION_MAX_SUBSCRIPTIONS 50

// --- fsw/inc/to_lab_internal_cfg.h -------------------------------------------------------------
//
// Milliseconds TO_LAB_forward_telemetry waits on the telemetry pipe. Short on purpose: the
// forwarding task has to come back and check the command pipe.
#define TO_LAB_PLATFORM_TLM_PIPE_TIMEOUT 50

// Depth of the COMMAND pipe. The telemetry pipe's depth is the OS queue limit below.
#define TO_LAB_PLATFORM_CMD_PIPE_DEPTH 8

// **TOKENS, NOT NUMBERS.** Both are `OS_QUEUE_MAX_DEPTH` upstream, which osconfig.h sets to 50.
// TO_LAB_AddPacketCmd compares a command's BufLimit against TLM_PIPE_DEPTH, so this is a wire
// constant the ground has to know -- and it is the OS's limit, not TO_lab's choice.
#define TO_LAB_PLATFORM_MAX_TLM_PKTS   OS_QUEUE_MAX_DEPTH
#define TO_LAB_PLATFORM_TLM_PIPE_DEPTH OS_QUEUE_MAX_DEPTH

// Milliseconds TO_LAB_AppMain waits for the rest of the system to come up before it starts
// forwarding. Ten seconds.
#define TO_LAB_STARTUP_SYNC_TIMEOUT 10000

// --- config/default_to_lab_perfids.h -----------------------------------------------------------
//
// 34 and 35, which continue CI_lab's 32 and 33 -- the two lab apps were given adjacent blocks.
#define TO_LAB_MAIN_TASK_PERF_ID   34
#define TO_LAB_SOCKET_SEND_PERF_ID 35

// --- fsw/inc/to_lab_topicids.h -----------------------------------------------------------------
//
// Two values, four names; see the note above about why that is not a collision.
#define TO_LAB_MISSION_CMD_TOPICID        0x80
#define TO_LAB_MISSION_SEND_HK_TOPICID    0x81
#define TO_LAB_MISSION_HK_TLM_TOPICID     0x80
#define TO_LAB_MISSION_DATA_TYPES_TOPICID 0x81

// --- config/default_to_lab_msgids.h ------------------------------------------------------------
//
// Two commands through CFE_PLATFORM_CMD_TOPICID_TO_MIDV (| 0x1800) and two telemetry through
// CFE_PLATFORM_TLM_TOPICID_TO_MIDV (| 0x0800).
#define TO_LAB_CMD_MID        0x1880
#define TO_LAB_SEND_HK_MID    0x1881
#define TO_LAB_HK_TLM_MID     0x0880
#define TO_LAB_DATA_TYPES_MID 0x0881

// --- fsw/inc/to_lab_fcncodes.h -----------------------------------------------------------------
//
// LITERALS UPSTREAM, unlike every other app's. Seven dense codes, 0 through 6, and
// check_constants compares all seven against NASA's header -- which it can do for no other app
// in this port. There is no TO_LAB_NUM_COMMANDS.
#define TO_LAB_NOOP_CC            0 /*  no-op command     */
#define TO_LAB_RESET_STATUS_CC    1 /*  reset status      */
#define TO_LAB_ADD_PKT_CC         2 /*  add packet        */
#define TO_LAB_SEND_DATA_TYPES_CC 3 /*  send data types   */
#define TO_LAB_REMOVE_PKT_CC      4 /*  remove packet     */
#define TO_LAB_REMOVE_ALL_PKT_CC  5 /*  remove all packet */
#define TO_LAB_OUTPUT_ENABLE_CC   6 /*  output enable     */

// --- fsw/src/to_lab_version.h ------------------------------------------------------------------
//
// TO_LAB_VERSION is NASA's three-token concatenation TO_LAB_BUILD_BASELINE "-rc"
// TO_LAB_STR(TO_LAB_BUILD_NUMBER) "-oss" -- "v7.0.2" and build 1 give "v7.0.2-rc1-oss", pasted
// here as the single literal the HolyC lexer can take. TO_LAB_MISSION_REV is 0xFF; unlike
// CI_lab's NOOP, TO_lab's does NOT print the four version numbers -- it prints the string
// CFE_Config_GetVersionString builds -- so 0xFF reaches no event text here.
#define TO_LAB_MAJOR_VERSION 7
#define TO_LAB_MINOR_VERSION 0
#define TO_LAB_REVISION      2
#define TO_LAB_MISSION_REV   0xFF
#define TO_LAB_BUILD_CODENAME "Draco"
#define TO_LAB_LAST_OFFICIAL  "v7.0.1"
#define TO_LAB_VERSION        "v7.0.2-rc1-oss"

// Length of the VersionString local TO_LAB_NoopCmd hands CFE_Config_GetVersionString.
#define TO_LAB_CFG_MAX_VERSION_STR_LEN 256
#endif
