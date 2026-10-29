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
// FM'S MONITOR TABLE -- the 1:1 translation of config/default_fm_tbldefs.h and
// config/default_fm_tblstruct.h.
//
// The table FM polls to report filesystem usage. Eight entries, each naming a path and saying
// what to do with it. NO PADDING ANYWHERE IN THIS FILE: every member is a byte or a char array,
// so the entry is 66 bytes and 1-aligned and the table is exactly 8 * 66 = 528. The offsets in
// the comments are the host compiler's, and check_padding.py re-derives them independently.
#ifndef FM_TBL_HC
#define FM_TBL_HC

// FM_MonitorTableEntryType_Enum_t. A #define each, as everywhere else in this port, and
// UNUSED IS ZERO -- which is what makes a zeroed or short table safe: every entry FM has not
// been told about reads as "ignore me" rather than as a volume to go and stat.
#define FM_MonitorTableEntry_Type_UNUSED             0 // ignored
#define FM_MonitorTableEntry_Type_VOLUME_FREE_SPACE  1 // Name -> OS_FileSysStatVolume
#define FM_MonitorTableEntry_Type_DIRECTORY_ESTIMATE 2 // Name -> open it, sum the file sizes

/*******************************************************************************/
// ONE MONITOR TABLE ENTRY. 66 bytes.
//
// `Type` IS A uint8 AND NOT THE ENUM, and NASA's comment says why: "It is defined as a uint8 in
// this table to ensure a consistent size." The table is a FILE on board, so its layout is wire
// format and a four-byte enum would have made it compiler-dependent. A gate that matched a
// field's type to the enum it holds would not see the relationship -- and should not.
class FM_MonitorTableEntry_t
{
  U8 Type;    // one of FM_MonitorTableEntry_Type_*                      offset 0
  U8 Enabled; // FM_TABLE_ENTRY_DISABLED / _ENABLED                      offset 1

  U8 Name[CFE_MISSION_MAX_PATH_LEN]; // the path, read per Type          offset 2
};

/*******************************************************************************/
// THE WHOLE TABLE. 528 bytes, and a single member -- NASA wraps the array in a struct so that
// CFE_TBL can hand out one typed pointer.
class FM_MonitorTable_t
{
  FM_MonitorTableEntry_t Entries[FM_TABLE_ENTRY_COUNT]; // one per monitor   offset 0
};
#endif
