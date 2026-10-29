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
// DATA STORAGE'S DISPATCHER -- the 1:1 translation of NASA's fsw/src/ds_dispatch.c, all
// twenty-three functions. The FOURTH of DS's five live sources, and half of the call cycle that
// closes the app: DS_AppPipe (here) calls DS_AppStorePacket (ds_app.c), and DS_AppMain
// (ds_app.c) calls DS_AppPipe.
//
// ### LENGTH IS CHECKED PER COMMAND CODE, NOT ONCE
//
// There is no single length a DS ground command must have -- each of the nineteen has its own
// payload -- so the dispatcher is twenty near-identical wrappers, each naming its own expected
// size, its own failure event id and its own text for the message. DS_VerifyLength does the
// comparison and counts the rejection; the wrapper calls the handler only if it passed.
//
// That repetition is the design and it is reproduced. Collapsing the twenty into a table of
// {size, event, name, handler} would be a better program and a worse translation: it would make
// a length mismatch a table-lookup bug instead of the twenty separate decisions NASA wrote, and
// check_strings.py compares each of those twenty names against NASA's source text.
//
// ### DS STORES ITS OWN COMMANDS IF THE FILTER TABLE SAYS TO
//
// DS_AppPipe does not simply route: after dispatching a housekeeping request or a ground
// command, it ALSO asks DS_TableFindMsgID whether that same message id is in the filter table,
// and stores the packet if it is. So DS can record its own command traffic into a destination
// file. Only the `else` arm -- a packet that is neither -- goes straight to storage.
#ifndef DS_DISPATCH_HC
#define DS_DISPATCH_HC

// --- NO #includes: an app SOURCE includes nothing, per limit #13 -----------------------------
//
// Required order, provided by the driver: ds_cfg.HC, ds_tbl.HC, ds_msg.HC, ds_global.HC,
// ds_events.HC, ds_table.HC, ds_file.HC, ds_cmds.HC -- then this file, then ds_app.HC.

// --- THE CYCLE, BROKEN BY ONE FORWARD DECLARATION --------------------------------------------
//
// DS_AppStorePacket lives in ds_app.c and DS_AppPipe below calls it; DS_AppMain in that same
// file calls DS_AppPipe. In C the two headers close the loop and the linker does not care about
// order. HolyC is single pass, so one of the two files has to name the other's function before
// seeing it -- and the choice of WHICH is the same one SC's sc_atsrq/sc_loads cycle made: the
// file that is included FIRST carries the declaration. ds_dispatch.HC is first, so it declares
// DS_AppStorePacket and ds_app.HC needs nothing.
U0 DS_AppStorePacket(CFE_SB_MsgId MessageID, CFE_SB_Buffer *BufPtr);

// --- FORWARD DECLARATIONS: ds_dispatch.h's prototypes ----------------------------------------
Bool DS_VerifyLength(CFE_SB_Buffer *BufPtr, I64 ExpectedLength, U16 FailEventID, U8 *CommandName);
U0 DS_NoopVerifyDispatch(CFE_SB_Buffer *BufPtr);
U0 DS_ResetVerifyDispatch(CFE_SB_Buffer *BufPtr);
U0 DS_SetAppStateVerifyDispatch(CFE_SB_Buffer *BufPtr);
U0 DS_SetFilterFileVerifyDispatch(CFE_SB_Buffer *BufPtr);
U0 DS_SetFilterTypeVerifyDispatch(CFE_SB_Buffer *BufPtr);
U0 DS_SetFilterParmsVerifyDispatch(CFE_SB_Buffer *BufPtr);
U0 DS_SetDestTypeVerifyDispatch(CFE_SB_Buffer *BufPtr);
U0 DS_SetDestStateVerifyDispatch(CFE_SB_Buffer *BufPtr);
U0 DS_SetDestPathVerifyDispatch(CFE_SB_Buffer *BufPtr);
U0 DS_SetDestBaseVerifyDispatch(CFE_SB_Buffer *BufPtr);
U0 DS_SetDestExtVerifyDispatch(CFE_SB_Buffer *BufPtr);
U0 DS_SetDestSizeVerifyDispatch(CFE_SB_Buffer *BufPtr);
U0 DS_SetDestAgeVerifyDispatch(CFE_SB_Buffer *BufPtr);
U0 DS_SetDestCountVerifyDispatch(CFE_SB_Buffer *BufPtr);
U0 DS_CloseFileVerifyDispatch(CFE_SB_Buffer *BufPtr);
U0 DS_CloseAllVerifyDispatch(CFE_SB_Buffer *BufPtr);
U0 DS_GetFileInfoVerifyDispatch(CFE_SB_Buffer *BufPtr);
U0 DS_AddMIDVerifyDispatch(CFE_SB_Buffer *BufPtr);
U0 DS_RemoveMIDVerifyDispatch(CFE_SB_Buffer *BufPtr);
U0 DS_SendHkVerifyDispatch(CFE_SB_Buffer *BufPtr);
U0 DS_AppPipe(CFE_SB_Buffer *BufPtr);
U0 DS_AppProcessCmd(CFE_SB_Buffer *BufPtr);

/*******************************************************************************/
// Compare a command's actual length against the one its type declares.
//
// IT RETURNS THE COMPARISON AND COUNTS THE REJECTION, which is two jobs in one function and is
// why no caller counts: `DS_AppData.CmdRejectedCounter++` happens HERE, inside the failure arm,
// so a wrapper that forgot to check the return would under-count rather than over-count.
Bool DS_VerifyLength(CFE_SB_Buffer *BufPtr, I64 ExpectedLength, U16 FailEventID, U8 *CommandName)
{
  I64 ActualLength = 0;

  CFE_MSG_GetSize(&BufPtr->Msg, &ActualLength);

  if (ExpectedLength != ActualLength) {
    // Invalid command packet length...
    DS_AppData.CmdRejectedCounter++;

    CFE_EVS_SendEvent(FailEventID, CFE_EVS_EventType_ERROR,
                      "Invalid %s command length: expected = %lu, actual = %lu", CommandName, ExpectedLength,
                      ActualLength);
  }

  return ExpectedLength == ActualLength;
}

/*******************************************************************************/
// The twenty wrappers. Each names its own size, failure event and text.
U0 DS_NoopVerifyDispatch(CFE_SB_Buffer *BufPtr)
{
  if (DS_VerifyLength(BufPtr, sizeof(DS_NoopCmd_t), DS_NOOP_CMD_ERR_EID, "NOOP")) {
    DS_NoopCmd(BufPtr(DS_NoopCmd_t *));
  }
}

U0 DS_ResetVerifyDispatch(CFE_SB_Buffer *BufPtr)
{
  if (DS_VerifyLength(BufPtr, sizeof(DS_ResetCountersCmd_t), DS_RESET_CMD_ERR_EID, "RESET")) {
    DS_ResetCountersCmd(BufPtr(DS_ResetCountersCmd_t *));
  }
}

U0 DS_SetAppStateVerifyDispatch(CFE_SB_Buffer *BufPtr)
{
  if (DS_VerifyLength(BufPtr, sizeof(DS_SetAppStateCmd_t), DS_ENADIS_CMD_ERR_EID, "APP STATE")) {
    DS_SetAppStateCmd(BufPtr(DS_SetAppStateCmd_t *));
  }
}

U0 DS_SetFilterFileVerifyDispatch(CFE_SB_Buffer *BufPtr)
{
  if (DS_VerifyLength(BufPtr, sizeof(DS_SetFilterFileCmd_t), DS_FILE_CMD_ERR_EID, "FILTER FILE")) {
    DS_SetFilterFileCmd(BufPtr(DS_SetFilterFileCmd_t *));
  }
}

U0 DS_SetFilterTypeVerifyDispatch(CFE_SB_Buffer *BufPtr)
{
  if (DS_VerifyLength(BufPtr, sizeof(DS_SetFilterTypeCmd_t), DS_FTYPE_CMD_ERR_EID, "FILTER TYPE")) {
    DS_SetFilterTypeCmd(BufPtr(DS_SetFilterTypeCmd_t *));
  }
}

U0 DS_SetFilterParmsVerifyDispatch(CFE_SB_Buffer *BufPtr)
{
  if (DS_VerifyLength(BufPtr, sizeof(DS_SetFilterParmsCmd_t), DS_PARMS_CMD_ERR_EID, "FILTER PARMS")) {
    DS_SetFilterParmsCmd(BufPtr(DS_SetFilterParmsCmd_t *));
  }
}

U0 DS_SetDestTypeVerifyDispatch(CFE_SB_Buffer *BufPtr)
{
  if (DS_VerifyLength(BufPtr, sizeof(DS_SetDestTypeCmd_t), DS_NTYPE_CMD_ERR_EID, "DEST TYPE")) {
    DS_SetDestTypeCmd(BufPtr(DS_SetDestTypeCmd_t *));
  }
}

U0 DS_SetDestStateVerifyDispatch(CFE_SB_Buffer *BufPtr)
{
  if (DS_VerifyLength(BufPtr, sizeof(DS_SetDestStateCmd_t), DS_STATE_CMD_ERR_EID, "DEST STATE")) {
    DS_SetDestStateCmd(BufPtr(DS_SetDestStateCmd_t *));
  }
}

U0 DS_SetDestPathVerifyDispatch(CFE_SB_Buffer *BufPtr)
{
  if (DS_VerifyLength(BufPtr, sizeof(DS_SetDestPathCmd_t), DS_PATH_CMD_ERR_EID, "DEST PATH")) {
    DS_SetDestPathCmd(BufPtr(DS_SetDestPathCmd_t *));
  }
}

U0 DS_SetDestBaseVerifyDispatch(CFE_SB_Buffer *BufPtr)
{
  if (DS_VerifyLength(BufPtr, sizeof(DS_SetDestBaseCmd_t), DS_BASE_CMD_ERR_EID, "DEST BASE")) {
    DS_SetDestBaseCmd(BufPtr(DS_SetDestBaseCmd_t *));
  }
}

U0 DS_SetDestExtVerifyDispatch(CFE_SB_Buffer *BufPtr)
{
  if (DS_VerifyLength(BufPtr, sizeof(DS_SetDestExtCmd_t), DS_EXT_CMD_ERR_EID, "DEST EXT")) {
    DS_SetDestExtCmd(BufPtr(DS_SetDestExtCmd_t *));
  }
}

U0 DS_SetDestSizeVerifyDispatch(CFE_SB_Buffer *BufPtr)
{
  if (DS_VerifyLength(BufPtr, sizeof(DS_SetDestSizeCmd_t), DS_SIZE_CMD_ERR_EID, "DEST SIZE")) {
    DS_SetDestSizeCmd(BufPtr(DS_SetDestSizeCmd_t *));
  }
}

U0 DS_SetDestAgeVerifyDispatch(CFE_SB_Buffer *BufPtr)
{
  if (DS_VerifyLength(BufPtr, sizeof(DS_SetDestAgeCmd_t), DS_AGE_CMD_ERR_EID, "DEST AGE")) {
    DS_SetDestAgeCmd(BufPtr(DS_SetDestAgeCmd_t *));
  }
}

U0 DS_SetDestCountVerifyDispatch(CFE_SB_Buffer *BufPtr)
{
  if (DS_VerifyLength(BufPtr, sizeof(DS_SetDestCountCmd_t), DS_SEQ_CMD_ERR_EID, "DEST COUNT")) {
    DS_SetDestCountCmd(BufPtr(DS_SetDestCountCmd_t *));
  }
}

U0 DS_CloseFileVerifyDispatch(CFE_SB_Buffer *BufPtr)
{
  if (DS_VerifyLength(BufPtr, sizeof(DS_CloseFileCmd_t), DS_CLOSE_CMD_ERR_EID, "DEST CLOSE")) {
    DS_CloseFileCmd(BufPtr(DS_CloseFileCmd_t *));
  }
}

U0 DS_CloseAllVerifyDispatch(CFE_SB_Buffer *BufPtr)
{
  if (DS_VerifyLength(BufPtr, sizeof(DS_CloseAllCmd_t), DS_CLOSE_ALL_CMD_ERR_EID, "DEST CLOSE ALL")) {
    DS_CloseAllCmd(BufPtr(DS_CloseAllCmd_t *));
  }
}

U0 DS_GetFileInfoVerifyDispatch(CFE_SB_Buffer *BufPtr)
{
  if (DS_VerifyLength(BufPtr, sizeof(DS_GetFileInfoCmd_t), DS_GET_FILE_INFO_CMD_ERR_EID, "GET FILE INFO")) {
    DS_GetFileInfoCmd(BufPtr(DS_GetFileInfoCmd_t *));
  }
}

U0 DS_AddMIDVerifyDispatch(CFE_SB_Buffer *BufPtr)
{
  if (DS_VerifyLength(BufPtr, sizeof(DS_AddMidCmd_t), DS_ADD_MID_CMD_ERR_EID, "ADD MID")) {
    DS_AddMidCmd(BufPtr(DS_AddMidCmd_t *));
  }
}

U0 DS_RemoveMIDVerifyDispatch(CFE_SB_Buffer *BufPtr)
{
  if (DS_VerifyLength(BufPtr, sizeof(DS_RemoveMidCmd_t), DS_REMOVE_MID_CMD_ERR_EID, "REMOVE MID")) {
    DS_RemoveMidCmd(BufPtr(DS_RemoveMidCmd_t *));
  }
}

U0 DS_SendHkVerifyDispatch(CFE_SB_Buffer *BufPtr)
{
  if (DS_VerifyLength(BufPtr, sizeof(DS_SendHkCmd_t), DS_HKREQ_LEN_ERR_EID, "SEND HK")) {
    DS_SendHkCmd(BufPtr(DS_SendHkCmd_t *));
  }
}

/*******************************************************************************/
// Route one packet off the command pipe.
//
// THE TWO MESSAGE IDS ARE CACHED IN STATIC LOCALS, which is this port's normal idiom. NASA
// writes `static CFE_SB_MsgId_t CMD_MID = CFE_SB_MSGID_RESERVED;` and fills both on the first
// call; CFE_SB_MSGID_RESERVED is 0 and a HolyC static local is zero-initialised, so the
// initialiser is dropped and the lazy fill is kept. docs/HOLYC_STRUCT_LIMITS.md #12 is why it is
// worth stating -- a static local once became a GLOBAL under its bare name, so CMD_MID here and
// CMD_MID in five other dispatchers would have collapsed into one variable. Fixed; this is the
// sixth file to rely on it.
//
// **AND THE GUARD TESTS CMD_MID ONLY.** One `if (!CFE_SB_IsValidMsgId(CMD_MID))` fills BOTH, so
// SEND_HK_MID is never tested for validity. That is correct and worth seeing: both are written
// together or neither is, so one is a sound witness for the pair.
//
// DS STORES ITS OWN TRAFFIC WHEN THE FILTER TABLE SAYS TO. After dispatching a housekeeping
// request or a ground command, DS_AppPipe asks whether that SAME message id is in the filter
// table and stores the packet if it is -- so DS can record its own commands into a destination
// file. The `else` arm, a packet that is neither of DS's ids, goes straight to storage.
U0 DS_AppPipe(CFE_SB_Buffer *BufPtr)
{
  static CFE_SB_MsgId CMD_MID;
  static CFE_SB_MsgId SEND_HK_MID;
  CFE_SB_MsgId MessageID;

  MessageID = CFE_SB_InvalidMsgId();

  if (!CFE_SB_IsValidMsgId(CMD_MID)) {
    CMD_MID = CFE_SB_ValueToMsgId(DS_CMD_MID);
    SEND_HK_MID = CFE_SB_ValueToMsgId(DS_SEND_HK_MID);
  }

  CFE_MSG_GetMsgId(&BufPtr->Msg, &MessageID);

  if (CFE_SB_MsgId_Equal(MessageID, SEND_HK_MID)) {
    DS_SendHkVerifyDispatch(BufPtr);

    if (DS_TableFindMsgID(MessageID) != DS_INDEX_NONE) {
      DS_AppStorePacket(MessageID, BufPtr);
    }
  } else if (CFE_SB_MsgId_Equal(MessageID, CMD_MID)) {
    DS_AppProcessCmd(BufPtr);

    if (DS_TableFindMsgID(MessageID) != DS_INDEX_NONE) {
      DS_AppStorePacket(MessageID, BufPtr);
    }
  } else {
    DS_AppStorePacket(MessageID, BufPtr);
  }
}

/*******************************************************************************/
// The nineteen-way command-code switch.
//
// NOTE THE ORDER: DS_GET_FILE_INFO_CC (15) comes before DS_ADD_MID_CC (16) and
// DS_REMOVE_MID_CC (17), and DS_CLOSE_ALL_CC (18) is LAST -- which is numeric order, while
// ds_fcncodes.h DECLARES CLOSE_ALL before REMOVE_MID. The switch follows the numbers and the
// header does not; reproduced from the switch, which is what runs.
//
// AND THE DEFAULT ARM PRINTS DS_CMD_MID, A CONSTANT, not the message id it actually received.
// Every command reaching here came in on DS_CMD_MID by construction -- DS_AppPipe only calls
// this for that id -- so the two agree, but the event is formatted from the constant.
U0 DS_AppProcessCmd(CFE_SB_Buffer *BufPtr)
{
  U16 CommandCode = 0;

  CFE_MSG_GetFcnCode(&BufPtr->Msg, &CommandCode);

  switch (CommandCode) {
    case DS_NOOP_CC:
      DS_NoopVerifyDispatch(BufPtr);
      break;

    case DS_RESET_COUNTERS_CC:
      DS_ResetVerifyDispatch(BufPtr);
      break;

    case DS_SET_APP_STATE_CC:
      DS_SetAppStateVerifyDispatch(BufPtr);
      break;

    case DS_SET_FILTER_FILE_CC:
      DS_SetFilterFileVerifyDispatch(BufPtr);
      break;

    case DS_SET_FILTER_TYPE_CC:
      DS_SetFilterTypeVerifyDispatch(BufPtr);
      break;

    case DS_SET_FILTER_PARMS_CC:
      DS_SetFilterParmsVerifyDispatch(BufPtr);
      break;

    case DS_SET_DEST_TYPE_CC:
      DS_SetDestTypeVerifyDispatch(BufPtr);
      break;

    case DS_SET_DEST_STATE_CC:
      DS_SetDestStateVerifyDispatch(BufPtr);
      break;

    case DS_SET_DEST_PATH_CC:
      DS_SetDestPathVerifyDispatch(BufPtr);
      break;

    case DS_SET_DEST_BASE_CC:
      DS_SetDestBaseVerifyDispatch(BufPtr);
      break;

    case DS_SET_DEST_EXT_CC:
      DS_SetDestExtVerifyDispatch(BufPtr);
      break;

    case DS_SET_DEST_SIZE_CC:
      DS_SetDestSizeVerifyDispatch(BufPtr);
      break;

    case DS_SET_DEST_AGE_CC:
      DS_SetDestAgeVerifyDispatch(BufPtr);
      break;

    case DS_SET_DEST_COUNT_CC:
      DS_SetDestCountVerifyDispatch(BufPtr);
      break;

    case DS_CLOSE_FILE_CC:
      DS_CloseFileVerifyDispatch(BufPtr);
      break;

    case DS_GET_FILE_INFO_CC:
      DS_GetFileInfoVerifyDispatch(BufPtr);
      break;

    case DS_ADD_MID_CC:
      DS_AddMIDVerifyDispatch(BufPtr);
      break;

    case DS_REMOVE_MID_CC:
      DS_RemoveMIDVerifyDispatch(BufPtr);
      break;

    case DS_CLOSE_ALL_CC:
      DS_CloseAllVerifyDispatch(BufPtr);
      break;

    default:
      CFE_EVS_SendEvent(DS_CC_ERR_EID, CFE_EVS_EventType_ERROR, "Invalid command code: MID = 0x%08X, CC = %d",
                        DS_CMD_MID, CommandCode);
      DS_AppData.CmdRejectedCounter++;
      break;
  }
}

#endif
