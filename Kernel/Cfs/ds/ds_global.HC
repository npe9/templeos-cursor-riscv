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
// DATA STORAGE'S GLOBAL STATE -- the 1:1 translation of NASA's fsw/src/ds_app.h, plus
// fsw/src/ds_table.h's DS_HashLink_t.
//
// 7,688 bytes, and unlike every app before it, 80% of that is ONE INDEX: the hash links and the
// hash table together are 6,144 bytes of the 7,688. Every size and offset in the right margin
// was read out of the C with offsetof and sizeof.
//
// ### DS IS THE FIRST APP IN THIS PORT WITH A REAL DATA STRUCTURE
//
// MD, MM, CS, LC, HK, HS and SC all search their tables by walking them. DS cannot: a packet
// arrives on the software bus and DS has to decide, before the next one, which of 256 filter
// entries matches its MessageID. So DS builds a 256-bucket hash index over the filter table and
// keeps it in the global state.
//
// `DS_AppData.HashTable` IS THE ONLY ARRAY OF POINTERS IN ALL OF DS, and it is exactly the shape
// that limit #29 got wrong: a member declared `T *arr[N]`. That defect is FIXED in
// host/parser.c -- a member array of pointers had its real pointee type overwritten at
// declaration time, so the first subscript strode correctly and anything after it did not. DS
// subscripts this array and then follows an arrow straight through the result
// (`DS_AppData.HashTable[HashIndex]->Next`), which is a different postfix path from the
// `ptrarray[i][j]` the fix was measured against. See the note in ds_table.HC.
//
// ### THE HASH LINKS ARE PREALLOCATED, ONE PER FILTER ENTRY, AND NEVER FREED
//
// HashLinks is 256 elements and so is the filter table, and DS_TableAddMsgID takes the link at
// the filter entry's own index rather than allocating. So the "linked list" is a chain through a
// fixed array, there is no allocator, and a link's identity IS its filter index. Rebuilding the
// index is a memset of both arrays followed by 256 inserts -- which is what DS_TableCreateHash
// does on every filter table load.
#ifndef DS_GLOBAL_HC
#define DS_GLOBAL_HC

#include "ds_cfg.HC"
#include "ds_tbl.HC"

// --- ds_app.h's own constants ----------------------------------------------------------------
//
// BOTH of them, which is the rule every app in this port follows: a translation that carries
// only the constants it currently uses stops compiling the moment the next source is gated, and
// check_defines.py pairs this file with ds_app.h by basename (through its ALIASES map) and
// demands what that header declares.
//
// DS BLOCKS ON THE SOFTWARE BUS FOR ONE SECOND RATHER THAN FOREVER, so that file AGE advances
// even when no packet arrives -- a destination file has a MaxFileAge and nothing would ever
// close it on a quiet bus otherwise. DS_SECS_PER_TIMEOUT is that millisecond value divided down,
// and it is kept as NASA's expression rather than folded to 1: the relationship between the two
// is the point, and the quotient is what DS adds to every open file's age on a timeout.
#define DS_SB_TIMEOUT       1000
#define DS_SECS_PER_TIMEOUT (DS_SB_TIMEOUT / 1000)

/*******************************************************************************/
// ONE HASH CHAIN LINK. 16 bytes, and the ONLY self-referential type in DS -- it is also the only
// one NASA gives a struct TAG (`struct DS_HashTag`), because C needs one to point at itself.
// HolyC does not need the tag; the class name is in scope inside its own body, the same way
// CFE_SB_BufferLink_t already relies on.
//
// Two bytes of padding after Index, inserted by C to align the pointer that follows.
class DS_HashLink_t
{
  CFE_SB_MsgId MessageID; // the filter table entry's MessageID          offset 0
  U16 Index;              // the filter table entry's index              offset 4
  U8 _pad0[2];            // C aligns the pointer that follows

  DS_HashLink_t *Next; // next link in this bucket's chain               offset 8
};

/*******************************************************************************/
// ONE DESTINATION FILE'S RUNTIME STATE. 92 bytes.
//
// THIS IS THE RUNTIME TWIN OF DS_FileInfo_t, NOT THE SAME TYPE. DS_FileInfo_t (in ds_msg.HC) is
// what goes out in telemetry; this is what DS keeps. They share FileAge, FileSize, FileRate,
// FileCount/SequenceCount and FileName, and they differ in exactly the ways that matter: this
// one has the live FileHandle and FileGrowth, and the telemetry one has OpenState -- which is
// not stored at all, it is DERIVED from whether FileHandle is defined.
//
// `Unused` IS NASA'S OWN NAME FOR ITS PADDING, declared rather than left to the compiler, the
// same thing HS does with SpareBytes[3].
class DS_AppFileStatus_t
{
  U32 FileHandle; // osal_id_t -- current file handle                    offset 0
  U32 FileAge;    // current file age in seconds                         offset 4
  U32 FileSize;   // current file size in bytes                          offset 8
  U32 FileGrowth; // bytes written since the last HK cycle               offset 12
  U32 FileRate;   // the growth rate reported at the last HK cycle       offset 16
  U32 FileCount;  // current file sequence count                         offset 20

  U16 FileState; // current file enable/disable state                    offset 24
  U16 Unused;    // NASA'S OWN, declared structure padding               offset 26

  U8 FileName[DS_TOTAL_FNAME_BUFSIZE]; // path+base+seq+ext              offset 28
};

/*******************************************************************************/
// DS's ENTIRE STATE. 7,688 bytes.
class DS_AppData_t
{
  U32 CmdPipe; // CFE_SB_PipeId_t -- the one pipe DS listens on          offset 0

  U32 DataStoreHandle; // CFE_ES_CDSHandle_t -- the CDS area             offset 4

  I16 FilterTblHandle;   // CFE_TBL_Handle_t -- packet filter table      offset 8
  I16 DestFileTblHandle; // CFE_TBL_Handle_t -- destination file table   offset 10
  U8 _pad0[4];           // C aligns the pointers that follow

  // BOTH ARE NULL UNTIL THE FIRST SUCCESSFUL LOAD, and the whole of DS_TableManageDestFile and
  // DS_TableManageFilter is built around that: a NULL pointer means "still waiting", and the
  // error path sets it back to NULL so a half-loaded buffer can never be read.
  DS_FilterTable_t *FilterTblPtr;     // packet filter table data        offset 16
  DS_DestFileTable_t *DestFileTblPtr; // destination file table data     offset 24

  U8 CmdAcceptedCounter;   // valid commands received                    offset 32
  U8 CmdRejectedCounter;   // invalid commands received                  offset 33
  U8 DestTblLoadCounter;   // destination file table loads               offset 34
  U8 DestTblErrCounter;    // failed attempts to get its data pointer    offset 35
  U8 FilterTblLoadCounter; // packet filter table loads                  offset 36
  U8 FilterTblErrCounter;  // failed attempts to get its data pointer    offset 37
  U8 AppEnableState;       // application enable/disable state           offset 38
  U8 Spare8;               // NASA'S OWN, declared alignment padding     offset 39

  U16 FileWriteCounter;     // good destination file writes              offset 40
  U16 FileWriteErrCounter;  // bad destination file writes               offset 42
  U16 FileUpdateCounter;    // good updates to the secondary header      offset 44
  U16 FileUpdateErrCounter; // bad updates to the secondary header       offset 46

  // THE FOUR WAYS A PACKET ENDS UP, and they are exhaustive: every packet DS receives increments
  // exactly one of them. Disabled = DS was off; Ignored = no filter entry matched; Filtered =
  // an entry matched and the algorithm rejected it; Passed = it was written.
  U32 DisabledPktCounter; // discarded, DS was disabled                  offset 48
  U32 IgnoredPktCounter;  // discarded, no filter table entry            offset 52
  U32 FilteredPktCounter; // discarded, failed the filter test           offset 56
  U32 PassedPktCounter;   // passed the filter test                      offset 60

  DS_AppFileStatus_t FileStatus[DS_DEST_FILE_CNT]; // 16 x 92 = 1472     offset 64

  // THE INDEX. 4,096 + 2,048 bytes, and see the file header on why HashTable is the shape that
  // limit #29 got wrong.
  DS_HashLink_t HashLinks[DS_PACKETS_IN_FILTER_TABLE]; // 256 x 16       offset 1536
  DS_HashLink_t *HashTable[DS_HASH_TABLE_ENTRIES];     // 256 x 8        offset 5632

  U8 EnableMoveFiles; // whether to move files after close               offset 7680
  U8 _pad1[7];        // C rounds the class up to its 8-byte alignment
};

// --- the global -----------------------------------------------------------------------------
//
// NASA declares it `extern` in ds_app.h and defines it in ds_app.c. The translation defines it
// HERE for the reason every app in this port has: a HolyC `extern` outside the module loader's
// window is a module-local dummy, so a global has exactly one definition and it lives with its
// type. ds_app.c is the LAST DS source to be gated, and until it is, the oracle carries a C
// stand-in for this same object -- check_oracle_globals.py is what names it if the stand-in
// outlives the translation.
DS_AppData_t DS_AppData;

#endif
