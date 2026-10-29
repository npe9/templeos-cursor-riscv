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
// COMMAND INGEST LAB'S MESSAGE TYPES -- the 1:1 translation of config/default_ci_lab_msgdefs.h
// and config/default_ci_lab_msgstruct.h.
//
// This is the smallest message set in the port: one payload and five message classes, four of
// which are header-only. The four empty commands are not interchangeable even though they have
// identical layouts -- CI_LAB_ProcessGroundCommand passes each of sizeof(CI_LAB_NoopCmd_t) and
// sizeof(CI_LAB_ResetCountersCmd_t) to CI_LAB_VerifyCmdLength, so the distinct names are what
// make that length check a length check and not a tautology. NASA's own comment says they
// "reserve" a unique type to keep a consistent handler pattern.
//
// Layout: CFE_MSG_CommandHeader is 8 bytes and CFE_MSG_TelemetryHeader is 16, both 1-aligned
// upstream, and both sizes are already 8-aligned, so no padding is needed in front of a payload.
// CI_LAB_HkTlm_Payload_t is four U8s then two U32s, so C puts the U32s at offset 4 with no gap
// and the payload is 12 bytes at alignment 4. check_padding verifies all of it against NASA.
#ifndef CI_LAB_MSG_HC
#define CI_LAB_MSG_HC

// --- config/default_ci_lab_msgdefs.h -----------------------------------------------------------
//
// The housekeeping payload. CommandCounter and CommandErrorCounter are U8 and WRAP at 256 with
// no saturation -- CI_LAB_VerifyCmdLength and the two error arms of CI_LAB_TaskPipe increment
// CommandErrorCounter directly, so a long run of bad packets rolls it over silently. That is
// upstream behaviour the exercise drives deliberately.
//
// EnableChecksums is written by nothing in CI_lab. It is zero from the memset in
// CI_LAB_TaskInit, reported in every HK packet, and has no command that sets it -- dead in this
// configuration and in NASA's.
class CI_LAB_HkTlm_Payload_t
{
  U8 CommandCounter;      //                                             offset 0
  U8 CommandErrorCounter; //                                             offset 1
  U8 EnableChecksums;     // never written by CI_lab                     offset 2
  U8 SocketConnected;     // copied from the global by CI_LAB_SendHkCmd  offset 3
  U32 IngestPackets;      //                                             offset 4
  U32 IngestErrors;       //                                             offset 8
};

// --- config/default_ci_lab_msgstruct.h ---------------------------------------------------------
//
// The four payload-free commands. Distinct types on purpose; see the note above.
class CI_LAB_NoopCmd_t          { CFE_MSG_CommandHeader CommandHeader; };
class CI_LAB_ResetCountersCmd_t { CFE_MSG_CommandHeader CommandHeader; };
class CI_LAB_SendHkCmd_t        { CFE_MSG_CommandHeader CommandHeader; };
class CI_LAB_ReadUplinkCmd_t    { CFE_MSG_CommandHeader CommandHeader; };

class CI_LAB_HkTlm_t
{
  CFE_MSG_TelemetryHeader TelemetryHeader; //                            offset 0
  CI_LAB_HkTlm_Payload_t Payload;          // 12 bytes                   offset 16
};
#endif
