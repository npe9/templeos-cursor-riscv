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
// TELEMETRY OUTPUT LAB'S GLOBAL STATE -- the 1:1 translation of TO_LAB_GlobalData_t and the
// TO_LAB_Global instance, which NASA declares in fsw/src/to_lab_app.h and defines in
// fsw/src/to_lab_app.c.
//
// ### WHY THE INSTANCE IS HERE AND NOT IN to_lab_app.HC
//
// Same forced deviation as the other ten: HolyC is single pass and the driver includes the
// headers before the sources, so an instance defined in to_lab_app.HC would be undefined at
// every use in to_lab_cmds.HC and to_lab_dispatch.HC, which are included after it but call back
// into it. The C half has no such constraint, so to_lab_app.c defines it there as NASA wrote it.
//
// ### tlm_dest_IP IS SEVENTEEN BYTES FOR A SIXTEEN-BYTE FIELD
//
// The EnableOutput command carries `char dest_IP[16]`; the global keeps `char tlm_dest_IP[17]`.
// The extra byte is the terminator: TO_LAB_EnableOutputCmd calls CFE_SB_MessageStringGet with
// `sizeof(tlm_dest_IP)` as the destination size and `sizeof(pCmd->dest_IP)` as the source size,
// and that function writes a NUL even when the source fills its field. So a 16-character address
// survives intact -- which it would not if the destination were also 16.
//
// **AND THAT SECOND sizeof IS THE ONE limit #9 SITE IN TO_lab.** `sizeof(pCmd->dest_IP)` is a
// sizeof THROUGH A POINTER, which the HolyC parser reports as a bare `parse error` at 0:1 of the
// outermost file. It becomes the named constant below, the way fm_child.HC's one site did.
//
// ### THE THREE BOOLS, AND ONE OF THEM IS DEAD
//
// downlink_on is set by TO_LAB_EnableOutputCmd once the socket is open, and is what
// TO_LAB_forward_telemetry tests before it sends. suppress_sendto is cleared by the same command
// and set when a send fails, so it is the "stop shouting into a closed socket" latch.
//
// AllowPassthru is set by TO_LAB_init and read by **nothing in this configuration** -- its only
// reader is to_lab_eds_encode.c, which the build excludes with EDS off. Exactly CI_lab's
// AllowPassthrough, in the twin app, dead for the same reason. Translated 1:1 and left dead.
#ifndef TO_LAB_GLOBAL_HC
#define TO_LAB_GLOBAL_HC

// The destination-address field sizes, written out because `sizeof(pCmd->dest_IP)` is HolyC
// limit #9. 16 is the COMMAND's field and 17 is the GLOBAL's; they are deliberately different.
#define TO_LAB_DEST_IP_CMD_LEN    16
#define TO_LAB_DEST_IP_GLOBAL_LEN 17

class TO_LAB_GlobalData_t
{
  U32 Tlm_pipe;        // CFE_SB_PipeId_t -- the telemetry pipe TO_lab reads   offset 0
  U32 Cmd_pipe;        // CFE_SB_PipeId_t -- the ground command pipe           offset 4
  U32 TLMsockid;       // osal_id_t -- the downlink datagram socket            offset 8

  U8 downlink_on;      // bool -- set once the socket is open                  offset 12
  U8 tlm_dest_IP[TO_LAB_DEST_IP_GLOBAL_LEN]; // 17 bytes; see the note above   offset 13
  U8 suppress_sendto;  // bool -- the send-failed latch                        offset 30
  U8 AllowPassthru;    // bool -- EDS only, dead here                          offset 31

  TO_LAB_HkTlm_t HkTlm;              // 18 bytes                               offset 32
  U8 _pad0[6];                       // C aligns DataTypesTlm, whose payload
                                     // holds a double, to 8                   offset 50

  TO_LAB_DataTypesTlm_t DataTypesTlm; // 80 bytes                              offset 56

  TO_LAB_Subs_t *SubsTblPtr;  // the loaded table, NULL until cFE hands it over offset 136
  I16 SubsTblHandle;          // CFE_TBL_Handle_t                               offset 144
  U8 _pad1[2];                // C aligns the U32 array that follows            offset 146

  U32 ActiveSubs[TO_LAB_MISSION_MAX_SUBSCRIPTIONS]; // CFE_SB_MsgId_t[50]       offset 148
  U16 ActiveSubCount;         //                                                offset 348
  U8 _pad2[2];                // C's tail padding: the struct aligns to 8       offset 350
};

TO_LAB_GlobalData_t TO_LAB_Global;
#endif
