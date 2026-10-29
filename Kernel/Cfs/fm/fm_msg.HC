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
// FM'S MESSAGES -- the 1:1 translation of config/default_fm_msgdefs.h (17 payloads) and
// config/default_fm_msgstruct.h (19 command packets + 5 telemetry packets).
//
// ### THE PAYLOAD/PACKET SPLIT
//
// Every FM message is two types: a `*_Payload_t` with the fields, and a wrapper carrying a cFE
// header plus that payload. The header is CFE_MSG_CommandHeader (8 bytes, 1-aligned) or
// CFE_MSG_TelemetryHeader (16 bytes, 1-aligned), and because 8 and 16 are both 8-aligned a
// payload ALWAYS starts immediately after its header with no padding, whatever the payload's own
// alignment -- so none of the 24 wrappers below needs a pad field. That is worth stating because
// it is a property of those two particular sizes and not a general rule.
//
// ### THERE IS NO IMPLICIT PADDING IN ANY MESSAGE TYPE, AND ONE PLACE WHERE NASA EXPECTED SOME
//
// Sixteen of the seventeen payloads are padding-free by construction: the path fields are char
// arrays, so a `char[64]` can start at any offset, and NASA declares its own `Padding[2]`,
// `Padding[3]`, `Padding1[7]` fields wherever it wants a gap. Those explicit fields are real
// members and are carried as members here.
//
// FM_MonitorReportEntry_t IS THE EXCEPTION, AND IT IS AN UPSTREAM DEFECT. NASA declares
// `uint8 Padding2[4]` before a `uint64`, which lands the uint64 at offset 76 -- not 8-aligned.
// The compiler inserts FOUR MORE bytes, so Blocks is at 80 and the explicit padding achieved
// half of what it was written for. The struct is 96 bytes either way and nothing misreads it,
// because both sides of this port use the SAME compiler-inserted layout; what it means is that
// `Padding2[4]` documents an intent the code does not carry out, and removing it upstream would
// change the layout by 4 bytes rather than by 0. Kept verbatim, with the implicit gap declared.
//
// The offsets in the comments are the host compiler's; check_padding.py re-derives them.
#ifndef FM_MSG_HC
#define FM_MSG_HC

/*******************************************************************************/
// ---- COMMAND PAYLOADS ----------------------------------------------------------------------

// Source, target and an overwrite flag. 130 bytes, 2-aligned. Used by FM_COPY_FILE_CC and
// FM_MOVE_FILE_CC. `Overwrite` leads, so SourcePath starts at an ODD offset -- harmless for a
// char array and the reason this type needs no padding at all.
class FM_OverwriteSourceTarget_Payload_t
{
  U16 Overwrite;                           // allow overwrite            offset 0
  U8 SourcePath[CFE_MISSION_MAX_PATH_LEN]; // path to source file        offset 2
  U8 TargetPath[CFE_MISSION_MAX_PATH_LEN]; // path to target file        offset 66
};

// Source and target, no flag. 128 bytes. Used by FM_RENAME_FILE_CC and FM_DECOMPRESS_FILE_CC.
class FM_SourceTarget_Payload_t
{
  U8 SourcePath[CFE_MISSION_MAX_PATH_LEN]; // path to source file        offset 0
  U8 TargetPath[CFE_MISSION_MAX_PATH_LEN]; // path to target file        offset 64
};

// One path. 64 bytes. Used by FM_DELETE_FILE_CC, FM_DELETE_ALL_FILES_CC,
// FM_CREATE_DIRECTORY_CC and FM_DELETE_DIRECTORY_CC -- four commands that differ only in what
// they do to the name, which is why one payload serves them all.
class FM_Path_Payload_t
{
  U8 Path[CFE_MISSION_MAX_PATH_LEN]; // path to file                     offset 0
};

// Two sources and a target. 192 bytes. Used by FM_CONCAT_FILES_CC: source 2 is appended to a
// copy of source 1, and the result is named Target.
class FM_ConcatFilesCmd_Payload_t
{
  U8 SourcePath1[CFE_MISSION_MAX_PATH_LEN]; // path to source file 1     offset 0
  U8 SourcePath2[CFE_MISSION_MAX_PATH_LEN]; // path to source file 2     offset 64
  U8 TargetPath[CFE_MISSION_MAX_PATH_LEN];  // path to target file       offset 128
};

// A path and a CRC method. 68 bytes. Used by FM_GET_FILE_INFO_CC. CRC_Method is compared
// against FM_IGNORE_CRC (0) to mean "do not compute one".
class FM_GetFileInfoCmd_Payload_t
{
  U8 Path[CFE_MISSION_MAX_PATH_LEN]; // path to file                     offset 0
  U32 CRC_Method;                    // CRC method                       offset 64
};

// Directory, output file, and the expensive-stat flag. 132 bytes, 1-aligned. Used by
// FM_GET_DIR_LIST_FILE_CC. GetSizeTimeMode asks for a size/time/mode stat PER ENTRY, which is
// why NASA calls it CPU intensive and why fm_child.c sleeps every FM_CHILD_STAT_SLEEP_FILECOUNT
// files when it is set.
class FM_GetDirListFileCmd_Payload_t
{
  U8 DirectoryPath[CFE_MISSION_MAX_PATH_LEN];  // directory to list      offset 0
  U8 OutputFilePath[CFE_MISSION_MAX_PATH_LEN]; // file to write          offset 64
  U8 GetSizeTimeMode;                          // stat each entry        offset 128
  U8 Padding[3];                               // NASA'S OWN padding    offset 129
};

// Directory, offset, and the same flag. 72 bytes, 4-aligned. Used by FM_GET_DIR_LIST_PKT_CC.
// `Offset` is the index of the first entry to put in the packet, which is how the ground walks
// a directory larger than FM_DIR_LIST_PKT_ENTRIES.
class FM_GetDirListPktCmd_Payload_t
{
  U8 Path[CFE_MISSION_MAX_PATH_LEN]; // directory to list                offset 0
  U32 Offset;                        // index of the first entry         offset 64
  U8 GetSizeTimeMode;                // stat each entry                  offset 68
  U8 Padding[3];                     // NASA'S OWN padding              offset 69
};

// A table index and a new state. 8 bytes. Used by FM_SET_TABLE_STATE_CC. BOTH ARE uint32 for
// values that are only ever 0..7 and 0..1, which is what makes the command length check the
// only thing standing between the ground and an out-of-range index.
class FM_SetTableStateCmd_Payload_t
{
  U32 Index; // monitor table entry index                                offset 0
  U32 State; // FM_TABLE_ENTRY_DISABLED / _ENABLED                       offset 4
};

// A path and a mode. 68 bytes. Used by FM_SET_PERMISSIONS_CC.
class FM_SetPermissionsCmd_Payload_t
{
  U8 Path[CFE_MISSION_MAX_PATH_LEN]; // file whose mode is to be set     offset 0
  U32 Permissions;                   // the new mode                     offset 64
};

/*******************************************************************************/
// ---- TELEMETRY PAYLOADS AND THEIR ENTRY TYPES ----------------------------------------------

// ONE DIRECTORY ENTRY, as telemetered. 76 bytes.
//
// EntryName is CFE_MISSION_MAX_PATH_LEN (64) while an OSAL directory entry name is bounded by
// CFE_MISSION_MAX_FILE_LEN (20) -- fm_child.c calls OS_strnlen with the FILE length and copies
// into this PATH-length field, so the field is deliberately four times larger than anything
// that can be put in it.
class FM_DirListEntry_t
{
  U8 EntryName[CFE_MISSION_MAX_PATH_LEN]; // the entry's name            offset 0
  U32 Size;                               // its size in bytes           offset 64
  U32 ModifyTime;                         // last modification, seconds  offset 68
  U32 Permissions;                        // mode, from OS_FILESTAT_MODE offset 72
};

// A PAGE OF A DIRECTORY LISTING. 1,596 bytes -- 20 entries of 76 plus the 76-byte preamble.
//
// TotalFiles is the whole directory and FilesInPacket is how many of them fit here, so the
// ground compares the two to know whether to ask again with a larger FirstFileIndex.
class FM_DirListPkt_Payload_t
{
  U8 DirectoryName[CFE_MISSION_MAX_PATH_LEN]; // the directory listed    offset 0
  U32 TotalFiles;                             // entries in the dir      offset 64
  U32 FilesInPacket;                          // entries in THIS packet  offset 68
  U32 FirstFileIndex;                         // index of entry 0 here   offset 72

  FM_DirListEntry_t FileList[FM_DIR_LIST_PKT_ENTRIES]; // the entries    offset 76
};

// ONE FILE'S INFORMATION. 84 bytes. `Status` is an FM_FileNameStates_* value narrowed to a byte,
// and CRC_Computed says whether the CRC field means anything -- a file that was open, or whose
// read failed, comes back with CRC_Computed false rather than with a zero CRC.
class FM_FileInfoPkt_Payload_t
{
  U8 Status;       // FM_FileNameStates_* -- open, closed, directory...  offset 0
  U8 CRC_Computed; // whether CRC below was computed                     offset 1
  U8 Padding[2];   // NASA'S OWN padding                                offset 2

  U32 CRC;                           // the CRC, if computed             offset 4
  U32 Size;                          // file size                        offset 8
  U32 LastModifiedTime;              // last modification, seconds       offset 12
  U32 Permissions;                   // mode                             offset 16
  U8 Name[CFE_MISSION_MAX_PATH_LEN]; // the file's name                  offset 20
};

// ONE OPEN FILE. 84 bytes, 1-aligned. The App field is CFE_MISSION_MAX_API_LEN (20), not a
// path length -- it holds an application NAME.
class FM_OpenFilesEntry_t
{
  U8 LogicalName[CFE_MISSION_MAX_PATH_LEN]; // the open file's name      offset 0
  U8 App[CFE_MISSION_MAX_API_LEN];          // who opened it             offset 64
};

// EVERY FILE cFE HAS OPEN. 4,204 bytes, and the largest single thing FM keeps -- 50 entries of
// 84. Count is how many of the 50 are filled.
class FM_OpenFilesPkt_Payload_t
{
  U32 Count;                                                // files open  offset 0
  FM_OpenFilesEntry_t OpenFilesList[CFE_MISSION_MAX_NUM_FILES]; //          offset 4
};

// ONE MONITORED PATH'S USAGE. 96 bytes, 8-aligned -- and the one type in FM with implicit
// padding. See the note at the top of this file: NASA's `Padding2[4]` leaves Blocks at offset 76,
// the compiler aligns it to 80, and the four bytes between are declared here as _pad0 because
// HolyC would otherwise pack Blocks at 76 and the two sides would be describing different
// objects. Blocks and Bytes are both zero when the figure is unknown.
class FM_MonitorReportEntry_t
{
  U8 ReportType;                     //                                  offset 0
  U8 Padding1[7];                    // NASA'S OWN, for alignment        offset 1
  U8 Path[CFE_MISSION_MAX_PATH_LEN]; // the path reported on             offset 8
  U8 Padding2[4];                    // NASA'S OWN -- and INSUFFICIENT   offset 72
  U8 _pad0[4];                       // C aligns the uint64 that follows offset 76

  U64 Blocks; // block count at the last poll, 0 if unknown               offset 80
  U64 Bytes;  // byte count at the last poll, 0 if unknown                offset 88
};

// ONE ENTRY PER MONITOR TABLE SLOT. 768 bytes. The array is parallel to
// FM_MonitorTable_t.Entries, so a disabled or unused table entry still occupies its slot here.
class FM_MonitorReportPkt_Payload_t
{
  FM_MonitorReportEntry_t FileSys[FM_TABLE_ENTRY_COUNT]; //               offset 0
};

// HOUSEKEEPING. 12 bytes, 1-aligned, nine counters and NASA's own three bytes of padding.
//
// EVERY COUNTER IS A BYTE, so each wraps at 256 -- which is why a transcript must read the
// absolute value rather than a delta across anything that resets them.
class FM_HkTlm_Payload_t
{
  U8 CommandCounter;      // valid commands received                      offset 0
  U8 CommandErrorCounter; // invalid commands received                    offset 1

  U8 OpenFiles; // files open in the system                               offset 2

  U8 ChildCommandCounter;        // child task commands completed         offset 3
  U8 ChildCommandErrorCounter;   // child task commands failed            offset 4
  U8 ChildCommandWarningCounter; // child task commands with a warning    offset 5

  U8 ChildQueueCount; // commands pending in the child queue              offset 6

  U8 ChildCurrentCC;  // command code currently executing                 offset 7
  U8 ChildPreviousCC; // command code previously executed                 offset 8
  U8 Padding[3];      // NASA'S OWN padding                              offset 9
};

/*******************************************************************************/
// ---- THE NINETEEN COMMAND PACKETS ----------------------------------------------------------
//
// SIX ARE A BARE HEADER, 8 bytes each: SendHk, Noop, ResetCounters, GetOpenFiles,
// MonitorFilesystemSpace. They still need distinct types because FM_VerifyCmdLength compares
// sizeof against the received length, so a type is the only thing that tells a Noop from a
// GetOpenFiles once the command code has been read.
class FM_SendHkCmd_t         { CFE_MSG_CommandHeader CommandHeader; };
class FM_NoopCmd_t           { CFE_MSG_CommandHeader CommandHeader; };
class FM_ResetCountersCmd_t  { CFE_MSG_CommandHeader CommandHeader; };
class FM_GetOpenFilesCmd_t   { CFE_MSG_CommandHeader CommandHeader; };
class FM_MonitorFilesystemSpaceCmd_t { CFE_MSG_CommandHeader CommandHeader; };

// Copy and Move share FM_OverwriteSourceTarget_Payload_t. 138 bytes each.
class FM_CopyFileCmd_t
{
  CFE_MSG_CommandHeader CommandHeader;              //                   offset 0
  FM_OverwriteSourceTarget_Payload_t Payload;       // 130 bytes          offset 8
};

class FM_MoveFileCmd_t
{
  CFE_MSG_CommandHeader CommandHeader;        //                         offset 0
  FM_OverwriteSourceTarget_Payload_t Payload; // 130 bytes                offset 8
};

// Rename and Decompress share FM_SourceTarget_Payload_t. 136 bytes each.
class FM_RenameFileCmd_t
{
  CFE_MSG_CommandHeader CommandHeader; //                                offset 0
  FM_SourceTarget_Payload_t Payload;   // 128 bytes                       offset 8
};

class FM_DecompressFileCmd_t
{
  CFE_MSG_CommandHeader CommandHeader; //                                offset 0
  FM_SourceTarget_Payload_t Payload;   // 128 bytes                       offset 8
};

// The four that share FM_Path_Payload_t. 72 bytes each.
class FM_DeleteFileCmd_t
{
  CFE_MSG_CommandHeader CommandHeader; //                                offset 0
  FM_Path_Payload_t Payload;           // 64 bytes                        offset 8
};

class FM_DeleteAllFilesCmd_t
{
  CFE_MSG_CommandHeader CommandHeader; //                                offset 0
  FM_Path_Payload_t Payload;           // 64 bytes                        offset 8
};

class FM_CreateDirectoryCmd_t
{
  CFE_MSG_CommandHeader CommandHeader; //                                offset 0
  FM_Path_Payload_t Payload;           // 64 bytes                        offset 8
};

class FM_DeleteDirectoryCmd_t
{
  CFE_MSG_CommandHeader CommandHeader; //                                offset 0
  FM_Path_Payload_t Payload;           // 64 bytes                        offset 8
};

class FM_ConcatFilesCmd_t
{
  CFE_MSG_CommandHeader CommandHeader; //                                offset 0
  FM_ConcatFilesCmd_Payload_t Payload; // 192 bytes                       offset 8
};

class FM_GetFileInfoCmd_t
{
  CFE_MSG_CommandHeader CommandHeader; //                                offset 0
  FM_GetFileInfoCmd_Payload_t Payload; // 68 bytes                        offset 8
};

class FM_GetDirListFileCmd_t
{
  CFE_MSG_CommandHeader CommandHeader;    //                             offset 0
  FM_GetDirListFileCmd_Payload_t Payload; // 132 bytes                    offset 8
};

class FM_GetDirListPktCmd_t
{
  CFE_MSG_CommandHeader CommandHeader;   //                              offset 0
  FM_GetDirListPktCmd_Payload_t Payload; // 72 bytes                      offset 8
};

class FM_SetTableStateCmd_t
{
  CFE_MSG_CommandHeader CommandHeader;   //                              offset 0
  FM_SetTableStateCmd_Payload_t Payload; // 8 bytes                       offset 8
};

class FM_SetPermissionsCmd_t
{
  CFE_MSG_CommandHeader CommandHeader;    //                             offset 0
  FM_SetPermissionsCmd_Payload_t Payload; // 68 bytes                     offset 8
};

/*******************************************************************************/
// ---- THE FIVE TELEMETRY PACKETS ------------------------------------------------------------
//
// Each is a 16-byte CFE_MSG_TelemetryHeader followed by its payload at offset 16.
class FM_DirListPkt_t
{
  CFE_MSG_TelemetryHeader TelemetryHeader; //                            offset 0
  FM_DirListPkt_Payload_t Payload;         // 1,596 bytes                 offset 16
};

class FM_FileInfoPkt_t
{
  CFE_MSG_TelemetryHeader TelemetryHeader; //                            offset 0
  FM_FileInfoPkt_Payload_t Payload;        // 84 bytes                    offset 16
};

class FM_OpenFilesPkt_t
{
  CFE_MSG_TelemetryHeader TelemetryHeader; //                            offset 0
  FM_OpenFilesPkt_Payload_t Payload;       // 4,204 bytes                 offset 16
};

class FM_MonitorReportPkt_t
{
  CFE_MSG_TelemetryHeader TelemetryHeader; //                            offset 0
  FM_MonitorReportPkt_Payload_t Payload;   // 768 bytes                   offset 16
};

class FM_HkTlm_t
{
  CFE_MSG_TelemetryHeader TelemetryHeader; //                            offset 0
  FM_HkTlm_Payload_t Payload;              // 12 bytes                    offset 16
};
#endif
