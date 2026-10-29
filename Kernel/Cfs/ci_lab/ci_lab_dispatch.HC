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
// CI_LAB'S COMMAND DISPATCHER -- the 1:1 translation of fsw/src/ci_lab_dispatch.c, three
// functions and the LAST of CI_lab's four gated sources. This file includes nothing (limit #13).
//
// `ci_lab_eds_dispatch.c` is the alternative, selected by CFE_EDS_ENABLED; this port builds the
// `else` branch, so this is the dispatcher that runs.
//
// ### THE THREE CACHED MESSAGE IDS, AND THE GUARD TESTS ONLY ONE
//
// NASA writes `static CFE_SB_MsgId_t CMD_MID = CFE_SB_MSGID_RESERVED;` three times and fills all
// three on the first call. CFE_SB_MSGID_RESERVED is 0 and a HolyC static local is
// zero-initialised, so the initialiser is dropped and the behaviour is identical.
//
// **ONE `if (!CFE_SB_IsValidMsgId(CMD_MID))` FILLS ALL THREE**, so SEND_HK_MID and
// READ_UPLINK_MID are never tested. Correct, because the three are written together -- but a
// translation that filled only the first would pass every static gate and route housekeeping and
// scheduler requests to the "invalid command packet" arm. The exercise sends all three ids.
//
// That these statics do not collide with the identically-named ones in six other dispatchers is
// worth stating rather than assuming: a HolyC static local once became a GLOBAL under its bare
// name, and CMD_MID here and CMD_MID in fm_dispatch.HC would have collapsed into one variable.
// Fixed; this is the shape that would show it again.
//
// ### THE MID ARMS ARE TESTED IN A DIFFERENT ORDER FROM THE ONE THE COMMENT DESCRIBES
//
// NASA's banner lists NOOP, reset, housekeeping -- but the code tests SEND_HK first, then
// READ_UPLINK, then CMD. The order is kept as written. It is observable: CI_LAB_CMD_MID and
// CI_LAB_HK_TLM_MID come from the SAME topic id 0x84 (see ci_lab_cfg.HC), so a dispatcher that
// compared the wrong pair would still find a match and take the wrong arm.
//
// ### CI_LAB_VerifyCmdLength COUNTS THE FAILURE ITSELF
//
// It increments CommandErrorCounter and returns false, so a short command is rejected without
// any handler running. That is why the `default:` arm increments the counter separately: an
// unknown code never reaches the length check. And NOTHING increments CommandCounter for an
// accepted command -- CI_LAB_NoopCmd does its own increment and the other handlers do not, so
// CI_lab's accept counter counts NOOPs and nothing else. Upstream, and the exercise shows it.

Bool CI_LAB_VerifyCmdLength(CFE_MSG_Message *MsgPtr, I64 ExpectedLength);
U0 CI_LAB_ProcessGroundCommand(CFE_SB_Buffer *SBBufPtr);

/* * * * * * * * * * * * * * * * * * * * * * * * * * * * * * * * * * * * * * **/
/*                                                                            */
/* Verify command packet length                                               */
/*                                                                            */
/* * * * * * * * * * * * * * * * * * * * * * * * * * * * * * * * * * * * * * **/
Bool CI_LAB_VerifyCmdLength(CFE_MSG_Message *MsgPtr, I64 ExpectedLength)
{
  Bool result = TRUE;
  I64 ActualLength = 0;
  U16 FcnCode = 0;
  CFE_SB_MsgId MsgId = CFE_SB_InvalidMsgId();

  CFE_MSG_GetSize(MsgPtr, &ActualLength);

  /*
  ** Verify the command packet length...
  */
  if (ExpectedLength != ActualLength) {
    CFE_MSG_GetMsgId(MsgPtr, &MsgId);
    CFE_MSG_GetFcnCode(MsgPtr, &FcnCode);

    CFE_EVS_SendEvent(CI_LAB_CMD_LEN_ERR_EID, CFE_EVS_EventType_ERROR,
                      "Invalid msg length: ID = 0x%X,  CC = %u, Len = %u, Expected = %u",
                      CFE_SB_MsgIdToValue(MsgId), FcnCode, ActualLength, ExpectedLength);
    result = FALSE;
    CI_LAB_Global.HkTlm.Payload.CommandErrorCounter++;
  }

  return result;
}

/* * * * * * * * * * * * * * * * * * * * * * * * * * * * * * * * * * * * * * **/
/*                                                                            */
/* CI ground commands                                                         */
/*                                                                            */
/* * * * * * * * * * * * * * * * * * * * * * * * * * * * * * * * * * * * * * **/

U0 CI_LAB_ProcessGroundCommand(CFE_SB_Buffer *SBBufPtr)
{
  U16 FcnCode = 0;
  CFE_SB_MsgId MsgId = CFE_SB_InvalidMsgId();

  CFE_MSG_GetFcnCode(&SBBufPtr->Msg, &FcnCode);

  /* Process "known" CI task ground commands */
  switch (FcnCode) {
    case CI_LAB_NOOP_CC:
      if (CI_LAB_VerifyCmdLength(&SBBufPtr->Msg, sizeof(CI_LAB_NoopCmd_t))) {
        CI_LAB_NoopCmd(SBBufPtr(CI_LAB_NoopCmd_t *));
      }
      break;

    case CI_LAB_RESET_COUNTERS_CC:
      if (CI_LAB_VerifyCmdLength(&SBBufPtr->Msg, sizeof(CI_LAB_ResetCountersCmd_t))) {
        CI_LAB_ResetCountersCmd(SBBufPtr(CI_LAB_ResetCountersCmd_t *));
      }
      break;

    default:
      CFE_MSG_GetMsgId(&SBBufPtr->Msg, &MsgId);
      CFE_EVS_SendEvent(CI_LAB_CC_ERR_EID, CFE_EVS_EventType_ERROR,
                        "Invalid ground command code: ID = 0x%08lX, CC = %d",
                        CFE_SB_MsgIdToValue(MsgId), FcnCode);
      CI_LAB_Global.HkTlm.Payload.CommandErrorCounter++;
      break;
  }
}

/* * * * * * * * * * * * * * * * * * * * * * * * * * * * * * * * * * * * * * **/
/*                                                                            */
/*  Purpose:                                                                  */
/*     This routine will process any packet that is received on the CI command*/
/*     pipe. The packets received on the CI command pipe are listed here:     */
/*                                                                            */
/*        1. NOOP command (from ground)                                       */
/*        2. Request to reset telemetry counters (from ground)                */
/*        3. Request for housekeeping telemetry packet (from HS task)         */
/*                                                                            */
/* * * * * * * * * * * * * * * * * * * * * * * * *  * * * * * * *  * *  * * * */
U0 CI_LAB_TaskPipe(CFE_SB_Buffer *SBBufPtr)
{
  static CFE_SB_MsgId CMD_MID;         // `= CFE_SB_MSGID_RESERVED` upstream, which is 0
  static CFE_SB_MsgId SEND_HK_MID;     // and a HolyC static local is zero-initialised
  static CFE_SB_MsgId READ_UPLINK_MID;

  CFE_SB_MsgId MsgId = CFE_SB_InvalidMsgId();

  /* cache the local MID Values here, this avoids repeat lookups */
  if (!CFE_SB_IsValidMsgId(CMD_MID)) {
    CMD_MID = CFE_SB_ValueToMsgId(CI_LAB_CMD_MID);
    SEND_HK_MID = CFE_SB_ValueToMsgId(CI_LAB_SEND_HK_MID);
    READ_UPLINK_MID = CFE_SB_ValueToMsgId(CI_LAB_READ_UPLINK_MID);
  }

  CFE_MSG_GetMsgId(&SBBufPtr->Msg, &MsgId);

  /* Process all SB messages */
  if (CFE_SB_MsgId_Equal(MsgId, SEND_HK_MID)) {
    /* Housekeeping request */
    CI_LAB_SendHkCmd(SBBufPtr(CI_LAB_SendHkCmd_t *));
  } else if (CFE_SB_MsgId_Equal(MsgId, READ_UPLINK_MID)) {
    /* Scheduler command */
    CI_LAB_ReadUplinkCmd(SBBufPtr(CI_LAB_ReadUplinkCmd_t *));
  } else if (CFE_SB_MsgId_Equal(MsgId, CMD_MID)) {
    /* Ground command */
    CI_LAB_ProcessGroundCommand(SBBufPtr);
  } else {
    /* Unknown command */
    CI_LAB_Global.HkTlm.Payload.CommandErrorCounter++;
    CFE_EVS_SendEvent(CI_LAB_MID_ERR_EID, CFE_EVS_EventType_ERROR,
                      "CI: invalid command packet,MID = 0x%x", CFE_SB_MsgIdToValue(MsgId));
  }
}
