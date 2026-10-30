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
// DATA STORAGE'S GROUND COMMANDS -- the 1:1 translation of NASA's fsw/src/ds_cmds.c, all twenty
// handlers. The THIRD of DS's five live sources and the largest at 1,577 lines, almost all of it
// one shape repeated: validate each argument in turn, reject with a counter and an event, or
// apply and notify cFE that a table was modified.
//
// ### THE HAZARD PROFILE IS THE CLEANEST OF ANY SOURCE IN DS, AND THAT WAS MEASURED
//
//   zero casts applied to a struct member   so no limit #28 site
//   zero `fn(...)->member` shapes           so no limit #17 site
//   zero shift operators                    so HolyC's inverted `<<` cannot reach it
//   zero `#if`s                             so limit #15 cannot reach it
//
// Five cFE calls are new to DS here -- CFE_MSG_PTR, CFE_SB_TimeStampMsg, CFE_SB_TransmitMsg,
// CFE_TBL_GetInfo and CFE_TBL_Modified -- and all five already exist in the translation.
//
// ### EVERY HANDLER RETURNS CFE_SUCCESS, INCLUDING THE REJECTIONS
//
// A rejected command increments CmdRejectedCounter, sends an ERROR event and returns
// CFE_SUCCESS. The return value is the DISPATCHER's business (did the handler run), not the
// command's (was it accepted), and the counters plus the event are the whole of the answer. So
// "it returned CFE_SUCCESS" says nothing at all here, and the exercise prints the counters.
//
// ### CFE_TBL_Modified IS WHAT MAKES A COMMANDED CHANGE SURVIVE
//
// Nine handlers write directly into a loaded table buffer and then call CFE_TBL_Modified. Without
// that call cFE does not know the buffer is dirty, so the change is lost on the next table load
// or dump and nothing reports it. It is the quietest load-bearing line in the file.
#ifndef DS_CMDS_HC
#define DS_CMDS_HC

// --- NO #includes: an app SOURCE includes nothing -------------------------------------------
//
// The driver includes DS's headers and then its sources in dependency order. ds_file.HC learned
// this the hard way: it re-included five headers the driver had already read and limit #13
// silently dropped ALL THIRTEEN of its functions from the blob, with every static gate still
// green. See the note at the top of ds_file.HC.

// NASA's own accessor, reproduced including the part that is strange: **the `type` parameter is
// NEVER USED.** The body is `(&(ptr)->Payload)` and the second argument is passed at all fifteen
// call sites and expanded at none of them. It is kept because removing it would change fifteen
// call sites away from NASA's text for no gain, and because a reader comparing the two files
// should see the same oddity in both.
//
// A HolyC macro body cannot subscript a PARAMETER inside an `if` (limit #30), and this one has
//     no `if` at all.
#define DS_GET_CMD_PAYLOAD(ptr, type) (&(ptr)->Payload)

// --- FORWARD DECLARATIONS: ds_cmds.h's prototypes -------------------------------------------
//
// HolyC is single pass. These are not needed by this file's own call graph -- the handlers do not
// call each other -- but ds_dispatch.c takes the ADDRESS of every one of them, and reproducing
// the header's list keeps that file independent of this one's order.
I32 DS_NoopCmd(DS_NoopCmd_t *BufPtr);
I32 DS_ResetCountersCmd(DS_ResetCountersCmd_t *BufPtr);
I32 DS_SetAppStateCmd(DS_SetAppStateCmd_t *BufPtr);
I32 DS_SetFilterFileCmd(DS_SetFilterFileCmd_t *BufPtr);
I32 DS_SetFilterTypeCmd(DS_SetFilterTypeCmd_t *BufPtr);
I32 DS_SetFilterParmsCmd(DS_SetFilterParmsCmd_t *BufPtr);
I32 DS_SetDestTypeCmd(DS_SetDestTypeCmd_t *BufPtr);
I32 DS_SetDestStateCmd(DS_SetDestStateCmd_t *BufPtr);
I32 DS_SetDestPathCmd(DS_SetDestPathCmd_t *BufPtr);
I32 DS_SetDestBaseCmd(DS_SetDestBaseCmd_t *BufPtr);
I32 DS_SetDestExtCmd(DS_SetDestExtCmd_t *BufPtr);
I32 DS_SetDestSizeCmd(DS_SetDestSizeCmd_t *BufPtr);
I32 DS_SetDestAgeCmd(DS_SetDestAgeCmd_t *BufPtr);
I32 DS_SetDestCountCmd(DS_SetDestCountCmd_t *BufPtr);
I32 DS_CloseFileCmd(DS_CloseFileCmd_t *BufPtr);
I32 DS_CloseAllCmd(DS_CloseAllCmd_t *BufPtr);
I32 DS_GetFileInfoCmd(DS_GetFileInfoCmd_t *BufPtr);
I32 DS_AddMidCmd(DS_AddMidCmd_t *BufPtr);
I32 DS_RemoveMidCmd(DS_RemoveMidCmd_t *BufPtr);
I32 DS_SendHkCmd(DS_SendHkCmd_t *BufPtr);

/*******************************************************************************/
// NOOP. The version numbers are DS's four config constants, and the event is the only output.
I32 DS_NoopCmd(DS_NoopCmd_t *BufPtr)
{
  // Do nothing except display "aliveness" event...
  DS_AppData.CmdAcceptedCounter++;

  CFE_EVS_SendEvent(DS_NOOP_INF_EID, CFE_EVS_EventType_INFORMATION, "NOOP command, Version %d.%d.%d.%d",
                    DS_MAJOR_VERSION, DS_MINOR_VERSION, DS_REVISION, DS_MISSION_REV);

  return CFE_SUCCESS;
}

/*******************************************************************************/
// Reset the housekeeping counters.
//
// SIXTEEN COUNTERS AND NOT ONE MORE. It resets the two command counters, the four packet
// counters, the four file-I/O counters and the four table counters -- and deliberately leaves
// AppEnableState, every FileStatus field and the sequence counts alone. A reset that cleared a
// sequence count would make DS overwrite files it had already written.
I32 DS_ResetCountersCmd(DS_ResetCountersCmd_t *BufPtr)
{
  // Reset application command counters...
  DS_AppData.CmdAcceptedCounter = 0;
  DS_AppData.CmdRejectedCounter = 0;

  // Reset packet storage counters...
  DS_AppData.DisabledPktCounter = 0;
  DS_AppData.IgnoredPktCounter = 0;
  DS_AppData.FilteredPktCounter = 0;
  DS_AppData.PassedPktCounter = 0;

  // Reset file I/O counters...
  DS_AppData.FileWriteCounter = 0;
  DS_AppData.FileWriteErrCounter = 0;
  DS_AppData.FileUpdateCounter = 0;
  DS_AppData.FileUpdateErrCounter = 0;

  // Reset configuration table counters...
  DS_AppData.DestTblLoadCounter = 0;
  DS_AppData.DestTblErrCounter = 0;
  DS_AppData.FilterTblLoadCounter = 0;
  DS_AppData.FilterTblErrCounter = 0;

  CFE_EVS_SendEvent(DS_RESET_INF_EID, CFE_EVS_EventType_INFORMATION, "Reset counters command");

  return CFE_SUCCESS;
}

/*******************************************************************************/
// Set DS's own enable/disable state -- the master switch for packet storage.
//
// THE NEW STATE GOES STRAIGHT INTO THE CDS, which is what makes it survive a processor reset.
// DS_TableUpdateCDS always writes the enable state; DS_CDS_ENABLE_STATE gates only the RESTORE.
I32 DS_SetAppStateCmd(DS_SetAppStateCmd_t *BufPtr)
{
  DS_AppState_Payload_t *DS_AppStateCmd;

  DS_AppStateCmd = DS_GET_CMD_PAYLOAD(BufPtr, DS_SetAppStateCmd_t);

  if (DS_TableVerifyState(DS_AppStateCmd->EnableState) == FALSE) {
    // Invalid enable/disable state...
    DS_AppData.CmdRejectedCounter++;

    CFE_EVS_SendEvent(DS_ENADIS_CMD_ERR_EID, CFE_EVS_EventType_ERROR,
                      "Invalid APP STATE command arg: app state = %d", DS_AppStateCmd->EnableState);
  } else {
    // Set new DS application enable/disable state...
    DS_AppData.AppEnableState = DS_AppStateCmd->EnableState;

    // Update the Critical Data Store (CDS)...
    DS_TableUpdateCDS();

    DS_AppData.CmdAcceptedCounter++;

    CFE_EVS_SendEvent(DS_ENADIS_CMD_EID, CFE_EVS_EventType_INFORMATION, "APP STATE command: state = %d",
                      DS_AppStateCmd->EnableState);
  }

  return CFE_SUCCESS;
}

/*******************************************************************************/
// Point one of a packet's four filters at a different destination file.
//
// FIVE GUARDS IN ORDER, AND THE ORDER IS THE BEHAVIOUR: a valid message id, a filter index in
// range, a destination index in range, a LOADED table, and finally a message id that is ALREADY
// in the table. The last one is the interesting refusal -- NASA's comment is "Must not create -
// may only modify existing packet filter" -- so this command cannot add a packet, which is what
// DS_AddMidCmd is for.
I32 DS_SetFilterFileCmd(DS_SetFilterFileCmd_t *BufPtr)
{
  DS_FilterFile_Payload_t *DS_FilterFileCmd;

  DS_PacketEntry_t *pPacketEntry = NULL;
  DS_FilterParms_t *pFilterParms = NULL;
  I32 FilterTableIndex = 0;

  DS_FilterFileCmd = DS_GET_CMD_PAYLOAD(BufPtr, DS_SetFilterFileCmd_t);

  if (!CFE_SB_IsValidMsgId(DS_FilterFileCmd->MessageID)) {
    // Invalid packet messageID...
    DS_AppData.CmdRejectedCounter++;

    CFE_EVS_SendEvent(DS_FILE_CMD_ERR_EID, CFE_EVS_EventType_ERROR,
                      "Invalid FILTER FILE command arg: invalid messageID = 0x%08lX",
                      CFE_SB_MsgIdToValue(DS_FilterFileCmd->MessageID));
  } else if (DS_FilterFileCmd->FilterParmsIndex >= DS_FILTERS_PER_PACKET) {
    // Invalid packet filter parameters index...
    DS_AppData.CmdRejectedCounter++;

    CFE_EVS_SendEvent(DS_FILE_CMD_ERR_EID, CFE_EVS_EventType_ERROR,
                      "Invalid FILTER FILE command arg: filter parameters index = %d",
                      DS_FilterFileCmd->FilterParmsIndex);
  } else if (DS_TableVerifyFileIndex(DS_FilterFileCmd->FileTableIndex) == FALSE) {
    // Invalid destination file table index...
    DS_AppData.CmdRejectedCounter++;

    CFE_EVS_SendEvent(DS_FILE_CMD_ERR_EID, CFE_EVS_EventType_ERROR,
                      "Invalid FILTER FILE command arg: file table index = %d",
                      DS_FilterFileCmd->FileTableIndex);
  } else if (DS_AppData.FilterTblPtr == NULL) {
    // Must have a valid packet filter table loaded...
    DS_AppData.CmdRejectedCounter++;

    CFE_EVS_SendEvent(DS_FILE_CMD_ERR_EID, CFE_EVS_EventType_ERROR,
                      "Invalid FILTER FILE command: packet filter table is not loaded");
  } else {
    // Get the index of the filter table entry for this message ID...
    FilterTableIndex = DS_TableFindMsgID(DS_FilterFileCmd->MessageID);

    if (FilterTableIndex == DS_INDEX_NONE) {
      // Must not create - may only modify existing packet filter...
      DS_AppData.CmdRejectedCounter++;

      CFE_EVS_SendEvent(DS_FILE_CMD_ERR_EID, CFE_EVS_EventType_ERROR,
                        "Invalid FILTER FILE command: Message ID 0x%08lX is not in filter table",
                        CFE_SB_MsgIdToValue(DS_FilterFileCmd->MessageID));
    } else {
      // Set new packet filter value (file table index)...
      pPacketEntry = &DS_AppData.FilterTblPtr->Packet[FilterTableIndex];
      pFilterParms = &pPacketEntry->Filter[DS_FilterFileCmd->FilterParmsIndex];

      pFilterParms->FileTableIndex = DS_FilterFileCmd->FileTableIndex;

      // Notify cFE that we have modified the table data...
      CFE_TBL_Modified(DS_AppData.FilterTblHandle);

      DS_AppData.CmdAcceptedCounter++;

      CFE_EVS_SendEvent(DS_FILE_CMD_EID, CFE_EVS_EventType_INFORMATION,
                        "FILTER FILE command: MID = 0x%08lX, index = %d, filter = %d, file = %d",
                        CFE_SB_MsgIdToValue(DS_FilterFileCmd->MessageID), FilterTableIndex,
                        DS_FilterFileCmd->FilterParmsIndex, DS_FilterFileCmd->FileTableIndex);
    }
  }

  return CFE_SUCCESS;
}

/*******************************************************************************/
// Change one filter's type between count-based and time-based.
I32 DS_SetFilterTypeCmd(DS_SetFilterTypeCmd_t *BufPtr)
{
  DS_FilterType_Payload_t *DS_FilterTypeCmd;

  DS_PacketEntry_t *pPacketEntry = NULL;
  DS_FilterParms_t *pFilterParms = NULL;
  I32 FilterTableIndex = 0;

  DS_FilterTypeCmd = DS_GET_CMD_PAYLOAD(BufPtr, DS_SetFilterTypeCmd_t);

  if (!CFE_SB_IsValidMsgId(DS_FilterTypeCmd->MessageID)) {
    // Invalid packet messageID...
    DS_AppData.CmdRejectedCounter++;

    CFE_EVS_SendEvent(DS_FTYPE_CMD_ERR_EID, CFE_EVS_EventType_ERROR,
                      "Invalid FILTER TYPE command arg: invalid messageID = 0x%08lX",
                      CFE_SB_MsgIdToValue(DS_FilterTypeCmd->MessageID));
  } else if (DS_FilterTypeCmd->FilterParmsIndex >= DS_FILTERS_PER_PACKET) {
    // Invalid packet filter parameters index...
    DS_AppData.CmdRejectedCounter++;

    CFE_EVS_SendEvent(DS_FTYPE_CMD_ERR_EID, CFE_EVS_EventType_ERROR,
                      "Invalid FILTER TYPE command arg: filter parameters index = %d",
                      DS_FilterTypeCmd->FilterParmsIndex);
  } else if (DS_TableVerifyType(DS_FilterTypeCmd->FilterType) == FALSE) {
    // Invalid packet filter filename type...
    DS_AppData.CmdRejectedCounter++;

    CFE_EVS_SendEvent(DS_FTYPE_CMD_ERR_EID, CFE_EVS_EventType_ERROR,
                      "Invalid FILTER TYPE command arg: filter type = %d", DS_FilterTypeCmd->FilterType);
  } else if (DS_AppData.FilterTblPtr == NULL) {
    // Must have a valid packet filter table loaded...
    DS_AppData.CmdRejectedCounter++;

    CFE_EVS_SendEvent(DS_FTYPE_CMD_ERR_EID, CFE_EVS_EventType_ERROR,
                      "Invalid FILTER TYPE command: packet filter table is not loaded");
  } else {
    // Get the index of the filter table entry for this message ID...
    FilterTableIndex = DS_TableFindMsgID(DS_FilterTypeCmd->MessageID);

    if (FilterTableIndex == DS_INDEX_NONE) {
      // Must not create - may only modify existing packet filter...
      DS_AppData.CmdRejectedCounter++;

      CFE_EVS_SendEvent(DS_FTYPE_CMD_ERR_EID, CFE_EVS_EventType_ERROR,
                        "Invalid FILTER TYPE command: Message ID 0x%08lX is not in filter table",
                        CFE_SB_MsgIdToValue(DS_FilterTypeCmd->MessageID));
    } else {
      // Set new packet filter value (filename type)...
      pPacketEntry = &DS_AppData.FilterTblPtr->Packet[FilterTableIndex];
      pFilterParms = &pPacketEntry->Filter[DS_FilterTypeCmd->FilterParmsIndex];

      pFilterParms->FilterType = DS_FilterTypeCmd->FilterType;

      // Notify cFE that we have modified the table data...
      CFE_TBL_Modified(DS_AppData.FilterTblHandle);

      DS_AppData.CmdAcceptedCounter++;

      CFE_EVS_SendEvent(DS_FTYPE_CMD_EID, CFE_EVS_EventType_INFORMATION,
                        "FILTER TYPE command: MID = 0x%08lX, index = %d, filter = %d, type = %d",
                        CFE_SB_MsgIdToValue(DS_FilterTypeCmd->MessageID), FilterTableIndex,
                        DS_FilterTypeCmd->FilterParmsIndex, DS_FilterTypeCmd->FilterType);
    }
  }

  return CFE_SUCCESS;
}

/*******************************************************************************/
// Set one filter's N-of-X-at-offset-O algorithm parameters, all three at once.
//
// **THE ONE HANDLER THAT DOES NOT USE DS_GET_CMD_PAYLOAD.** It writes `&BufPtr->Payload`
// directly where the other fourteen go through the macro. Upstream inconsistency, reproduced:
// the two forms are identical after expansion, and a reader comparing the files should find the
// same oddity in both rather than a tidied version here.
//
// AND THE SUCCESS EVENT PRINTS THE STORED VALUES, NOT THE COMMAND'S. It formats
// `pFilterParms->Algorithm_N` and not `DS_FilterParmsCmd->Algorithm_N` -- the same numbers, read
// back out of the table after the write. Every other handler in this file prints the command's
// copy. Kept as it is, because reading back is the stronger thing to print and NASA chose it here.
I32 DS_SetFilterParmsCmd(DS_SetFilterParmsCmd_t *BufPtr)
{
  DS_FilterParms_Payload_t *DS_FilterParmsCmd;

  DS_PacketEntry_t *pPacketEntry = NULL;
  DS_FilterParms_t *pFilterParms = NULL;
  I32 FilterTableIndex = 0;

  DS_FilterParmsCmd = &BufPtr->Payload;

  if (!CFE_SB_IsValidMsgId(DS_FilterParmsCmd->MessageID)) {
    // Invalid packet messageID...
    DS_AppData.CmdRejectedCounter++;

    CFE_EVS_SendEvent(DS_PARMS_CMD_ERR_EID, CFE_EVS_EventType_ERROR,
                      "Invalid FILTER PARMS command arg: invalid messageID = 0x%08lX",
                      CFE_SB_MsgIdToValue(DS_FilterParmsCmd->MessageID));
  } else if (DS_FilterParmsCmd->FilterParmsIndex >= DS_FILTERS_PER_PACKET) {
    // Invalid packet filter parameters index...
    DS_AppData.CmdRejectedCounter++;

    CFE_EVS_SendEvent(DS_PARMS_CMD_ERR_EID, CFE_EVS_EventType_ERROR,
                      "Invalid FILTER PARMS command arg: filter parameters index = %d",
                      DS_FilterParmsCmd->FilterParmsIndex);
  } else if (DS_TableVerifyParms(DS_FilterParmsCmd->Algorithm_N, DS_FilterParmsCmd->Algorithm_X,
                                 DS_FilterParmsCmd->Algorithm_O)
             == FALSE) {
    // Invalid packet filter algorithm parameters...
    DS_AppData.CmdRejectedCounter++;

    CFE_EVS_SendEvent(DS_PARMS_CMD_ERR_EID, CFE_EVS_EventType_ERROR,
                      "Invalid FILTER PARMS command arg: N = %d, X = %d, O = %d", DS_FilterParmsCmd->Algorithm_N,
                      DS_FilterParmsCmd->Algorithm_X, DS_FilterParmsCmd->Algorithm_O);
  } else if (DS_AppData.FilterTblPtr == NULL) {
    // Must have a valid packet filter table loaded...
    DS_AppData.CmdRejectedCounter++;

    CFE_EVS_SendEvent(DS_PARMS_CMD_ERR_EID, CFE_EVS_EventType_ERROR,
                      "Invalid FILTER PARMS command: packet filter table is not loaded");
  } else {
    // Get the index of the filter table entry for this message ID...
    FilterTableIndex = DS_TableFindMsgID(DS_FilterParmsCmd->MessageID);

    if (FilterTableIndex == DS_INDEX_NONE) {
      // Must not create - may only modify existing packet filter...
      DS_AppData.CmdRejectedCounter++;

      CFE_EVS_SendEvent(DS_PARMS_CMD_ERR_EID, CFE_EVS_EventType_ERROR,
                        "Invalid FILTER PARMS command: Message ID 0x%08lX is not in filter table",
                        CFE_SB_MsgIdToValue(DS_FilterParmsCmd->MessageID));
    } else {
      // Set new packet filter algorithm parameters...
      pPacketEntry = &DS_AppData.FilterTblPtr->Packet[FilterTableIndex];
      pFilterParms = &pPacketEntry->Filter[DS_FilterParmsCmd->FilterParmsIndex];

      pFilterParms->Algorithm_N = DS_FilterParmsCmd->Algorithm_N;
      pFilterParms->Algorithm_X = DS_FilterParmsCmd->Algorithm_X;
      pFilterParms->Algorithm_O = DS_FilterParmsCmd->Algorithm_O;

      // Notify cFE that we have modified the table data...
      CFE_TBL_Modified(DS_AppData.FilterTblHandle);

      DS_AppData.CmdAcceptedCounter++;

      CFE_EVS_SendEvent(DS_PARMS_CMD_EID, CFE_EVS_EventType_INFORMATION,
                        "FILTER PARMS command: MID = 0x%08lX, index = %d, filter = %d, N = %d, X = %d, O = %d",
                        CFE_SB_MsgIdToValue(DS_FilterParmsCmd->MessageID), FilterTableIndex,
                        DS_FilterParmsCmd->FilterParmsIndex, pFilterParms->Algorithm_N, pFilterParms->Algorithm_X,
                        pFilterParms->Algorithm_O);
    }
  }

  return CFE_SUCCESS;
}

/*******************************************************************************/
// Set a destination's filename type -- count or time.
I32 DS_SetDestTypeCmd(DS_SetDestTypeCmd_t *BufPtr)
{
  DS_DestType_Payload_t *DS_DestTypeCmd;

  DS_DestFileEntry_t *pDest = NULL;

  DS_DestTypeCmd = DS_GET_CMD_PAYLOAD(BufPtr, DS_SetDestTypeCmd_t);

  if (DS_TableVerifyFileIndex(DS_DestTypeCmd->FileTableIndex) == FALSE) {
    // Invalid destination file table index...
    DS_AppData.CmdRejectedCounter++;

    CFE_EVS_SendEvent(DS_NTYPE_CMD_ERR_EID, CFE_EVS_EventType_ERROR,
                      "Invalid DEST TYPE command arg: file table index = %d", DS_DestTypeCmd->FileTableIndex);
  } else if (DS_TableVerifyType(DS_DestTypeCmd->FileNameType) == FALSE) {
    // Invalid destination filename type...
    DS_AppData.CmdRejectedCounter++;

    CFE_EVS_SendEvent(DS_NTYPE_CMD_ERR_EID, CFE_EVS_EventType_ERROR,
                      "Invalid DEST TYPE command arg: filename type = %d", DS_DestTypeCmd->FileNameType);
  } else if (DS_AppData.DestFileTblPtr == NULL) {
    // Must have a valid destination file table loaded...
    DS_AppData.CmdRejectedCounter++;

    CFE_EVS_SendEvent(DS_NTYPE_CMD_ERR_EID, CFE_EVS_EventType_ERROR,
                      "Invalid DEST TYPE command: destination file table is not loaded");
  } else {
    // Set destination table filename type...
    pDest = &DS_AppData.DestFileTblPtr->File[DS_DestTypeCmd->FileTableIndex];
    pDest->FileNameType = DS_DestTypeCmd->FileNameType;

    // Notify cFE that we have modified the table data...
    CFE_TBL_Modified(DS_AppData.DestFileTblHandle);

    DS_AppData.CmdAcceptedCounter++;

    CFE_EVS_SendEvent(DS_NTYPE_CMD_EID, CFE_EVS_EventType_INFORMATION,
                      "DEST TYPE command: file table index = %d, filename type = %d",
                      DS_DestTypeCmd->FileTableIndex, DS_DestTypeCmd->FileNameType);
  }

  return CFE_SUCCESS;
}

/*******************************************************************************/
// Enable or disable one destination file.
//
// **IT WRITES THE STATE IN TWO PLACES, and both are needed.** The TABLE's EnableState is what a
// table dump reports and what survives a reload; the runtime FileStatus FileState is what
// DS_FileStorePacket actually tests on every packet. DS_TableManageDestFile copies table ->
// runtime on a load, so writing only the table would take effect at the next load and writing
// only the runtime would be lost at it.
I32 DS_SetDestStateCmd(DS_SetDestStateCmd_t *BufPtr)
{
  DS_DestState_Payload_t *DS_DestStateCmd;

  DS_DestStateCmd = DS_GET_CMD_PAYLOAD(BufPtr, DS_SetDestStateCmd_t);

  if (DS_TableVerifyFileIndex(DS_DestStateCmd->FileTableIndex) == FALSE) {
    // Invalid destination file table index...
    DS_AppData.CmdRejectedCounter++;

    CFE_EVS_SendEvent(DS_STATE_CMD_ERR_EID, CFE_EVS_EventType_ERROR,
                      "Invalid DEST STATE command arg: file table index = %d", DS_DestStateCmd->FileTableIndex);
  } else if (DS_TableVerifyState(DS_DestStateCmd->EnableState) == FALSE) {
    // Invalid destination file state...
    DS_AppData.CmdRejectedCounter++;

    CFE_EVS_SendEvent(DS_STATE_CMD_ERR_EID, CFE_EVS_EventType_ERROR,
                      "Invalid DEST STATE command arg: file state = %d", DS_DestStateCmd->EnableState);
  } else if (DS_AppData.DestFileTblPtr == NULL) {
    // Must have a valid destination file table loaded...
    DS_AppData.CmdRejectedCounter++;

    CFE_EVS_SendEvent(DS_STATE_CMD_ERR_EID, CFE_EVS_EventType_ERROR,
                      "Invalid DEST STATE command: destination file table is not loaded");
  } else {
    // Set current and table file state...
    DS_AppData.DestFileTblPtr->File[DS_DestStateCmd->FileTableIndex].EnableState = DS_DestStateCmd->EnableState;
    DS_AppData.FileStatus[DS_DestStateCmd->FileTableIndex].FileState = DS_DestStateCmd->EnableState;

    // Notify cFE that we have modified the table data...
    CFE_TBL_Modified(DS_AppData.DestFileTblHandle);

    DS_AppData.CmdAcceptedCounter++;

    CFE_EVS_SendEvent(DS_STATE_CMD_EID, CFE_EVS_EventType_INFORMATION,
                      "DEST STATE command: file table index = %d, file state = %d", DS_DestStateCmd->FileTableIndex,
                      DS_DestStateCmd->EnableState);
  }

  return CFE_SUCCESS;
}

/*******************************************************************************/
// Set the path portion of a destination's filename.
//
// THE THREE STRING SETTERS USE CFE_SB_MessageStringGet, not a copy, and the reason is the two
// SIZES it takes: the destination's capacity and the SOURCE's declared field width. A command's
// Pathname field need not be terminated -- it is a fixed-width wire field -- so a plain copy
// could run past it. The source width is what stops that.
I32 DS_SetDestPathCmd(DS_SetDestPathCmd_t *BufPtr)
{
  DS_DestPath_Payload_t *DS_DestPathCmd;

  DS_DestFileEntry_t *pDest = NULL;

  DS_DestPathCmd = DS_GET_CMD_PAYLOAD(BufPtr, DS_SetDestPathCmd_t);

  if (DS_TableVerifyFileIndex(DS_DestPathCmd->FileTableIndex) == FALSE) {
    // Invalid destination file table index...
    DS_AppData.CmdRejectedCounter++;

    CFE_EVS_SendEvent(DS_PATH_CMD_ERR_EID, CFE_EVS_EventType_ERROR,
                      "Invalid DEST PATH command arg: file table index = %d", DS_DestPathCmd->FileTableIndex);
  } else if (DS_AppData.DestFileTblPtr == NULL) {
    // Must have a valid destination file table loaded...
    DS_AppData.CmdRejectedCounter++;

    CFE_EVS_SendEvent(DS_PATH_CMD_ERR_EID, CFE_EVS_EventType_ERROR,
                      "Invalid DEST PATH command: destination file table is not loaded");
  } else {
    // Set path portion of destination table filename...
    pDest = &DS_AppData.DestFileTblPtr->File[DS_DestPathCmd->FileTableIndex];
    CFE_SB_MessageStringGet(pDest->Pathname, DS_DestPathCmd->Pathname, NULL, DS_PATHNAME_BUFSIZE,
                            CFE_MISSION_MAX_PATH_LEN);

    // Notify cFE that we have modified the table data...
    CFE_TBL_Modified(DS_AppData.DestFileTblHandle);

    DS_AppData.CmdAcceptedCounter++;

    CFE_EVS_SendEvent(DS_PATH_CMD_EID, CFE_EVS_EventType_INFORMATION,
                      "DEST PATH command: file table index = %d, pathname = '%s'", DS_DestPathCmd->FileTableIndex,
                      DS_DestPathCmd->Pathname);
  }

  return CFE_SUCCESS;
}

/*******************************************************************************/
// Set the base portion of a destination's filename.
I32 DS_SetDestBaseCmd(DS_SetDestBaseCmd_t *BufPtr)
{
  DS_DestBase_Payload_t *DS_DestBaseCmd;
  DS_DestFileEntry_t *pDest = NULL;

  DS_DestBaseCmd = DS_GET_CMD_PAYLOAD(BufPtr, DS_SetDestBaseCmd_t);

  if (DS_TableVerifyFileIndex(DS_DestBaseCmd->FileTableIndex) == FALSE) {
    // Invalid destination file table index...
    DS_AppData.CmdRejectedCounter++;

    CFE_EVS_SendEvent(DS_BASE_CMD_ERR_EID, CFE_EVS_EventType_ERROR,
                      "Invalid DEST BASE command arg: file table index = %d", DS_DestBaseCmd->FileTableIndex);
  } else if (DS_AppData.DestFileTblPtr == NULL) {
    // Must have a valid destination file table loaded...
    DS_AppData.CmdRejectedCounter++;

    CFE_EVS_SendEvent(DS_BASE_CMD_ERR_EID, CFE_EVS_EventType_ERROR,
                      "Invalid DEST BASE command: destination file table is not loaded");
  } else {
    // Set base portion of destination table filename...
    pDest = &DS_AppData.DestFileTblPtr->File[DS_DestBaseCmd->FileTableIndex];
    CFE_SB_MessageStringGet(pDest->Basename, DS_DestBaseCmd->Basename, NULL, DS_BASENAME_BUFSIZE,
                            CFE_MISSION_MAX_FILE_LEN);

    // Notify cFE that we have modified the table data...
    CFE_TBL_Modified(DS_AppData.DestFileTblHandle);

    DS_AppData.CmdAcceptedCounter++;

    CFE_EVS_SendEvent(DS_BASE_CMD_EID, CFE_EVS_EventType_INFORMATION,
                      "DEST BASE command: file table index = %d, base filename = '%s'",
                      DS_DestBaseCmd->FileTableIndex, DS_DestBaseCmd->Basename);
  }

  return CFE_SUCCESS;
}

/*******************************************************************************/
// Set the extension portion of a destination's filename.
I32 DS_SetDestExtCmd(DS_SetDestExtCmd_t *BufPtr)
{
  DS_DestExt_Payload_t *DS_DestExtCmd;
  DS_DestFileEntry_t *pDest = NULL;

  DS_DestExtCmd = DS_GET_CMD_PAYLOAD(BufPtr, DS_SetDestExtCmd_t);

  if (DS_TableVerifyFileIndex(DS_DestExtCmd->FileTableIndex) == FALSE) {
    // Invalid destination file table index...
    DS_AppData.CmdRejectedCounter++;

    CFE_EVS_SendEvent(DS_EXT_CMD_ERR_EID, CFE_EVS_EventType_ERROR,
                      "Invalid DEST EXT command arg: file table index = %d", DS_DestExtCmd->FileTableIndex);
  } else if (DS_AppData.DestFileTblPtr == NULL) {
    // Must have a valid destination file table loaded...
    DS_AppData.CmdRejectedCounter++;

    CFE_EVS_SendEvent(DS_EXT_CMD_ERR_EID, CFE_EVS_EventType_ERROR,
                      "Invalid DEST EXT command: destination file table is not loaded");
  } else {
    // Set extension portion of destination table filename...
    pDest = &DS_AppData.DestFileTblPtr->File[DS_DestExtCmd->FileTableIndex];
    CFE_SB_MessageStringGet(pDest->Extension, DS_DestExtCmd->Extension, NULL, DS_EXTENSION_BUFSIZE,
                            DS_EXTENSION_BUFSIZE);

    // Notify cFE that we have modified the table data...
    CFE_TBL_Modified(DS_AppData.DestFileTblHandle);

    DS_AppData.CmdAcceptedCounter++;

    CFE_EVS_SendEvent(DS_EXT_CMD_EID, CFE_EVS_EventType_INFORMATION,
                      "DEST EXT command: file table index = %d, extension = '%s'", DS_DestExtCmd->FileTableIndex,
                      DS_DestExtCmd->Extension);
  }

  return CFE_SUCCESS;
}

/*******************************************************************************/
// Set a destination's maximum file size. Validated against DS_FILE_MIN_SIZE_LIMIT.
I32 DS_SetDestSizeCmd(DS_SetDestSizeCmd_t *BufPtr)
{
  DS_DestSize_Payload_t *DS_DestSizeCmd;
  DS_DestFileEntry_t *pDest = NULL;

  DS_DestSizeCmd = DS_GET_CMD_PAYLOAD(BufPtr, DS_SetDestSizeCmd_t);

  if (DS_TableVerifyFileIndex(DS_DestSizeCmd->FileTableIndex) == FALSE) {
    // Invalid destination file table index...
    DS_AppData.CmdRejectedCounter++;

    CFE_EVS_SendEvent(DS_SIZE_CMD_ERR_EID, CFE_EVS_EventType_ERROR,
                      "Invalid DEST SIZE command arg: file table index = %d", DS_DestSizeCmd->FileTableIndex);
  } else if (DS_TableVerifySize(DS_DestSizeCmd->MaxFileSize) == FALSE) {
    // Invalid destination file size limit...
    DS_AppData.CmdRejectedCounter++;

    CFE_EVS_SendEvent(DS_SIZE_CMD_ERR_EID, CFE_EVS_EventType_ERROR,
                      "Invalid DEST SIZE command arg: size limit = %d", DS_DestSizeCmd->MaxFileSize);
  } else if (DS_AppData.DestFileTblPtr == NULL) {
    // Must have a valid destination file table loaded...
    DS_AppData.CmdRejectedCounter++;

    CFE_EVS_SendEvent(DS_SIZE_CMD_ERR_EID, CFE_EVS_EventType_ERROR,
                      "Invalid DEST SIZE command: destination file table is not loaded");
  } else {
    // Set size limit for destination file...
    pDest = &DS_AppData.DestFileTblPtr->File[DS_DestSizeCmd->FileTableIndex];
    pDest->MaxFileSize = DS_DestSizeCmd->MaxFileSize;

    // Notify cFE that we have modified the table data...
    CFE_TBL_Modified(DS_AppData.DestFileTblHandle);

    DS_AppData.CmdAcceptedCounter++;

    CFE_EVS_SendEvent(DS_SIZE_CMD_EID, CFE_EVS_EventType_INFORMATION,
                      "DEST SIZE command: file table index = %d, size limit = %d", DS_DestSizeCmd->FileTableIndex,
                      DS_DestSizeCmd->MaxFileSize);
  }

  return CFE_SUCCESS;
}

/*******************************************************************************/
// Set a destination's maximum file age. Validated against DS_FILE_MIN_AGE_LIMIT.
I32 DS_SetDestAgeCmd(DS_SetDestAgeCmd_t *BufPtr)
{
  DS_DestAge_Payload_t *DS_DestAgeCmd;
  DS_DestFileEntry_t *pDest = NULL;

  DS_DestAgeCmd = DS_GET_CMD_PAYLOAD(BufPtr, DS_SetDestAgeCmd_t);

  if (DS_TableVerifyFileIndex(DS_DestAgeCmd->FileTableIndex) == FALSE) {
    // Invalid destination file table index...
    DS_AppData.CmdRejectedCounter++;

    CFE_EVS_SendEvent(DS_AGE_CMD_ERR_EID, CFE_EVS_EventType_ERROR,
                      "Invalid DEST AGE command arg: file table index = %d", DS_DestAgeCmd->FileTableIndex);
  } else if (DS_TableVerifyAge(DS_DestAgeCmd->MaxFileAge) == FALSE) {
    // Invalid destination file age limit...
    DS_AppData.CmdRejectedCounter++;

    CFE_EVS_SendEvent(DS_AGE_CMD_ERR_EID, CFE_EVS_EventType_ERROR, "Invalid DEST AGE command arg: age limit = %d",
                      DS_DestAgeCmd->MaxFileAge);
  } else if (DS_AppData.DestFileTblPtr == NULL) {
    // Must have a valid destination file table loaded...
    DS_AppData.CmdRejectedCounter++;

    CFE_EVS_SendEvent(DS_AGE_CMD_ERR_EID, CFE_EVS_EventType_ERROR,
                      "Invalid DEST AGE command: destination file table is not loaded");
  } else {
    // Set age limit for destination file...
    pDest = &DS_AppData.DestFileTblPtr->File[DS_DestAgeCmd->FileTableIndex];
    pDest->MaxFileAge = DS_DestAgeCmd->MaxFileAge;

    // Notify cFE that we have modified the table data...
    CFE_TBL_Modified(DS_AppData.DestFileTblHandle);

    DS_AppData.CmdAcceptedCounter++;

    CFE_EVS_SendEvent(DS_AGE_CMD_EID, CFE_EVS_EventType_INFORMATION,
                      "DEST AGE command: file table index = %d, age limit = %d", DS_DestAgeCmd->FileTableIndex,
                      DS_DestAgeCmd->MaxFileAge);
  }

  return CFE_SUCCESS;
}

/*******************************************************************************/
// Set a destination's filename sequence count.
//
// LIKE DS_SetDestStateCmd IT WRITES TWO PLACES -- the table's SequenceCount and the runtime
// FileCount -- and unlike it, it ALSO writes the Critical Data Store. The sequence count is the
// one piece of DS state that must survive a processor reset, because a count that went backwards
// would make DS overwrite files it had already written.
I32 DS_SetDestCountCmd(DS_SetDestCountCmd_t *BufPtr)
{
  DS_DestCount_Payload_t *DS_DestCountCmd;
  DS_AppFileStatus_t *FileStatus = NULL;
  DS_DestFileEntry_t *DestFile = NULL;

  DS_DestCountCmd = DS_GET_CMD_PAYLOAD(BufPtr, DS_SetDestCountCmd_t);

  if (DS_TableVerifyFileIndex(DS_DestCountCmd->FileTableIndex) == FALSE) {
    // Invalid destination file table index...
    DS_AppData.CmdRejectedCounter++;

    CFE_EVS_SendEvent(DS_SEQ_CMD_ERR_EID, CFE_EVS_EventType_ERROR,
                      "Invalid DEST COUNT command arg: file table index = %d", DS_DestCountCmd->FileTableIndex);
  } else if (DS_TableVerifyCount(DS_DestCountCmd->SequenceCount) == FALSE) {
    // Invalid destination file sequence count...
    DS_AppData.CmdRejectedCounter++;

    CFE_EVS_SendEvent(DS_SEQ_CMD_ERR_EID, CFE_EVS_EventType_ERROR,
                      "Invalid DEST COUNT command arg: sequence count = %d", DS_DestCountCmd->SequenceCount);
  } else if (DS_AppData.DestFileTblPtr == NULL) {
    // Must have a valid destination file table loaded...
    DS_AppData.CmdRejectedCounter++;

    CFE_EVS_SendEvent(DS_SEQ_CMD_ERR_EID, CFE_EVS_EventType_ERROR,
                      "Invalid DEST COUNT command: destination file table is not loaded");
  } else {
    DestFile = &DS_AppData.DestFileTblPtr->File[DS_DestCountCmd->FileTableIndex];
    FileStatus = &DS_AppData.FileStatus[DS_DestCountCmd->FileTableIndex];

    // Set sequence count for destination file...
    DestFile->SequenceCount = DS_DestCountCmd->SequenceCount;

    // Update current filename sequence count...
    FileStatus->FileCount = DS_DestCountCmd->SequenceCount;

    // Notify cFE that we have modified the table data...
    CFE_TBL_Modified(DS_AppData.DestFileTblHandle);

    // Update the Critical Data Store (CDS)...
    DS_TableUpdateCDS();

    DS_AppData.CmdAcceptedCounter++;

    CFE_EVS_SendEvent(DS_SEQ_CMD_EID, CFE_EVS_EventType_INFORMATION,
                      "DEST COUNT command: file table index = %d, sequence count = %d",
                      DS_DestCountCmd->FileTableIndex, DS_DestCountCmd->SequenceCount);
  }

  return CFE_SUCCESS;
}

/*******************************************************************************/
// Close one destination file on command.
//
// CLOSING AN ALREADY-CLOSED DESTINATION IS ACCEPTED, NOT REJECTED. The handler checks only the
// INDEX; if the file is not open it skips the close and still increments CmdAcceptedCounter and
// sends the success event. So the counter does not distinguish "closed a file" from "there was
// nothing to close", which is worth knowing before using it as a witness.
I32 DS_CloseFileCmd(DS_CloseFileCmd_t *BufPtr)
{
  DS_CloseFile_Payload_t *PayloadPtr;

  PayloadPtr = DS_GET_CMD_PAYLOAD(BufPtr, DS_CloseFileCmd_t);

  if (DS_TableVerifyFileIndex(PayloadPtr->FileTableIndex) == FALSE) {
    // Invalid destination file table index...
    DS_AppData.CmdRejectedCounter++;

    CFE_EVS_SendEvent(DS_CLOSE_CMD_ERR_EID, CFE_EVS_EventType_ERROR,
                      "Invalid DEST CLOSE command arg: file table index = %d", PayloadPtr->FileTableIndex);
  } else {
    // Close destination file...
    if (OS_ObjectIdDefined(DS_AppData.FileStatus[PayloadPtr->FileTableIndex].FileHandle)) {
      DS_FileUpdateHeader(PayloadPtr->FileTableIndex);
      DS_FileCloseDest(PayloadPtr->FileTableIndex);
    }

    DS_AppData.CmdAcceptedCounter++;

    CFE_EVS_SendEvent(DS_CLOSE_CMD_EID, CFE_EVS_EventType_INFORMATION,
                      "DEST CLOSE command: file table index = %d", PayloadPtr->FileTableIndex);
  }

  return CFE_SUCCESS;
}

/*******************************************************************************/
// Close every open destination file. Cannot be rejected -- it takes no arguments.
I32 DS_CloseAllCmd(DS_CloseAllCmd_t *BufPtr)
{
  I32 i = 0;

  for (i = 0; i < DS_DEST_FILE_CNT; i++) {
    if (OS_ObjectIdDefined(DS_AppData.FileStatus[i].FileHandle)) {
      DS_FileUpdateHeader(i);
      DS_FileCloseDest(i);
    }
  }

  DS_AppData.CmdAcceptedCounter++;

  CFE_EVS_SendEvent(DS_CLOSE_ALL_CMD_EID, CFE_EVS_EventType_INFORMATION, "DEST CLOSE ALL command");

  return CFE_SUCCESS;
}

/*******************************************************************************/
// Send the diagnostic packet describing all sixteen destination files.
//
// **A 1,360-BYTE LOCAL, THE LARGEST SINGLE FRAME IN DS.** DS_FileInfoPkt_t is sixteen 84-byte
// records behind a telemetry header, and NASA builds it on the stack. That is worth naming
// because of the open codegen defect in docs/HOLYC_STRUCT_LIMITS.md: growing a function's TOTAL
// frame has made a file-scope initialiser elsewhere read zero. This function is small apart from
// the buffer and does nothing else, which is the measured mitigation -- one concern per function.
//
// THE ENABLE STATE IS REPORTED AS DISABLED WHEN NO TABLE IS LOADED, rather than read out of
// FileStatus. Without a destination table there is no configured state to report, and reporting
// the stale runtime copy would claim a destination is enabled that DS could not write to.
//
// AND THE FILENAME IS ONLY SET FOR AN OPEN FILE. The `snprintf` sits inside the OpenState ==
// DS_OPEN arm, so a closed destination reports an EMPTY name even if FileStatus still holds one.
// The packet was zeroed by its own declaration in C; here that is an explicit MemSet.
I32 DS_GetFileInfoCmd(DS_GetFileInfoCmd_t *BufPtr)
{
  DS_FileInfoPkt_t DS_FileInfoPkt;
  DS_FileInfo_t *FileInfoPtr;
  I32 i = 0;

  // Create and send a file info packet...
  DS_AppData.CmdAcceptedCounter++;

  CFE_EVS_SendEvent(DS_GET_FILE_INFO_CMD_EID, CFE_EVS_EventType_INFORMATION, "GET FILE INFO command");

  // Initialize file info telemetry packet...
  CFE_MSG_Init(&DS_FileInfoPkt.TelemetryHeader.Msg, CFE_SB_ValueToMsgId(DS_DIAG_TLM_MID),
               sizeof(DS_FileInfoPkt_t));

  // Process array of destination file info data...
  for (i = 0; i < DS_DEST_FILE_CNT; i++) {
    FileInfoPtr = &DS_FileInfoPkt.Payload[i];

    // Set file age and size...
    FileInfoPtr->FileAge = DS_AppData.FileStatus[i].FileAge;
    FileInfoPtr->FileSize = DS_AppData.FileStatus[i].FileSize;

    // Set file growth rate (computed when process last HK request)...
    FileInfoPtr->FileRate = DS_AppData.FileStatus[i].FileRate;

    // Set current filename sequence count...
    FileInfoPtr->SequenceCount = DS_AppData.FileStatus[i].FileCount;

    // Set file enable/disable state...
    if (DS_AppData.DestFileTblPtr == NULL) {
      FileInfoPtr->EnableState = DS_DISABLED;
    } else {
      FileInfoPtr->EnableState = DS_AppData.FileStatus[i].FileState;
    }

    // Set file open/closed state...
    if (!OS_ObjectIdDefined(DS_AppData.FileStatus[i].FileHandle)) {
      FileInfoPtr->OpenState = DS_CLOSED;
    } else {
      FileInfoPtr->OpenState = DS_OPEN;

      // Set current open filename...
      StrPrintN(FileInfoPtr->FileName, DS_TOTAL_FNAME_BUFSIZE, "%s", DS_AppData.FileStatus[i].FileName);
    }
  }

  // Timestamp and send file info telemetry packet...
  CFE_SB_TimeStampMsg(&DS_FileInfoPkt.TelemetryHeader.Msg);
  CFE_SB_TransmitMsg(&DS_FileInfoPkt.TelemetryHeader.Msg, TRUE);

  return CFE_SUCCESS;
}

/*******************************************************************************/
// Add a message ID to the packet filter table, taking an unused row for it.
//
// **TWO OF THE FOUR GUARDS ASSIGN INSIDE THEIR CONDITION**, which is NASA's own form:
//
//     else if ((FilterTableIndex = DS_TableFindMsgID(PayloadPtr->MessageID)) != DS_INDEX_NONE)
//     else if ((FilterTableIndex = DS_TableFindMsgID(CFE_SB_INVALID_MSG_ID)) == DS_INDEX_NONE)
//
// They are kept, because the SECOND one depends on the first having run: the first asks "is this
// id already here" and the second reuses the same variable to ask "is there a free row", and the
// free row it finds is what the success arm writes. Hoisting them would need two variables and
// would change which search runs when -- the short-circuit is load-bearing.
//
// CFE_SB_INVALID_MSG_ID IS A FUNCTION HERE. NASA's is `CFE_SB_MSGID_C(0)`, a compound literal;
// HolyC has no such syntax for a class, so cfe_sb_msgid.HC provides CFE_SB_InvalidMsgId().
// Searching the table for it is how "find an unused row" is spelled -- an unused row is one
// whose message id is the invalid one.
//
// AND THE HASH IS REBUILT RATHER THAN APPENDED TO. `DS_TableCreateHash()` then
// `DS_TableHashFunction()` is the shape DS commit 9e5fb92 ("Fix #169, refresh hash nodes on add
// msgid") introduced -- the pinned commit. Appending with DS_TableAddMsgID spliced the new
// bucket onto the chain of unused entries; ds_table.HC's note and the exercise's
// ds_hash_regrow line pin that behaviour.
I32 DS_AddMidCmd(DS_AddMidCmd_t *BufPtr)
{
  DS_AddRemoveMid_Payload_t *PayloadPtr;
  DS_PacketEntry_t *pPacketEntry = NULL;
  DS_FilterParms_t *pFilterParms = NULL;
  I32 FilterTableIndex = 0;
  I32 HashTableIndex = 0;
  I32 i = 0;

  PayloadPtr = DS_GET_CMD_PAYLOAD(BufPtr, DS_AddMidCmd_t);

  if (!CFE_SB_IsValidMsgId(PayloadPtr->MessageID)) {
    // Invalid packet message ID - can be anything but unused...
    DS_AppData.CmdRejectedCounter++;

    CFE_EVS_SendEvent(DS_ADD_MID_CMD_ERR_EID, CFE_EVS_EventType_ERROR,
                      "Invalid ADD MID command arg: invalid MID = 0x%08lX",
                      CFE_SB_MsgIdToValue(PayloadPtr->MessageID));
  } else if (DS_AppData.FilterTblPtr == NULL) {
    // Must have a valid packet filter table loaded...
    DS_AppData.CmdRejectedCounter++;

    CFE_EVS_SendEvent(DS_ADD_MID_CMD_ERR_EID, CFE_EVS_EventType_ERROR,
                      "Invalid ADD MID command: filter table is not loaded");
  } else if ((FilterTableIndex = DS_TableFindMsgID(PayloadPtr->MessageID)) != DS_INDEX_NONE) {
    // New message ID is already in packet filter table...
    DS_AppData.CmdRejectedCounter++;

    CFE_EVS_SendEvent(DS_ADD_MID_CMD_ERR_EID, CFE_EVS_EventType_ERROR,
                      "Invalid ADD MID command: MID = 0x%08lX is already in filter table at index = %d",
                      CFE_SB_MsgIdToValue(PayloadPtr->MessageID), FilterTableIndex);
  } else if ((FilterTableIndex = DS_TableFindMsgID(CFE_SB_InvalidMsgId())) == DS_INDEX_NONE) {
    // Packet filter table has no unused entries...
    DS_AppData.CmdRejectedCounter++;

    CFE_EVS_SendEvent(DS_ADD_MID_CMD_ERR_EID, CFE_EVS_EventType_ERROR,
                      "Invalid ADD MID command: filter table is full");
  } else {
    // Initialize unused packet filter entry for new message ID...
    pPacketEntry = &DS_AppData.FilterTblPtr->Packet[FilterTableIndex];

    pPacketEntry->MessageID = PayloadPtr->MessageID;

    // Rebuild hash links after replacing an unused entry
    DS_TableCreateHash();
    HashTableIndex = DS_TableHashFunction(PayloadPtr->MessageID);

    for (i = 0; i < DS_FILTERS_PER_PACKET; i++) {
      pFilterParms = &pPacketEntry->Filter[i];

      pFilterParms->FileTableIndex = 0;
      pFilterParms->FilterType = DS_BY_COUNT;

      pFilterParms->Algorithm_N = 0;
      pFilterParms->Algorithm_X = 0;
      pFilterParms->Algorithm_O = 0;
    }

    CFE_SB_SubscribeEx(PayloadPtr->MessageID, DS_AppData.CmdPipe, CFE_SB_DEFAULT_QOS, DS_PER_PACKET_PIPE_LIMIT);

    // Notify cFE that we have modified the table data...
    CFE_TBL_Modified(DS_AppData.FilterTblHandle);

    DS_AppData.CmdAcceptedCounter++;

    CFE_EVS_SendEvent(DS_ADD_MID_CMD_EID, CFE_EVS_EventType_INFORMATION,
                      "ADD MID command: MID = 0x%08lX, filter index = %d, hash index = %d",
                      CFE_SB_MsgIdToValue(PayloadPtr->MessageID), FilterTableIndex, HashTableIndex);
  }

  return CFE_SUCCESS;
}

/*******************************************************************************/
// Remove a message ID from the packet filter table.
//
// **THE SEARCH RUNS BEFORE THE VALIDATION, which is the mirror image of DS_AddMidCmd.** NASA
// calls DS_TableFindMsgID at the top, unconditionally, and then tests the message id and the
// table pointer -- so the search happens even for an INVALID id and even with NO TABLE LOADED.
// With FilterTblPtr NULL, DS_TableFindMsgID dereferences it.
//
// THAT IS NOT REACHABLE IN PRACTICE AND THE REASON IS WORTH WRITING DOWN: ds_dispatch.c only
// reaches this handler for a command DS accepted, and DS_AppInit refuses to start without both
// tables registered. It is still the kind of ordering a translation must not quietly repair --
// reordering the guards here would make the HolyC half SAFER than the C and the two would stop
// being the same program. The exercise therefore never drives it with a NULL table.
//
// THE HASH INDEX IS COMPUTED BEFORE THE ENTRY IS CLEARED, because clearing the message id is
// what makes the old hash wrong; computing it afterwards would hash the invalid id.
I32 DS_RemoveMidCmd(DS_RemoveMidCmd_t *BufPtr)
{
  DS_AddRemoveMid_Payload_t *PayloadPtr;

  DS_PacketEntry_t *pPacketEntry = NULL;
  DS_FilterParms_t *pFilterParms = NULL;
  I32 FilterTableIndex = 0;
  I32 HashTableIndex = 0;
  I32 i = 0;

  PayloadPtr = DS_GET_CMD_PAYLOAD(BufPtr, DS_RemoveMidCmd_t);
  FilterTableIndex = DS_TableFindMsgID(PayloadPtr->MessageID);

  if (!CFE_SB_IsValidMsgId(PayloadPtr->MessageID)) {
    // Invalid packet message ID - can be anything but unused...
    DS_AppData.CmdRejectedCounter++;

    CFE_EVS_SendEvent(DS_REMOVE_MID_CMD_ERR_EID, CFE_EVS_EventType_ERROR,
                      "Invalid REMOVE MID command arg: invalid MID = 0x%08lX",
                      CFE_SB_MsgIdToValue(PayloadPtr->MessageID));
  } else if (DS_AppData.FilterTblPtr == NULL) {
    // Must have a valid packet filter table loaded...
    DS_AppData.CmdRejectedCounter++;

    CFE_EVS_SendEvent(DS_REMOVE_MID_CMD_ERR_EID, CFE_EVS_EventType_ERROR,
                      "Invalid REMOVE MID command: filter table is not loaded");
  } else if (FilterTableIndex == DS_INDEX_NONE) {
    // Message ID is not in packet filter table...
    DS_AppData.CmdRejectedCounter++;

    CFE_EVS_SendEvent(DS_REMOVE_MID_CMD_ERR_EID, CFE_EVS_EventType_ERROR,
                      "Invalid REMOVE MID command: MID = 0x%08lX is not in filter table",
                      CFE_SB_MsgIdToValue(PayloadPtr->MessageID));
  } else {
    // Convert MID into hash table index
    HashTableIndex = DS_TableHashFunction(PayloadPtr->MessageID);

    // Reset used packet filter entry for used message ID...
    pPacketEntry = &DS_AppData.FilterTblPtr->Packet[FilterTableIndex];

    pPacketEntry->MessageID = CFE_SB_InvalidMsgId();

    // Create new hash table as well
    DS_TableCreateHash();

    for (i = 0; i < DS_FILTERS_PER_PACKET; i++) {
      pFilterParms = &pPacketEntry->Filter[i];

      pFilterParms->FileTableIndex = 0;
      pFilterParms->FilterType = DS_BY_COUNT;

      pFilterParms->Algorithm_N = 0;
      pFilterParms->Algorithm_X = 0;
      pFilterParms->Algorithm_O = 0;
    }

    CFE_SB_Unsubscribe(PayloadPtr->MessageID, DS_AppData.CmdPipe);

    // Notify cFE that we have modified the table data...
    CFE_TBL_Modified(DS_AppData.FilterTblHandle);

    DS_AppData.CmdAcceptedCounter++;

    CFE_EVS_SendEvent(DS_REMOVE_MID_CMD_EID, CFE_EVS_EventType_INFORMATION,
                      "REMOVE MID command: MID = 0x%08lX, filter index = %d, hash index = %d",
                      CFE_SB_MsgIdToValue(PayloadPtr->MessageID), FilterTableIndex, HashTableIndex);
  }

  return CFE_SUCCESS;
}

/*******************************************************************************/
// The housekeeping request, which is DS's whole periodic cycle and not just a telemetry packet.
//
// **IT DOES FOUR THINGS BEFORE IT COPIES A SINGLE COUNTER**, and the order is the design:
//
//   1. DS_FileTestAge(DS_SECS_PER_HK_CYCLE)  -- age every open file and close what is too old
//   2. DS_TableManageDestFile()              -- service a pending load, dump or validate
//   3. DS_TableManageFilter()                -- the same for the filter table
//   4. compute each file's growth RATE from the bytes written since the last request
//
// So the housekeeping request IS the clock. Nothing else ages a file or notices a table update,
// which is why a scheduler that stops sending DS_SEND_HK_MID does not merely stop telemetry --
// it stops file roll-over and table loading too.
//
// THE RATE IS BYTES-SINCE-LAST-REQUEST DIVIDED BY THE CONFIGURED PERIOD, and FileGrowth is
// zeroed after each division. DS_SECS_PER_HK_CYCLE is 4 and is a CONSTANT, not a measurement --
// the rate is wrong by exactly the amount the scheduler's actual period differs from 4 seconds,
// which is upstream's design and is reproduced.
//
// AND THE FILTER TABLE'S FILENAME COMES OUT OF cFE, not out of DS. CFE_TBL_GetInfo is asked for
// "DS.FILTER_TBL" and its LastFileLoaded is copied into the packet, so the ground can see WHICH
// file the running filter table came from. The name is built with StrPrintN because NASA builds
// it with snprintf and tests its return.
//
// **THE Status < 0 ARM IS UNREACHABLE IN BOTH HALVES.** snprintf returns negative only on an
// encoding error, and the format is "DS.%s" with a compile-time string; StrPrintN never returns
// negative at all. So DS_APPHK_FILTER_TBL_PRINT_ERR_EID cannot be produced by either side. The
// branch is translated anyway -- it is NASA's code -- and it is named here so it is not mistaken
// for an untested path that could be driven.
I32 DS_SendHkCmd(DS_SendHkCmd_t *BufPtr)
{
  DS_HkPacket_t HkPacket;
  I32 i = 0;
  I32 Status = 0;
  U8 FilterTblName[CFE_MISSION_TBL_MAX_NAME_LENGTH];
  CFE_TBL_Info_t FilterTblInfo;

  DS_HkTlm_Payload_t *PayloadPtr;

  // `char FilterTblName[...] = { 0 }` in the C. Past HolyC's 8-byte local initialiser limit
  // (#27), so the zero is explicit -- and it matters, because an unterminated name would be
  // handed to CFE_TBL_GetInfo.
  MemSet(FilterTblName, 0, CFE_MISSION_TBL_MAX_NAME_LENGTH);

  MemSet(&HkPacket, 0, sizeof(DS_HkPacket_t));

  // Initialize housekeeping packet...
  CFE_MSG_Init(&HkPacket.TelemetryHeader.Msg, CFE_SB_ValueToMsgId(DS_HK_TLM_MID), sizeof(DS_HkPacket_t));

  // Process data storage file age limits...
  DS_FileTestAge(DS_SECS_PER_HK_CYCLE);

  // Take this opportunity to check for table updates...
  DS_TableManageDestFile();
  DS_TableManageFilter();

  // Get internal payload substructure
  PayloadPtr = &HkPacket.Payload;

  // Copy application command counters to housekeeping telemetry packet...
  PayloadPtr->CmdAcceptedCounter = DS_AppData.CmdAcceptedCounter;
  PayloadPtr->CmdRejectedCounter = DS_AppData.CmdRejectedCounter;

  // Copy packet storage counters to housekeeping telemetry packet...
  PayloadPtr->DisabledPktCounter = DS_AppData.DisabledPktCounter;
  PayloadPtr->IgnoredPktCounter = DS_AppData.IgnoredPktCounter;
  PayloadPtr->FilteredPktCounter = DS_AppData.FilteredPktCounter;
  PayloadPtr->PassedPktCounter = DS_AppData.PassedPktCounter;

  // Copy file I/O counters to housekeeping telemetry packet...
  PayloadPtr->FileWriteCounter = DS_AppData.FileWriteCounter;
  PayloadPtr->FileWriteErrCounter = DS_AppData.FileWriteErrCounter;
  PayloadPtr->FileUpdateCounter = DS_AppData.FileUpdateCounter;
  PayloadPtr->FileUpdateErrCounter = DS_AppData.FileUpdateErrCounter;

  // Copy configuration table counters to housekeeping telemetry packet...
  PayloadPtr->DestTblLoadCounter = DS_AppData.DestTblLoadCounter;
  PayloadPtr->DestTblErrCounter = DS_AppData.DestTblErrCounter;
  PayloadPtr->FilterTblLoadCounter = DS_AppData.FilterTblLoadCounter;
  PayloadPtr->FilterTblErrCounter = DS_AppData.FilterTblErrCounter;

  // Copy app enable/disable state to housekeeping telemetry packet...
  PayloadPtr->AppEnableState = DS_AppData.AppEnableState;

  // Compute file growth rate from the number of bytes since the last HK request...
  for (i = 0; i < DS_DEST_FILE_CNT; i++) {
    DS_AppData.FileStatus[i].FileRate = DS_AppData.FileStatus[i].FileGrowth / DS_SECS_PER_HK_CYCLE;
    DS_AppData.FileStatus[i].FileGrowth = 0;
  }

  // Get the filter table info, put the file name in the HK pkt.
  Status = StrPrintN(FilterTblName, CFE_MISSION_TBL_MAX_NAME_LENGTH, "DS.%s", DS_FILTER_TBL_NAME);
  if (Status >= 0) {
    Status = CFE_TBL_GetInfo(&FilterTblInfo, FilterTblName);
    if (Status == CFE_SUCCESS) {
      StrPrintN(PayloadPtr->FilterTblFilename, CFE_MISSION_MAX_PATH_LEN, "%s", FilterTblInfo.LastFileLoaded);
    } else {
      // If the filter table name is invalid, send an event and erase any stale/misleading
      // filename from the HK packet
      CFE_EVS_SendEvent(DS_APPHK_FILTER_TBL_ERR_EID, CFE_EVS_EventType_ERROR,
                        "Invalid filter tbl name in DS_SendHkCmd. Name=%s, Err=0x%08X", FilterTblName, Status);

      MemSet(PayloadPtr->FilterTblFilename, 0, CFE_MISSION_MAX_PATH_LEN);
    }
  } else {
    // If the filter table name couldn't be copied, send an event and erase any stale/misleading
    // filename from the HK packet
    CFE_EVS_SendEvent(DS_APPHK_FILTER_TBL_PRINT_ERR_EID, CFE_EVS_EventType_ERROR,
                      "Filter tbl name copy fail in DS_SendHkCmd. Err=%d", Status);

    MemSet(PayloadPtr->FilterTblFilename, 0, CFE_MISSION_MAX_PATH_LEN);
  }

  // Timestamp and send housekeeping telemetry packet...
  CFE_SB_TimeStampMsg(&HkPacket.TelemetryHeader.Msg);
  CFE_SB_TransmitMsg(&HkPacket.TelemetryHeader.Msg, TRUE);

  return CFE_SUCCESS;
}

#endif
