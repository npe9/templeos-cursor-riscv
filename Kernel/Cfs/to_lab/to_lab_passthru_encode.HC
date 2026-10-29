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
// TO_LAB'S PASSTHROUGH TELEMETRY ENCODER -- the 1:1 translation of
// fsw/src/to_lab_passthru_encode.c, ONE function and the first of TO_lab's four gated sources.
// This file includes nothing (HolyC limit #13).
//
// `to_lab_eds_encode.c` is the alternative, selected by CFE_EDS_ENABLED. This port builds the
// `else` branch, so this is the encoder that runs -- and it is the mirror image of CI_lab's
// ci_lab_passthru_decode.c: the uplink side hands the socket's bytes to SB without copying, and
// this hands SB's buffer to the socket without copying.
//
// ### IT RETURNS THE POINTER IT WAS GIVEN, AND THE SIZE OUT OF THE HEADER
//
// NASA's comment says it: "This implements an 'encoder' that simply outputs the same pointer that
// was passed in." The only work is reading the datagram length out of the CFE message header, so
// the socket writes exactly the message and not the whole SB buffer.
//
// **THE STATUS IS CFE_MSG_GetSize's, UNFILTERED.** There is no check on it and no default for
// SourceBufferSize beyond the 0 it is initialised to -- so if GetSize ever failed, this would
// hand the caller a non-success status AND a size of zero AND a valid pointer. The caller,
// TO_LAB_forward_telemetry, tests the status and raises TO_LAB_ENCODE_ERR_EID, so the zero is
// never used; naming that is better than assuming it.
//
// ### THE SIGNATURE IS WHY THIS FILE WAS WORTH CHECKING BEFORE TRANSLATING
//
// NASA writes the return type `CFE_Status_t` on its OWN LINE, above the name. That is the shape
// that was once invisible to BOTH check_coverage and check_signatures -- fifteen functions went
// uncounted and neither gate caught the other, because both shared the assumption. The joiner
// handles it now, and it was verified by running check_coverage's own extractor on this file
// before a line of this translation existed, rather than by trusting the comment that says so.
//
// `const void **DestBufferOut` becomes `U8 **`, by the port's rule that `void *` is `U8 *`.

I32 TO_LAB_EncodeOutputMessage(CFE_SB_Buffer *SourceBuffer, U8 **DestBufferOut, I64 *DestSizeOut);

/*
 * --------------------------------------------
 * This implements an "encoder" that simply outputs the same pointer that was passed in.
 * This matches the traditional TO behavior where the "C" struct is passed directly to the socket.
 *
 * The only thing this needs to do get the real size of the output datagram, which should be
 * the size stored in the CFE message header.
 * --------------------------------------------
 */
I32 TO_LAB_EncodeOutputMessage(CFE_SB_Buffer *SourceBuffer, U8 **DestBufferOut, I64 *DestSizeOut)
{
  I32 ResultStatus;
  I64 SourceBufferSize = 0;

  ResultStatus = CFE_MSG_GetSize(&SourceBuffer->Msg, &SourceBufferSize);

  *DestBufferOut = SourceBuffer(U8 *);
  *DestSizeOut = SourceBufferSize;

  return ResultStatus;
}
