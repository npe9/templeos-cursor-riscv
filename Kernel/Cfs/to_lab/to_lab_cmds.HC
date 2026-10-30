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
// TO_LAB'S COMMAND HANDLERS -- the 1:1 translation of fsw/src/to_lab_cmds.c, EIGHT functions and
// the third of TO_lab's four gated sources. This file includes nothing (HolyC limit #13).
//
// ### NINE MORE __LINE__ SITES, EACH NASA'S OWN NUMBER
//
//     181  ADDPKT_ERR (max subs)      191  ADDPKT_BUFLIM_ERR     212  ADDPKT_EXISTS_INF
//     225  ADDPKT_ERR (subscribe)     237  ADDPKT_INF            274  RMPKT_MISSING_ERR
//     286  REMOVEPKT_ERR              300  REMOVEPKT_INF         322  REMOVEALLPKTS_INF
//
// tools/cfs/check_line_literals.py compares every one of them against the line the `__LINE__`
// TOKEN sits on in NASA's file -- position for position, so two sites sharing a format string
// cannot be swapped without the gate saying so.
//
// ### THE ONE limit #9 SITE IN TO_lab IS HERE
//
// `sizeof(pCmd->dest_IP)` is a sizeof THROUGH A POINTER, which the HolyC parser reports as a bare
// `parse error` at 0:1 of the OUTERMOST file -- a diagnostic that names neither the file nor the
// line. It becomes TO_LAB_DEST_IP_CMD_LEN, declared in to_lab_global.HC beside the global's own
// seventeen. The two lengths are deliberately different: the command carries sixteen bytes of
// address and the global keeps seventeen, because CFE_SB_MessageStringGet writes a terminator
// even when the source fills its field.
//
// ### THE DATA-TYPES PACKET IS WHERE THE FLOAT MEMBERS ARE WRITTEN
//
// TO_LAB_SendDataTypesCmd assigns one value of every C type, and four of them are floating
// point. HolyC has no F32, so `float f1, f2` are U32 bit patterns (see to_lab_msg.HC) and the
// assignment goes through CfsF32.HC's F64ToF32Bits -- which rounds to nearest with ties to even,
// exactly as a C compiler's `float` assignment does. The two doubles are native F64 and are
// written directly. conv_block in the driver pinned the CONVERSION before this file existed; the
// exercise here pins the STORES, by reading the four payload words back as bits.
//
// **AND THE `#if 0` BLOCK IS LOAD-BEARING.** It assigns to `bit1`, `bit2`, `bit34`, `bit56`,
// `bit78`, `nibble1` and `nibble2` -- members TO_LAB_DataTypes_Payload_t DOES NOT DECLARE. NASA's
// struct and NASA's handler disagree, and the `#if 0` is what makes that legal C. HolyC's
// `#if <expr>` is unconditionally true except for a literal 0 (limit #19), and this is a literal
// 0 -- CONFIRMED by compiling a probe whose skipped block referenced two names that exist
// nowhere, rather than by trusting the limit's wording. It is also the only reason bit fields
// never enter this port: HolyC has no form for them.
//
// ### `char string_variable[10] = "ABCDEFGHIJ"` IS A limit #27 SITE
//
// A local array initialiser over eight bytes is not copied whole, so the ten characters are
// assigned element by element. The initialiser is ELEVEN bytes of literal into a TEN-byte array,
// so there is no terminator -- and that is deliberate upstream: the copy loop after it reads
// exactly ten characters into a `char str[10]` that is also unterminated on the wire. NASA's `10`
// is kept as the loop bound rather than a sizeof, because a sizeof would be right by accident
// here and wrong the moment anyone widened the array.
//
// ### TWO HANDLERS DO NOT COUNT THEMSELVES
//
// TO_LAB_ResetCountersCmd clears both counters and does NOT increment the accept count
// afterwards, so a reset leaves it at zero. TO_LAB_SendHkCmd does not touch either -- NASA's own
// comment on it says "Does not increment CommandCounter". The other six all increment, and
// TO_LAB_AddPacketCmd increments one of the two on every one of its four arms. Every handler
// returns CFE_SUCCESS regardless, so the RETURN VALUE IS NOT THE VERDICT: the counters are.

I32 TO_LAB_EnableOutputCmd(TO_LAB_EnableOutputCmd_t *data);
I32 TO_LAB_NoopCmd(TO_LAB_NoopCmd_t *data);
I32 TO_LAB_ResetCountersCmd(TO_LAB_ResetCountersCmd_t *data);
I32 TO_LAB_SendDataTypesCmd(TO_LAB_SendDataTypesCmd_t *data);
I32 TO_LAB_SendHkCmd(TO_LAB_SendHkCmd_t *data);
I32 TO_LAB_AddPacketCmd(TO_LAB_AddPacketCmd_t *data);
I32 TO_LAB_RemovePacketCmd(TO_LAB_RemovePacketCmd_t *data);
I32 TO_LAB_RemoveAllCmd(TO_LAB_RemoveAllCmd_t *data);

/* * * * * * * * * * * * * * * * * * * * * * * * * * * * * * * * * */
/*                                                                 */
/* TO_LAB_EnableOutput() -- TLM output enabled                     */
/*                                                                 */
/* * * * * * * * * * * * * * * * * * * * * * * * * * * * * * * * * */
I32 TO_LAB_EnableOutputCmd(TO_LAB_EnableOutputCmd_t *data)
{
  TO_LAB_EnableOutput_Payload_t *pCmd = &data->Payload;

  CFE_SB_MessageStringGet(TO_LAB_Global.tlm_dest_IP, pCmd->dest_IP, "",
                          TO_LAB_DEST_IP_GLOBAL_LEN, TO_LAB_DEST_IP_CMD_LEN);
  TO_LAB_Global.suppress_sendto = FALSE;
  CFE_EVS_SendEvent(TO_LAB_TLMOUTENA_INF_EID, CFE_EVS_EventType_INFORMATION,
                    "TO telemetry output enabled for IP %s", TO_LAB_Global.tlm_dest_IP);

  if (!TO_LAB_Global.downlink_on) { /* Then turn it on, otherwise we will just switch destination addresses*/
    TO_LAB_openTLM();
    TO_LAB_Global.downlink_on = TRUE;
  }

  ++TO_LAB_Global.HkTlm.Payload.CommandCounter;
  return CFE_SUCCESS;
}

/* * * * * * * * * * * * * * * * * * * * * * * * * * * * * * * * * */
/*                                                                 */
/* TO_LAB_Noop() -- Noop Handler                                   */
/*                                                                 */
/* * * * * * * * * * * * * * * * * * * * * * * * * * * * * * * * * */
I32 TO_LAB_NoopCmd(TO_LAB_NoopCmd_t *data)
{
  U8 VersionString[TO_LAB_CFG_MAX_VERSION_STR_LEN];

  CFE_Config_GetVersionString(VersionString, TO_LAB_CFG_MAX_VERSION_STR_LEN, "TO Lab",
                              TO_LAB_VERSION, TO_LAB_BUILD_CODENAME, TO_LAB_LAST_OFFICIAL);

  CFE_EVS_SendEvent(TO_LAB_NOOP_INF_EID, CFE_EVS_EventType_INFORMATION, "TO: NOOP command. %s",
                    VersionString);

  ++TO_LAB_Global.HkTlm.Payload.CommandCounter;
  return CFE_SUCCESS;
}

/* * * * * * * * * * * * * * * * * * * * * * * * * * * * * * * * * */
/*                                                                 */
/* TO_LAB_ResetCounters() -- Reset counters                        */
/*                                                                 */
/* * * * * * * * * * * * * * * * * * * * * * * * * * * * * * * * * */
I32 TO_LAB_ResetCountersCmd(TO_LAB_ResetCountersCmd_t *data)
{
  TO_LAB_Global.HkTlm.Payload.CommandErrorCounter = 0;
  TO_LAB_Global.HkTlm.Payload.CommandCounter = 0;

  CFE_EVS_SendEvent(TO_LAB_RESET_INF_EID, CFE_EVS_EventType_INFORMATION, "Reset counters command");

  return CFE_SUCCESS;
}

/* * * * * * * * * * * * * * * * * * * * * * * * * * * * * * * * * */
/*                                                                 */
/* TO_LAB_SendDataTypes()  -- Output data types                    */
/*                                                                 */
/* * * * * * * * * * * * * * * * * * * * * * * * * * * * * * * * * */
I32 TO_LAB_SendDataTypesCmd(TO_LAB_SendDataTypesCmd_t *data)
{
  I16 i;
  // `char string_variable[10] = "ABCDEFGHIJ"` upstream -- HolyC limit #27, so the ten characters
  // are assigned one at a time. ELEVEN bytes of literal into a TEN-byte array upstream, so there
  // is no terminator; the copy loop below reads exactly ten.
  U8 string_variable[10];

  string_variable[0] = 'A';
  string_variable[1] = 'B';
  string_variable[2] = 'C';
  string_variable[3] = 'D';
  string_variable[4] = 'E';
  string_variable[5] = 'F';
  string_variable[6] = 'G';
  string_variable[7] = 'H';
  string_variable[8] = 'I';
  string_variable[9] = 'J';

  /* initialize data types packet */
  CFE_MSG_Init(&TO_LAB_Global.DataTypesTlm.TelemetryHeader.Msg,
               CFE_SB_ValueToMsgId(TO_LAB_DATA_TYPES_MID), sizeof(TO_LAB_DataTypesTlm_t));

  CFE_SB_TimeStampMsg(&TO_LAB_Global.DataTypesTlm.TelemetryHeader.Msg);

  /* initialize the packet data */
  TO_LAB_Global.DataTypesTlm.Payload.synch = 0x6969;
#if 0
  TO_LAB_Global.DataTypesTlm.Payload.bit1 = 1;
  TO_LAB_Global.DataTypesTlm.Payload.bit2 = 0;
  TO_LAB_Global.DataTypesTlm.Payload.bit34 = 2;
  TO_LAB_Global.DataTypesTlm.Payload.bit56 = 3;
  TO_LAB_Global.DataTypesTlm.Payload.bit78 = 1;
  TO_LAB_Global.DataTypesTlm.Payload.nibble1 = 0xA;
  TO_LAB_Global.DataTypesTlm.Payload.nibble2 = 0x4;
#endif
  TO_LAB_Global.DataTypesTlm.Payload.bl1 = FALSE;
  TO_LAB_Global.DataTypesTlm.Payload.bl2 = TRUE;
  TO_LAB_Global.DataTypesTlm.Payload.b1 = 16;
  TO_LAB_Global.DataTypesTlm.Payload.b2 = 127;
  TO_LAB_Global.DataTypesTlm.Payload.b3 = 0x7F;
  TO_LAB_Global.DataTypesTlm.Payload.b4 = 0x45;
  TO_LAB_Global.DataTypesTlm.Payload.w1 = 0x2468;
  TO_LAB_Global.DataTypesTlm.Payload.w2 = 0x7FFF;
  TO_LAB_Global.DataTypesTlm.Payload.dw1 = 0x12345678;
  TO_LAB_Global.DataTypesTlm.Payload.dw2 = 0x87654321;
  // `f1 = 90.01` and `f2 = .0000045` upstream. The members are U32 bit patterns because HolyC has
  // no F32; F64ToF32Bits rounds to nearest with ties to even, which is what a C compiler emits
  // for an assignment to a `float`. conv_block pinned those two bit patterns against the C
  // compiler's before this file was written.
  TO_LAB_Global.DataTypesTlm.Payload.f1 = F64ToF32Bits(90.01);
  TO_LAB_Global.DataTypesTlm.Payload.f2 = F64ToF32Bits(.0000045);
  TO_LAB_Global.DataTypesTlm.Payload.df1 = 99.9;
  TO_LAB_Global.DataTypesTlm.Payload.df2 = .4444;

  for (i = 0; i < 10; i++)
    TO_LAB_Global.DataTypesTlm.Payload.str[i] = string_variable[i];

  CFE_SB_TransmitMsg(&TO_LAB_Global.DataTypesTlm.TelemetryHeader.Msg, TRUE);

  ++TO_LAB_Global.HkTlm.Payload.CommandCounter;
  return CFE_SUCCESS;
}

/* * * * * * * * * * * * * * * * * * * * * * * * * * * * * * * * * */
/*                                                                 */
/* TO_LAB_SendHousekeeping() -- HK status                          */
/* Does not increment CommandCounter                               */
/* * * * * * * * * * * * * * * * * * * * * * * * * * * * * * * * * */
I32 TO_LAB_SendHkCmd(TO_LAB_SendHkCmd_t *data)
{
  CFE_SB_TimeStampMsg(&TO_LAB_Global.HkTlm.TelemetryHeader.Msg);
  CFE_SB_TransmitMsg(&TO_LAB_Global.HkTlm.TelemetryHeader.Msg, TRUE);
  return CFE_SUCCESS;
}

/* * * * * * * * * * * * * * * * * * * * * * * * * * * * * * * * * */
/*                                                                 */
/* TO_LAB_AddPacket() -- Add packets                               */
/*                                                                 */
/* * * * * * * * * * * * * * * * * * * * * * * * * * * * * * * * * */
I32 TO_LAB_AddPacketCmd(TO_LAB_AddPacketCmd_t *data)
{
  TO_LAB_AddPacket_Payload_t *pCmd = &data->Payload;
  I32 status;
  U16 ActiveSubsIndex;

  if (TO_LAB_Global.ActiveSubCount >= TO_LAB_MISSION_MAX_SUBSCRIPTIONS) {
    CFE_EVS_SendEvent(TO_LAB_ADDPKT_ERR_EID, CFE_EVS_EventType_ERROR,
                      "L%d TO Can't subscribe to 0x%x, max subscriptions (%u) reached", 181,
                      CFE_SB_MsgIdToValue(pCmd->Stream), TO_LAB_MISSION_MAX_SUBSCRIPTIONS);
    ++TO_LAB_Global.HkTlm.Payload.CommandErrorCounter;
  } else if (pCmd->BufLimit >= TO_LAB_PLATFORM_TLM_PIPE_DEPTH) {
    CFE_EVS_SendEvent(TO_LAB_ADDPKT_BUFLIM_ERR_EID, CFE_EVS_EventType_ERROR,
                      "L%d TO Lab Add Pkt Error: buf limit %u above max %u", 191, pCmd->BufLimit,
                      TO_LAB_PLATFORM_TLM_PIPE_DEPTH);
    ++TO_LAB_Global.HkTlm.Payload.CommandErrorCounter;
  } else {
    /* Loop through active subscriptions to see if this subscription exists */
    for (ActiveSubsIndex = 0; ActiveSubsIndex < TO_LAB_MISSION_MAX_SUBSCRIPTIONS; ActiveSubsIndex++) {
      if (CFE_SB_MsgId_Equal(pCmd->Stream, TO_LAB_Global.ActiveSubs[ActiveSubsIndex])) {
        break;
      }
    }
    if (ActiveSubsIndex != TO_LAB_MISSION_MAX_SUBSCRIPTIONS) {
      /* report that the packet subscription already exists (not really an error, its a no-op) */
      CFE_EVS_SendEvent(TO_LAB_ADDPKT_EXISTS_INF_EID, CFE_EVS_EventType_INFORMATION,
                        "L%d TO_LAB Add Pkt Info: Stream 0x%x already exists", 212,
                        CFE_SB_MsgIdToValue(pCmd->Stream));
      ++TO_LAB_Global.HkTlm.Payload.CommandCounter;
    } else {
      status = CFE_SB_SubscribeEx(pCmd->Stream, TO_LAB_Global.Tlm_pipe, pCmd->Flags,
                                  pCmd->BufLimit);

      if (status != CFE_SUCCESS) {
        CFE_EVS_SendEvent(TO_LAB_ADDPKT_ERR_EID, CFE_EVS_EventType_ERROR,
                          "L%d TO_LAB Can't subscribe 0x%x status %i", 225,
                          CFE_SB_MsgIdToValue(pCmd->Stream), status);
        ++TO_LAB_Global.HkTlm.Payload.CommandErrorCounter;
      } else {
        TO_LAB_Global.ActiveSubs[TO_LAB_Global.ActiveSubCount] = pCmd->Stream;
        ++TO_LAB_Global.ActiveSubCount;
        CFE_EVS_SendEvent(TO_LAB_ADDPKT_INF_EID, CFE_EVS_EventType_INFORMATION,
                          "L%d TO_LAB AddPkt 0x%x, QoS %d.%d, limit %d", 237,
                          CFE_SB_MsgIdToValue(pCmd->Stream), pCmd->Flags.Priority,
                          pCmd->Flags.Reliability, pCmd->BufLimit);
        ++TO_LAB_Global.HkTlm.Payload.CommandCounter;
      }
    }
  }
  return CFE_SUCCESS;
}

/* * * * * * * * * * * * * * * * * * * * * * * * * * * * * * * * * */
/*                                                                 */
/* TO_LAB_RemovePacket() -- Remove Packet                          */
/*                                                                 */
/* * * * * * * * * * * * * * * * * * * * * * * * * * * * * * * * * */
I32 TO_LAB_RemovePacketCmd(TO_LAB_RemovePacketCmd_t *data)
{
  TO_LAB_RemovePacket_Payload_t *pCmd = &data->Payload;
  I32 status;
  U16 ActiveSubsIndex;

  /* Loop through active subscriptions to see if this subscription exists */
  for (ActiveSubsIndex = 0; ActiveSubsIndex < TO_LAB_MISSION_MAX_SUBSCRIPTIONS; ActiveSubsIndex++) {
    if (CFE_SB_MsgId_Equal(pCmd->Stream, TO_LAB_Global.ActiveSubs[ActiveSubsIndex])) {
      break;
    }
  }
  if (ActiveSubsIndex == TO_LAB_MISSION_MAX_SUBSCRIPTIONS) {
    /* report missing error */
    CFE_EVS_SendEvent(TO_LAB_RMPKT_MISSING_ERR_EID, CFE_EVS_EventType_ERROR,
                      "L%d TO Lab Rm Pkt Error: Stream 0x%x, missing from active subscriptions",
                      274, CFE_SB_MsgIdToValue(pCmd->Stream));
    ++TO_LAB_Global.HkTlm.Payload.CommandErrorCounter;
  } else {
    status = CFE_SB_Unsubscribe(pCmd->Stream, TO_LAB_Global.Tlm_pipe);
    if (status != CFE_SUCCESS) {
      CFE_EVS_SendEvent(TO_LAB_REMOVEPKT_ERR_EID, CFE_EVS_EventType_ERROR,
                        "L%d TO Can't Unsubscribe to Stream 0x%x, status %i", 286,
                        CFE_SB_MsgIdToValue(pCmd->Stream), status);
      ++TO_LAB_Global.HkTlm.Payload.CommandErrorCounter;
    } else {
      /* clear the active subscription entry */
      TO_LAB_Global.ActiveSubs[ActiveSubsIndex] = CFE_SB_ValueToMsgId(0);
      --TO_LAB_Global.ActiveSubCount;

      CFE_EVS_SendEvent(TO_LAB_REMOVEPKT_INF_EID, CFE_EVS_EventType_INFORMATION,
                        "L%d TO RemovePkt 0x%x", 300, CFE_SB_MsgIdToValue(pCmd->Stream));
      ++TO_LAB_Global.HkTlm.Payload.CommandCounter;
    }
  }
  return CFE_SUCCESS;
}

/* * * * * * * * * * * * * * * * * * * * * * * * * * * * * * * * * */
/*                                                                 */
/* TO_LAB_RemoveAll() --  Remove All Packets                       */
/*                                                                 */
/* * * * * * * * * * * * * * * * * * * * * * * * * * * * * * * * * */
I32 TO_LAB_RemoveAllCmd(TO_LAB_RemoveAllCmd_t *data)
{
  U16 UnsubscribeCount;

  UnsubscribeCount = TO_LAB_UnsubscribeFromTlmPipe();

  CFE_EVS_SendEvent(TO_LAB_REMOVEALLPKTS_INF_EID, CFE_EVS_EventType_INFORMATION,
                    "L%d TO Unsubscribed to all (%u) messages from table", 322, UnsubscribeCount);

  ++TO_LAB_Global.HkTlm.Payload.CommandCounter;
  return CFE_SUCCESS;
}
