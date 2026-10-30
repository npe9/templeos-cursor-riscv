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
// DATA STORAGE'S CONFIGURATION -- the 1:1 translation of six NASA headers:
// fsw/inc/ds_interface_cfg.h, ds_internal_cfg.h, ds_perfids.h, ds_topicids.h,
// config/default_ds_msgids.h and fsw/src/{ds_appdefs.h, ds_version.h, ds_table.h}'s constants.
//
// Consolidating is what every app in this port does, and check_defines.py's PASS TWO is what
// makes it safe: the demand is derived from the #defines the GATED SOURCES actually mention, not
// from per-header bookkeeping, so folding six headers into one file cannot hide a constant.
//
// ### THE RESOLUTION RULE IS INVERTED FROM EVERY OTHER APP IN THIS PORT
//
// DS does not put its values in config/. It puts a token-pasting SELECTOR there and the literal
// in fsw/inc, directly beneath the public name:
//
//     config/default_ds_interface_cfg_values.h:  #define DS_INTERFACE_CFGVAL(x) DEFAULT_DS_INTERFACE_##x
//     fsw/inc/ds_interface_cfg.h:                #define DS_DEST_FILE_CNT DS_INTERFACE_CFGVAL(DEST_FILE_CNT)
//     fsw/inc/ds_interface_cfg.h:                #define DEFAULT_DS_INTERFACE_DEST_FILE_CNT 16
//
// So `DS_DEST_FILE_CNT` -> `DEFAULT_DS_INTERFACE_DEST_FILE_CNT` -> 16, and a grep for the value
// in config/ finds NOTHING. The EDS build swaps only the selector -- `EdsParam_DS_##x` -- which
// is how one header serves both builds and why the DEFAULT_ literals go dead under EDS rather
// than being overridden. Every value below is the NON-EDS path, which is what this port builds.
//
// The translation keeps the public names only. Reproducing the selector and the DEFAULT_ alias
// would be reproducing a C preprocessor technique, not a value, and HolyC has no token pasting.
//
// ### DS AND SC BOTH CLAIM PERFORMANCE ID 38 -- UPSTREAM FINDING, AND SC'S OWN DUPLICATE CAUSED IT
//
// `DS_APPMAIN_PERF_ID` is 38, and it is DS's ONLY definition: DS ships no config/ perfids header,
// so there is nothing for it to disagree with. SC is the problem. SC ships sc_perfids.h in BOTH
// fsw/inc (38) and config (35), behind the same include guard -- the duplicate this port already
// recorded -- and because vendor/shim carries no sc_perfids.h forwarder, SC's fsw/inc copy wins
// and SC resolves to 38 as well.
//
// **SO THE VALUE THAT WOULD HAVE BEEN UNIQUE IS THE DEAD ONE.** NASA's newer config/ layout
// clearly intends SC=35 and DS=38; the stale fsw/inc copy in SC is what creates the collision.
// Measured across every vendored app: HK 25, MD 26, LC 28, CS 29, MM 30, SC 38 (config says 35),
// DS 38, HS 40.
//
// Nothing is changed here to paper over it. Both apps get the value their build resolves, because
// inventing 35 for SC would be this port editing NASA's configuration, and the collision is
// harmless to the differential -- a perf id is an argument to CFE_ES_PerfLogEntry/Exit, which
// records a number, it never selects behaviour. It is written down because a shared perf id makes
// a real mission's performance log conflate two apps, and that is worth a reader knowing.
#ifndef DS_CFG_HC
#define DS_CFG_HC

// --- fsw/inc/ds_interface_cfg.h -- the sizes that shape every DS structure -------------------
//
// DS_PATHNAME_BUFSIZE and DS_TOTAL_FNAME_BUFSIZE are BOTH CFE_MISSION_MAX_PATH_LEN (64), and
// DS_BASENAME_BUFSIZE is CFE_MISSION_MAX_FILE_LEN (20). NASA's own comment on
// DS_DestFileEntry_t says the string buffers deliberately SUM TO MORE than a qualified filename
// can hold, so that a mission can trade pathname length against basename length; the total is
// checked at run time as each name is built, not here.
//
// **CFE_MISSION_MAX_FILE_LEN IS DEFINED HERE BECAUSE DS IS THE FIRST THING IN THIS PORT TO NEED
// IT.** Its sibling CFE_MISSION_MAX_PATH_LEN already exists -- cfe_fs_priv.HC and
// cfe_evs_global.HC each carry an #ifndef-guarded copy -- and this follows that convention
// exactly: a cFE mission constant is declared, guarded, where the first file to want it lives.
// 20 is DEFAULT_CFE_MISSION_CORE_API_MAX_FILE_LEN, reached through the same CFGVAL token paste
// as MAX_PATH_LEN's 64. Without it check_padding could not resolve DS_BASENAME_BUFSIZE to an
// integer and DS_DestFileEntry_t went UNMEASURED -- which is the gate reporting a blind spot
// rather than passing over one, and is how the omission surfaced.
#ifndef CFE_MISSION_MAX_FILE_LEN
#define CFE_MISSION_MAX_FILE_LEN 20
#endif

#define DS_DEST_FILE_CNT           16
#define DS_PATHNAME_BUFSIZE        CFE_MISSION_MAX_PATH_LEN
#define DS_TOTAL_FNAME_BUFSIZE     CFE_MISSION_MAX_PATH_LEN
#define DS_BASENAME_BUFSIZE        CFE_MISSION_MAX_FILE_LEN
#define DS_EXTENSION_BUFSIZE       8
#define DS_PACKETS_IN_FILTER_TABLE 256
#define DS_FILTERS_PER_PACKET      4
#define DS_DESCRIPTOR_BUFSIZE      32

// --- fsw/inc/ds_internal_cfg.h ----------------------------------------------------------------
//
// THE TABLE NAME AND THE FILE NAME ARE DIFFERENT SPELLINGS, the same trap HS has: cFE registers
// the table as "FILE_TBL" but it loads from "/cf/ds_file_tbl.tbl". A ground operator aiming a
// load names the FILE; one aiming a dump names the TABLE.
#define DS_DESTINATION_TBL_NAME "FILE_TBL"
#define DS_DEF_DEST_FILENAME    "/cf/ds_file_tbl.tbl"
#define DS_FILTER_TBL_NAME      "FILTER_TBL"
#define DS_DEF_FILTER_FILENAME  "/cf/ds_filter_tbl.tbl"

// Eight digits, and the max is 99999999 -- exactly eight nines, so the sequence number can never
// overflow the field it is printed into. DS_TableVerifyCount is the check that keeps it so.
#define DS_SEQUENCE_DIGITS    8
#define DS_MAX_SEQUENCE_COUNT 99999999

#define DS_FILE_HDR_SUBTYPE     0x2710
#define DS_FILE_HDR_DESCRIPTION "DS data storage file"

// The two floors a destination-file table entry is verified against. Below these a file would be
// rotated so often that DS spends its time creating files.
#define DS_FILE_MIN_SIZE_LIMIT 1024
#define DS_FILE_MIN_AGE_LIMIT  60

#define DS_APP_PIPE_NAME  "DS_CMD_PIPE"
#define DS_APP_PIPE_DEPTH 45

// **ZERO, AND IT IS READ WITH `==` AT RUN TIME RATHER THAN BY A `#if`.** DS_TableInit does
// `if (DS_MAKE_TABLES_CRITICAL == 1)` before OR-ing CFE_TBL_OPT_CRITICAL into the register
// flags. That is a mercy for this port: limit #15 makes `#if <expr>` unconditionally true in
// HolyC, so a configuration consulted by the preprocessor would silently take the wrong arm.
// DS consults this one with ordinary code, and ordinary code works. DS has ZERO `#if`s in its
// five live sources -- measured, not assumed -- so limit #15 cannot reach DS at all.
#define DS_MAKE_TABLES_CRITICAL 0

#define DS_SECS_PER_HK_CYCLE 4
#define DS_DEF_ENABLE_STATE  1
#define DS_CDS_ENABLE_STATE  1
#define DS_MISSION_REV       0xFF

// 1 = DS_FILE_HEADER_CFE. Selects whether a data file starts with a cFE file header.
#define DS_FILE_HEADER_TYPE 1

#define DS_MOVE_FILES            TRUE
#define DS_PER_PACKET_PIPE_LIMIT 45

// --- fsw/inc/ds_perfids.h ---------------------------------------------------------------------
//
// See the header above: 38, shared with SC, and deliberately not changed.
#define DS_APPMAIN_PERF_ID 38

// --- fsw/inc/ds_topicids.h and config/default_ds_msgids.h -------------------------------------
//
// The topic ids are the mission-wide numbers; the MIDs are what the platform makes of them.
// CFE_PLATFORM_CMD_TOPICID_TO_MIDV ORs in 0x1800 and the TLM form ORs in 0x0800, so the five
// values below are derived, not independent -- and they are written out resolved because HolyC
// has the same arithmetic but the port gains nothing from re-deriving a constant.
#define CFE_MISSION_DS_CMD_TOPICID      0xBB
#define CFE_MISSION_DS_SEND_HK_TOPICID  0xBC
#define CFE_MISSION_DS_HK_TLM_TOPICID   0xB8
#define CFE_MISSION_DS_DIAG_TLM_TOPICID 0xB9
#define CFE_MISSION_DS_COMP_TLM_TOPICID 0xBA

#define DS_CMD_MID      0x18BB
#define DS_SEND_HK_MID  0x18BC
#define DS_HK_TLM_MID   0x08B8
#define DS_DIAG_TLM_MID 0x08B9
#define DS_COMP_TLM_MID 0x08BA

// --- fsw/inc/ds_fcncodes.h: the nineteen command codes ---------------------------------------
//
// NASA spells each as `DS_CCVAL(NAME)`, which in the non-EDS build is the ENUMERATOR
// `DS_FunctionCode_NAME` in config/default_ds_fcncode_values.h -- so these are the one group of
// DS constants that are not #defines at all upstream. HolyC has no enum, and the values are what
// the dispatcher's switch needs, so they become #defines here with the numbers read out of that
// enum.
//
// **THE DECLARATION ORDER IN ds_fcncodes.h IS NOT NUMERIC ORDER, and the dispatcher follows the
// NUMBERS.** The header declares CLOSE_ALL before REMOVE_MID while CLOSE_ALL is 18 and
// REMOVE_MID is 17. ds_dispatch.c's switch is in numeric order; it is reproduced from the
// switch, because that is what runs.
#define DS_NOOP_CC             0
#define DS_RESET_COUNTERS_CC   1
#define DS_SET_APP_STATE_CC    2
#define DS_SET_FILTER_FILE_CC  3
#define DS_SET_FILTER_TYPE_CC  4
#define DS_SET_FILTER_PARMS_CC 5
#define DS_SET_DEST_TYPE_CC    6
#define DS_SET_DEST_STATE_CC   7
#define DS_SET_DEST_PATH_CC    8
#define DS_SET_DEST_BASE_CC    9
#define DS_SET_DEST_EXT_CC     10
#define DS_SET_DEST_SIZE_CC    11
#define DS_SET_DEST_AGE_CC     12
#define DS_SET_DEST_COUNT_CC   13
#define DS_CLOSE_FILE_CC       14
#define DS_GET_FILE_INFO_CC    15
#define DS_ADD_MID_CC          16
#define DS_REMOVE_MID_CC       17
#define DS_CLOSE_ALL_CC        18

// --- fsw/src/ds_appdefs.h ---------------------------------------------------------------------
//
// THE FOUR BOOLEANS ARE TWO PAIRS OF ARGUMENT NAMES, not state. DS_STRING_REQUIRED/OPTIONAL and
// DS_FILENAME_TEXT/DESCRIPTIVE_TEXT are passed to DS_TableVerifyString to say which of its two
// independent questions is being asked; reading them as flags held somewhere inverts the code.
#define DS_CLOSED           0
#define DS_OPEN             1
#define DS_STRING_REQUIRED  TRUE
#define DS_STRING_OPTIONAL  FALSE
#define DS_FILENAME_TEXT    TRUE
#define DS_DESCRIPTIVE_TEXT FALSE
#define DS_INDEX_NONE       -1
#define DS_PATH_SEPARATOR   '/'
#define DS_TABLE_VERIFY_ERR -1
#define DS_FILE_HEADER_NONE 0
#define DS_FILE_HEADER_CFE  1

// --- fsw/src/ds_table.h's hash constants ------------------------------------------------------
//
// **THESE TWO STAY HERE RATHER THAN IN ds_table.HC, AND THAT IS A DELIBERATE EXCEPTION.**
// check_defines.py's first pass pairs a translated file with the NASA header of the same
// BASENAME, so ds_table.h pairs with ds_table.HC and would like its constants there. It cannot
// have them: DS_HASH_TABLE_ENTRIES is the array bound of DS_AppData.HashTable, which lives in
// ds_global.HC -- a file included BEFORE ds_table.HC. ds_table.h's types are split the same way
// (DS_HashLink_t is in ds_global.HC for the same reason), so no basename pairing can be exact
// for that header whatever this file does.
//
// Pass TWO is what actually covers them: both appear on live lines of ds_table.c, so the gate
// demands them from the translation as a whole. That is the case the "use beats membership"
// redesign exists for. ds_app.h's own two constants are NOT an exception and are in
// ds_global.HC, where every app before DS puts them.
//
// 256 entries and a mask of 0x00FF, and the two are NOT independent: the mask must be the entry
// count minus one or DS_TableHashFunction indexes outside the table. NASA's comment explains the
// choice -- the low 11 bits of a MessageID identify the packet, and taking the low 8 of those
// bounds any one hash chain at 8 links.
#define DS_HASH_TABLE_ENTRIES 256
#define DS_HASH_TABLE_MASK    0x00FF

// --- fsw/src/ds_version.h ---------------------------------------------------------------------
#define DS_MAJOR_VERSION 7
#define DS_MINOR_VERSION 0
#define DS_REVISION      1

#endif
