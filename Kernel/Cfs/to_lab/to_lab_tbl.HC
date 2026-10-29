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
// TELEMETRY OUTPUT LAB'S SUBSCRIPTION TABLE -- the 1:1 translation of
// config/default_to_lab_tbldefs.h and config/default_to_lab_tblstruct.h.
//
// **THIS IS THE ONE PIECE OF SURFACE TO_lab HAS THAT CI_lab DOES NOT.** Its twin needs no cFE
// Table Services at all; TO_lab registers, loads, validates and manages a table of the message
// ids it downlinks, which is the same machinery DS, FM, CS, LC, HK, HS and SC needed.
//
// ### BufLimit IS uint16 HERE AND uint8 IN THE COMMAND
//
// TO_LAB_Sub_t.BufLimit is a `uint16`. TO_LAB_AddPacket_Payload_t.BufLimit -- the field the
// GROUND sends -- is a `uint8`. So the table can hold a per-subscription buffer limit the add
// command cannot express, and a limit above 255 can only arrive by table load. Both are compared
// against TO_LAB_PLATFORM_TLM_PIPE_DEPTH (50), so nothing is reachable through the gap today;
// it is upstream and it is kept, because a table a ground tool writes has a fixed layout.
#ifndef TO_LAB_TBL_HC
#define TO_LAB_TBL_HC

// One subscription: a message id, a quality of service, and how many buffers of it SB may hold.
// CFE_SB_Qos_t is two bytes (Priority, Reliability), so the struct is 4 + 2 + 2 with no padding.
class TO_LAB_Sub_t
{
  U32 Stream;            // CFE_SB_MsgId_t                                 offset 0
  CFE_SB_Qos_t Flags;    // 2 bytes                                        offset 4
  U16 BufLimit;          // uint16 -- see the note above                   offset 6
};

// Fifty of them, and nothing else: the table IS the array.
class TO_LAB_Subs_t
{
  TO_LAB_Sub_t Subs[TO_LAB_MISSION_MAX_SUBSCRIPTIONS]; // 400 bytes        offset 0
};
#endif
