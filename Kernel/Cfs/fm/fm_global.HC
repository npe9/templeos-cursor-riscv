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
// FM'S GLOBAL STATE -- the 1:1 translation of fsw/src/fm_app.h, the one type in
// fsw/src/fm_child.h, and the two opaque typedefs in fsw/src/fm_compression.h.
//
// Pairs with fm_app.h through check_defines.py's ALIASES map, the same way ds_global.HC pairs
// with ds_app.h.
//
// ### THE TWO COMPRESSION TYPES ARE PERMANENTLY INCOMPLETE, AND THAT IS NASA'S DESIGN
//
// `FM_Compressor_State_t` and `FM_Decompressor_State_t` are forward typedefs with no body
// anywhere in the `_none` build -- `struct FM_Compressor_State` is never defined in FM at all,
// and `struct FM_Decompressor_State` has exactly one body, in fm_compression_fslib.c, which
// this port's CMake conditional EXCLUDES. Only pointers to them exist.
//
// HolyC has no incomplete type, so each name is aliased to U8 and the sources keep NASA's
// spelling verbatim: `FM_Decompressor_State_t *` becomes `U8 *` by expansion while the source
// still reads the way NASA wrote it, which is what check_signatures and check_strings compare.
// Nothing ever dereferences either pointer in the gated build -- FM_Decompress_Impl returns
// CFE_STATUS_NOT_IMPLEMENTED before looking at it.
#ifndef FM_GLOBAL_HC
#define FM_GLOBAL_HC
#define FM_Compressor_State_t   U8 // opaque upstream; only pointers to it exist
#define FM_Decompressor_State_t U8 // opaque upstream; only pointers to it exist

/*******************************************************************************/
// ONE QUEUED CHILD-TASK COMMAND. 224 bytes, 4-aligned, from fsw/src/fm_child.h.
//
// THE QUEUE IS THREE DEEP (FM_CHILD_QUEUE_DEPTH) and a command is copied into it WHOLE by the
// ground-command handler, then read back by the child task -- which is why every path argument
// is a full CFE_MISSION_MAX_PATH_LEN buffer rather than a pointer: the handler returns long
// before the child runs, and a pointer into the SB buffer would dangle.
//
// Both padding fields are NASA's own and both are exact, so there is no implicit padding here:
// Padding1 aligns DirListOffset to 4, and Padding2[3] aligns Mode to 220.
class FM_ChildQueueEntry_t
{
  U16 CommandCode; // CFE_MSG_FcnCode_t -- which command this is         offset 0
  U16 Padding1;    // NASA'S OWN, to a 32-bit boundary                   offset 2

  U32 DirListOffset; // first entry, for the dir list commands           offset 4
  U32 FileInfoState; // file info state                                  offset 8
  U32 FileInfoSize;  // file info size                                   offset 12
  U32 FileInfoTime;  // file info time                                   offset 16
  U32 FileInfoCRC;   // file info CRC method                             offset 20

  U8 Source1[CFE_MISSION_MAX_PATH_LEN]; // first source file or dir      offset 24
  U8 Source2[CFE_MISSION_MAX_PATH_LEN]; // second source filename        offset 88
  U8 Target[CFE_MISSION_MAX_PATH_LEN];  // target filename               offset 152

  U8 GetSizeTimeMode; // whether to stat for size and time (expensive)   offset 216
  U8 Padding2[3];     // NASA'S OWN, to a 32-bit boundary                offset 217

  U32 Mode; // file mode                                                 offset 220
};

/*******************************************************************************/
// THE RUNNING TOTALS FOR A DIRECTORY-LIST-TO-FILE COMMAND. 72 bytes.
//
// DirEntries counts what the directory HELD and FileEntries counts what was WRITTEN; they differ
// whenever an entry was skipped, and fm_child.c seeks back to rewrite this block after the
// listing is complete, which is the only reason it is a struct and not two locals.
class FM_DirListFileStats_t
{
  U8 DirName[CFE_MISSION_MAX_PATH_LEN]; // the directory listed          offset 0
  U32 DirEntries;                       // entries in the directory      offset 64
  U32 FileEntries;                      // entries written to the file   offset 68
};

/*******************************************************************************/
// FM'S ENTIRE STATE. 9,592 bytes, 8-aligned -- and 8,540 of them are the five telemetry packets
// plus the child buffer, because FM assembles each packet in place and transmits from here.
//
// TWO PLACES WHERE C PADS, and they are the only implicit padding in all of FM:
//
//   * _pad0, because CFE_TBL_Handle_t is an int16 and the resource ids after it are 4-aligned.
//   * _pad1, because ChildQueue ends at 9,572 and the two POINTERS are 8-aligned. This is the
//     only 8-aligned member in the type and the reason the whole class is 8-aligned.
//
// THE TWO POINTERS ARE NULL IN THIS BUILD AND STAY NULL. FM_CompressionService_Init is the only
// thing that would set them and the `_none` backend's version does not, so every compression
// path in FM is reached with a null state -- which is correct, because FM_Decompress_Impl
// returns CFE_STATUS_NOT_IMPLEMENTED without reading it.
class FM_AppData_t
{
  I16 MonitorTableHandle; // CFE_TBL_Handle_t -- the monitor table       offset 0
  U8 _pad0[2];            // C aligns the resource ids that follow        offset 2

  U32 CmdPipe;            // CFE_SB_PipeId_t -- the one pipe FM listens on   offset 4
  U32 ChildTaskID;        // CFE_ES_TaskId_t -- the child task               offset 8
  U32 ChildSemaphore;     // osal_id_t -- child wakeup counting semaphore    offset 12
  U32 ChildQueueCountSem; // osal_id_t -- child queue counter mutex          offset 16

  U8 ChildWriteIndex; // next write into ChildQueue                      offset 20
  U8 ChildReadIndex;  // next read from ChildQueue                       offset 21

  U8 Spare8a; // NASA'S OWN: an unused command-warning counter           offset 22
  U8 Spare8b; // NASA'S OWN: structure alignment spare                   offset 23

  U32 FileStatTime; // modify time from the most recent OS_stat          offset 24
  U32 FileStatSize; // file size from the most recent OS_stat            offset 28
  U32 FileStatMode; // mode from the most recent OS_stat                 offset 32

  FM_DirListFileStats_t DirListFileStats; // 72 bytes                    offset 36

  FM_DirListPkt_t DirListPkt;             // 1,612 bytes                 offset 108
  FM_MonitorReportPkt_t MonitorReportPkt; // 784 bytes                   offset 1720
  FM_FileInfoPkt_t FileInfoPkt;           // 100 bytes                   offset 2504
  FM_OpenFilesPkt_t OpenFilesPkt;         // 4,220 bytes                 offset 2604
  FM_HkTlm_t HkTlm;                       // 28 bytes                    offset 6824

  U8 ChildBuffer[FM_CHILD_FILE_BLOCK_SIZE]; // child file I/O buffer     offset 6852

  FM_ChildQueueEntry_t ChildQueue[FM_CHILD_QUEUE_DEPTH]; // 672 bytes    offset 8900
  U8 _pad1[4]; // C aligns the two pointers that follow                   offset 9572

  FM_Decompressor_State_t *DecompressorStatePtr; // NULL in this build    offset 9576
  FM_Compressor_State_t *CompressorStatePtr;     // NULL in this build    offset 9584
};

// **THE INSTANCE LIVES HERE AND NOT IN fm_app.HC, WHICH IS WHERE NASA PUTS IT.** HolyC is single
// pass and the driver includes the headers before the sources, so a definition in fm_app.HC --
// the LAST source included -- is undefined at every one of the 58 uses that precede it. The
// deviation is forced by the compiler, not chosen, and it is what ds_global.HC, hs_global.HC and
// the other six do for the same reason.
//
// The C half has no such constraint, so fm_app.c defines it there as NASA wrote it -- which is
// also why the oracle's stand-in had to be removed the moment fm_app.c was gated.
FM_AppData_t FM_AppData;
#endif
