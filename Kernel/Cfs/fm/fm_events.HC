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
// FILE MANAGER'S EVENT IDS -- the 1:1 translation of NASA's fsw/inc/fm_eventids.h.
//
// All 224, in NASA's order, with NASA's own \brief on each. The whole header is carried rather
// than the subset the gated sources happen to use, which is the rule every app in this port
// follows: a translation that defines only what it currently needs stops compiling the moment
// the next source is gated, and check_defines.py has no way to tell a constant that is missing
// from one that is not needed yet.
//
// ### THE EXPRESSIONS ARE KEPT AS EXPRESSIONS, AND THAT IS THE POINT
//
// FM is the first app whose event ids are mostly ARITHMETIC. Ids 1..87 are literals, then 151
// upward is a chain of `BASE + OFFSET` sums where each family's base is the previous family's
// base plus that family's offset count. `FM_GET_DIR_PKT_CHILD_BROKEN_ERR_EID` is eleven nested
// additions deep.
//
// Resolving them to literals here would compile and would be WRONG as a translation: the
// structure is the thing NASA maintains, and a renumbering upstream would then silently
// disagree with this file instead of flowing through it. Every value below was cross-checked
// against `gcc -E` on NASA's own header -- 224 defines, highest 294.
//
// ### THE DUPLICATES ARE DELIBERATE, ALL THIRTY OF THEM
//
// Only 183 of the 224 names have distinct values. Every `*_BASE_EID` is numerically EQUAL to
// its own first member, because that member sits at offset 0 -- so `FM_COPY_SRC_BASE_EID` and
// `FM_COPY_SRC_INVALID_ERR_EID` are both 151. Likewise `FM_FNAME_EXIST`/`FM_FNAME_DNE` are both
// offset 1 and `FM_FNAME_ISFILE`/`FM_FNAME_ISDIR` are both offset 2; NASA's own comments say
// those two pairs are mutually exclusive, and no family uses both members of a pair.
//
// There is also one genuine GAP inside a family: `FM_GET_DIR_FILE_TGT_*` defines INVALID (277)
// and ISDIR (279) and has no member at 278, because a target filename cannot meaningfully
// "already exist" for this command. 278 belongs to no name at all.
#define FM_INIT_INF_EID                         1  // FM Initialization Event ID
#define FM_STARTUP_EVENTS_ERR_EID               2  // FM Initialization Register For Event Services Failed Event ID
#define FM_CR_PIPE_ERR_EID                      3  // FM Initialization Create SB Input Pipe Failed Event ID
#define FM_STARTUP_SUBSCRIB_HK_ERR_EID          4  // FM Initialization Subscribe to HK Request Failed Event ID
#define FM_STARTUP_SUBSCRIB_GCMD_ERR_EID        5  // FM Initialization Subscribe to FM Commands Failed Event ID
#define FM_STARTUP_TABLE_INIT_ERR_EID           6  // FM Initialization Register Free Space Table Failed Event ID
#define FM_SB_RECEIVE_ERR_EID                   7  // FM Main Loop Receive from Software Bus Failed Event ID
#define FM_EXIT_ERR_EID                         8  // FM Application Termination Event ID
#define FM_MID_ERR_EID                          9  // FM Main Loop Message ID Invalid Event ID
#define FM_CC_ERR_EID                           10  // FM Main Loop Command Code Invalid Event ID
#define FM_HKREQ_LEN_ERR_EID                    11  // FM Command Packet Length Invalid Event ID
#define FM_NOOP_INF_EID                         12  // FM No-op Command Event ID
#define FM_CMD_LEN_ERR_EID                      13  // FM Command Message Length Invalid Event ID
#define FM_RESET_INF_EID                        14  // FM Reset Counters Command Event ID
#define FM_COPY_CMD_INF_EID                     15  // FM Copy File Command Event ID
#define FM_COPY_OVR_ERR_EID                     16  // FM Copy File Command Overwrite Invalid Event ID
#define FM_COPY_OS_ERR_EID                      17  // FM Copy File Command OS Error Event ID
#define FM_MOVE_CMD_INF_EID                     18  // FM Move File Command Event ID
#define FM_MOVE_OVR_ERR_EID                     19  // FM Move File Command Overwrite Invalid Event ID
#define FM_MOVE_OS_ERR_EID                      20  // FM Move File Command OS Error Event ID
#define FM_RENAME_CMD_INF_EID                   21  // FM Rename File Command Event ID
#define FM_RENAME_OVR_ERR_EID                   22  // FM Rename File Command Overwrite Invalid Event ID
#define FM_RENAME_OS_ERR_EID                    23  // FM Rename File Command OS Error Event ID
#define FM_DELETE_CMD_INF_EID                   24  // FM Delete File Command Event ID
#define FM_DELETE_OS_ERR_EID                    25  // FM Delete File Command OS Error Event ID
#define FM_DELETE_ALL_CMD_INF_EID               26  // FM Delete All Files Command Event ID
#define FM_DELETE_ALL_FILES_ND_WARNING_EID      27  // FM Delete All Files Unable To Delete All Event ID
#define FM_DELETE_ALL_SKIP_WARNING_EID          28  // FM Delete All Files Directories Skipped Event ID
#define FM_DELETE_ALL_OS_ERR_EID                29  // FM Delete All Files Command OS Error Event ID
#define FM_DECOM_CMD_INF_EID                    30  // FM Decompress File Command Event ID
#define FM_DECOM_CFE_ERR_EID                    31  // FM Decompress File Decompression Failed Event ID
#define FM_CONCAT_CMD_INF_EID                   32  // FM Concat Files Command Event ID
#define FM_CONCAT_OSCPY_ERR_EID                 33  // FM Concat Files Copy Failed Event ID
#define FM_CONCAT_OPEN_SRC2_ERR_EID             34  // FM Concat Files Command Open Second Source File Failed Event ID
#define FM_CONCAT_OPEN_TGT_ERR_EID              35  // FM Concat Files Command Open Target File Failed Event ID
#define FM_CONCAT_OSRD_ERR_EID                  36  // FM Concat Files Command Read Second Source File Failed Event ID
#define FM_CONCAT_OSWR_ERR_EID                  37  // FM Concat Files Command Write Target File Failed Event ID
#define FM_GET_FILE_INFO_CMD_INF_EID            38  // FM Get File Info Command Event ID
#define FM_GET_FILE_INFO_STATE_WARNING_EID      39  // FM Get File Info Unable To Compute CRC File State Invalid Event ID
#define FM_GET_FILE_INFO_TYPE_WARNING_EID       40  // FM Get File Info Unable To Compute CRC, CRC Type Invalid Event ID
#define FM_GET_FILE_INFO_OPEN_ERR_EID           41  // FM Get File Info Unable To Compute CRC File Open Failed Event ID
#define FM_GET_FILE_INFO_READ_WARNING_EID       42  // FM Get File Info Unable To Compute CRC File Read Failed Event ID
#define FM_GET_FILE_INFO_SRC_ERR_EID            43  // FM Get File Info Command Filename Invalid Event ID
#define FM_GET_OPEN_FILES_CMD_INF_EID           44  // FM Get Open Files Command Event ID
#define FM_CREATE_DIR_CMD_INF_EID               45  // FM Create Directory Command Event ID
#define FM_CREATE_DIR_OS_ERR_EID                46  // FM Create Directory Command OS Error Event ID
#define FM_DELETE_DIR_CMD_INF_EID               47  // FM Delete Directory Command Event ID
#define FM_DELETE_DIR_EMPTY_ERR_EID             48  // FM Delete Directory Command Failed Directory Not Empty Event ID
#define FM_DELETE_OPENDIR_OS_ERR_EID            49  // FM Delete Directory, Direcotry Open Failed Event ID
#define FM_DELETE_RMDIR_OS_ERR_EID              50  // FM Delete Directory Remove Directory Failed Event ID
#define FM_GET_DIR_FILE_CMD_INF_EID             51  // FM Directory List To File Command Event ID
#define FM_GET_DIR_FILE_WARNING_EID             52  // FM Directory List To File Command Combined Path and Name Too Long Event ID
#define FM_GET_DIR_FILE_OSOPENDIR_ERR_EID       53  // FM Directory List To File Directory Open Failed Event ID
#define FM_GET_DIR_FILE_WRBLANK_ERR_EID         54  // FM Directory List To File Write Blank Stats Failed Event ID
#define FM_GET_DIR_FILE_WRHDR_ERR_EID           55  // FM Directory List To File Write Header Failed Event ID
#define FM_GET_DIR_FILE_OSCREAT_ERR_EID         56  // FM Directory List To File Create File Failed Event ID
#define FM_GET_DIR_FILE_WRENTRY_ERR_EID         57  // FM Directory List To File Write Entry Failed Event ID
#define FM_GET_DIR_FILE_UPSTATS_ERR_EID         58  // FM Directory List To File Write Update Stats Failed Event ID
#define FM_GET_DIR_PKT_CMD_INF_EID              59  // FM Directory List To Packet Command Event ID
#define FM_GET_DIR_PKT_WARNING_EID              60  // FM Directory List To Packet Command Directory and Entry Too Long Event ID
#define FM_GET_DIR_PKT_OS_ERR_EID               61  // FM Directory List To Packet Directory Open Failed Event ID
#define FM_MONITOR_FILESYSTEM_SPACE_CMD_INF_EID 62  // FM Monitor Filesystem Command Event ID
#define FM_GET_FREE_SPACE_TBL_ERR_EID           63  // FM Get Free Space Table Not Loaded Event ID
#define FM_SET_TABLE_STATE_CMD_EID              64  // FM Set Table State Command Event ID
#define FM_SET_TABLE_STATE_TBL_ERR_EID          65  // FM Set Table State Command Table Not Loaded Event ID
#define FM_SET_TABLE_STATE_ARG_IDX_ERR_EID      66  // FM Set Table State Command Index Invalid Event ID
#define FM_SET_TABLE_STATE_ARG_STATE_ERR_EID    67  // FM Set Table State Command State Invalid Event ID
#define FM_SET_TABLE_STATE_UNUSED_ERR_EID       68  // FM Set Table State Command Unused Entry Event ID
#define FM_TABLE_VERIFY_EMPTY_ERR_EID           69  // FM Free Space Table Verification Failed Empty Name Event ID
#define FM_TABLE_VERIFY_TOOLONG_ERR_EID         70  // FM Free Space Table Verification Failed Name Too Long Event ID
#define FM_TABLE_VERIFY_BAD_STATE_ERR_EID       71  // FM Free Space Table Verification Failed State Invalid Event ID
#define FM_CHILD_INIT_EID                       72  // FM Child Task Initialization Complete Event ID
#define FM_CHILD_INIT_SEM_ERR_EID               73  // FM Child Task Initialization Create Semaphore Failed Event ID
#define FM_CHILD_INIT_QSEM_ERR_EID              74  // FM Child Task Initialization Create Queue Count Semaphore Failed Event ID
#define FM_CHILD_INIT_CREATE_ERR_EID            75  // FM Child Task Initialization Create Task Failed Event ID
#define FM_CHILD_TERM_EMPTYQ_ERR_EID            76  // FM Child Task Termination Error Empty Queue Event ID
#define FM_CHILD_TERM_QIDX_ERR_EID              77  // FM Child Task Termination Error Invalid Queue Index Event ID
#define FM_CHILD_TERM_SEM_ERR_EID               78  // FM Child Task Termination Error Semaphore Take Failed Event ID
#define FM_CHILD_EXE_ERR_EID                    79  // FM Child Task Command Code Invalid Event ID
#define FM_TABLE_VERIFY_EID                     80  // FM Free Space Table Validation Results Event ID
#define FM_SET_PERM_ERR_EID                     81  // FM Set Permissions Command Length Invalid Event ID
#define FM_SET_PERM_CMD_INF_EID                 82  // FM Set Permissions Command Event ID
#define FM_SET_PERM_OS_ERR_EID                  83  // FM Set Permissions Command Chmod Error Event ID
#define FM_TABLE_VERIFY_NULL_PTR_ERR_EID        84  // FM Free Space Table Verification Failed Null Pointer Detected
#define FM_SB_RECEIVE_NULL_PTR_ERR_EID          85  // FM Main Loop Software Bus Returned NULL On Success Event ID
#define FM_OS_SYS_STAT_ERR_EID                  86  // FM Get Free Space Get File System Stats Failed Event ID
#define FM_DIRECTORY_ESTIMATE_ERR_EID           87  // FM Directory Size Estimate Failed Event ID
#define FM_FNAME_INVALID_EID_OFFSET             0
#define FM_FNAME_DNE_EID_OFFSET                 1
#define FM_FNAME_EXIST_EID_OFFSET               1  // mutually exclusive with DNE
#define FM_FNAME_ISDIR_EID_OFFSET               2
#define FM_FNAME_ISFILE_EID_OFFSET              2  // mutually exclusive with ISDIR
#define FM_FNAME_ISOPEN_EID_OFFSET              3
#define FM_FNAME_ISCLOSED_EID_OFFSET            4
// Unused EID offset 5
#define FM_FNAME_NUM_OFFSETS                    6
#define FM_CHILD_DISABLED_EID_OFFSET            0
#define FM_CHILD_Q_FULL_EID_OFFSET              1
#define FM_CHILD_BROKEN_EID_OFFSET              2
#define FM_CHILD_NUM_OFFSETS                    3
#define FM_COPY_SRC_BASE_EID                    151  // FM Child Task Copy File Source Filename Error Base ID
#define FM_COPY_SRC_INVALID_ERR_EID             (FM_COPY_SRC_BASE_EID + FM_FNAME_INVALID_EID_OFFSET)  // FM Child Task Copy File Source Name Invalid Event ID
#define FM_COPY_SRC_DNE_ERR_EID                 (FM_COPY_SRC_BASE_EID + FM_FNAME_DNE_EID_OFFSET)  // FM Child Task Copy File Source File Does Not Exist Event ID
#define FM_COPY_SRC_ISDIR_ERR_EID               (FM_COPY_SRC_BASE_EID + FM_FNAME_ISDIR_EID_OFFSET)  // FM Child Task Copy File Source File Name Is Directory Event ID
#define FM_COPY_TGT_BASE_EID                    (FM_COPY_SRC_BASE_EID + FM_FNAME_NUM_OFFSETS)  // FM Child Task Copy File Target Filename Error Base ID
#define FM_COPY_TGT_INVALID_ERR_EID             (FM_COPY_TGT_BASE_EID + FM_FNAME_INVALID_EID_OFFSET)  // FM Child Task Copy File Target Filename Invalid Event ID
#define FM_COPY_TGT_EXIST_ERR_EID               (FM_COPY_TGT_BASE_EID + FM_FNAME_EXIST_EID_OFFSET)  // FM Child Task Copy File Target File Already Exists Event ID
#define FM_COPY_TGT_ISDIR_ERR_EID               (FM_COPY_TGT_BASE_EID + FM_FNAME_ISDIR_EID_OFFSET)  // FM Child Task Copy File Target Filename Is A Directory Event ID
#define FM_COPY_TGT_ISOPEN_ERR_EID              (FM_COPY_TGT_BASE_EID + FM_FNAME_ISOPEN_EID_OFFSET)  // FM Child Task Copy File Target Filename Exists As Open File Event ID
#define FM_COPY_CHILD_BASE_EID                  (FM_COPY_TGT_BASE_EID + FM_FNAME_NUM_OFFSETS)  // FM Child Task Copy File Child Task Error Base ID
#define FM_COPY_CHILD_DISABLED_ERR_EID          (FM_COPY_CHILD_BASE_EID + FM_CHILD_DISABLED_EID_OFFSET)  // FM Child Task Copy File Child Task Disabled Event ID
#define FM_COPY_CHILD_FULL_ERR_EID              (FM_COPY_CHILD_BASE_EID + FM_CHILD_Q_FULL_EID_OFFSET)  // FM Child Task Copy File Child Task Queue Full Event ID
#define FM_COPY_CHILD_BROKEN_ERR_EID            (FM_COPY_CHILD_BASE_EID + FM_CHILD_BROKEN_EID_OFFSET)  // FM Child Task Copy File Child Task Interface Broken Event ID
#define FM_MOVE_SRC_BASE_EID                    (FM_COPY_CHILD_BASE_EID + FM_CHILD_NUM_OFFSETS)  // FM Child Task Move File Source Filename Error Base ID
#define FM_MOVE_SRC_INVALID_ERR_EID             (FM_MOVE_SRC_BASE_EID + FM_FNAME_INVALID_EID_OFFSET)  // FM Child Task Move File Source Filename Invalid Event ID
#define FM_MOVE_SRC_DNE_ERR_EID                 (FM_MOVE_SRC_BASE_EID + FM_FNAME_DNE_EID_OFFSET)  // FM Child Task Move File Source File Does Not Exist Event ID
#define FM_MOVE_SRC_ISDIR_ERR_EID               (FM_MOVE_SRC_BASE_EID + FM_FNAME_ISDIR_EID_OFFSET)  // FM Child Task Move File Source Filename Is A Directory Event ID
#define FM_MOVE_TGT_BASE_EID                    (FM_MOVE_SRC_BASE_EID + FM_FNAME_NUM_OFFSETS)  // FM Child Task Move File Target Filename Error Base ID
#define FM_MOVE_TGT_INVALID_ERR_EID             (FM_MOVE_TGT_BASE_EID + FM_FNAME_INVALID_EID_OFFSET)  // FM Child Task Move File Target Filename Invalid Event ID
#define FM_MOVE_TGT_EXIST_ERR_EID               (FM_MOVE_TGT_BASE_EID + FM_FNAME_EXIST_EID_OFFSET)  // FM Child Task Move File Target File Already Exists Event ID
#define FM_MOVE_TGT_ISDIR_ERR_EID               (FM_MOVE_TGT_BASE_EID + FM_FNAME_ISDIR_EID_OFFSET)  // FM Child Task Move File Target Filename Is A Directory Event ID
#define FM_MOVE_TGT_ISOPEN_ERR_EID              (FM_MOVE_TGT_BASE_EID + FM_FNAME_ISOPEN_EID_OFFSET)  // FM Child Task Move File Target File Exists As An Open File Event ID
#define FM_MOVE_CHILD_BASE_EID                  (FM_MOVE_TGT_BASE_EID + FM_FNAME_NUM_OFFSETS)  // FM Child Task Move File Child Task Error Base ID
#define FM_MOVE_CHILD_DISABLED_ERR_EID          (FM_MOVE_CHILD_BASE_EID + FM_CHILD_DISABLED_EID_OFFSET)  // FM Child Task Move File Child Task Disabled Event ID
#define FM_MOVE_CHILD_FULL_ERR_EID              (FM_MOVE_CHILD_BASE_EID + FM_CHILD_Q_FULL_EID_OFFSET)  // FM Child Task Move File Child Task Queue Full Event ID
#define FM_MOVE_CHILD_BROKEN_ERR_EID            (FM_MOVE_CHILD_BASE_EID + FM_CHILD_BROKEN_EID_OFFSET)  // FM Child Task Move File Child Task Inteface Broken Event ID
#define FM_RENAME_SRC_BASE_EID                  (FM_MOVE_CHILD_BASE_EID + FM_CHILD_NUM_OFFSETS)  // FM Child Task Rename File Source Filename Error Base ID
#define FM_RENAME_SRC_INVALID_ERR_EID           (FM_RENAME_SRC_BASE_EID + FM_FNAME_INVALID_EID_OFFSET)  // FM Child Task Rename File Source Filename Invalid Event ID
#define FM_RENAME_SRC_DNE_ERR_EID               (FM_RENAME_SRC_BASE_EID + FM_FNAME_DNE_EID_OFFSET)  // FM Child Task Rename File Source File Does Not Exist Event ID
#define FM_RENAME_SRC_ISDIR_ERR_EID             (FM_RENAME_SRC_BASE_EID + FM_FNAME_ISDIR_EID_OFFSET)  // FM Child Task Rename File Source Filename Is Directory Event ID
#define FM_RENAME_TGT_BASE_EID                  (FM_RENAME_SRC_BASE_EID + FM_FNAME_NUM_OFFSETS)  // FM Child Task Rename File Target Filename Error Base ID
#define FM_RENAME_TGT_INVALID_ERR_EID           (FM_RENAME_TGT_BASE_EID + FM_FNAME_INVALID_EID_OFFSET)  // FM Child Task Rename File Target Filename Invalid Event ID
#define FM_RENAME_TGT_EXIST_ERR_EID             (FM_RENAME_TGT_BASE_EID + FM_FNAME_EXIST_EID_OFFSET)  // FM Child Task Rename File Target File Already Exists Event ID
#define FM_RENAME_TGT_ISDIR_ERR_EID             (FM_RENAME_TGT_BASE_EID + FM_FNAME_ISDIR_EID_OFFSET)  // FM Child Task Rename File Target Filename Is Directory Event ID
#define FM_RENAME_TGT_ISOPEN_ERR_EID            (FM_RENAME_TGT_BASE_EID + FM_FNAME_ISOPEN_EID_OFFSET)  // FM Child Task Rename File Target Filename Exists As Open File Event ID
#define FM_RENAME_CHILD_BASE_EID                (FM_RENAME_TGT_BASE_EID + FM_FNAME_NUM_OFFSETS)  // FM Child Task Rename File Child Task Error Base ID
#define FM_RENAME_CHILD_DISABLED_ERR_EID        (FM_RENAME_CHILD_BASE_EID + FM_CHILD_DISABLED_EID_OFFSET)  // FM Child Task Rename File Child Task Disabled Event ID
#define FM_RENAME_CHILD_FULL_ERR_EID            (FM_RENAME_CHILD_BASE_EID + FM_CHILD_Q_FULL_EID_OFFSET)  // FM Child Task Rename File Child Task Queue Full Event ID
#define FM_RENAME_CHILD_BROKEN_ERR_EID          (FM_RENAME_CHILD_BASE_EID + FM_CHILD_BROKEN_EID_OFFSET)  // FM Child Task Rename File Child Task Inteface Broken Event ID
#define FM_DELETE_SRC_BASE_EID                  (FM_RENAME_CHILD_BASE_EID + FM_CHILD_NUM_OFFSETS)  // FM Child Task Delete File Source Filename Error Base ID
#define FM_DELETE_SRC_INVALID_ERR_EID           (FM_DELETE_SRC_BASE_EID + FM_FNAME_INVALID_EID_OFFSET)  // FM Child Task Delete File Source Filename Invalid Event ID
#define FM_DELETE_SRC_DNE_ERR_EID               (FM_DELETE_SRC_BASE_EID + FM_FNAME_DNE_EID_OFFSET)  // FM Child Task Delete File Source File Does Not Exist Event ID
#define FM_DELETE_SRC_ISDIR_ERR_EID             (FM_DELETE_SRC_BASE_EID + FM_FNAME_ISDIR_EID_OFFSET)  // FM Child Task Delete File Source Filename Is Directory Event ID
#define FM_DELETE_SRC_OPEN_ERR_EID              (FM_DELETE_SRC_BASE_EID + FM_FNAME_ISOPEN_EID_OFFSET)  // FM Child Task Delete File File Is Open Event ID
#define FM_DELETE_CHILD_BASE_EID                (FM_DELETE_SRC_BASE_EID + FM_FNAME_NUM_OFFSETS)  // FM Child Task Delete File Child Task Error Base ID
#define FM_DELETE_CHILD_DISABLED_ERR_EID        (FM_DELETE_CHILD_BASE_EID + FM_CHILD_DISABLED_EID_OFFSET)  // FM Child Task Delete File Child Task Disabled Event ID
#define FM_DELETE_CHILD_FULL_ERR_EID            (FM_DELETE_CHILD_BASE_EID + FM_CHILD_Q_FULL_EID_OFFSET)  // FM Child Task Delete File Child Task Queue Full Event ID
#define FM_DELETE_CHILD_BROKEN_ERR_EID          (FM_DELETE_CHILD_BASE_EID + FM_CHILD_BROKEN_EID_OFFSET)  // FM Child Task Delete File Child Task Inteface Broken Event ID
#define FM_DELETE_ALL_SRC_BASE_EID              (FM_DELETE_CHILD_BASE_EID + FM_CHILD_NUM_OFFSETS)  // FM Child Task Delete All Files Directory Error Base ID
#define FM_DELETE_ALL_SRC_INVALID_ERR_EID       (FM_DELETE_ALL_SRC_BASE_EID + FM_FNAME_INVALID_EID_OFFSET)  // FM Child Task Delete All Files Directory Name Invalid Event ID
#define FM_DELETE_ALL_SRC_DNE_ERR_EID           (FM_DELETE_ALL_SRC_BASE_EID + FM_FNAME_DNE_EID_OFFSET)  // FM Child Task Delete All Files Directory Does Not Exist Event ID
#define FM_DELETE_ALL_SRC_FILE_ERR_EID          (FM_DELETE_ALL_SRC_BASE_EID + FM_FNAME_ISFILE_EID_OFFSET)  // FM Child Task Delete All Files Directory Name Is A File Event ID
#define FM_DELETE_ALL_CHILD_BASE_EID            (FM_DELETE_ALL_SRC_BASE_EID + FM_FNAME_NUM_OFFSETS)  // FM Child Task Delete All Files Child Task Error Base ID
#define FM_DELETE_ALL_CHILD_DISABLED_ERR_EID    (FM_DELETE_ALL_CHILD_BASE_EID + FM_CHILD_DISABLED_EID_OFFSET)  // FM Child Task Delete All Files Child Task Disabled Event ID
#define FM_DELETE_ALL_CHILD_FULL_ERR_EID        (FM_DELETE_ALL_CHILD_BASE_EID + FM_CHILD_Q_FULL_EID_OFFSET)  // FM Child Task Delete All Files Child Task Queue Full Event ID
#define FM_DELETE_ALL_CHILD_BROKEN_ERR_EID      (FM_DELETE_ALL_CHILD_BASE_EID + FM_CHILD_BROKEN_EID_OFFSET)  // FM Child Task Delete All Files Child Task Inteface Broken Event ID
#define FM_DECOM_SRC_BASE_EID                   (FM_DELETE_ALL_CHILD_BASE_EID + FM_CHILD_NUM_OFFSETS)  // FM Child Task Decompress File Source Filename Error Base ID
#define FM_DECOM_SRC_INVALID_ERR_EID            (FM_DECOM_SRC_BASE_EID + FM_FNAME_INVALID_EID_OFFSET)  // FM Child Task Decompress File Source Filename Invalid Event ID
#define FM_DECOM_SRC_DNE_ERR_EID                (FM_DECOM_SRC_BASE_EID + FM_FNAME_DNE_EID_OFFSET)  // FM Child Task Decompress File Source Filename Does Not Exist Event ID
#define FM_DECOM_SRC_ISDIR_ERR_EID              (FM_DECOM_SRC_BASE_EID + FM_FNAME_ISDIR_EID_OFFSET)  // FM Child Task Decompress File Source Filename Is A Directory Event ID
#define FM_DECOM_SRC_OPEN_ERR_EID               (FM_DECOM_SRC_BASE_EID + FM_FNAME_ISOPEN_EID_OFFSET)  // FM Child Task Decompress File Source File Is Open Event ID
#define FM_DECOM_TGT_BASE_EID                   (FM_DECOM_SRC_BASE_EID + FM_FNAME_NUM_OFFSETS)  // FM Child Task Decompress File Target Filename Error Base ID
#define FM_DECOM_TGT_INVALID_ERR_EID            (FM_DECOM_TGT_BASE_EID + FM_FNAME_INVALID_EID_OFFSET)  // FM Child Task Decompress File Target Filename Invalid Event ID
#define FM_DECOM_TGT_EXIST_ERR_EID              (FM_DECOM_TGT_BASE_EID + FM_FNAME_EXIST_EID_OFFSET)  // FM Child Task Decompress File Target File Already Exists Event ID
#define FM_DECOM_TGT_ISDIR_ERR_EID              (FM_DECOM_TGT_BASE_EID + FM_FNAME_ISDIR_EID_OFFSET)  // FM Child Task Decompress File Target Filename Is Directory Event ID
#define FM_DECOM_CHILD_BASE_EID                 (FM_DECOM_TGT_BASE_EID + FM_FNAME_NUM_OFFSETS)  // FM Child Task Decompress File Child Task Error Base ID
#define FM_DECOM_CHILD_DISABLED_ERR_EID         (FM_DECOM_CHILD_BASE_EID + FM_CHILD_DISABLED_EID_OFFSET)  // FM Child Task Decompress File Child Task Disabled Event ID
#define FM_DECOM_CHILD_FULL_ERR_EID             (FM_DECOM_CHILD_BASE_EID + FM_CHILD_Q_FULL_EID_OFFSET)  // FM Child Task Decompress File Child Task Queue Full Event ID
#define FM_DECOM_CHILD_BROKEN_ERR_EID           (FM_DECOM_CHILD_BASE_EID + FM_CHILD_BROKEN_EID_OFFSET)  // FM Child Task Decompress File Child Task Inteface Broken Event ID
#define FM_CONCAT_SRC1_BASE_EID                 (FM_DECOM_CHILD_BASE_EID + FM_CHILD_NUM_OFFSETS)  // FM Child Task Concat Files Source 1 Filename Error Base ID
#define FM_CONCAT_SRC1_INVALID_ERR_EID          (FM_CONCAT_SRC1_BASE_EID + FM_FNAME_INVALID_EID_OFFSET)  // FM Child Task Concat Files Source 1 Filename Invalid Event ID
#define FM_CONCAT_SRC1_DNE_ERR_EID              (FM_CONCAT_SRC1_BASE_EID + FM_FNAME_DNE_EID_OFFSET)  // FM Child Task Concat Files Source 1 File Does Not Exist Event ID
#define FM_CONCAT_SRC1_ISDIR_ERR_EID            (FM_CONCAT_SRC1_BASE_EID + FM_FNAME_ISDIR_EID_OFFSET)  // FM Child Task Concat Files Source 1 Filename Is Directory Event ID
#define FM_CONCAT_SRC1_OPEN_ERR_EID             (FM_CONCAT_SRC1_BASE_EID + FM_FNAME_ISOPEN_EID_OFFSET)  // FM Child Task Concat Files Source 1 File Already Open Event ID
#define FM_CONCAT_SRC2_BASE_EID                 (FM_CONCAT_SRC1_BASE_EID + FM_FNAME_NUM_OFFSETS)  // FM Child Task Concat Files Source 2 Filename Error Base ID
#define FM_CONCAT_SRC2_INVALID_ERR_EID          (FM_CONCAT_SRC2_BASE_EID + FM_FNAME_INVALID_EID_OFFSET)  // FM Child Task Concat Files Source 2 Filename Invalid Event ID
#define FM_CONCAT_SRC2_DNE_ERR_EID              (FM_CONCAT_SRC2_BASE_EID + FM_FNAME_DNE_EID_OFFSET)  // FM Child Task Concat Files Source 2 File Does Not Exist Event ID
#define FM_CONCAT_SRC2_ISDIR_ERR_EID            (FM_CONCAT_SRC2_BASE_EID + FM_FNAME_ISDIR_EID_OFFSET)  // FM Child Task Concat Files Source 2 Filename Is Directory Event ID
#define FM_CONCAT_SRC2_OPEN_ERR_EID             (FM_CONCAT_SRC2_BASE_EID + FM_FNAME_ISOPEN_EID_OFFSET)  // FM Child Task Concat Files Source 2 File Already Open Event ID
#define FM_CONCAT_TGT_BASE_EID                  (FM_CONCAT_SRC2_BASE_EID + FM_FNAME_NUM_OFFSETS)  // FM Child Task Concat Files Target Filename Error Base ID
#define FM_CONCAT_TGT_INVALID_ERR_EID           (FM_CONCAT_TGT_BASE_EID + FM_FNAME_INVALID_EID_OFFSET)  // FM Child Task Concat Files Target Filename Invalid Event ID
#define FM_CONCAT_TGT_EXIST_ERR_EID             (FM_CONCAT_TGT_BASE_EID + FM_FNAME_EXIST_EID_OFFSET)  // FM Child Task Concat Files Target Filename Already Exists Event ID
#define FM_CONCAT_TGT_ISDIR_ERR_EID             (FM_CONCAT_TGT_BASE_EID + FM_FNAME_ISDIR_EID_OFFSET)  // FM Child Task Concat Files Target Filename Is Directory Event ID
#define FM_CONCAT_CHILD_BASE_EID                (FM_CONCAT_TGT_BASE_EID + FM_FNAME_NUM_OFFSETS)  // FM Child Task Concat Files Child Task Error Base ID
#define FM_CONCAT_CHILD_DISABLED_ERR_EID        (FM_CONCAT_CHILD_BASE_EID + FM_CHILD_DISABLED_EID_OFFSET)  // FM Child Task Concat Files Child Task Disabled Event ID
#define FM_CONCAT_CHILD_FULL_ERR_EID            (FM_CONCAT_CHILD_BASE_EID + FM_CHILD_Q_FULL_EID_OFFSET)  // FM Child Task Concat Files Child Task Queue Full Event ID
#define FM_CONCAT_CHILD_BROKEN_ERR_EID          (FM_CONCAT_CHILD_BASE_EID + FM_CHILD_BROKEN_EID_OFFSET)  // FM Child Task Concat Files Child Task Inteface Broken Event ID
#define FM_FILE_INFO_CHILD_BASE_EID             (FM_CONCAT_CHILD_BASE_EID + FM_CHILD_NUM_OFFSETS)  // FM Child Task Get File Info Child Task Error Base ID
#define FM_FILE_INFO_CHILD_DISABLED_ERR_EID     (FM_FILE_INFO_CHILD_BASE_EID + FM_CHILD_DISABLED_EID_OFFSET)  // FM Child Task Get File Info Child Task Disabled Event ID
#define FM_FILE_INFO_CHILD_FULL_ERR_EID         (FM_FILE_INFO_CHILD_BASE_EID + FM_CHILD_Q_FULL_EID_OFFSET)  // FM Child Task Get File Info Child Task Queue Full Event ID
#define FM_FILE_INFO_CHILD_BROKEN_ERR_EID       (FM_FILE_INFO_CHILD_BASE_EID + FM_CHILD_BROKEN_EID_OFFSET)  // FM Child Task Get File Info Child Task Inteface Broken Event ID
#define FM_CREATE_DIR_SRC_BASE_EID              (FM_FILE_INFO_CHILD_BASE_EID + FM_CHILD_NUM_OFFSETS)  // FM Child Task Create Directory, Directory Error Base ID
#define FM_CREATE_DIR_SRC_INVALID_ERR_EID       (FM_CREATE_DIR_SRC_BASE_EID + FM_FNAME_INVALID_EID_OFFSET)  // FM Child Task Create Directory Name Invalid Event ID
#define FM_CREATE_DIR_SRC_DNE_ERR_EID           (FM_CREATE_DIR_SRC_BASE_EID + FM_FNAME_DNE_EID_OFFSET)  // FM Child Task Create Directory Name Exists As File Event ID
#define FM_CREATE_DIR_SRC_ISDIR_ERR_EID         (FM_CREATE_DIR_SRC_BASE_EID + FM_FNAME_ISDIR_EID_OFFSET)  // FM Child Task Create Directory Already Exists Event ID
#define FM_CREATE_DIR_CHILD_BASE_EID            (FM_CREATE_DIR_SRC_BASE_EID + FM_FNAME_NUM_OFFSETS)  // FM Child Task Create Directory Child Task Error Base ID
#define FM_CREATE_DIR_CHILD_DISABLED_ERR_EID    (FM_CREATE_DIR_CHILD_BASE_EID + FM_CHILD_DISABLED_EID_OFFSET)  // FM Child Task Create Directory Child Task Disabled Event ID
#define FM_CREATE_DIR_CHILD_FULL_ERR_EID        (FM_CREATE_DIR_CHILD_BASE_EID + FM_CHILD_Q_FULL_EID_OFFSET)  // FM Child Task Create Directory Child Task Queue Full Event ID
#define FM_CREATE_DIR_CHILD_BROKEN_ERR_EID      (FM_CREATE_DIR_CHILD_BASE_EID + FM_CHILD_BROKEN_EID_OFFSET)  // FM Child Task Create Directory Child Task Inteface Broken Event ID
#define FM_DELETE_DIR_SRC_BASE_EID              (FM_CREATE_DIR_CHILD_BASE_EID + FM_CHILD_NUM_OFFSETS)  // FM Child Task Delete Directory, Directory Error Base ID
#define FM_DELETE_DIR_SRC_INVALID_ERR_EID       (FM_DELETE_DIR_SRC_BASE_EID + FM_FNAME_INVALID_EID_OFFSET)  // FM Child Task Delete Directory Name Invalid Event ID
#define FM_DELETE_DIR_SRC_DNE_ERR_EID           (FM_DELETE_DIR_SRC_BASE_EID + FM_FNAME_DNE_EID_OFFSET)  // FM Child Task Delete Directory Name Exists As File Event ID
#define FM_DELETE_DIR_CHILD_BASE_EID            (FM_DELETE_DIR_SRC_BASE_EID + FM_FNAME_NUM_OFFSETS)  // FM Child Task Delete Directory Child Task Error Base ID
#define FM_DELETE_DIR_CHILD_DISABLED_ERR_EID    (FM_DELETE_DIR_CHILD_BASE_EID + FM_CHILD_DISABLED_EID_OFFSET)  // FM Child Task Delete Directory Child Task Disabled Event ID
#define FM_DELETE_DIR_CHILD_FULL_ERR_EID        (FM_DELETE_DIR_CHILD_BASE_EID + FM_CHILD_Q_FULL_EID_OFFSET)  // FM Child Task Delete Directory Child Task Queue Full Event ID
#define FM_DELETE_DIR_CHILD_BROKEN_ERR_EID      (FM_DELETE_DIR_CHILD_BASE_EID + FM_CHILD_BROKEN_EID_OFFSET)  // FM Child Task Delete Directory Child Task Inteface Broken Event ID
#define FM_GET_DIR_FILE_SRC_BASE_EID            (FM_DELETE_DIR_CHILD_BASE_EID + FM_CHILD_NUM_OFFSETS)  // FM Child Task Directory List to File Source Filename Error Base ID
#define FM_GET_DIR_FILE_SRC_INVALID_ERR_EID     (FM_GET_DIR_FILE_SRC_BASE_EID + FM_FNAME_INVALID_EID_OFFSET)  // FM Child Task Directory List to File Directory Name Invalid Event ID
#define FM_GET_DIR_FILE_SRC_DNE_ERR_EID         (FM_GET_DIR_FILE_SRC_BASE_EID + FM_FNAME_DNE_EID_OFFSET)  // FM Child Task Directory List to File Directory Does Not Exist Event ID
#define FM_GET_DIR_FILE_SRC_ISDIR_ERR_EID       (FM_GET_DIR_FILE_SRC_BASE_EID + FM_FNAME_ISFILE_EID_OFFSET)  // FM Child Task Directory List to File Directory Name Is File Event ID
#define FM_GET_DIR_FILE_TGT_BASE_EID            (FM_GET_DIR_FILE_SRC_BASE_EID + FM_FNAME_NUM_OFFSETS)  // FM Child Task Directory List to File Target Error Base ID
#define FM_GET_DIR_FILE_TGT_INVALID_ERR_EID     (FM_GET_DIR_FILE_TGT_BASE_EID + FM_FNAME_INVALID_EID_OFFSET)  // FM Child Task Directory List to File Target Filename Invalid Event ID
#define FM_GET_DIR_FILE_TGT_ISDIR_ERR_EID       (FM_GET_DIR_FILE_TGT_BASE_EID + FM_FNAME_ISDIR_EID_OFFSET)  // FM Child Task Directory List to File Target Filename Is Directory Event ID
#define FM_GET_DIR_FILE_CHILD_BASE_EID          (FM_GET_DIR_FILE_TGT_BASE_EID + FM_FNAME_NUM_OFFSETS)  // FM Child Task Directory List to File Child Task Error Base ID
#define FM_GET_DIR_FILE_CHILD_DISABLED_ERR_EID  (FM_GET_DIR_FILE_CHILD_BASE_EID + FM_CHILD_DISABLED_EID_OFFSET)  // FM Child Task Directory List to File Child Task Disabled Event ID
#define FM_GET_DIR_FILE_CHILD_FULL_ERR_EID      (FM_GET_DIR_FILE_CHILD_BASE_EID + FM_CHILD_Q_FULL_EID_OFFSET)  // FM Child Task Directory List to File Child Task Queue Full Event ID
#define FM_GET_DIR_FILE_CHILD_BROKEN_ERR_EID    (FM_GET_DIR_FILE_CHILD_BASE_EID + FM_CHILD_BROKEN_EID_OFFSET)  // FM Child Task Directory List to File Child Task Inteface Broken Event ID
#define FM_GET_DIR_PKT_SRC_BASE_EID             (FM_GET_DIR_FILE_CHILD_BASE_EID + FM_CHILD_NUM_OFFSETS)  // FM Child Task Directory List to Packet Directory Error Base ID
#define FM_GET_DIR_PKT_SRC_INVALID_ERR_EID      (FM_GET_DIR_PKT_SRC_BASE_EID + FM_FNAME_INVALID_EID_OFFSET)  // FM Child Task Directory List to Packet Directory Name Invalid Event ID
#define FM_GET_DIR_PKT_SRC_DNE_ERR_EID          (FM_GET_DIR_PKT_SRC_BASE_EID + FM_FNAME_DNE_EID_OFFSET)  // FM Child Task Directory List to Packet Directory Does Not Exist Event ID
#define FM_GET_DIR_PKT_SRC_ISDIR_ERR_EID        (FM_GET_DIR_PKT_SRC_BASE_EID + FM_FNAME_ISFILE_EID_OFFSET)  // FM Child Task Directory List to Packet Directory Is File Event ID
#define FM_GET_DIR_PKT_CHILD_BASE_EID           (FM_GET_DIR_PKT_SRC_BASE_EID + FM_FNAME_NUM_OFFSETS)  // FM Child Task Directory List to Packet Child Task Error Base ID
#define FM_GET_DIR_PKT_CHILD_DISABLED_ERR_EID   (FM_GET_DIR_PKT_CHILD_BASE_EID + FM_CHILD_DISABLED_EID_OFFSET)  // FM Child Task Directory List to Packet Child Task Disabled Event ID
#define FM_GET_DIR_PKT_CHILD_FULL_ERR_EID       (FM_GET_DIR_PKT_CHILD_BASE_EID + FM_CHILD_Q_FULL_EID_OFFSET)  // FM Child Task Directory List to Packet Child Task Queue Full Event ID
#define FM_GET_DIR_PKT_CHILD_BROKEN_ERR_EID     (FM_GET_DIR_PKT_CHILD_BASE_EID + FM_CHILD_BROKEN_EID_OFFSET)  // FM Child Task Directory List to Packet Child Task Inteface Broken Event ID
