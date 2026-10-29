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
// FM'S APP-LEVEL ENUMS -- the 1:1 translation of config/default_fm_extern_typedefs.h.
//
// HolyC has no `enum`, so each enumerator becomes a #define and the TYPE becomes a U32 at every
// use site. Both of these are NAMED `typedef enum`s, which is what makes them four bytes wide
// as a member and as a parameter -- the distinction cs_msg.HC and mm_msg.HC both record.
//
// NEITHER ENUM IS EVER A STRUCT MEMBER. FM_FileNameStates_Enum_t is FM_GetFilenameState's
// return type and FM_FileStates_Enum_t is what FM_VerifyFileState compares against, so no
// padding question arises -- which is also why FM_MonitorTableEntry_t.Type is declared `uint8_t`
// upstream and NOT the enum type, deliberately, "to ensure a consistent size".
#ifndef FM_EXTERN_TYPEDEFS_HC
#define FM_EXTERN_TYPEDEFS_HC

// Monitor table entry state. These two are plain #defines upstream, not enumerators.
#define FM_TABLE_ENTRY_DISABLED 0
#define FM_TABLE_ENTRY_ENABLED  1

// FM_FileNameStates_Enum_t -- what FM_GetFilenameState decided a name currently IS.
#define FM_FileNameStates_INVALID     0
#define FM_FileNameStates_NOT_IN_USE  1
#define FM_FileNameStates_FILE_OPEN   2
#define FM_FileNameStates_FILE_CLOSED 3
#define FM_FileNameStates_DIRECTORY   4

// FM_FileStates_Enum_t -- what a caller REQUIRES of a name. The two enums are not
// interchangeable and do not share values: NOT_IN_USE is 1 here and EXISTS is 1 there.
#define FM_FileStates_CLOSED      0 // FM File Is Closed
#define FM_FileStates_EXISTS      1 // FM File Exists
#define FM_FileStates_NOEXIST     2 // FM File Does Not Exist
#define FM_FileStates_NOTOPEN     3 // FM File Is Not Open
#define FM_FileStates_DIR_EXISTS  4 // FM Directory Exists
#define FM_FileStates_DIR_NOEXIST 5 // FM Directory Does Not Exist
#endif
