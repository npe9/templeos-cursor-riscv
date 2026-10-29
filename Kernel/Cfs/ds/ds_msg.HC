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
// DATA STORAGE'S MESSAGES -- the 1:1 translation of NASA's config/default_ds_msgdefs.h and
// config/default_ds_msgstruct.h: sixteen payloads, nineteen commands and three telemetry
// packets.
//
// Every size and offset in the right margin was read out of the C with offsetof and sizeof.
// check_padding.py re-derives them independently.
//
// ### DS_FileInfo_t IS THE TELEMETRY TWIN OF DS_AppFileStatus_t, NOT THE SAME TYPE
//
// They share FileAge, FileSize, FileRate, the sequence count and the filename, and they differ
// in exactly the ways that matter: the runtime one (ds_global.HC) carries the live FileHandle and
// FileGrowth, and this one carries OpenState -- which DS never stores anywhere. ds_file.c sets it
// to DS_CLOSED at the one moment it can be known, in DS_FileTransmit, which is only ever reached
// from DS_FileCloseDest.
//
// ### THE PAYLOAD/MESSAGE SPLIT IS NASA'S, and it is why there are two headers
//
// A *_Payload_t is the command's arguments; a *Cmd_t is that payload behind a
// CFE_MSG_CommandHeader_t. The header is 8 bytes and 1-aligned, so a payload always starts at
// offset 8 with no padding in between -- which is why every command below is exactly
// 8 + sizeof(payload), rounded up only by the payload's own alignment.
#ifndef DS_MSG_HC
#define DS_MSG_HC

#include "ds_cfg.HC"

// --- config/default_ds_msgdefs.h: the payloads -----------------------------------------------

// Used with DS_SetAppStateCmd_t.
class DS_AppState_Payload_t
{
  U16 EnableState; // application enable/disable state
};

// Used with DS_SetFilterFileCmd_t. MessageID ZERO MEANS UNUSED, which is NASA's own note: the
// filter table marks a free row by its message id and not by a flag.
class DS_FilterFile_Payload_t
{
  CFE_SB_MsgId MessageID;  // of an existing Packet Filter Table entry      offset 0
  U16 FilterParmsIndex;    // index into the Filter Parms array             offset 4
  U16 FileTableIndex;      // index into the Destination File Table         offset 6
};

// Used with DS_SetFilterTypeCmd_t.
class DS_FilterType_Payload_t
{
  CFE_SB_MsgId MessageID; //                                               offset 0
  U16 FilterParmsIndex;   //                                               offset 4
  U16 FilterType;         // filter type (packet count or time)            offset 6
};

// Used with DS_SetFilterParmsCmd_t. 12 bytes: the id and all three algorithm values at once.
class DS_FilterParms_Payload_t
{
  CFE_SB_MsgId MessageID; //                                               offset 0
  U16 FilterParmsIndex;   //                                               offset 4
  U16 Algorithm_N;        // pass this many                                offset 6
  U16 Algorithm_X;        // out of this many                              offset 8
  U16 Algorithm_O;        // at this offset                                offset 10
};

// Used with DS_SetDestTypeCmd_t.
class DS_DestType_Payload_t
{
  U16 FileTableIndex; //                                                   offset 0
  U16 FileNameType;   // count vs time                                     offset 2
};

// Used with DS_SetDestStateCmd_t. NASA's doc comment on this one is COPY-PASTED from the
// filename-type command above it and names the wrong command code; the struct is right and the
// comment is upstream's. Reproduced as a note rather than silently corrected.
class DS_DestState_Payload_t
{
  U16 FileTableIndex; //                                                   offset 0
  U16 EnableState;    // file enable/disable state                         offset 2
};

// Used with DS_SetDestPathCmd_t. The path is CFE_MISSION_MAX_PATH_LEN, not DS_PATHNAME_BUFSIZE --
// they are the same 64 here, and NASA spells it with the cFE name in the MESSAGE and the DS name
// in the TABLE.
class DS_DestPath_Payload_t
{
  U16 FileTableIndex;                     //                              offset 0
  U8 Pathname[CFE_MISSION_MAX_PATH_LEN];  // path portion of filename     offset 2
};

// Used with DS_SetDestBaseCmd_t.
class DS_DestBase_Payload_t
{
  U16 FileTableIndex;                     //                              offset 0
  U8 Basename[CFE_MISSION_MAX_FILE_LEN];  // base portion of filename     offset 2
};

// Used with DS_SetDestExtCmd_t.
class DS_DestExt_Payload_t
{
  U16 FileTableIndex;                  //                                 offset 0
  U8 Extension[DS_EXTENSION_BUFSIZE];  // extension portion               offset 2
};

// THE NEXT THREE CARRY NASA'S OWN DECLARED PADDING. Each has a uint16 index followed by a
// uint32, and NASA writes `uint8 Padding[2]` between them with the comment "Structure Padding on
// 32 bit boundaries" rather than letting the compiler insert it -- so the two bytes are part of
// the command's wire format and a ground tool can rely on them.
class DS_DestSize_Payload_t
{
  U16 FileTableIndex; //                                                   offset 0
  U8 Padding[2];      // NASA'S OWN, "Structure Padding on 32 bit boundaries"
  U32 MaxFileSize;    // bytes before re-open                              offset 4
};

class DS_DestAge_Payload_t
{
  U16 FileTableIndex; //                                                   offset 0
  U8 Padding[2];      // NASA'S OWN
  U32 MaxFileAge;     // seconds                                           offset 4
};

class DS_DestCount_Payload_t
{
  U16 FileTableIndex; //                                                   offset 0
  U8 Padding[2];      // NASA'S OWN
  U32 SequenceCount;  // sequence count portion of the filename            offset 4
};

// Used with DS_CloseFileCmd_t.
class DS_CloseFile_Payload_t
{
  U16 FileTableIndex; //                                                   offset 0
};

// Used with BOTH DS_AddMidCmd_t and DS_RemoveMidCmd_t -- one payload type for two commands,
// which is why neither has a payload named after itself.
class DS_AddRemoveMid_Payload_t
{
  CFE_SB_MsgId MessageID; //                                               offset 0
};

/*******************************************************************************/
// THE HOUSEKEEPING PAYLOAD. 96 bytes, and it is DS_AppData's counters copied out field for
// field -- see ds_global.HC. The four packet counters are exhaustive: every packet DS receives
// increments exactly one of Disabled, Ignored, Filtered or Passed.
class DS_HkTlm_Payload_t
{
  U8 CmdAcceptedCounter;   // valid commands received                      offset 0
  U8 CmdRejectedCounter;   // invalid commands received                     offset 1
  U8 DestTblLoadCounter;   // destination file table loads                  offset 2
  U8 DestTblErrCounter;    // failed attempts to get its data pointer       offset 3
  U8 FilterTblLoadCounter; // packet filter table loads                     offset 4
  U8 FilterTblErrCounter;  // failed attempts to get its data pointer       offset 5
  U8 AppEnableState;       // application enable/disable state              offset 6
  U8 Padding;              // NASA'S OWN, "Structure alignment padding"     offset 7

  U16 FileWriteCounter;     // good destination file writes                 offset 8
  U16 FileWriteErrCounter;  // bad destination file writes                  offset 10
  U16 FileUpdateCounter;    // good updates to the secondary header         offset 12
  U16 FileUpdateErrCounter; // bad updates to the secondary header          offset 14

  U32 DisabledPktCounter; // discarded, DS was disabled                     offset 16
  U32 IgnoredPktCounter;  // discarded, no filter table entry               offset 20
  U32 FilteredPktCounter; // discarded, failed the filter test              offset 24
  U32 PassedPktCounter;   // passed the filter test                         offset 28

  U8 FilterTblFilename[CFE_MISSION_MAX_PATH_LEN]; // name of the filter table file  offset 32
};

/*******************************************************************************/
// ONE DESTINATION FILE'S STATE AS TELEMETRY. 84 bytes. See the file header on how this differs
// from DS_AppFileStatus_t, which is the runtime twin.
class DS_FileInfo_t
{
  U32 FileAge;       // current file age in seconds                         offset 0
  U32 FileSize;      // current file size in bytes                          offset 4
  U32 FileRate;      // current data rate, averaged since the last HK        offset 8
  U32 SequenceCount; // sequence count portion of the filename              offset 12

  U16 EnableState; // current file enable/disable state                     offset 16
  U16 OpenState;   // current file open/close state -- DERIVED, never stored offset 18

  U8 FileName[DS_TOTAL_FNAME_BUFSIZE]; // path+base+seq+ext                 offset 20
};

// --- config/default_ds_msgstruct.h: the messages ----------------------------------------------
//
// THE FIVE ARGUMENT-FREE COMMANDS are each a bare CFE_MSG_CommandHeader_t, 8 bytes. They are
// still distinct TYPES, because the dispatcher checks a command's length against its own type and
// a shared one would make every length check the same check.
class DS_SendHkCmd_t
{
  CFE_MSG_CommandHeader CommandHeader;
};

class DS_NoopCmd_t
{
  CFE_MSG_CommandHeader CommandHeader;
};

class DS_ResetCountersCmd_t
{
  CFE_MSG_CommandHeader CommandHeader;
};

class DS_CloseAllCmd_t
{
  CFE_MSG_CommandHeader CommandHeader;
};

class DS_GetFileInfoCmd_t
{
  CFE_MSG_CommandHeader CommandHeader;
};

class DS_SetAppStateCmd_t
{
  CFE_MSG_CommandHeader CommandHeader;
  DS_AppState_Payload_t Payload;
};

class DS_SetFilterFileCmd_t
{
  CFE_MSG_CommandHeader CommandHeader;
  DS_FilterFile_Payload_t Payload;
};

class DS_SetFilterTypeCmd_t
{
  CFE_MSG_CommandHeader CommandHeader;
  DS_FilterType_Payload_t Payload;
};

class DS_SetFilterParmsCmd_t
{
  CFE_MSG_CommandHeader CommandHeader;
  DS_FilterParms_Payload_t Payload;
};

class DS_SetDestTypeCmd_t
{
  CFE_MSG_CommandHeader CommandHeader;
  DS_DestType_Payload_t Payload;
};

class DS_SetDestStateCmd_t
{
  CFE_MSG_CommandHeader CommandHeader;
  DS_DestState_Payload_t Payload;
};

class DS_SetDestPathCmd_t
{
  CFE_MSG_CommandHeader CommandHeader;
  DS_DestPath_Payload_t Payload;
};

class DS_SetDestBaseCmd_t
{
  CFE_MSG_CommandHeader CommandHeader;
  DS_DestBase_Payload_t Payload;
};

class DS_SetDestExtCmd_t
{
  CFE_MSG_CommandHeader CommandHeader;
  DS_DestExt_Payload_t Payload;
};

class DS_SetDestSizeCmd_t
{
  CFE_MSG_CommandHeader CommandHeader;
  DS_DestSize_Payload_t Payload;
};

class DS_SetDestAgeCmd_t
{
  CFE_MSG_CommandHeader CommandHeader;
  DS_DestAge_Payload_t Payload;
};

class DS_SetDestCountCmd_t
{
  CFE_MSG_CommandHeader CommandHeader;
  DS_DestCount_Payload_t Payload;
};

class DS_CloseFileCmd_t
{
  CFE_MSG_CommandHeader CommandHeader;
  DS_CloseFile_Payload_t Payload;
};

class DS_AddMidCmd_t
{
  CFE_MSG_CommandHeader CommandHeader;
  DS_AddRemoveMid_Payload_t Payload;
};

class DS_RemoveMidCmd_t
{
  CFE_MSG_CommandHeader CommandHeader;
  DS_AddRemoveMid_Payload_t Payload;
};

/*******************************************************************************/
// THE THREE TELEMETRY PACKETS. The telemetry header is 16 bytes, so each payload starts at 16.
class DS_HkPacket_t
{
  CFE_MSG_TelemetryHeader TelemetryHeader; //                              offset 0
  DS_HkTlm_Payload_t Payload;              // 96 bytes                     offset 16
};

// ALL SIXTEEN DESTINATIONS AT ONCE: 1,360 bytes, the largest message in DS and the reason
// DS_DIAG_TLM_MID exists separately from the housekeeping one.
class DS_FileInfoPkt_t
{
  CFE_MSG_TelemetryHeader TelemetryHeader;       //                        offset 0
  DS_FileInfo_t Payload[DS_DEST_FILE_CNT];       // 16 x 84 = 1344         offset 16
};

// ONE destination, sent by DS_FileTransmit when a file closes. Same payload TYPE as the packet
// above, singular rather than an array.
class DS_FileCompletePkt_t
{
  CFE_MSG_TelemetryHeader TelemetryHeader; //                              offset 0
  DS_FileInfo_t Payload;                   // 84 bytes                     offset 16
};

#endif
