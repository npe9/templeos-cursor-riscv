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
// FM'S COMMAND DISPATCHER -- the 1:1 translation of fsw/src/fm_dispatch.c. Three functions, and
// the one place FM reads a message off the software bus. This file includes nothing (limit #13).
//
// `fm_eds_dispatch.c` is the alternative, selected by CFE_EDS_ENABLED; this port builds the
// `else` branch, so this is the dispatcher that runs.
//
// ### THE LENGTH CHECK IS SEPARATE FROM THE DISPATCH, WHICH IS NOT HOW DS DOES IT
//
// Every one of the eighteen cases below is the same three lines: check the length against the
// command's own `sizeof`, and call the handler only if it matches. DS factors that into a
// per-command `DS_<NAME>VerifyDispatch` function; FM writes it out eighteen times. The shape is
// carried as NASA wrote it -- the repetition is upstream's, and collapsing it would make the
// translation easier to read and harder to diff against its original.
//
// **FM_VerifyCmdLength COUNTS THE FAILURE ITSELF.** It increments CommandErrorCounter and
// returns false, so a short command is rejected without any handler running and without the
// dispatcher doing anything further. That is why the `default:` arm has to increment the counter
// separately: an unknown code never reaches the length check.
//
// ### THE TWO MESSAGE IDS ARE CACHED IN FUNCTION-SCOPE STATICS
//
// NASA writes `static CFE_SB_MsgId_t CMD_MID = CFE_SB_MSGID_RESERVED;` and fills both on the
// first call. CFE_SB_MSGID_RESERVED is 0 and a HolyC static local is zero-initialised, so the
// initialiser is dropped and the behaviour is identical. That the two names do not collide with
// the five other dispatchers' identically-named statics is worth stating rather than assuming --
// a static local once became a GLOBAL under its bare name, and CMD_MID here and CMD_MID in
// ds_dispatch.HC would have collapsed into one variable. Fixed; this is the shape that would
// show it again.
//
// **AND THE GUARD TESTS CMD_MID ONLY.** One `if (!CFE_SB_IsValidMsgId(CMD_MID))` fills BOTH, so
// SEND_HK_MID is never tested. Correct, because both are written together -- but it means a
// translation that filled only the first would pass every static gate and mis-route housekeeping.

Bool FM_VerifyCmdLength(CFE_MSG_Message *MsgPtr, I64 ExpectedLength);
U0 FM_ProcessGroundCommand(CFE_SB_Buffer *BufPtr);
U0 FM_TaskPipe(CFE_SB_Buffer *BufPtr);

Bool FM_VerifyCmdLength(CFE_MSG_Message *MsgPtr, I64 ExpectedLength)
{
  Bool result = TRUE;
  I64 ActualLength = 0;
  CFE_SB_MsgId MsgId = CFE_SB_InvalidMsgId();
  U16 FcnCode = 0;

  CFE_MSG_GetSize(MsgPtr, &ActualLength);

  /*
  ** Verify the command packet length.
  */
  if (ExpectedLength != ActualLength) {
    CFE_MSG_GetMsgId(MsgPtr, &MsgId);
    CFE_MSG_GetFcnCode(MsgPtr, &FcnCode);

    CFE_EVS_SendEvent(FM_CMD_LEN_ERR_EID, CFE_EVS_EventType_ERROR,
                      "Invalid Msg length: ID = 0x%X,  CC = %u, Len = %u, Expected = %u",
                      CFE_SB_MsgIdToValue(MsgId), FcnCode, ActualLength, ExpectedLength);

    result = FALSE;

    ++FM_AppData.HkTlm.Payload.CommandErrorCounter;
  }

  return result;
}

U0 FM_ProcessGroundCommand(CFE_SB_Buffer *BufPtr)
{
  U16 CommandCode = 0;

  CFE_MSG_GetFcnCode(&BufPtr->Msg, &CommandCode);
  switch (CommandCode) {
    case FM_NOOP_CC:
      if (FM_VerifyCmdLength(&BufPtr->Msg, sizeof(FM_NoopCmd_t))) {
        FM_NoopCmd(BufPtr(FM_NoopCmd_t *));
      }
      break;

    case FM_RESET_COUNTERS_CC:
      if (FM_VerifyCmdLength(&BufPtr->Msg, sizeof(FM_ResetCountersCmd_t))) {
        FM_ResetCountersCmd(BufPtr(FM_ResetCountersCmd_t *));
      }
      break;

    case FM_COPY_FILE_CC:
      if (FM_VerifyCmdLength(&BufPtr->Msg, sizeof(FM_CopyFileCmd_t))) {
        FM_CopyFileCmd(BufPtr(FM_CopyFileCmd_t *));
      }
      break;

    case FM_MOVE_FILE_CC:
      if (FM_VerifyCmdLength(&BufPtr->Msg, sizeof(FM_MoveFileCmd_t))) {
        FM_MoveFileCmd(BufPtr(FM_MoveFileCmd_t *));
      }
      break;

    case FM_RENAME_FILE_CC:
      if (FM_VerifyCmdLength(&BufPtr->Msg, sizeof(FM_RenameFileCmd_t))) {
        FM_RenameFileCmd(BufPtr(FM_RenameFileCmd_t *));
      }
      break;

    case FM_DELETE_FILE_CC:
      if (FM_VerifyCmdLength(&BufPtr->Msg, sizeof(FM_DeleteFileCmd_t))) {
        FM_DeleteFileCmd(BufPtr(FM_DeleteFileCmd_t *));
      }
      break;

    case FM_DELETE_ALL_FILES_CC:
      if (FM_VerifyCmdLength(&BufPtr->Msg, sizeof(FM_DeleteAllFilesCmd_t))) {
        FM_DeleteAllFilesCmd(BufPtr(FM_DeleteAllFilesCmd_t *));
      }
      break;

    case FM_DECOMPRESS_FILE_CC:
      if (FM_VerifyCmdLength(&BufPtr->Msg, sizeof(FM_DecompressFileCmd_t))) {
        FM_DecompressFileCmd(BufPtr(FM_DecompressFileCmd_t *));
      }
      break;

    case FM_CONCAT_FILES_CC:
      if (FM_VerifyCmdLength(&BufPtr->Msg, sizeof(FM_ConcatFilesCmd_t))) {
        FM_ConcatFilesCmd(BufPtr(FM_ConcatFilesCmd_t *));
      }
      break;

    case FM_GET_FILE_INFO_CC:
      if (FM_VerifyCmdLength(&BufPtr->Msg, sizeof(FM_GetFileInfoCmd_t))) {
        FM_GetFileInfoCmd(BufPtr(FM_GetFileInfoCmd_t *));
      }
      break;

    case FM_GET_OPEN_FILES_CC:
      if (FM_VerifyCmdLength(&BufPtr->Msg, sizeof(FM_GetOpenFilesCmd_t))) {
        FM_GetOpenFilesCmd(BufPtr(FM_GetOpenFilesCmd_t *));
      }
      break;

    case FM_CREATE_DIRECTORY_CC:
      if (FM_VerifyCmdLength(&BufPtr->Msg, sizeof(FM_CreateDirectoryCmd_t))) {
        FM_CreateDirectoryCmd(BufPtr(FM_CreateDirectoryCmd_t *));
      }
      break;

    case FM_DELETE_DIRECTORY_CC:
      if (FM_VerifyCmdLength(&BufPtr->Msg, sizeof(FM_DeleteDirectoryCmd_t))) {
        FM_DeleteDirectoryCmd(BufPtr(FM_DeleteDirectoryCmd_t *));
      }
      break;

    case FM_GET_DIR_LIST_FILE_CC:
      if (FM_VerifyCmdLength(&BufPtr->Msg, sizeof(FM_GetDirListFileCmd_t))) {
        FM_GetDirListFileCmd(BufPtr(FM_GetDirListFileCmd_t *));
      }
      break;

    case FM_GET_DIR_LIST_PKT_CC:
      if (FM_VerifyCmdLength(&BufPtr->Msg, sizeof(FM_GetDirListPktCmd_t))) {
        FM_GetDirListPktCmd(BufPtr(FM_GetDirListPktCmd_t *));
      }
      break;

    case FM_MONITOR_FILESYSTEM_SPACE_CC:
      if (FM_VerifyCmdLength(&BufPtr->Msg, sizeof(FM_MonitorFilesystemSpaceCmd_t))) {
        FM_MonitorFilesystemSpaceCmd(BufPtr(FM_MonitorFilesystemSpaceCmd_t *));
      }
      break;

    case FM_SET_TABLE_STATE_CC:
      if (FM_VerifyCmdLength(&BufPtr->Msg, sizeof(FM_SetTableStateCmd_t))) {
        FM_SetTableStateCmd(BufPtr(FM_SetTableStateCmd_t *));
      }
      break;

    case FM_SET_PERMISSIONS_CC:
      if (FM_VerifyCmdLength(&BufPtr->Msg, sizeof(FM_SetPermissionsCmd_t))) {
        FM_SetPermissionsCmd(BufPtr(FM_SetPermissionsCmd_t *));
      }
      break;

    default:
      FM_AppData.HkTlm.Payload.CommandErrorCounter++;
      CFE_EVS_SendEvent(FM_CC_ERR_EID, CFE_EVS_EventType_ERROR, "Invalid ground command code: cc = %d",
                        CommandCode);
      break;
  }
}

U0 FM_TaskPipe(CFE_SB_Buffer *BufPtr)
{
  static CFE_SB_MsgId CMD_MID;     // `= CFE_SB_MSGID_RESERVED` upstream, which is 0
  static CFE_SB_MsgId SEND_HK_MID; // and a HolyC static local is zero-initialised

  CFE_SB_MsgId MessageId = CFE_SB_InvalidMsgId();

  // Cache the local MID values here, this avoid repeat lookups
  if (!CFE_SB_IsValidMsgId(CMD_MID)) {
    CMD_MID = CFE_SB_ValueToMsgId(FM_CMD_MID);
    SEND_HK_MID = CFE_SB_ValueToMsgId(FM_SEND_HK_MID);
  }

  CFE_MSG_GetMsgId(&BufPtr->Msg, &MessageId);

  if (CFE_SB_MsgId_Equal(MessageId, CMD_MID)) {
    FM_ProcessGroundCommand(BufPtr);
  } else if (CFE_SB_MsgId_Equal(MessageId, SEND_HK_MID)) {
    FM_SendHkCmd(BufPtr(FM_SendHkCmd_t *));
  } else {
    FM_AppData.HkTlm.Payload.CommandErrorCounter++;
    CFE_EVS_SendEvent(FM_MID_ERR_EID, CFE_EVS_EventType_ERROR, "Invalid command pipe message ID: 0x%08lX",
                      CFE_SB_MsgIdToValue(MessageId));
  }
}
