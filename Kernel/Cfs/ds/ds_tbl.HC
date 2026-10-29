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
// DATA STORAGE'S TWO TABLES -- the 1:1 translation of NASA's config/default_ds_tbldefs.h and
// config/default_ds_tblstruct.h, plus default_ds_tbl.h's one constant.
//
// DS is configured entirely by these two tables, and understanding the pair is understanding the
// app: the FILTER table says which packets DS cares about and which destination each one goes
// to, and the DESTINATION FILE table says what each of those sixteen destinations is -- its
// directory, its name, when it rolls over.
//
// Every size and offset in the right margin was read out of the C with offsetof and sizeof, not
// derived. check_padding.py re-derives them independently, which is the point of writing them
// down: two routes to the same number.
//
// ### THE FILTER TABLE IS 9,248 BYTES AND THE DESTINATION TABLE IS 2,784
//
// 256 packet entries of 36 bytes plus a 32-byte descriptor, and 16 destination entries of 172
// bytes plus the same descriptor. Both are loaded by cFE Table Services from a file on the
// ground's command, and both are validated by a callback DS registers -- which is why
// DS_TableVerifyDestFile and DS_TableVerifyFilter take `const void *` rather than a real type.
#ifndef DS_TBL_HC
#define DS_TBL_HC

#include "ds_cfg.HC"

// --- config/default_ds_tbldefs.h's state constants -------------------------------------------
//
// **DS_UNUSED IS ZERO AND IT IS COMPARED BYTE BY BYTE, NOT FIELD BY FIELD.** DS_TableEntryUnused
// walks a table entry as raw bytes looking for anything that is not DS_UNUSED, so "unused" means
// ALL ZEROS across the whole entry -- including the padding. That makes the constant's value
// load-bearing in a way a state enum's normally is not: were it anything but 0, a freshly
// memset table would not read as unused.
//
// DS_DISABLED is also 0, and it shares that value with DS_UNUSED deliberately: an all-zero
// destination entry is both unused AND disabled, and nothing has to reconcile the two.
#define DS_UNUSED   0
#define DS_DISABLED 0
#define DS_ENABLED  1

// THE FILTER TYPES ARE NOT 0 AND 1. BY_COUNT is 1 and BY_TIME is 2, so zero is neither -- which
// is what lets DS_TableVerifyType reject an unset field instead of silently accepting "count".
#define DS_BY_COUNT 1
#define DS_BY_TIME  2

// --- config/default_ds_tbl.h ------------------------------------------------------------------
#define DS_EMPTY_STRING ""

/*******************************************************************************/
// ONE FILTER. 8 bytes, and four of these hang off every packet entry.
//
// **FileTableIndex AND FilterType ARE uint8 WHILE EVERY CALLER TREATS THEM AS WIDER**, and in
// this port that is not a detail. ds_table.c passes them as
// `DS_TableVerifyFileIndex((uint32)FilterParms->FileTableIndex)` and
// `DS_TableVerifyType((uint16)FilterParms->FilterType)`. In C those casts are conversions and
// cost nothing. In HolyC a cast RELABELS an lvalue, so a widening cast of a one-byte field reads
// two or four bytes -- the field AND its neighbours, which here are FilterType and the low half
// of Algorithm_N, both of them meaningful non-zero data. That is open limit #28, and the two
// sites are the reason ds_table.HC masks (`& 0xFF`) instead of casting. See
// docs/HOLYC_STRUCT_LIMITS.md and tools/cfs/check_narrow_cast.py, which refuses the cast form.
class DS_FilterParms_t
{
  U8 FileTableIndex; // index into the Destination File Table            offset 0
  U8 FilterType;     // filter type (packet count or time)               offset 1

  U16 Algorithm_N; // pass this many                                     offset 2
  U16 Algorithm_X; // out of this many                                   offset 4
  U16 Algorithm_O; // at this offset                                     offset 6
};

/*******************************************************************************/
// ONE PACKET'S WORTH OF FILTER TABLE. 36 bytes: a message id and four filters, so one packet can
// be routed to as many as four different destination files on four different schedules.
class DS_PacketEntry_t
{
  CFE_SB_MsgId MessageID; // packet MessageID, may be cmd or tlm         offset 0

  DS_FilterParms_t Filter[DS_FILTERS_PER_PACKET]; // one per destination  offset 4
};

/*******************************************************************************/
// ONE DESTINATION FILE'S DEFINITION. 172 bytes, and 156 of them are four strings.
//
// **NASA'S OWN COMMENT SAYS THE STRING BUFFERS DELIBERATELY OVERSUM.** Movename, Pathname,
// Basename and Extension total 156 characters while a qualified filename can hold only
// CFE_MISSION_MAX_PATH_LEN (64) -- that is not an oversight, it lets a mission spend its 64
// characters on a deep path or a long basename as it likes. The total is checked when each name
// is BUILT, at run time, not here.
class DS_DestFileEntry_t
{
  U8 Movename[DS_PATHNAME_BUFSIZE];   // move files here after close     offset 0
  U8 Pathname[DS_PATHNAME_BUFSIZE];   // path portion of filename        offset 64
  U8 Basename[DS_BASENAME_BUFSIZE];   // base portion of filename        offset 128
  U8 Extension[DS_EXTENSION_BUFSIZE]; // extension portion               offset 148

  U16 FileNameType; // count vs time                                     offset 156
  U16 EnableState;  // file enable/disable state                         offset 158

  U32 MaxFileSize; // bytes before roll-over                             offset 160
  U32 MaxFileAge;  // seconds before roll-over                           offset 164

  U32 SequenceCount; // sequence portion of the filename                 offset 168
};

/*******************************************************************************/
// THE PACKET FILTER TABLE. 9,248 bytes -- the largest single object in DS.
class DS_FilterTable_t
{
  U8 Descriptor[DS_DESCRIPTOR_BUFSIZE]; // e.g. "Safehold Filter Table"   offset 0

  DS_PacketEntry_t Packet[DS_PACKETS_IN_FILTER_TABLE]; // one per packet  offset 32
};

/*******************************************************************************/
// THE DESTINATION FILE TABLE. 2,784 bytes.
class DS_DestFileTable_t
{
  U8 Descriptor[DS_DESCRIPTOR_BUFSIZE]; // e.g. "HK Telemetry File"       offset 0

  DS_DestFileEntry_t File[DS_DEST_FILE_CNT]; // one per destination       offset 32
};

#endif
