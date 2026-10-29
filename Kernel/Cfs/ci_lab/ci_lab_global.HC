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
// COMMAND INGEST LAB'S GLOBAL STATE -- the 1:1 translation of CI_LAB_GlobalData_t and the
// CI_LAB_Global instance, which NASA declares in fsw/src/ci_lab_app.h and defines in
// fsw/src/ci_lab_app.c.
//
// ### WHY THE INSTANCE IS HERE AND NOT IN ci_lab_app.HC
//
// Same forced deviation as FM, DS and the other seven: HolyC is single pass and the driver
// includes the headers before the sources, so an instance defined in ci_lab_app.HC -- the last
// source gated -- would be undefined at every use in ci_lab_cmds.HC and ci_lab_dispatch.HC,
// which are included first. The C half has no such constraint, so ci_lab_app.c defines it there
// as NASA wrote it, which is also why the oracle must not carry a stand-in for it once
// ci_lab_app.c is gated.
//
// ### THE THREE BOOLS ARE A STATE MACHINE AND ONE OF THEM IS DEAD
//
// SocketConnected is set once by CI_LAB_TaskInit if OS_SocketBind succeeded, and read by
// CI_LAB_AppMain (to decide whether to poll uplink) and by CI_LAB_SendHkCmd (to report it).
//
// Scheduled is FALSE until the ground or the scheduler sends one CI_LAB_READ_UPLINK_MID packet,
// and then **latches TRUE forever** -- CI_LAB_ReadUplinkCmd sets it and nothing clears it. Its
// effect is to stop CI_LAB_AppMain from polling the socket on every pass, handing the pacing to
// the scheduler instead. NASA's comment says so: "Any occurrence of this request will cause CI
// to read ONLY on this request thereafter."
//
// AllowPassthrough is set TRUE by CI_LAB_TaskInit and read by **nothing in this configuration**.
// Its only reader is ci_lab_eds_decode.c, which the build excludes with EDS off. Translated 1:1
// and left dead; it is not a field to invent a use for.
#ifndef CI_LAB_GLOBAL_HC
#define CI_LAB_GLOBAL_HC

// NetBufPtr is `void *` upstream. The port's rule is `void *` -> `U8 *`, and the two routines
// that fill it -- CI_LAB_GetInputBuffer through a `void **` out-parameter, and the NULL stores in
// CI_LAB_ReadUpLink -- are the only writers. CI_LAB_DecodeInputMessage casts it to a
// CFE_SB_Buffer pointer, which in HolyC is a postfix cast at the use site.
class CI_LAB_GlobalData_t
{
  U8 SocketConnected;  // bool                                            offset 0
  U8 Scheduled;        // bool -- latches TRUE, never cleared             offset 1
  U8 AllowPassthrough; // bool -- EDS only, dead here                     offset 2
  U8 _pad0[1];         // C aligns the resource ids that follow           offset 3

  U32 CommandPipe; // CFE_SB_PipeId_t -- the one pipe CI_lab listens on   offset 4
  U32 SocketID;    // osal_id_t -- the uplink datagram socket             offset 8
  U8 _pad1[4];     // C aligns OS_SockAddr_t, whose union holds a pointer offset 12

  OS_SockAddr_t SocketAddress; // 40 bytes                                offset 16

  CI_LAB_HkTlm_t HkTlm; // 28 bytes                                       offset 56
  U8 _pad2[4];          // C aligns the pointer that follows              offset 84

  U8 *NetBufPtr;   // void * upstream -- the in-flight SB ingest buffer   offset 88
  I64 NetBufSize;  // size_t -- MAX_INGEST while NetBufPtr is non-NULL    offset 96
};

CI_LAB_GlobalData_t CI_LAB_Global;
#endif
