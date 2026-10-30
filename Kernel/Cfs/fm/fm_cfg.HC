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
// FILE MANAGER'S CONFIGURATION CONSTANTS -- the 1:1 translation of NASA's six config headers:
// fsw/inc/fm_interface_cfg.h, fsw/inc/fm_internal_cfg.h, fsw/inc/fm_topicids.h,
// fsw/inc/fm_fcncodes.h, config/default_fm_msgids.h, config/default_fm_perfids.h, plus
// fsw/src/fm_version.h and the one constant in config/default_fm_tbl.h.
//
// ### WHERE THE VALUES COME FROM: THE SAME TWO-HOP PASTE AS DS
//
// None of FM's public config names is defined as a literal. Each goes through a token paste:
//
//     config/default_fm_interface_cfg_values.h:  #define FM_INTERFACE_CFGVAL(x) DEFAULT_FM_INTERFACE_##x
//     fsw/inc/fm_interface_cfg.h:                #define FM_TABLE_ENTRY_COUNT FM_INTERFACE_CFGVAL(TABLE_ENTRY_COUNT)
//     fsw/inc/fm_interface_cfg.h:                #define DEFAULT_FM_INTERFACE_TABLE_ENTRY_COUNT 8
//
// So `FM_TABLE_ENTRY_COUNT` -> `DEFAULT_FM_INTERFACE_TABLE_ENTRY_COUNT` -> 8, and the literal
// lives in `fsw/inc/`, NOT in `config/` where the paste macro does. `FM_INTERNAL_CFGVAL` and
// `FM_MISSION_TIDVAL` have the identical shape. The public name is what the sources write, so
// the public name is what this file defines; every value below was read out of the DEFAULT_
// backer mechanically rather than typed.
//
// ### THE COMMAND CODES ARE ENUMERATORS UPSTREAM, NOT #defines -- AND THAT IS A REAL HAZARD
//
// `FM_CCVAL(x)` expands to `FM_FunctionCode_##x`, an enum member in
// config/default_fm_fcncode_values.h. So in NASA's own build **no FM command code is visible to
// the preprocessor**: `#if FM_NOOP_CC > 0` sees `0 > 0` upstream, and with HolyC's limit #15
// ("#if <expr> is unconditionally true") it would be wrong in the other direction here. Nothing
// in FM writes such an `#if`, and nothing should.
//
// It also means `check_constants`, which compares NUMERIC #defines against NASA's, cannot pair
// these eighteen with anything -- the same hole DS's nineteen fell through. The numbers below
// are read out of that enum.
//
// **CODES 6 AND 18 DO NOT EXIST.** The enum is sparse: DELETE_FILE is 5 and DELETE_ALL_FILES is
// 7; SET_TABLE_STATE is 17 and SET_PERMISSIONS is 19. `FM_NUM_COMMANDS` is
// `FM_SET_PERMISSIONS_CC + 1` = 20, so it is a code LIMIT and not a count of commands -- there
// are eighteen. A dispatcher sized by it has two holes, and fm_dispatch.c's switch has no case
// for either.
#ifndef FM_CFG_HC
#define FM_CFG_HC

// --- cFE mission limits FM's own types are sized by -------------------------------------------
//
// Reached through CFE_MISSION_CFGVAL the same way; 20 is DEFAULT_CFE_MISSION_CORE_API_MAX_FILE_LEN
// and is what fm_child.c bounds a directory ENTRY name by (OS_strnlen at fm_child.c:1319), while
// the PATH fields in every message are CFE_MISSION_MAX_PATH_LEN.
#define CFE_MISSION_MAX_FILE_LEN 20

// 50, DEFAULT_CFE_MISSION_CORE_API_MAX_NUM_FILES. It sizes FM_OpenFilesPkt's list, which at 84
// bytes an entry is 4,200 of FM_AppData_t's 9,592 -- the single largest thing FM keeps.
#define CFE_MISSION_MAX_NUM_FILES 50

// --- fsw/inc/fm_interface_cfg.h ---------------------------------------------------------------
//
// FM_DIR_LIST_PKT_ENTRIES is the one that shapes an exercise: a directory must hold MORE than 20
// entries for FM_GetDirListPktCmd's truncation branch to run, which is why the file store's
// FS_SLOTS went to 96.
#define FM_DIR_LIST_PKT_ENTRIES       20     // Directory List telemetry packet entry count (10..100)
#define FM_DIR_LIST_FILE_ENTRIES      3000   // Max Directory List output file entries (100..10000)
#define FM_DIR_LIST_FILE_SUBTYPE      12345  // cFE File Header sub-type for Directory List files
#define FM_IGNORE_CRC                 0      // "do not calculate CRC" in Get File Info
// **AND THE DEFAULT_ SPELLING, BECAUSE fm_child.c USES THAT ONE AND NEVER THE PUBLIC NAME.**
// Four comparisons in FM_ChildFileInfoCmd are written `DEFAULT_FM_INTERFACE_IGNORE_CRC`,
// reaching past FM's own public constant to the value backing it; `FM_IGNORE_CRC` appears
// nowhere in fm_child.c. Both are carried, because a translation that defined only the public
// name would not compile -- and the duplication is upstream's, not this port's.
#define DEFAULT_FM_INTERFACE_IGNORE_CRC 0
#define FM_TABLE_ENTRY_COUNT          8      // Monitor table entries, and monitor TLM entries (1..32)

// --- fsw/inc/fm_internal_cfg.h ----------------------------------------------------------------
//
// FM_THIS_DIRECTORY and FM_PARENT_DIRECTORY are the two names every one of fm_child.c's five
// listing loops SKIPS, and FM_ChildDirRemoveDirCmd decides a directory is empty by finding
// nothing but them -- so the simulated OS_DirectoryRead has to emit both or every directory
// reads as empty. See the fixture note in tests/cfs/oracle_ccsdspri.c.
#define FM_THIS_DIRECTORY             "."                               // Directory entry name for self
#define FM_PARENT_DIRECTORY           ".."                              // Directory entry name for parent
#define FM_APP_NAME                   "FM"                              // File Manager application name
#define FM_APP_PIPE_NAME              "FM_CMD_PIPE"                     // Command pipe name
#define FM_APP_PIPE_DEPTH             10                                // Command pipe depth
#define FM_MISSION_REV                0xFF                              // Mission specific version number
#define FM_CHILD_STAT_SLEEP_MS        0                                 // Child file-stat sleep (ms)
#define FM_CHILD_STAT_SLEEP_FILECOUNT 0                                 // Child file-stat sleep file count
#define FM_CHILD_QUEUE_DEPTH          3                                 // Child command queue entries (1..10)
#define FM_CHILD_TASK_NAME            "FM_CHILD_TASK"                   // Child task name (cFE object name)
#define FM_CHILD_TASK_STACK_SIZE      20480                             // Child task stack size (2048..20480)
#define FM_CHILD_TASK_PRIORITY        205                               // Child task priority (1..255)
#define FM_CHILD_SEM_NAME             "FM_CHILD_SEM"                    // Child task semaphore name
#define FM_CHILD_FILE_BLOCK_SIZE      2048                              // Child file I/O block size (256..32K)
#define FM_CHILD_FILE_LOOP_COUNT      16                                // Child file I/O loop count (>= 1)
#define FM_CHILD_FILE_SLEEP_MS        20                                // Child file I/O sleep (0..100 ms)
#define FM_SB_TIMEOUT                 1000                              // SB receive wakeup timeout (ms)
#define FM_TABLE_CFE_NAME             "Monitor"                         // Monitor table name (cFE object name)
#define FM_TABLE_DEF_NAME             "/cf/fm_monitor.tbl"              // Monitor table filename with path
#define FM_TABLE_FILENAME             "fm_monitor.tbl"                  // Monitor table filename without path
#define FM_TABLE_DEF_DESC             "FM File System Free Space Table" // Monitor table description
#define FM_DIR_LIST_FILE_DEFNAME      "/ram/fm_dirlist.out"             // Default Directory List output file

// NOT a config constant: fm_child.c:49 hardcodes the queue semaphore's name, while its sibling
// FM_CHILD_SEM_NAME above is mission-tunable. Carried here because it is the only name in FM
// that a mission cannot override, which is worth being able to grep for.
#define FM_QUEUE_SEM_NAME             "FM_QUEUE_SEM"                    // fm_child.c:49, not configurable

// --- fsw/inc/fm_topicids.h and config/default_fm_msgids.h -------------------------------------
//
// The topic ids are mission-wide; the MIDs are what the platform makes of them.
// CFE_PLATFORM_CMD_TOPICID_TO_MIDV ORs in 0x1800 and the TLM form ORs in 0x0800, so the seven
// MIDs are derived and are written out resolved.
//
// **0x8C AND 0x8D EACH APPEAR TWICE AND IT IS NOT A COLLISION.** CMD and DIR_LIST_TLM are both
// topic 0x8C; SEND_HK and OPEN_FILES_TLM are both 0x8D. Command and telemetry topic ids live in
// separate spaces and OR with different bases, so the MIDs are distinct (0x188C vs 0x088C).
// Unlike SC's duplicate sc_perfids.h, there is nothing wrong here -- see ds-app-progress.
#define FM_MISSION_CMD_TOPICID            0x8C
#define FM_MISSION_SEND_HK_TOPICID        0x8D
#define FM_MISSION_HK_TLM_TOPICID         0x8A
#define FM_MISSION_FILE_INFO_TLM_TOPICID  0x8B
#define FM_MISSION_DIR_LIST_TLM_TOPICID   0x8C
#define FM_MISSION_OPEN_FILES_TLM_TOPICID 0x8D
#define FM_MISSION_MONITOR_TLM_TOPICID    0x8E

#define FM_CMD_MID            0x188C
#define FM_SEND_HK_MID        0x188D
#define FM_HK_TLM_MID         0x088A
#define FM_FILE_INFO_TLM_MID  0x088B
#define FM_DIR_LIST_TLM_MID   0x088C
#define FM_OPEN_FILES_TLM_MID 0x088D
#define FM_MONITOR_TLM_MID    0x088E

// --- fsw/inc/fm_fcncodes.h: eighteen command codes, read out of enum FM_FunctionCode ----------
#define FM_NOOP_CC                     0
#define FM_RESET_COUNTERS_CC           1
#define FM_COPY_FILE_CC                2
#define FM_MOVE_FILE_CC                3
#define FM_RENAME_FILE_CC              4
#define FM_DELETE_FILE_CC              5
// 6 is not assigned
#define FM_DELETE_ALL_FILES_CC         7
#define FM_DECOMPRESS_FILE_CC          8
#define FM_CONCAT_FILES_CC             9
#define FM_GET_FILE_INFO_CC            10
#define FM_GET_OPEN_FILES_CC           11
#define FM_CREATE_DIRECTORY_CC         12
#define FM_DELETE_DIRECTORY_CC         13
#define FM_GET_DIR_LIST_FILE_CC        14
#define FM_GET_DIR_LIST_PKT_CC         15
#define FM_MONITOR_FILESYSTEM_SPACE_CC 16
#define FM_SET_TABLE_STATE_CC          17
// 18 is not assigned
#define FM_SET_PERMISSIONS_CC          19
#define FM_NUM_COMMANDS                (FM_SET_PERMISSIONS_CC + 1) // a code LIMIT, not a count

// --- config/default_fm_perfids.h --------------------------------------------------------------
//
// 39 and 44, each defined exactly once, and there is no fsw/inc/fm_perfids.h to shadow it. FM
// does NOT reproduce SC's duplicate-header bug, and 39 does not collide with DS's or SC's 38.
#define FM_APPMAIN_PERF_ID    39
#define FM_CHILD_TASK_PERF_ID 44

// --- config/default_fm_tbl.h ------------------------------------------------------------------
//
// The only negative constant in FM, and it is parenthesised upstream. FM_ValidateTable returns
// it, and CFE_TBL compares the result against CFE_SUCCESS, so the sign is what matters.
#define FM_TABLE_VALIDATION_ERR (-1)

// --- fsw/src/fm_version.h ---------------------------------------------------------------------
//
// FM ships no FM_BUILD_NUMBER, FM_VERSION_STRING or FM_BUILD_BASELINE, unlike several other cFS
// apps -- these three are all of it.
#define FM_MAJOR_VERSION 7
#define FM_MINOR_VERSION 0
#define FM_REVISION      1
#endif
