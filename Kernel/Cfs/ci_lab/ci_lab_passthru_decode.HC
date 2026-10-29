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
// CI_LAB'S PASSTHROUGH UPLINK DECODER -- the 1:1 translation of fsw/src/ci_lab_passthru_decode.c,
// the first of CI_lab's four gated sources. Two functions. This file includes nothing, like every
// other translated app source in this port: a source that re-includes a header the driver has
// already read trips HolyC limit #13, which discards the rest of the file and silently removes
// its functions from the blob, visible only to cfs-inblob.
//
// `ci_lab_eds_decode.c` is the alternative, selected by CFE_EDS_ENABLED. This port builds the
// `else` branch -- module_deps.py's cmake_configuration_excludes records that choice -- so this
// is the decoder that runs, and it is the reason CI_LAB_INGEST_INF_EID is never sent here.
//
// ### "PASSTHROUGH" MEANS THERE IS NO INTERMEDIATE BUFFER AT ALL
//
// In this configuration the bytes arriving on the UDP socket are already a CCSDS message, so
// CI_LAB_GetInputBuffer hands the caller an SB buffer DIRECTLY and OS_SocketRecvFrom writes the
// network bytes into it. CI_LAB_DecodeInputMessage then does not copy anything: it reinterprets
// the very buffer it was given as a CFE_SB_Buffer and returns that same address. NASA's comment
// says the point is to reduce copying.
//
// The consequence worth naming: on success CI_LAB_ReadUpLink sets CI_LAB_Global.NetBufPtr to NULL
// *because the buffer now belongs to SB*, which has taken it in CFE_SB_TransmitBuffer. On failure
// it keeps the pointer and reuses the same buffer next time around -- so the allocation is NOT
// leaked on an ingest error, and a translation that cleared the pointer unconditionally would leak
// one SB buffer per bad packet while printing exactly the same event text.
//
// ### THE LENGTH CHECK IS TWO CHECKS, AND BOTH RAISE THE SAME EVENT ID
//
// First the network byte COUNT must be at least a command header, then the size declared INSIDE
// the message header must not exceed the byte count. Both failures raise
// CI_LAB_INGEST_LEN_ERR_EID with different text, so the event id alone cannot tell them apart --
// the exercise drives each separately and reads the text, not the id.
//
// ### SIGNEDNESS
//
// SourceSize is `size_t` upstream and is compared against `sizeof` (also unsigned) and against
// CFE_MSG_Size_t (ditto). Here all three are I64 and the comparison is signed. Every value that
// reaches it is a byte count the caller got from OS_SocketRecvFrom's positive return, so the two
// halves agree -- but a NEGATIVE SourceSize would take the `else` arm in C (huge unsigned) and
// the `if` arm here, which is why the caller's `OsStatus > 0` guard is load-bearing and not
// decoration.

I32 CI_LAB_GetInputBuffer(U8 **BufferOut, I64 *SizeOut);
I32 CI_LAB_DecodeInputMessage(U8 *SourceBuffer, I64 SourceSize, CFE_SB_Buffer **DestBufferOut);

/*
 * ---------------------------------------
 * In a "passthrough" configuration - the data from the network
 * is expected to be a direct instance of the CFE_MSG_Message_t base,
 * and thus something can be sent directly to SB.
 *
 * Instead of using an intermediate buffer, just get a buffer from
 * SB and put it directly in there.  This reduces copying.
 * ---------------------------------------
 */
I32 CI_LAB_GetInputBuffer(U8 **BufferOut, I64 *SizeOut)
{
  CFE_SB_Buffer *IngestBuffer;
  I64 IngestSize = CI_LAB_PLATFORM_MAX_INGEST; // `const size_t` upstream

  IngestBuffer = CFE_SB_AllocateMessageBuffer(IngestSize);
  if (IngestBuffer == NULL) {
    *BufferOut = NULL;
    *SizeOut = 0;

    CFE_EVS_SendEvent(CI_LAB_INGEST_ALLOC_ERR_EID, CFE_EVS_EventType_ERROR, "CI_LAB: buffer allocation failed\n");

    return CFE_SB_BUF_ALOC_ERR;
  }

  *BufferOut = IngestBuffer(U8 *);
  *SizeOut = IngestSize;

  return CFE_SUCCESS;
}

/*
 * ---------------------------------------
 * In a "passthrough" configuration - the data from the network
 * is expected to be a direct instance of the CFE_MSG_Message_t base,
 * and thus something can be sent directly to SB.
 *
 * This just does a simple sanity check on the message size.  But
 * otherwise, the source buffer is used directly as the output buffer.
 * ---------------------------------------
 */
I32 CI_LAB_DecodeInputMessage(U8 *SourceBuffer, I64 SourceSize, CFE_SB_Buffer **DestBufferOut)
{
  CFE_SB_Buffer *MsgBufPtr;
  I64 MsgSize;
  I32 Status;

  if (SourceSize < sizeof(CFE_MSG_CommandHeader)) {
    MsgBufPtr = NULL;
    Status = CFE_STATUS_WRONG_MSG_LENGTH;

    CFE_EVS_SendEvent(CI_LAB_INGEST_LEN_ERR_EID, CFE_EVS_EventType_ERROR,
                      "CI: cmd dropped, bad packet length=%lu\n", SourceSize);
  } else {
    MsgBufPtr = SourceBuffer(CFE_SB_Buffer *);
    MsgSize = 0;

    /* Check the size from within the header itself, compare against network buffer size */
    Status = CFE_MSG_GetSize(&MsgBufPtr->Msg, &MsgSize);

    if (Status == CFE_SUCCESS && MsgSize > SourceSize) {
      Status = CFE_STATUS_WRONG_MSG_LENGTH;

      CFE_EVS_SendEvent(CI_LAB_INGEST_LEN_ERR_EID, CFE_EVS_EventType_ERROR,
                        "CI: cmd dropped - length mismatch, %lu (hdr) / %lu (packet)\n", MsgSize, SourceSize);
    }
  }

  *DestBufferOut = MsgBufPtr;

  return Status;
}
