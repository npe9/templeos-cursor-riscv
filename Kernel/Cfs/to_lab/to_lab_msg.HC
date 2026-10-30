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
// TELEMETRY OUTPUT LAB'S MESSAGE TYPES -- the 1:1 translation of config/default_to_lab_msgdefs.h
// and config/default_to_lab_msgstruct.h.
//
// ### THE DATA-TYPES PACKET IS THE FIRST STRUCT IN THIS PORT WITH FLOAT MEMBERS
//
// LC was the first app to use floating point, but only in LOCAL arithmetic -- Kernel/Cfs/CfsF32.HC
// exists because NASA's LC_FloatCompare declares `float` locals and HolyC's type keywords are
// `Bool F64 I16 I32 I64 I8 U0 U16 U32 U64 U8`, with no F32. TO_LAB_DataTypes_Payload_t is
// different: `float f1, f2` are STRUCT MEMBERS on the wire, in a packet whose whole purpose is to
// show the ground one value of every C type.
//
// So they are declared as **U32, which is the right thing and not a workaround**: four bytes of
// storage holding IEEE-754 single bits. CfsF32.HC's F64ToF32Bits is what writes one and
// F32BitsToF64 is what reads one back, and TO_LAB_SendDataTypesCmd's four assignments go through
// it. The C half's `float` member holds the same four bytes, so check_padding pairs them and the
// differential compares the BITS -- which pins the rounding of 90.01 and .0000045 exactly, where
// printing a rendered float would not.
//
// `double df1, df2` need no such treatment: HolyC's F64 IS a double. But they are what forces
// the padding -- a double is 8-aligned in C, and the four bytes before df1 are C's, not a choice.
//
// ### THE #if 0 IN NASA'S OWN HANDLER IS WHY THERE ARE NO BIT FIELDS HERE
//
// TO_LAB_SendDataTypesCmd has a `#if 0` block that assigns to `bit1`, `bit2`, `bit34`, `bit56`,
// `bit78`, `nibble1` and `nibble2` -- members this payload DOES NOT DECLARE. The struct and the
// handler disagree upstream, and the `#if 0` is what makes that legal C. It is also what keeps
// bit fields out of this port entirely: HolyC has no form for them, so if that block were live
// the packet could not be expressed at all. HolyC's `#if <expr>` is unconditionally true except
// for a literal 0 (limit #15), and this is a literal 0, so the skip survives translation.
#ifndef TO_LAB_MSG_HC
#define TO_LAB_MSG_HC

// --- config/default_to_lab_msgdefs.h -----------------------------------------------------------
//
// The housekeeping payload is two bytes and that is all of TO_lab's telemetry: an accept count
// and an error count, both U8, both WRAPPING at 256. TO_LAB_SendHkCmd does NOT increment
// CommandCounter -- NASA's comment on the handler says so -- so a housekeeping request is the one
// TO_lab command that leaves both counters alone.
class TO_LAB_HkTlm_Payload_t
{
  U8 CommandCounter;      //                                             offset 0
  U8 CommandErrorCounter; //                                             offset 1
};

// One of every C type, which is the whole point of the packet. `synch` is set to 0x6969 so a
// ground tool can find the start of the payload by eye.
class TO_LAB_DataTypes_Payload_t
{
  U16 synch;              //                                             offset 0
  U8 bl1;                 // `uint8 bl1, bl2` upstream -- booleans       offset 2
  U8 bl2;                 //                                             offset 3
  I8 b1;                  //                                             offset 4
  I8 b2;                  //                                             offset 5
  I8 b3;                  //                                             offset 6
  I8 b4;                  //                                             offset 7
  I16 w1;                 //                                             offset 8
  I16 w2;                 //                                             offset 10
  I32 dw1;                //                                             offset 12
  I32 dw2;                //                                             offset 16
  U32 f1;                 // `float` upstream -- IEEE-754 single BITS    offset 20
  U32 f2;                 //                                             offset 24
  U8 _pad0[4];            // C aligns the doubles that follow to 8       offset 28
  F64 df1;                // `double` upstream -- F64 is a double        offset 32
  F64 df2;                //                                             offset 40
  U8 str[10];             // `char str[10]`, and NASA writes exactly 10  offset 48
  U8 _pad1[6];            // C's tail padding: the struct aligns to 8    offset 58
};

// --- config/default_to_lab_msgstruct.h ---------------------------------------------------------
//
// The five payload-free commands. Distinct types on purpose: TO_LAB_ProcessGroundCommand passes
// each one's own sizeof to the length check, which is what makes that check a check.
class TO_LAB_SendHkCmd_t        { CFE_MSG_CommandHeader CommandHeader; };
class TO_LAB_NoopCmd_t          { CFE_MSG_CommandHeader CommandHeader; };
class TO_LAB_ResetCountersCmd_t { CFE_MSG_CommandHeader CommandHeader; };
class TO_LAB_RemoveAllCmd_t     { CFE_MSG_CommandHeader CommandHeader; };
class TO_LAB_SendDataTypesCmd_t { CFE_MSG_CommandHeader CommandHeader; };

// AddPacket: a message id, a quality of service and a buffer limit. **BufLimit is uint8 here and
// uint16 in the TABLE's TO_LAB_Sub_t** -- see to_lab_tbl.HC.
class TO_LAB_AddPacket_Payload_t
{
  U32 Stream;         // CFE_SB_MsgId_t                                  offset 0
  CFE_SB_Qos_t Flags; // 2 bytes                                         offset 4
  U8 BufLimit;        // uint8 -- the ground cannot express above 255    offset 6
  U8 _pad0[1];        // C rounds the struct up to its 4-byte alignment  offset 7
};

class TO_LAB_RemovePacket_Payload_t
{
  U32 Stream;         // CFE_SB_MsgId_t                                  offset 0
};

// Sixteen bytes of destination address, which is one short of the seventeen the global keeps --
// see to_lab_global.HC, where that extra byte is the terminator CFE_SB_MessageStringGet adds.
class TO_LAB_EnableOutput_Payload_t
{
  U8 dest_IP[16];     //                                                 offset 0
};

class TO_LAB_AddPacketCmd_t
{
  CFE_MSG_CommandHeader CommandHeader;   //                              offset 0
  TO_LAB_AddPacket_Payload_t Payload;    // 8 bytes                      offset 8
};

class TO_LAB_RemovePacketCmd_t
{
  CFE_MSG_CommandHeader CommandHeader;   //                              offset 0
  TO_LAB_RemovePacket_Payload_t Payload; // 4 bytes                      offset 8
};

class TO_LAB_EnableOutputCmd_t
{
  CFE_MSG_CommandHeader CommandHeader;   //                              offset 0
  TO_LAB_EnableOutput_Payload_t Payload; // 16 bytes                     offset 8
};

class TO_LAB_HkTlm_t
{
  CFE_MSG_TelemetryHeader TelemetryHeader; //                            offset 0
  TO_LAB_HkTlm_Payload_t Payload;          // 2 bytes                    offset 16
};

class TO_LAB_DataTypesTlm_t
{
  CFE_MSG_TelemetryHeader TelemetryHeader; //                            offset 0
  TO_LAB_DataTypes_Payload_t Payload;      // 64 bytes                   offset 16
};
#endif
