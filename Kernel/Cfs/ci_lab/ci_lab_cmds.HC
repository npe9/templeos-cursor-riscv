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
// CI_LAB'S COMMAND HANDLERS -- the 1:1 translation of fsw/src/ci_lab_cmds.c, four functions and
// the third of CI_lab's four gated sources. This file includes nothing (HolyC limit #13).
//
// All four take a message pointer and NONE OF THEM READS IT. Every one of these commands is
// payload-free, so the four distinct argument types exist to keep the dispatcher's length check
// a real check -- see ci_lab_msg.HC -- and not because a handler needs the bytes. The parameter
// is kept, with NASA's name, because the dispatcher's call sites are typed through it.
//
// ### NOOP PRINTS THE VERSION AS FOUR NUMBERS, AND THE LAST ONE IS 0xFF
//
// CI_LAB_MISSION_REV is 0xFF and the conversion is `%d`, so the event text ends in **255**, not
// -1 and not 0xFF. That is the one line in CI_lab where a version constant reaches the ground.
//
// ### ResetCountersCmd SENDS ITS EVENT *BEFORE* CLEARING
//
// The order is upstream and it matters: CI_LAB_ResetCounters_Internal zeroes CommandCounter, and
// a handler that cleared first and sent after would still print the same text -- but the
// dispatcher is what increments CommandCounter for an accepted command, and it runs AFTER the
// handler returns. So a reset command leaves CommandCounter at 0 and not 1, which the exercise
// asserts, because "the counters are zero" is also what they were before.
//
// ### ReadUplinkCmd LATCHES Scheduled AND NOTHING EVER CLEARS IT
//
// One of these packets switches CI_lab from polling the socket on every pass of its main loop to
// polling it only when asked -- permanently. NASA's comment says so: "Any occurrence of this
// request will cause CI to read ONLY on this request thereafter." The handler then does the read
// itself, so the first scheduled poll is not deferred to the next pass.

I32 CI_LAB_NoopCmd(CI_LAB_NoopCmd_t *cmd);
I32 CI_LAB_ResetCountersCmd(CI_LAB_ResetCountersCmd_t *cmd);
I32 CI_LAB_SendHkCmd(CI_LAB_SendHkCmd_t *cmd);
I32 CI_LAB_ReadUplinkCmd(CI_LAB_ReadUplinkCmd_t *cmd);

/* * * * * * * * * * * * * * * * * * * * * * * * * * * * * * * * * * * * * * * */
/*                                                                             */
/*  Purpose:                                                                   */
/*     Handle NOOP command packets                                             */
/*                                                                             */
/* * * * * * * * * * * * * * * * * * * * * * * * * * * * * * * * * * * * * * * */
I32 CI_LAB_NoopCmd(CI_LAB_NoopCmd_t *cmd)
{
  /* Does everything the name implies */
  CI_LAB_Global.HkTlm.Payload.CommandCounter++;

  CFE_EVS_SendEvent(CI_LAB_NOOP_INF_EID, CFE_EVS_EventType_INFORMATION,
                    "CI: NOOP command. Version %d.%d.%d.%d", CI_LAB_MAJOR_VERSION,
                    CI_LAB_MINOR_VERSION, CI_LAB_REVISION, CI_LAB_MISSION_REV);

  return CFE_SUCCESS;
}

/* * * * * * * * * * * * * * * * * * * * * * * * * * * * * * * * * * * * * * * */
/*                                                                             */
/*  Purpose:                                                                   */
/*     Handle ResetCounters command packets                                    */
/*                                                                             */
/* * * * * * * * * * * * * * * * * * * * * * * * * * * * * * * * * * * * * * * */
I32 CI_LAB_ResetCountersCmd(CI_LAB_ResetCountersCmd_t *cmd)
{
  CFE_EVS_SendEvent(CI_LAB_RESET_INF_EID, CFE_EVS_EventType_INFORMATION, "CI: RESET command");
  CI_LAB_ResetCounters_Internal();
  return CFE_SUCCESS;
}

/* * * * * * * * * * * * * * * * * * * * * * * * * * * * * * * * * * * * * * **/
/*                                                                            */
/*  Purpose:                                                                  */
/*         This function is triggered in response to a task telemetry request */
/*         from the housekeeping task. This function will gather the CI task  */
/*         telemetry, packetize it and send it to the housekeeping task via   */
/*         the software bus                                                   */
/*                                                                            */
/* * * * * * * * * * * * * * * * * * * * * * * * *  * * * * * * *  * *  * * * */
I32 CI_LAB_SendHkCmd(CI_LAB_SendHkCmd_t *cmd)
{
  CI_LAB_Global.HkTlm.Payload.SocketConnected = CI_LAB_Global.SocketConnected;
  CFE_SB_TimeStampMsg(&CI_LAB_Global.HkTlm.TelemetryHeader.Msg);
  CFE_SB_TransmitMsg(&CI_LAB_Global.HkTlm.TelemetryHeader.Msg, TRUE);
  return CFE_SUCCESS;
}

I32 CI_LAB_ReadUplinkCmd(CI_LAB_ReadUplinkCmd_t *cmd)
{
  /* Any occurrence of this request will cause CI to read ONLY on this request thereafter */
  CI_LAB_Global.Scheduled = TRUE;
  CI_LAB_ReadUpLink();
  return CFE_SUCCESS;
}
