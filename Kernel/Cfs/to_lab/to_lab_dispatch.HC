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
// TO_LAB'S COMMAND DISPATCHER -- the 1:1 translation of fsw/src/to_lab_dispatch.c, TWO functions
// and the LAST of TO_lab's four gated sources. This file includes nothing (HolyC limit #13).
//
// `to_lab_eds_dispatch.c` is the alternative, selected by CFE_EDS_ENABLED; this port builds the
// `else` branch, so this is the dispatcher that runs.
//
// ### IT DOES NO LENGTH CHECKING AT ALL, AND TO_lab IS THE ONLY APP IN THIS PORT LIKE THAT
//
// The other ten dispatchers all verify a command's length against its own `sizeof` before calling
// the handler -- `FM_VerifyCmdLength`, `CI_LAB_VerifyCmdLength`, `DS_VerifyLength` and so on, each
// one counting its own refusal. **TO_lab has no such function.** Every function code goes straight
// to its handler, so a three-byte TO_LAB_ADD_PKT_CC command is dispatched to
// TO_LAB_AddPacketCmd, which reads a message id, a quality of service and a buffer limit out of
// bytes that were never sent.
//
// That is upstream and it is kept. It is also why this file is 121 lines where CI_lab's twin is
// 162: the whole of the length machinery is missing. The exercise sends an undersized command to
// show that it IS dispatched rather than refused -- the absence of a check is only observable as
// the handler running.
//
// ### AND THE TWO ERROR ARMS DISAGREE ABOUT COUNTING
//
// The `default:` arm of TO_LAB_ProcessGroundCommand increments CommandErrorCounter. The unknown
// message-id arm of TO_LAB_TaskPipe **does not** -- it sends TO_LAB_MID_ERR_EID and returns. So a
// stream of packets on the wrong message id leaves TO_lab's error count at zero while the event
// log fills, and the ground's only warning is the events. CI_lab's equivalent arm DOES count,
// which makes this a difference between the twins rather than a convention.
//
// ### TWO __LINE__ SITES, 78 AND 118
//
// 78 is the invalid-function-code event and 118 the invalid-message-id one. Both are NASA's own
// line numbers, compared by tools/cfs/check_line_literals.py.
//
// ### THE TWO CACHED MESSAGE IDS, AND ONE GUARD FOR BOTH
//
// NASA writes `static CFE_SB_MsgId_t CMD_MID = CFE_SB_MSGID_RESERVED;` twice and fills both on the
// first call. CFE_SB_MSGID_RESERVED is 0 and a HolyC static local is zero-initialised, so the
// initialiser is dropped and the behaviour is identical. One `if (!CFE_SB_IsValidMsgId(CMD_MID))`
// fills BOTH, so SEND_HK_MID is never tested -- correct, because they are written together, and a
// translation that filled only the first would send every housekeeping request to the MID_ERR arm.
//
// That these statics do not collide with the identically-named ones in seven other dispatchers is
// worth stating rather than assuming: a HolyC static local once became a GLOBAL under its bare
// name. Fixed; this is the shape that would show it again.

U0 TO_LAB_ProcessGroundCommand(CFE_SB_Buffer *SBBufPtr);

/* * * * * * * * * * * * * * * * * * * * * * * * * * * * * * * * * */
/*                                                                 */
/*  TO_LAB_ProcessGroundCommand() -- Process local message           */
/*                                                                 */
/* * * * * * * * * * * * * * * * * * * * * * * * * * * * * * * * * */
U0 TO_LAB_ProcessGroundCommand(CFE_SB_Buffer *SBBufPtr)
{
  U16 FcnCode = 0;

  CFE_MSG_GetFcnCode(&SBBufPtr->Msg, &FcnCode);

  switch (FcnCode) {
    case TO_LAB_NOOP_CC:
      TO_LAB_NoopCmd(SBBufPtr(TO_LAB_NoopCmd_t *));
      break;

    case TO_LAB_RESET_STATUS_CC:
      TO_LAB_ResetCountersCmd(SBBufPtr(TO_LAB_ResetCountersCmd_t *));
      break;

    case TO_LAB_SEND_DATA_TYPES_CC:
      TO_LAB_SendDataTypesCmd(SBBufPtr(TO_LAB_SendDataTypesCmd_t *));
      break;

    case TO_LAB_ADD_PKT_CC:
      TO_LAB_AddPacketCmd(SBBufPtr(TO_LAB_AddPacketCmd_t *));
      break;

    case TO_LAB_REMOVE_PKT_CC:
      TO_LAB_RemovePacketCmd(SBBufPtr(TO_LAB_RemovePacketCmd_t *));
      break;

    case TO_LAB_REMOVE_ALL_PKT_CC:
      TO_LAB_RemoveAllCmd(SBBufPtr(TO_LAB_RemoveAllCmd_t *));
      break;

    case TO_LAB_OUTPUT_ENABLE_CC:
      TO_LAB_EnableOutputCmd(SBBufPtr(TO_LAB_EnableOutputCmd_t *));
      break;

    default:
      CFE_EVS_SendEvent(TO_LAB_FNCODE_ERR_EID, CFE_EVS_EventType_ERROR,
                        "L%d TO: Invalid Function Code Rcvd In Ground Command 0x%x", 78, FcnCode);
      ++TO_LAB_Global.HkTlm.Payload.CommandErrorCounter;
      break;
  }
}

U0 TO_LAB_TaskPipe(CFE_SB_Buffer *SBBufPtr)
{
  static CFE_SB_MsgId CMD_MID;     // `= CFE_SB_MSGID_RESERVED` upstream, which is 0
  static CFE_SB_MsgId SEND_HK_MID; // and a HolyC static local is zero-initialised

  CFE_SB_MsgId MsgId = CFE_SB_InvalidMsgId();

  /* cache the local MID Values here, this avoids repeat lookups */
  if (!CFE_SB_IsValidMsgId(CMD_MID)) {
    CMD_MID = CFE_SB_ValueToMsgId(TO_LAB_CMD_MID);
    SEND_HK_MID = CFE_SB_ValueToMsgId(TO_LAB_SEND_HK_MID);
  }

  CFE_MSG_GetMsgId(&SBBufPtr->Msg, &MsgId);

  /* Process all SB messages */
  if (CFE_SB_MsgId_Equal(MsgId, SEND_HK_MID)) {
    /* Housekeeping request */
    TO_LAB_SendHkCmd(SBBufPtr(TO_LAB_SendHkCmd_t *));
  } else if (CFE_SB_MsgId_Equal(MsgId, CMD_MID)) {
    /* Ground command */
    TO_LAB_ProcessGroundCommand(SBBufPtr);
  } else {
    /* Unknown command */
    CFE_EVS_SendEvent(TO_LAB_MID_ERR_EID, CFE_EVS_EventType_ERROR, "L%d TO: Invalid Msg ID Rcvd 0x%x",
                      118, CFE_SB_MsgIdToValue(MsgId));
  }
}
