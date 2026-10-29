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
// FM'S GROUND COMMAND HANDLERS -- the 1:1 translation of fsw/src/fm_cmds.c, FM's fourth source.
// Nineteen handlers, one per command code plus the housekeeping request. This file includes
// nothing (limit #13).
//
// ### THIRTEEN OF THE NINETEEN HAVE THE SAME FIVE-STEP SHAPE
//
// Verify the arguments, verify each path is in the state this command needs, check that the
// CHILD TASK can take another command, copy the paths into the child's queue slot, and bump
// either CommandCounter or CommandErrorCounter. Nothing here touches a file: every handler that
// does real work only ENQUEUES, and fm_child.c performs it. That is why FM has a child task at
// all -- a ground command must not block the main loop on a directory walk.
//
// The six that are different: SendHk, Noop and ResetCounters answer immediately;
// GetOpenFilesCmd, MonitorFilesystemSpaceCmd and SetTableStateCmd do their own work because
// none of it touches the filesystem for long.
//
// ### `sizeof(CmdPtr->Field)` BECOMES THE NAMED CONSTANT -- 23 SITES, LIMIT #9
//
// HolyC's `sizeof` takes a type or a dot-member of a VALUE; `sizeof(p->m)` and `sizeof(*p)` are
// parse errors, reported as a bare `parse error` at 0:1 of the outermost file. NASA writes the
// pointer form at every verify call and every string copy, so each becomes
// CFE_MISSION_MAX_PATH_LEN -- which is the bound the field is actually declared with.
// check_padding.py is what keeps the named constant and the real size the same thing.
//
// ### TWO LOCAL ARRAY INITIALISERS, AND `= "\0"` ZEROES ALL SIXTY-FOUR BYTES
//
// `char DirWithSep[CFE_MISSION_MAX_PATH_LEN] = "\0"` is not a one-byte initialiser: C
// zero-initialises every element an initialiser does not reach, so all 64 bytes are zero. A
// HolyC local initialiser carries at most EIGHT (limit #27), so these become a declaration plus
// an explicit MemSet -- and the full zeroing matters, because FM_AppendPathSep then searches the
// buffer for a terminator. cfs-declinit refuses the other spelling.
//
// ### WHAT THE CASTS ARE, AND WHY NONE OF THEM IS A LIMIT #28 SITE
//
// Five member casts, all `(int)` or `(unsigned int)` on a uint32: `CmdPtr->Index`,
// `CmdPtr->State` and `Status`. Same width, so no relabel widens a load. The one NARROW thing
// here is `CmdArgs->GetSizeTimeMode = CmdPtr->GetSizeTimeMode`, a uint8-to-uint8 assignment with
// no cast at all.
//
// ### `MonitorPtr += CmdPtr->Index` IS THE ONE REAL TRANSLATION HAZARD IN THIS FILE
//
// **Compound assignment to a pointer does not scale in HolyC.** `p += n` adds n BYTES, while
// `p = p + n` and `++p` both add n ELEMENTS -- three spellings, two answers, and it is recorded
// in docs/HOLYC_STRUCT_LIMITS.md. NASA writes the `+=` form in FM_SetTableStateCmd, which is the
// ONLY class-pointer `+=` anywhere in this port: every other translated source already happened
// to use a form that scales.
//
// **FM_SetTableStateCmd therefore reported SUCCESS while modifying the wrong entry.** With
// Index = 1 the pointer advanced one byte instead of 66, so `MonitorPtr->Enabled = ...` wrote
// byte 2 -- entry 0's `Name[0]`. Entry 1 stayed enabled, "/ram" became "", the command counter
// went up, and BOTH halves returned CFE_SUCCESS.
//
// It was caught by making the exercise print entry 0's NAME beside entry 1's state. The state
// alone is a plausible-looking `1`; the emptied name is what names the cause. A first repair
// guessed the wrong mechanism -- a stale pointee size carried from the `void *` assignment -- and
// adding casts there changed nothing, which is what sent the search to the right place.
//
// `++MonitorPtr` and `++ReportPtr` in the walk are NASA's own and are carried verbatim: the
// pre-increment form scales correctly.
//
// ### ONE UPSTREAM ASYMMETRY KEPT
//
// FM_SetPermissionsCmd calls FM_VerifyNameValid with an EventID of **0**, where every other
// caller passes a real base id. FM_VerifyNameValid only uses it on failure, so an invalid name
// raises event 0 rather than a named one. Every sibling passes FM_*_SRC_ERR_EID. Carried.

// THE PROTOTYPES. fm_cmds.h's list in NASA's order. HolyC is single pass and these nineteen do
// not call each other, so none is strictly required -- they are here because the next source to
// include this one will call them, and because ds_table.HC set the rule that a translated source
// reproduces its header's prototype list.
I32 FM_SendHkCmd(FM_SendHkCmd_t *Msg);
I32 FM_NoopCmd(FM_NoopCmd_t *Msg);
I32 FM_ResetCountersCmd(FM_ResetCountersCmd_t *Msg);
I32 FM_CopyFileCmd(FM_CopyFileCmd_t *Msg);
I32 FM_MoveFileCmd(FM_MoveFileCmd_t *Msg);
I32 FM_RenameFileCmd(FM_RenameFileCmd_t *Msg);
I32 FM_DeleteFileCmd(FM_DeleteFileCmd_t *Msg);
I32 FM_DeleteAllFilesCmd(FM_DeleteAllFilesCmd_t *Msg);
I32 FM_DecompressFileCmd(FM_DecompressFileCmd_t *Msg);
I32 FM_ConcatFilesCmd(FM_ConcatFilesCmd_t *Msg);
I32 FM_GetFileInfoCmd(FM_GetFileInfoCmd_t *Msg);
I32 FM_GetOpenFilesCmd(FM_GetOpenFilesCmd_t *Msg);
I32 FM_CreateDirectoryCmd(FM_CreateDirectoryCmd_t *Msg);
I32 FM_DeleteDirectoryCmd(FM_DeleteDirectoryCmd_t *Msg);
I32 FM_GetDirListFileCmd(FM_GetDirListFileCmd_t *Msg);
I32 FM_GetDirListPktCmd(FM_GetDirListPktCmd_t *Msg);
I32 FM_MonitorFilesystemSpaceCmd(FM_MonitorFilesystemSpaceCmd_t *Msg);
I32 FM_SetTableStateCmd(FM_SetTableStateCmd_t *Msg);
I32 FM_SetPermissionsCmd(FM_SetPermissionsCmd_t *Msg);

I32 FM_SendHkCmd(FM_SendHkCmd_t *Msg)
{
  CFE_TBL_Manage(FM_AppData.MonitorTableHandle);

  FM_AppData.HkTlm.Payload.OpenFiles = FM_GetOpenFilesData(NULL);

  CFE_SB_TimeStampMsg(&FM_AppData.HkTlm.TelemetryHeader.Msg);
  CFE_SB_TransmitMsg(&FM_AppData.HkTlm.TelemetryHeader.Msg, TRUE);

  return CFE_SUCCESS;
}

I32 FM_NoopCmd(FM_NoopCmd_t *Msg)
{
  FM_AppData.HkTlm.Payload.CommandCounter++;
  CFE_EVS_SendEvent(FM_NOOP_INF_EID, CFE_EVS_EventType_INFORMATION, "No-op command: FM version %d.%d.%d.%d",
                    FM_MAJOR_VERSION, FM_MINOR_VERSION, FM_REVISION, FM_MISSION_REV);

  return CFE_SUCCESS;
}

I32 FM_ResetCountersCmd(FM_ResetCountersCmd_t *Msg)
{
  FM_AppData.HkTlm.Payload.CommandCounter = 0;
  FM_AppData.HkTlm.Payload.CommandErrorCounter = 0;

  FM_AppData.HkTlm.Payload.ChildCommandCounter = 0;
  FM_AppData.HkTlm.Payload.ChildCommandErrorCounter = 0;
  FM_AppData.HkTlm.Payload.ChildCommandWarningCounter = 0;

  // Send command completion event (debug)
  CFE_EVS_SendEvent(FM_RESET_INF_EID, CFE_EVS_EventType_INFORMATION, "Reset Counters command");

  return CFE_SUCCESS;
}

I32 FM_CopyFileCmd(FM_CopyFileCmd_t *Msg)
{
  FM_ChildQueueEntry_t *CmdArgs = NULL;
  U8 *CmdText = "Copy File";
  Bool CommandResult;

  FM_OverwriteSourceTarget_Payload_t *CmdPtr = &Msg->Payload;

  // Verify that overwrite argument is valid
  CommandResult = FM_VerifyOverwrite(CmdPtr->Overwrite, FM_COPY_OVR_ERR_EID, CmdText);

  // Verify that source file exists and is not a directory
  if (CommandResult == TRUE) {
    CommandResult = FM_VerifyFileExists(CmdPtr->SourcePath, CFE_MISSION_MAX_PATH_LEN, FM_COPY_SRC_BASE_EID, CmdText);
  }

  // Verify target filename per the overwrite argument
  if (CommandResult == TRUE) {
    if (CmdPtr->Overwrite == 0) {
      CommandResult = FM_VerifyFileNoExist(CmdPtr->TargetPath, CFE_MISSION_MAX_PATH_LEN, FM_COPY_TGT_BASE_EID, CmdText);
    } else {
      CommandResult = FM_VerifyFileNotOpen(CmdPtr->TargetPath, CFE_MISSION_MAX_PATH_LEN, FM_COPY_TGT_BASE_EID, CmdText);
    }
  }

  // Check for lower priority child task availability
  if (CommandResult == TRUE) {
    CommandResult = FM_VerifyChildTask(FM_COPY_CHILD_BASE_EID, CmdText);
  }

  // Prepare command for child task execution
  if (CommandResult == TRUE) {
    CmdArgs = &FM_AppData.ChildQueue[FM_AppData.ChildWriteIndex];

    // Set handshake queue command args
    CmdArgs->CommandCode = FM_COPY_FILE_CC;
    StrNCpy(CmdArgs->Source1, CmdPtr->SourcePath, CFE_MISSION_MAX_PATH_LEN - 1);
    CmdArgs->Source1[CFE_MISSION_MAX_PATH_LEN - 1] = '\0';

    StrNCpy(CmdArgs->Target, CmdPtr->TargetPath, CFE_MISSION_MAX_PATH_LEN - 1);
    CmdArgs->Target[CFE_MISSION_MAX_PATH_LEN - 1] = '\0';

    // Invoke lower priority child task
    FM_InvokeChildTask();

    FM_AppData.HkTlm.Payload.CommandCounter++;
  } else {
    FM_AppData.HkTlm.Payload.CommandErrorCounter++;
  }

  return CFE_SUCCESS;
}

I32 FM_MoveFileCmd(FM_MoveFileCmd_t *Msg)
{
  FM_ChildQueueEntry_t *CmdArgs = NULL;
  U8 *CmdText = "Move File";
  Bool CommandResult;

  FM_OverwriteSourceTarget_Payload_t *CmdPtr = &Msg->Payload;

  // Verify that overwrite argument is valid
  CommandResult = FM_VerifyOverwrite(CmdPtr->Overwrite, FM_MOVE_OVR_ERR_EID, CmdText);

  // Verify that source file exists and not a directory
  if (CommandResult == TRUE) {
    CommandResult = FM_VerifyFileExists(CmdPtr->SourcePath, CFE_MISSION_MAX_PATH_LEN, FM_MOVE_SRC_BASE_EID, CmdText);
  }

  // Verify target filename per the overwrite argument
  if (CommandResult == TRUE) {
    if (CmdPtr->Overwrite == 0) {
      CommandResult = FM_VerifyFileNoExist(CmdPtr->TargetPath, CFE_MISSION_MAX_PATH_LEN, FM_MOVE_TGT_BASE_EID, CmdText);
    } else {
      CommandResult = FM_VerifyFileNotOpen(CmdPtr->TargetPath, CFE_MISSION_MAX_PATH_LEN, FM_MOVE_TGT_BASE_EID, CmdText);
    }
  }

  // Check for lower priority child task availability
  if (CommandResult == TRUE) {
    CommandResult = FM_VerifyChildTask(FM_MOVE_CHILD_BASE_EID, CmdText);
  }

  // Prepare command for child task execution
  if (CommandResult == TRUE) {
    CmdArgs = &FM_AppData.ChildQueue[FM_AppData.ChildWriteIndex];

    // Set handshake queue command args
    CmdArgs->CommandCode = FM_MOVE_FILE_CC;

    StrNCpy(CmdArgs->Source1, CmdPtr->SourcePath, CFE_MISSION_MAX_PATH_LEN - 1);
    CmdArgs->Source1[CFE_MISSION_MAX_PATH_LEN - 1] = '\0';

    StrNCpy(CmdArgs->Target, CmdPtr->TargetPath, CFE_MISSION_MAX_PATH_LEN - 1);
    CmdArgs->Target[CFE_MISSION_MAX_PATH_LEN - 1] = '\0';

    // Invoke lower priority child task
    FM_InvokeChildTask();

    FM_AppData.HkTlm.Payload.CommandCounter++;
  } else {
    FM_AppData.HkTlm.Payload.CommandErrorCounter++;
  }

  return CFE_SUCCESS;
}

I32 FM_RenameFileCmd(FM_RenameFileCmd_t *Msg)
{
  FM_ChildQueueEntry_t *CmdArgs = NULL;
  U8 *CmdText = "Rename File";
  Bool CommandResult;

  FM_SourceTarget_Payload_t *CmdPtr = &Msg->Payload;

  // Verify that source file exists and is not a directory
  CommandResult = FM_VerifyFileExists(CmdPtr->SourcePath, CFE_MISSION_MAX_PATH_LEN, FM_RENAME_SRC_BASE_EID, CmdText);

  // Verify that target file does not exist
  if (CommandResult == TRUE) {
    CommandResult = FM_VerifyFileNoExist(CmdPtr->TargetPath, CFE_MISSION_MAX_PATH_LEN, FM_RENAME_TGT_BASE_EID, CmdText);
  }

  // Check for lower priority child task availability
  if (CommandResult == TRUE) {
    CommandResult = FM_VerifyChildTask(FM_RENAME_CHILD_BASE_EID, CmdText);
  }

  // Prepare command for child task execution
  if (CommandResult == TRUE) {
    CmdArgs = &FM_AppData.ChildQueue[FM_AppData.ChildWriteIndex];

    // Set handshake queue command args
    CmdArgs->CommandCode = FM_RENAME_FILE_CC;

    StrNCpy(CmdArgs->Source1, CmdPtr->SourcePath, CFE_MISSION_MAX_PATH_LEN - 1);
    CmdArgs->Source1[CFE_MISSION_MAX_PATH_LEN - 1] = '\0';

    StrNCpy(CmdArgs->Target, CmdPtr->TargetPath, CFE_MISSION_MAX_PATH_LEN - 1);
    CmdArgs->Target[CFE_MISSION_MAX_PATH_LEN - 1] = '\0';

    // Invoke lower priority child task
    FM_InvokeChildTask();

    FM_AppData.HkTlm.Payload.CommandCounter++;
  } else {
    FM_AppData.HkTlm.Payload.CommandErrorCounter++;
  }

  return CFE_SUCCESS;
}

I32 FM_DeleteFileCmd(FM_DeleteFileCmd_t *Msg)
{
  FM_ChildQueueEntry_t *CmdArgs = NULL;
  U8 *CmdText = "Delete File";
  Bool CommandResult;

  FM_Path_Payload_t *CmdPtr = &Msg->Payload;

  // Verify that file exists, is not a directory and is not open
  CommandResult = FM_VerifyFileClosed(CmdPtr->Path, CFE_MISSION_MAX_PATH_LEN, FM_DELETE_SRC_BASE_EID, CmdText);

  // Check for lower priority child task availability
  if (CommandResult == TRUE) {
    CommandResult = FM_VerifyChildTask(FM_DELETE_CHILD_BASE_EID, CmdText);
  }

  // Prepare command for child task execution
  if (CommandResult == TRUE) {
    CmdArgs = &FM_AppData.ChildQueue[FM_AppData.ChildWriteIndex];

    // Set handshake queue command args - might be global or internal CC
    CmdArgs->CommandCode = FM_DELETE_FILE_CC;
    StrNCpy(CmdArgs->Source1, CmdPtr->Path, CFE_MISSION_MAX_PATH_LEN - 1);
    CmdArgs->Source1[CFE_MISSION_MAX_PATH_LEN - 1] = '\0';

    // Invoke lower priority child task
    FM_InvokeChildTask();

    FM_AppData.HkTlm.Payload.CommandCounter++;
  } else {
    FM_AppData.HkTlm.Payload.CommandErrorCounter++;
  }

  return CFE_SUCCESS;
}

I32 FM_DeleteAllFilesCmd(FM_DeleteAllFilesCmd_t *Msg)
{
  U8 *CmdText = "Delete All Files";
  U8 DirWithSep[CFE_MISSION_MAX_PATH_LEN]; // `= "\0"` upstream; limit #27 makes it a MemSet
  FM_ChildQueueEntry_t *CmdArgs = NULL;
  Bool CommandResult;

  FM_Path_Payload_t *CmdPtr = &Msg->Payload;

  MemSet(DirWithSep, 0, CFE_MISSION_MAX_PATH_LEN);

  // Verify that the directory exists
  CommandResult = FM_VerifyDirExists(CmdPtr->Path, CFE_MISSION_MAX_PATH_LEN, FM_DELETE_ALL_SRC_BASE_EID, CmdText);

  if (CommandResult == TRUE) {
    // Append a path separator to the end of the directory name
    StrNCpy(DirWithSep, CmdPtr->Path, CFE_MISSION_MAX_PATH_LEN - 1);
    DirWithSep[CFE_MISSION_MAX_PATH_LEN - 1] = '\0';
    FM_AppendPathSep(DirWithSep, CFE_MISSION_MAX_PATH_LEN);

    // Check for lower priority child task availability
    CommandResult = FM_VerifyChildTask(FM_DELETE_ALL_CHILD_BASE_EID, CmdText);
  }

  // Prepare command for child task execution
  if (CommandResult == TRUE) {
    CmdArgs = &FM_AppData.ChildQueue[FM_AppData.ChildWriteIndex];

    // Set handshake queue command args
    CmdArgs->CommandCode = FM_DELETE_ALL_FILES_CC;
    StrNCpy(CmdArgs->Source1, CmdPtr->Path, CFE_MISSION_MAX_PATH_LEN - 1);
    CmdArgs->Source1[CFE_MISSION_MAX_PATH_LEN - 1] = '\0';

    StrNCpy(CmdArgs->Source2, DirWithSep, CFE_MISSION_MAX_PATH_LEN - 1);
    CmdArgs->Source2[CFE_MISSION_MAX_PATH_LEN - 1] = '\0';

    // Invoke lower priority child task
    FM_InvokeChildTask();

    FM_AppData.HkTlm.Payload.CommandCounter++;
  } else {
    FM_AppData.HkTlm.Payload.CommandErrorCounter++;
  }

  return CFE_SUCCESS;
}

I32 FM_DecompressFileCmd(FM_DecompressFileCmd_t *Msg)
{
  U8 *CmdText = "Decompress File";
  FM_ChildQueueEntry_t *CmdArgs = NULL;
  Bool CommandResult;

  FM_SourceTarget_Payload_t *CmdPtr = &Msg->Payload;

  // Verify that source file exists, is not a directory and is not open
  CommandResult = FM_VerifyFileClosed(CmdPtr->SourcePath, CFE_MISSION_MAX_PATH_LEN, FM_DECOM_SRC_BASE_EID, CmdText);

  // Verify that target file does not exist
  if (CommandResult == TRUE) {
    CommandResult = FM_VerifyFileNoExist(CmdPtr->TargetPath, CFE_MISSION_MAX_PATH_LEN, FM_DECOM_TGT_BASE_EID, CmdText);
  }

  // Check for lower priority child task availability
  if (CommandResult == TRUE) {
    CommandResult = FM_VerifyChildTask(FM_DECOM_CHILD_BASE_EID, CmdText);
  }

  // Prepare command for child task execution
  if (CommandResult == TRUE) {
    CmdArgs = &FM_AppData.ChildQueue[FM_AppData.ChildWriteIndex];

    // Set handshake queue command args
    CmdArgs->CommandCode = FM_DECOMPRESS_FILE_CC;
    StrPrintN(CmdArgs->Source1, CFE_MISSION_MAX_PATH_LEN, "%s", CmdPtr->SourcePath);
    StrPrintN(CmdArgs->Target, CFE_MISSION_MAX_PATH_LEN, "%s", CmdPtr->TargetPath);

    // Invoke lower priority child task
    FM_InvokeChildTask();

    FM_AppData.HkTlm.Payload.CommandCounter++;
  } else {
    FM_AppData.HkTlm.Payload.CommandErrorCounter++;
  }

  return CFE_SUCCESS;
}

I32 FM_ConcatFilesCmd(FM_ConcatFilesCmd_t *Msg)
{
  U8 *CmdText = "Concat Files";
  FM_ChildQueueEntry_t *CmdArgs = NULL;
  Bool CommandResult;

  FM_ConcatFilesCmd_Payload_t *CmdPtr = &Msg->Payload;

  // Verify that source file #1 exists, is not a directory and is not open
  CommandResult = FM_VerifyFileClosed(CmdPtr->SourcePath1, CFE_MISSION_MAX_PATH_LEN, FM_CONCAT_SRC1_BASE_EID, CmdText);

  // Verify that source file #2 exists, is not a directory and is not open
  if (CommandResult == TRUE) {
    CommandResult =
        FM_VerifyFileClosed(CmdPtr->SourcePath2, CFE_MISSION_MAX_PATH_LEN, FM_CONCAT_SRC2_BASE_EID, CmdText);
  }

  // Verify that target file does not exist
  if (CommandResult == TRUE) {
    CommandResult =
        FM_VerifyFileNoExist(CmdPtr->TargetPath, CFE_MISSION_MAX_PATH_LEN, FM_CONCAT_TGT_BASE_EID, CmdText);
  }

  // Check for lower priority child task availability
  if (CommandResult == TRUE) {
    CommandResult = FM_VerifyChildTask(FM_CONCAT_CHILD_BASE_EID, CmdText);
  }

  // Prepare command for child task execution
  if (CommandResult == TRUE) {
    CmdArgs = &FM_AppData.ChildQueue[FM_AppData.ChildWriteIndex];

    // Set handshake queue command args
    CmdArgs->CommandCode = FM_CONCAT_FILES_CC;
    StrNCpy(CmdArgs->Source1, CmdPtr->SourcePath1, CFE_MISSION_MAX_PATH_LEN - 1);
    CmdArgs->Source1[CFE_MISSION_MAX_PATH_LEN - 1] = '\0';
    StrNCpy(CmdArgs->Source2, CmdPtr->SourcePath2, CFE_MISSION_MAX_PATH_LEN - 1);
    CmdArgs->Source2[CFE_MISSION_MAX_PATH_LEN - 1] = '\0';
    StrNCpy(CmdArgs->Target, CmdPtr->TargetPath, CFE_MISSION_MAX_PATH_LEN - 1);
    CmdArgs->Target[CFE_MISSION_MAX_PATH_LEN - 1] = '\0';

    // Invoke lower priority child task
    FM_InvokeChildTask();

    FM_AppData.HkTlm.Payload.CommandCounter++;
  } else {
    FM_AppData.HkTlm.Payload.CommandErrorCounter++;
  }

  return CFE_SUCCESS;
}

I32 FM_GetFileInfoCmd(FM_GetFileInfoCmd_t *Msg)
{
  U8 *CmdText = "Get File Info";
  FM_ChildQueueEntry_t *CmdArgs = NULL;
  Bool CommandResult = TRUE;
  U32 FilenameState = FM_FileNameStates_INVALID;

  FM_GetFileInfoCmd_Payload_t *CmdPtr = &Msg->Payload;

  // Verify that the source name is valid for a file or directory
  FilenameState = FM_VerifyNameValid(CmdPtr->Path, CFE_MISSION_MAX_PATH_LEN, FM_GET_FILE_INFO_SRC_ERR_EID, CmdText);

  if (FilenameState == FM_FileNameStates_INVALID) {
    CommandResult = FALSE;
  }

  // Check for lower priority child task availability
  if (CommandResult == TRUE) {
    CommandResult = FM_VerifyChildTask(FM_FILE_INFO_CHILD_BASE_EID, CmdText);
  }

  // Prepare command for child task execution
  if (CommandResult == TRUE) {
    CmdArgs = &FM_AppData.ChildQueue[FM_AppData.ChildWriteIndex];

    // Set handshake queue command args
    CmdArgs->CommandCode = FM_GET_FILE_INFO_CC;
    StrNCpy(CmdArgs->Source1, CmdPtr->Path, CFE_MISSION_MAX_PATH_LEN - 1);
    CmdArgs->Source1[CFE_MISSION_MAX_PATH_LEN - 1] = '\0';

    CmdArgs->FileInfoState = FilenameState;
    CmdArgs->FileInfoCRC = CmdPtr->CRC_Method;

    // Global data set during call to FM_VerifyNameValid
    CmdArgs->FileInfoSize = FM_AppData.FileStatSize;
    CmdArgs->FileInfoTime = FM_AppData.FileStatTime;
    CmdArgs->Mode = FM_AppData.FileStatMode;

    // Invoke lower priority child task
    FM_InvokeChildTask();

    FM_AppData.HkTlm.Payload.CommandCounter++;
  } else {
    FM_AppData.HkTlm.Payload.CommandErrorCounter++;
  }

  return CFE_SUCCESS;
}

I32 FM_GetOpenFilesCmd(FM_GetOpenFilesCmd_t *Msg)
{
  U8 *CmdText = "Get Open Files";
  U32 NumOpenFiles = 0;

  FM_OpenFilesPkt_Payload_t *ReportPtr = &FM_AppData.OpenFilesPkt.Payload;

  // Initialize open files telemetry packet
  CFE_MSG_Init(&FM_AppData.OpenFilesPkt.TelemetryHeader.Msg, CFE_SB_ValueToMsgId(FM_OPEN_FILES_TLM_MID),
               sizeof(FM_OpenFilesPkt_t));

  // Get list of open files and count
  NumOpenFiles = FM_GetOpenFilesData(ReportPtr->OpenFilesList);

  ReportPtr->Count = NumOpenFiles;

  // Timestamp and send open files telemetry packet
  CFE_SB_TimeStampMsg(&FM_AppData.OpenFilesPkt.TelemetryHeader.Msg);
  CFE_SB_TransmitMsg(&FM_AppData.OpenFilesPkt.TelemetryHeader.Msg, TRUE);

  // Send command completion event (info)
  CFE_EVS_SendEvent(FM_GET_OPEN_FILES_CMD_INF_EID, CFE_EVS_EventType_INFORMATION, "%s command", CmdText);

  FM_AppData.HkTlm.Payload.CommandCounter++;

  return CFE_SUCCESS;
}

I32 FM_CreateDirectoryCmd(FM_CreateDirectoryCmd_t *Msg)
{
  FM_ChildQueueEntry_t *CmdArgs = NULL;
  U8 *CmdText = "Create Directory";
  Bool CommandResult;

  FM_Path_Payload_t *CmdPtr = &Msg->Payload;

  // Verify that the directory name is not already in use
  CommandResult = FM_VerifyDirNoExist(CmdPtr->Path, CFE_MISSION_MAX_PATH_LEN, FM_CREATE_DIR_SRC_BASE_EID, CmdText);

  // Check for lower priority child task availability
  if (CommandResult == TRUE) {
    CommandResult = FM_VerifyChildTask(FM_CREATE_DIR_CHILD_BASE_EID, CmdText);
  }

  // Prepare command for child task execution
  if (CommandResult == TRUE) {
    CmdArgs = &FM_AppData.ChildQueue[FM_AppData.ChildWriteIndex];

    // Set handshake queue command args
    CmdArgs->CommandCode = FM_CREATE_DIRECTORY_CC;
    StrNCpy(CmdArgs->Source1, CmdPtr->Path, CFE_MISSION_MAX_PATH_LEN - 1);
    CmdArgs->Source1[CFE_MISSION_MAX_PATH_LEN - 1] = '\0';

    // Invoke lower priority child task
    FM_InvokeChildTask();

    FM_AppData.HkTlm.Payload.CommandCounter++;
  } else {
    FM_AppData.HkTlm.Payload.CommandErrorCounter++;
  }

  return CFE_SUCCESS;
}

I32 FM_DeleteDirectoryCmd(FM_DeleteDirectoryCmd_t *Msg)
{
  FM_ChildQueueEntry_t *CmdArgs = NULL;
  U8 *CmdText = "Delete Directory";
  Bool CommandResult;

  FM_Path_Payload_t *CmdPtr = &Msg->Payload;

  // Verify that the directory exists
  CommandResult = FM_VerifyDirExists(CmdPtr->Path, CFE_MISSION_MAX_PATH_LEN, FM_DELETE_DIR_SRC_BASE_EID, CmdText);

  // Check for lower priority child task availability
  if (CommandResult == TRUE) {
    CommandResult = FM_VerifyChildTask(FM_DELETE_DIR_CHILD_BASE_EID, CmdText);
  }

  // Prepare command for child task execution
  if (CommandResult == TRUE) {
    CmdArgs = &FM_AppData.ChildQueue[FM_AppData.ChildWriteIndex];

    // Set handshake queue command args
    CmdArgs->CommandCode = FM_DELETE_DIRECTORY_CC;
    StrNCpy(CmdArgs->Source1, CmdPtr->Path, CFE_MISSION_MAX_PATH_LEN - 1);
    CmdArgs->Source1[CFE_MISSION_MAX_PATH_LEN - 1] = '\0';

    // Invoke lower priority child task
    FM_InvokeChildTask();

    FM_AppData.HkTlm.Payload.CommandCounter++;
  } else {
    FM_AppData.HkTlm.Payload.CommandErrorCounter++;
  }

  return CFE_SUCCESS;
}

I32 FM_GetDirListFileCmd(FM_GetDirListFileCmd_t *Msg)
{
  U8 *CmdText = "Directory List to File";
  U8 DirWithSep[CFE_MISSION_MAX_PATH_LEN]; // `= "\0"` upstream; limit #27 makes it a MemSet
  U8 Filename[CFE_MISSION_MAX_PATH_LEN];   // likewise
  FM_ChildQueueEntry_t *CmdArgs = NULL;
  Bool CommandResult;

  FM_GetDirListFileCmd_Payload_t *CmdPtr = &Msg->Payload;

  MemSet(DirWithSep, 0, CFE_MISSION_MAX_PATH_LEN);
  MemSet(Filename, 0, CFE_MISSION_MAX_PATH_LEN);

  // Verify that source directory exists
  CommandResult =
      FM_VerifyDirExists(CmdPtr->DirectoryPath, CFE_MISSION_MAX_PATH_LEN, FM_GET_DIR_FILE_SRC_BASE_EID, CmdText);

  // Verify that target file is not already open
  if (CommandResult == TRUE) {
    // Use default filename if not specified in the command
    if (CmdPtr->OutputFilePath[0] == '\0') {
      StrNCpy(Filename, FM_DIR_LIST_FILE_DEFNAME, CFE_MISSION_MAX_PATH_LEN - 1);
      Filename[CFE_MISSION_MAX_PATH_LEN - 1] = '\0';
    } else {
      StrNCpy(Filename, CmdPtr->OutputFilePath, CFE_MISSION_MAX_PATH_LEN - 1);
      Filename[CFE_MISSION_MAX_PATH_LEN - 1] = '\0';
    }

    // Note: it is OK for this file to overwrite a previous version of the file
    CommandResult = FM_VerifyFileNotOpen(Filename, CFE_MISSION_MAX_PATH_LEN, FM_GET_DIR_FILE_TGT_BASE_EID, CmdText);
  }

  // Check for lower priority child task availability
  if (CommandResult == TRUE) {
    CommandResult = FM_VerifyChildTask(FM_GET_DIR_FILE_CHILD_BASE_EID, CmdText);
  }

  // Prepare command for child task execution
  if (CommandResult == TRUE) {
    CmdArgs = &FM_AppData.ChildQueue[FM_AppData.ChildWriteIndex];

    // Append a path separator to the end of the directory name
    StrNCpy(DirWithSep, CmdPtr->DirectoryPath, CFE_MISSION_MAX_PATH_LEN - 1);
    DirWithSep[CFE_MISSION_MAX_PATH_LEN - 1] = '\0';
    FM_AppendPathSep(DirWithSep, CFE_MISSION_MAX_PATH_LEN);

    // Set handshake queue command args
    CmdArgs->CommandCode = FM_GET_DIR_LIST_FILE_CC;
    CmdArgs->GetSizeTimeMode = CmdPtr->GetSizeTimeMode;
    StrNCpy(CmdArgs->Source1, CmdPtr->DirectoryPath, CFE_MISSION_MAX_PATH_LEN - 1);
    CmdArgs->Source1[CFE_MISSION_MAX_PATH_LEN - 1] = '\0';

    StrNCpy(CmdArgs->Source2, DirWithSep, CFE_MISSION_MAX_PATH_LEN - 1);
    CmdArgs->Source2[CFE_MISSION_MAX_PATH_LEN - 1] = '\0';

    StrNCpy(CmdArgs->Target, Filename, CFE_MISSION_MAX_PATH_LEN - 1);
    CmdArgs->Target[CFE_MISSION_MAX_PATH_LEN - 1] = '\0';

    // Invoke lower priority child task
    FM_InvokeChildTask();

    FM_AppData.HkTlm.Payload.CommandCounter++;
  } else {
    FM_AppData.HkTlm.Payload.CommandErrorCounter++;
  }

  return CFE_SUCCESS;
}

I32 FM_GetDirListPktCmd(FM_GetDirListPktCmd_t *Msg)
{
  U8 *CmdText = "Directory List to Packet";
  U8 DirWithSep[CFE_MISSION_MAX_PATH_LEN]; // `= "\0"` upstream; limit #27 makes it a MemSet
  FM_ChildQueueEntry_t *CmdArgs = NULL;
  Bool CommandResult;

  FM_GetDirListPktCmd_Payload_t *CmdPtr = &Msg->Payload;

  MemSet(DirWithSep, 0, CFE_MISSION_MAX_PATH_LEN);

  // Verify that source directory exists
  CommandResult = FM_VerifyDirExists(CmdPtr->Path, CFE_MISSION_MAX_PATH_LEN, FM_GET_DIR_PKT_SRC_BASE_EID, CmdText);

  // Check for lower priority child task availability
  if (CommandResult == TRUE) {
    CommandResult = FM_VerifyChildTask(FM_GET_DIR_PKT_CHILD_BASE_EID, CmdText);
  }

  // Prepare command for child task execution
  if (CommandResult == TRUE) {
    CmdArgs = &FM_AppData.ChildQueue[FM_AppData.ChildWriteIndex];

    // Append a path separator to the end of the directory name
    StrNCpy(DirWithSep, CmdPtr->Path, CFE_MISSION_MAX_PATH_LEN - 1);
    DirWithSep[CFE_MISSION_MAX_PATH_LEN - 1] = '\0';
    FM_AppendPathSep(DirWithSep, CFE_MISSION_MAX_PATH_LEN);

    // Set handshake queue command args
    CmdArgs->CommandCode = FM_GET_DIR_LIST_PKT_CC;
    CmdArgs->GetSizeTimeMode = CmdPtr->GetSizeTimeMode;
    StrNCpy(CmdArgs->Source1, CmdPtr->Path, CFE_MISSION_MAX_PATH_LEN - 1);
    CmdArgs->Source1[CFE_MISSION_MAX_PATH_LEN - 1] = '\0';

    StrNCpy(CmdArgs->Source2, DirWithSep, CFE_MISSION_MAX_PATH_LEN - 1);
    CmdArgs->Source2[CFE_MISSION_MAX_PATH_LEN - 1] = '\0';
    CmdArgs->DirListOffset = CmdPtr->Offset;

    // Invoke lower priority child task
    FM_InvokeChildTask();

    FM_AppData.HkTlm.Payload.CommandCounter++;
  } else {
    FM_AppData.HkTlm.Payload.CommandErrorCounter++;
  }

  return CFE_SUCCESS;
}

I32 FM_MonitorFilesystemSpaceCmd(FM_MonitorFilesystemSpaceCmd_t *Msg)
{
  U8 *CmdText = "Get Free Space";
  Bool CommandResult = TRUE;
  U32 i;
  I32 OpResult;
  I32 Status;
  U8 *TablePtr;

  FM_MonitorTableEntry_t *MonitorPtr;
  FM_MonitorReportEntry_t *ReportPtr;

  // Acquire pointer to file system free space table, also locks table
  Status = CFE_TBL_GetAddress(&TablePtr, FM_AppData.MonitorTableHandle);

  // Verify that we have a pointer to the file system table data
  if (Status < CFE_SUCCESS) {
    // Make sure we don't try to use the empty table buffer
    TablePtr = NULL;

    CommandResult = FALSE;
    CFE_EVS_SendEvent(FM_GET_FREE_SPACE_TBL_ERR_EID, CFE_EVS_EventType_ERROR,
                      "%s error: file system free space table unavailable: status=%08x", CmdText, Status);
  } else {
    // Initialize the file system free space telemetry packet
    CFE_MSG_Init(&FM_AppData.MonitorReportPkt.TelemetryHeader.Msg, CFE_SB_ValueToMsgId(FM_MONITOR_TLM_MID),
                 sizeof(FM_MonitorReportPkt_t));

    // Process enabled file system table entries
    MonitorPtr = TablePtr;
    ReportPtr = FM_AppData.MonitorReportPkt.Payload.FileSys;
    for (i = 0; i < FM_TABLE_ENTRY_COUNT; i++) {
      if (MonitorPtr->Type != FM_MonitorTableEntry_Type_UNUSED) {
        CFE_SB_MessageStringSet(ReportPtr->Path, MonitorPtr->Name, CFE_MISSION_MAX_PATH_LEN,
                                CFE_MISSION_MAX_PATH_LEN);
        ReportPtr->ReportType = MonitorPtr->Type;

        // Pre-initialize to 0, will be overwritten with real value if successful
        ReportPtr->Blocks = 0;
        ReportPtr->Bytes = 0;

        if (MonitorPtr->Enabled) {
          if (MonitorPtr->Type == FM_MonitorTableEntry_Type_VOLUME_FREE_SPACE) {
            OpResult = FM_GetVolumeFreeSpace(MonitorPtr->Name, &ReportPtr->Blocks, &ReportPtr->Bytes);
          } else if (MonitorPtr->Type == FM_MonitorTableEntry_Type_DIRECTORY_ESTIMATE) {
            OpResult = FM_GetDirectorySpaceEstimate(MonitorPtr->Name, &ReportPtr->Blocks, &ReportPtr->Bytes);
          } else {
            OpResult = CFE_STATUS_NOT_IMPLEMENTED;
          }

          if (OpResult != CFE_SUCCESS) {
            CommandResult = FALSE;
          }
        }
      } else {
        // Make sure this entry is all clear
        MemSet(ReportPtr, 0, sizeof(FM_MonitorReportEntry_t));
      }

      ++MonitorPtr;
      ++ReportPtr;
    }

    // Timestamp and send file system free space telemetry packet
    CFE_SB_TimeStampMsg(&FM_AppData.MonitorReportPkt.TelemetryHeader.Msg);
    CFE_SB_TransmitMsg(&FM_AppData.MonitorReportPkt.TelemetryHeader.Msg, TRUE);

    // Send command completion event (info)
    CFE_EVS_SendEvent(FM_MONITOR_FILESYSTEM_SPACE_CMD_INF_EID, CFE_EVS_EventType_INFORMATION, "%s command", CmdText);

    // Release pointer to file system free space table
    CFE_TBL_ReleaseAddress(FM_AppData.MonitorTableHandle);
  }

  if (CommandResult == TRUE) {
    FM_AppData.HkTlm.Payload.CommandCounter++;
  } else {
    FM_AppData.HkTlm.Payload.CommandErrorCounter++;
  }

  return CFE_SUCCESS;
}

I32 FM_SetTableStateCmd(FM_SetTableStateCmd_t *Msg)
{
  U8 *CmdText = "Set Table State";
  Bool CommandResult = TRUE;
  I32 Status;
  U8 *TablePtr;
  FM_MonitorTableEntry_t *MonitorPtr;

  FM_SetTableStateCmd_Payload_t *CmdPtr = &Msg->Payload;

  // do the basic command checks first before getting the address
  if (CmdPtr->Index >= FM_TABLE_ENTRY_COUNT) {
    // Table index argument is out of range
    CommandResult = FALSE;

    CFE_EVS_SendEvent(FM_SET_TABLE_STATE_ARG_IDX_ERR_EID, CFE_EVS_EventType_ERROR,
                      "%s error: invalid command argument: index = %d", CmdText, CmdPtr->Index);
  } else if (CmdPtr->State != FM_TABLE_ENTRY_ENABLED && CmdPtr->State != FM_TABLE_ENTRY_DISABLED) {
    // State argument must be either enabled or disabled
    CommandResult = FALSE;

    CFE_EVS_SendEvent(FM_SET_TABLE_STATE_ARG_STATE_ERR_EID, CFE_EVS_EventType_ERROR,
                      "%s error: invalid command argument: state = %d", CmdText, CmdPtr->State);
  } else {
    // Now we need the table
    // Acquire pointer to file system free space table
    Status = CFE_TBL_GetAddress(&TablePtr, FM_AppData.MonitorTableHandle);
    if (Status < CFE_SUCCESS) {
      // File system table has not been loaded
      CommandResult = FALSE;
      CFE_EVS_SendEvent(FM_SET_TABLE_STATE_TBL_ERR_EID, CFE_EVS_EventType_ERROR,
                        "%s error: file system free space table unavailable: status=%08x", CmdText, Status);
    } else {
      MonitorPtr = TablePtr;
      // NASA WRITES `MonitorPtr += CmdPtr->Index`. **COMPOUND ASSIGNMENT TO A POINTER DOES NOT
      // SCALE IN HOLYC** -- limit: `p += n` adds n BYTES while `p = p + n` and `++p` both add n
      // ELEMENTS. So this is spelled as the plain sum, which is the documented workaround and
      // the form every other translated source already uses; this was the only class-pointer
      // `+=` in the whole port.
      MonitorPtr = MonitorPtr + CmdPtr->Index; // move to the specified index (already validated)

      if (MonitorPtr->Type == FM_MonitorTableEntry_Type_UNUSED) {
        // Current table entry state must not be unused
        CommandResult = FALSE;

        CFE_EVS_SendEvent(FM_SET_TABLE_STATE_UNUSED_ERR_EID, CFE_EVS_EventType_ERROR,
                          "%s error: cannot modify unused table entry: index = %d", CmdText, CmdPtr->Index);
      } else {
        // Update the table entry state as commanded
        MonitorPtr->Enabled = CmdPtr->State;

        // Notify cFE that we have modified the table data
        CFE_TBL_Modified(FM_AppData.MonitorTableHandle);

        // Send command completion event (info)
        CFE_EVS_SendEvent(FM_SET_TABLE_STATE_CMD_EID, CFE_EVS_EventType_INFORMATION,
                          "%s command: index = %d, state = %d", CmdText, CmdPtr->Index, CmdPtr->State);
      }

      // Release pointer to file system free space table
      CFE_TBL_ReleaseAddress(FM_AppData.MonitorTableHandle);
    }
  }

  if (CommandResult == TRUE) {
    FM_AppData.HkTlm.Payload.CommandCounter++;
  } else {
    FM_AppData.HkTlm.Payload.CommandErrorCounter++;
  }

  return CFE_SUCCESS;
}

I32 FM_SetPermissionsCmd(FM_SetPermissionsCmd_t *Msg)
{
  FM_ChildQueueEntry_t *CmdArgs = NULL;
  U8 *CmdText = "Set Permissions";
  Bool CommandResult = TRUE;
  U32 FilenameState = FM_FileNameStates_INVALID;

  FM_SetPermissionsCmd_Payload_t *CmdPtr = &Msg->Payload;

  // NASA passes an EventID of 0 here while every sibling passes a real base id; see the note at
  // the top of this file.
  FilenameState = FM_VerifyNameValid(CmdPtr->Path, CFE_MISSION_MAX_PATH_LEN, 0, CmdText);

  if (FilenameState == FM_FileNameStates_INVALID) {
    CommandResult = FALSE;
  }

  // Check for lower priority child task availability
  if (CommandResult == TRUE) {
    CommandResult = FM_VerifyChildTask(FM_SET_PERM_ERR_EID, CmdText);
  }

  // Prepare command for child task execution
  if (CommandResult == TRUE) {
    CmdArgs = &FM_AppData.ChildQueue[FM_AppData.ChildWriteIndex];
    // Set handshake queue command args
    CmdArgs->CommandCode = FM_SET_PERMISSIONS_CC;
    StrNCpy(CmdArgs->Source1, CmdPtr->Path, CFE_MISSION_MAX_PATH_LEN - 1);
    CmdArgs->Source1[CFE_MISSION_MAX_PATH_LEN - 1] = '\0';
    CmdArgs->Mode = CmdPtr->Permissions;

    // Invoke lower priority child task
    FM_InvokeChildTask();

    FM_AppData.HkTlm.Payload.CommandCounter++;
  } else {
    FM_AppData.HkTlm.Payload.CommandErrorCounter++;
  }

  return CFE_SUCCESS;
}
