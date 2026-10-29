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
// STORED COMMAND'S ENTRY POINT -- the 1:1 translation of NASA's fsw/src/sc_app.c, 617 lines and
// ten functions. **The last of SC's eight sources**, and the one that registers the THIRTEEN
// tables everything else has been reading.
//
// Thirteen is `4 + SC_NUMBER_OF_ATS + SC_NUMBER_OF_RTS + SC_NUMBER_OF_ATS + 1` -- four dump-only
// singletons, one command-status table per ATS, one buffer per RTS, one per ATS, and the append
// table. In this configuration that is 4 + 2 + 4 + 2 + 1; with NASA's default 64 RTSs it would be
// 73. An earlier draft of this header said ELEVEN, which was arithmetic rather than measurement;
// the exercise prints `added=13` against cFE's own registry and that is where the number comes
// from now.
//
// ### THE TWO GLOBALS ARE **NOT** DEFINED HERE, AND THAT IS THE ONE DELIBERATE DEVIATION
//
// NASA opens this file with
//
//     SC_AppData_t  SC_AppData;
//     SC_OperData_t SC_OperData;
//
// and the translation defines both in `sc_global.HC` instead, for the reason every app in this
// port has: a HolyC `extern` outside the module loader's window is a MODULE-LOCAL DUMMY, so each
// global has exactly one definition and it lives with its type. Defining them again here would
// be a second definition, not a redeclaration.
//
// It is also what `tools/cfs/check_oracle_globals.py` is for. The differential's C oracle carried
// stand-in definitions of both while sc_app.c was ungated -- NASA's sources needed them to link
// and no gated source defined them. **Gating this file deletes those stand-ins**, and the gate
// fails the moment both halves define the same global, so the deletion is enforced rather than
// remembered. docs/ records tentative definitions merging silently as the reason that gate
// exists.
//
// ### THIRTEEN TABLES, FOUR REGISTRATION FUNCTIONS, AND THE ORDER MATTERS TWICE
//
//   SC_RegisterDumpOnlyTables   4 singletons + SC_NUMBER_OF_ATS command-status tables
//   SC_RegisterLoadableTables   SC_NUMBER_OF_RTS RTS + SC_NUMBER_OF_ATS ATS + the append table
//   SC_GetDumpTablePointers     the dump-only addresses, which MUST succeed
//   SC_GetLoadTablePointers     the loadable ones, where NEVER_LOADED is NOT an error
//
// **The dump-only tables are acquired BEFORE the control blocks are initialised**, because
// `SC_InitTables` writes through `SC_OperData.AtsCtrlBlckAddr` immediately after
// `SC_GetDumpTablePointers` returns. And `SC_LoadDefaultTables` runs BEFORE
// `SC_GetLoadTablePointers`, so the RTS files are loaded and then their addresses fetched -- which
// is why `SC_GetLoadTablePointers` calls `SC_LoadRts` on `CFE_TBL_INFO_UPDATED` and the dump-only
// path has no equivalent.
//
// ### `CFE_TBL_ERR_NEVER_LOADED` IS A SUCCESS FOR A LOADABLE TABLE AND A FAILURE FOR A DUMP-ONLY ONE
//
// `SC_GetLoadTablePointers` tests `Result != CFE_TBL_ERR_NEVER_LOADED && Result !=
// CFE_TBL_INFO_UPDATED`, so a table the ground has never uploaded is the normal startup state --
// an ATS is empty until commanded. `SC_GetDumpTablePointers` tests `Result != CFE_SUCCESS`, so
// the same code there kills initialisation. Two functions, twenty lines apart, with opposite
// readings of one return code.
//
// ### THE C INITIALISER LISTS BECOME RUNTIME FILLS, AND docs/ RECORDS WHY THAT IS DANGEROUS
//
// Four functions here open with parallel arrays -- handles, names, sizes, event ids, format
// strings, validation callbacks -- written in C as local arrays with brace initialisers. HolyC
// has no initialiser list for an array, so each becomes a declaration followed by element
// assignments. docs/ records the hazard: **a reader placed before the fill sees zeroes and the
// failure is silent**, which cost five lost configuration entries and an empty block-size array
// elsewhere in this port. Every fill here is immediately above its only loop.
//
// The validation-callback array is `I32 (*TblValidationFuncPtr[2])(U8 *)`, which parses -- the
// claim that it does not was wrong and is corrected in osapi_common.HC. Its elements are only
// ever PASSED to CFE_TBL_Register, never called, so limit #31 (no call through an array
// subscript) does not reach it.
#ifndef SC_APP_HC
#define SC_APP_HC

// --- REQUIRED INCLUDE ORDER, PROVIDED BY THE DRIVER -------------------------------------------
//
// sc_cfg.HC, sc_tbl.HC, sc_msg.HC, sc_global.HC, sc_events.HC, sc_utils.HC, sc_rtsrq.HC,
// sc_atsrq.HC, sc_loads.HC, sc_state.HC, sc_cmds.HC, sc_dispatch.HC
//
// THIS UNIT DOES NOT INCLUDE ITS SIBLINGS -- docs/HOLYC_STRUCT_LIMITS.md #13.
//
// It is the top of SC: it calls into sc_dispatch.c, sc_loads.c, sc_utils.c and sc_cmds.c, and
// nothing in SC calls back into it. cFE's ES is what calls SC_AppMain.

// --- sc_app.h's ten prototypes ------------------------------------------------------------------
U0 SC_AppMain();
I32 SC_AppInit();
I32 SC_InitTables();
I32 SC_RegisterAllTables();
I32 SC_RegisterDumpOnlyTables();
I32 SC_RegisterLoadableTables();
I32 SC_GetDumpTablePointers();
I32 SC_GetLoadTablePointers();
U0 SC_LoadDefaultTables();
U0 SC_RegisterManageCmds();

// **SC_AppData AND SC_OperData ARE DEFINED IN sc_global.HC, NOT HERE** -- see the file header.
// NASA's two definitions at the top of sc_app.c have no counterpart in this file on purpose.

/*******************************************************************************/
// The task entry point: initialise, then pend on the command pipe forever.
//
// **THE PERFORMANCE LOG BRACKETS THE PEND FROM THE OUTSIDE IN.** PerfLogEntry is called before
// SC_AppInit and again after every receive; PerfLogExit is called before the pend and once more
// on the way out. So the "SC is busy" window excludes the time spent waiting for a message, which
// is the whole point and is easy to get backwards.
//
// AND `Result` IS READ AFTER THE LOOP. A timeout leaves it CFE_SB_TIME_OUT, which is not
// CFE_SUCCESS, so a normal shutdown by RunStatus would still report "App terminating" with that
// code -- NASA's loop only exits via CFE_ES_RunLoop or an error, and the last Result is whatever
// the final receive returned. Kept verbatim.
U0 SC_AppMain()
{
  U32 RunStatus = CFE_ES_RunStatus_APP_RUN;
  I32 Result;
  CFE_SB_Buffer *BufPtr = NULL;

  /* Performance Log (start time counter) */
  CFE_ES_PerfLogEntry(SC_APPMAIN_PERF_ID);

  /* Startup initialization */
  Result = SC_AppInit();

  /* Check for start-up error */
  if (Result != CFE_SUCCESS) {
    /* Set request to terminate main loop */
    RunStatus = CFE_ES_RunStatus_APP_ERROR;
  }

  /* Main process loop */
  while (CFE_ES_RunLoop(&RunStatus)) {
    /* Performance Log (stop time counter) */
    CFE_ES_PerfLogExit(SC_APPMAIN_PERF_ID);

    /* Pend on Software Bus for message */
    Result = CFE_SB_ReceiveBuffer(&BufPtr, SC_OperData.CmdPipe, SC_SB_TIMEOUT);

    /* Performance Log (start time counter) */
    CFE_ES_PerfLogEntry(SC_APPMAIN_PERF_ID);

    /* Check for Software Bus error */
    if (Result == CFE_SUCCESS) {
      /*
      ** Get the current system time in the global SC_AppData.CurrentTime
      */
      SC_GetCurrentTime();

      /* Invoke command handlers */
      SC_ProcessRequest(BufPtr);
    } else if (Result == CFE_SB_TIME_OUT) {
      /* no action, but also no error */
    } else {
      /* Exit main process loop */
      RunStatus = CFE_ES_RunStatus_APP_ERROR;
    }
  }

  /* Check for "fatal" process error */
  if (Result != CFE_SUCCESS) {
    /* Send event describing reason for termination */
    CFE_EVS_SendEvent(SC_APP_EXIT_ERR_EID, CFE_EVS_EventType_ERROR, "App terminating, Result = 0x%08X", Result);

    /* In case cFE Event Services is not working */
    CFE_ES_WriteToSysLog("SC App terminating, Result = 0x%08X\n", Result);
  }

  /* Performance Log (stop time counter) */
  CFE_ES_PerfLogExit(SC_APPMAIN_PERF_ID);

  /* Let cFE kill the app */
  CFE_ES_ExitApp(RunStatus);
}

/*******************************************************************************/
// Startup: clear the globals, set the defaults, register with EVS and SB, build the tables.
//
// **EVERY FAILURE RETURNS EARLY, AND THE FIRST ONE CANNOT SEND AN EVENT.** The EVS registration is
// itself the first thing that can fail, so its error goes to the system log -- there is no event
// service to report it with yet. Every later failure uses CFE_EVS_SendEvent. That ordering is why
// a mis-configured SC shows one syslog line and nothing in the event log.
I32 SC_AppInit()
{
  I32 Result;

  /* Clear global data structures */
  MemSet(&SC_OperData, 0, sizeof(SC_OperData));
  MemSet(&SC_AppData, 0, sizeof(SC_AppData));

  /* Number of ATS and RTS commands already executed this second */
  SC_OperData.NumCmdsWakeup = 0;

  /* Continue ATS execution if ATS command checksum fails */
  SC_OperData.HkPacket.Payload.ContinueAtsOnFailureFlag = SC_CONT_ON_FAILURE_START;

  SC_AppData.EnableHeaderUpdate = SC_PLATFORM_ENABLE_HEADER_UPDATE;

  /* assign the time ref accessor from the compile-time option */
  SC_AppData.TimeRef = SC_LookupTimeAccessor(SC_TIME_TO_USE);

  /* SAD: SC_Process_ATP is 0, within the valid index range of NextCmdTime array, which has 2 elements */
  SC_AppData.NextCmdTime[SC_Process_ATP] = SC_MAX_TIME;
  /* SAD: SC_Process_RTP is 1, within the valid index range of NextCmdTime array, which has 2 elements */
  SC_AppData.NextCmdTime[SC_Process_RTP] = SC_MAX_WAKEUP_CNT;

  /* Initialize the SC housekeeping packet */
  CFE_MSG_Init(&SC_OperData.HkPacket.TelemetryHeader.Msg, CFE_SB_ValueToMsgId(SC_HK_TLM_MID), sizeof(SC_HkTlm_t));

  /* Select auto-exec RTS to start during first HK request */
  if (CFE_ES_GetResetType(NULL) == CFE_PSP_RST_TYPE_POWERON) {
    SC_AppData.AutoStartRTS = SC_RTS_NUM_C(RTS_ID_AUTO_POWER_ON);
  } else {
    SC_AppData.AutoStartRTS = SC_RTS_NUM_C(RTS_ID_AUTO_PROCESSOR);
  }

  /* Must be able to register for events */
  Result = CFE_EVS_Register(NULL, 0, CFE_EVS_NO_FILTER);
  if (Result != CFE_SUCCESS) {
    CFE_ES_WriteToSysLog("Event Services Register returned: 0x%08X\n", Result);
    return Result;
  }

  /* Must be able to create Software Bus message pipe */
  Result = CFE_SB_CreatePipe(&SC_OperData.CmdPipe, SC_PIPE_DEPTH, SC_CMD_PIPE_NAME);
  if (Result != CFE_SUCCESS) {
    CFE_EVS_SendEvent(SC_CR_PIPE_ERR_EID, CFE_EVS_EventType_ERROR, "Software Bus Create Pipe returned: 0x%08X",
                      Result);
    return Result;
  }

  /* Must be able to subscribe to HK request command */
  Result = CFE_SB_Subscribe(CFE_SB_ValueToMsgId(SC_SEND_HK_MID), SC_OperData.CmdPipe);
  if (Result != CFE_SUCCESS) {
    CFE_EVS_SendEvent(SC_INIT_SB_SUBSCRIBE_HK_ERR_EID, CFE_EVS_EventType_ERROR,
                      "Software Bus subscribe to housekeeping returned: 0x%08X", Result);
    return Result;
  }

  /* Must be able to subscribe to wakeup command */
  Result = CFE_SB_Subscribe(CFE_SB_ValueToMsgId(SC_WAKEUP_MID), SC_OperData.CmdPipe);
  if (Result != CFE_SUCCESS) {
    CFE_EVS_SendEvent(SC_INIT_SB_SUBSCRIBE_ERR_EID, CFE_EVS_EventType_ERROR,
                      "Software Bus subscribe to wakeup cycle returned: 0x%08X", Result);
    return Result;
  }

  /* Must be able to subscribe to SC commands */
  Result = CFE_SB_Subscribe(CFE_SB_ValueToMsgId(SC_CMD_MID), SC_OperData.CmdPipe);
  if (Result != CFE_SUCCESS) {
    CFE_EVS_SendEvent(SC_INIT_SB_SUBSCRIBE_CMD_ERR_EID, CFE_EVS_EventType_ERROR,
                      "Software Bus subscribe to command returned: 0x%08X", Result);
    return Result;
  }

  /* Must be able to create and initialize tables */
  Result = SC_InitTables();
  if (Result != CFE_SUCCESS) {
    return Result;
  }

  /* Send application startup event */
  CFE_EVS_SendEvent(SC_INIT_INF_EID, CFE_EVS_EventType_INFORMATION, "SC Initialized. Version %d.%d.%d.%d",
                    SC_MAJOR_VERSION, SC_MINOR_VERSION, SC_REVISION, SC_MISSION_REV);

  return CFE_SUCCESS;
}

/*******************************************************************************/
// Register all thirteen tables, acquire the dump-only ones, initialise the control blocks, load the
// default RTSs, acquire the loadable ones, and ask cFE to notify SC when any of them is managed.
//
// THE RTS INFO TABLE IS INITIALISED **DISABLED** AND **EMPTY**, which is why a freshly started SC
// runs nothing until either the auto-start RTS fires on the first housekeeping request or the
// ground enables one. sc_loads.HC's SC_LoadRts records the same asymmetry from the other side.
I32 SC_InitTables()
{
  I32 Result;
  I32 i;
  I32 j;
  SC_RtsInfoEntry_t *RtsInfoPtr;
  SC_AtsCmdStatusEntry_t *StatusEntryPtr;

  /* Must be able to register all tables with cFE Table Services */
  Result = SC_RegisterAllTables();
  if (Result != CFE_SUCCESS) {
    return Result;
  }

  /* Must be able to get dump only table pointers */
  Result = SC_GetDumpTablePointers();
  if (Result != CFE_SUCCESS) {
    return Result;
  }

  /* ATP control block status table */
  SC_OperData.AtsCtrlBlckAddr->AtpState = SC_Status_IDLE;
  SC_OperData.AtsCtrlBlckAddr->CurrAtsNum = SC_ATS_NUM_NULL;
  SC_OperData.AtsCtrlBlckAddr->CmdNumber = SC_INVALID_CMD_NUMBER;

  /* RTP control block status table */
  SC_OperData.RtsCtrlBlckAddr->NumRtsActive = 0;
  SC_OperData.RtsCtrlBlckAddr->CurrRtsNum = SC_RTS_NUM_NULL;

  /* ATS command status table(s) */
  for (i = 0; i < SC_NUMBER_OF_ATS; i++) {
    for (j = 0; j < SC_MAX_ATS_CMDS; j++) {
      StatusEntryPtr = SC_GetAtsStatusEntryForCommand(SC_ATS_IDX_C(i), SC_COMMAND_IDX_C(j));

      StatusEntryPtr->Status = SC_Status_EMPTY;
    }
  }

  /* RTS information table */
  for (i = 0; i < SC_NUMBER_OF_RTS; i++) {
    RtsInfoPtr = SC_GetRtsInfoObject(SC_RTS_IDX_C(i));

    RtsInfoPtr->NextCommandTgtWakeup = SC_MAX_WAKEUP_CNT;
    RtsInfoPtr->NextCommandPtr = SC_ENTRY_OFFSET_FIRST;
    RtsInfoPtr->RtsStatus = SC_Status_EMPTY;
    RtsInfoPtr->DisabledFlag = TRUE;
  }

  /* Load default RTS tables */
  SC_LoadDefaultTables();

  /* Must be able to get loadable table pointers */
  Result = SC_GetLoadTablePointers();
  if (Result != CFE_SUCCESS) {
    return Result;
  }

  /* Register for table update notification commands */
  SC_RegisterManageCmds();

  return CFE_SUCCESS;
}

/*******************************************************************************/
I32 SC_RegisterAllTables()
{
  I32 Result;

  Result = SC_RegisterDumpOnlyTables();
  if (Result != CFE_SUCCESS) {
    return Result;
  }

  Result = SC_RegisterLoadableTables();
  if (Result != CFE_SUCCESS) {
    return Result;
  }

  return CFE_SUCCESS;
}

/*******************************************************************************/
// The four singleton dump-only tables plus one command-status table per ATS.
//
// **THE SIX PARALLEL ARRAYS ARE FILLED AT RUNTIME**, because HolyC has no brace initialiser for an
// array. They are filled immediately above the loop that reads them -- docs/ records that a reader
// placed before the fill sees zeroes and fails silently.
//
// AND THE COMMAND-STATUS TABLE IS SIZED `SC_MAX_ATS_CMDS * sizeof(uint32)` WHILE ITS ELEMENT IS
// ONE BYTE. `SC_AtsCmdStatusEntry_t` is a single `uint8`, so the registered table is FOUR TIMES
// the size of the array SC actually indexes through `SC_GetAtsStatusEntryForCommand`. Kept
// verbatim; recorded in docs/CFS_UPSTREAM_NOTES.md #26 because a dump of that table hands the
// ground 4,000 bytes of which 1,000 are the statuses and 3,000 are never written.
I32 SC_RegisterDumpOnlyTables()
{
  I64 i;
  I32 Result;
  U8 TableName[CFE_MISSION_TBL_MAX_NAME_LENGTH];

  I16 *TblHandlePtr[4];
  U8 *Name[4];
  I32 TableSize[4];
  U16 EventID[4];
  U8 *Spec[4];
  U16 TableOptions = CFE_TBL_OPT_DEFAULT | CFE_TBL_OPT_SNGL_BUFFER | CFE_TBL_OPT_DUMP_ONLY;

  TblHandlePtr[0] = &SC_OperData.RtsInfoHandle;
  TblHandlePtr[1] = &SC_OperData.RtsCtrlBlckHandle;
  TblHandlePtr[2] = &SC_OperData.AtsInfoHandle;
  TblHandlePtr[3] = &SC_OperData.AtsCtrlBlckHandle;
  Name[0] = SC_RTSINFO_TABLE_NAME;
  Name[1] = SC_RTP_CTRL_TABLE_NAME;
  Name[2] = SC_ATSINFO_TABLE_NAME;
  Name[3] = SC_ATS_CTRL_TABLE_NAME;
  TableSize[0] = sizeof(SC_RtsInfoEntry_t) * SC_NUMBER_OF_RTS;
  TableSize[1] = sizeof(SC_RtpControlBlock_t);
  TableSize[2] = sizeof(SC_AtsInfoTable_t) * SC_NUMBER_OF_ATS;
  TableSize[3] = sizeof(SC_AtpControlBlock_t);
  EventID[0] = SC_REGISTER_RTS_INFO_TABLE_ERR_EID;
  EventID[1] = SC_REGISTER_RTS_CTRL_BLK_TABLE_ERR_EID;
  EventID[2] = SC_REGISTER_ATS_INFO_TABLE_ERR_EID;
  EventID[3] = SC_REGISTER_ATS_CTRL_BLK_TABLE_ERR_EID;
  Spec[0] = "RTS info";
  Spec[1] = "RTS control block";
  Spec[2] = "ATS Info";
  Spec[3] = "ATS control block";

  for (i = 0; i < 4; i++) {
    /* Register dump only table */
    Result = CFE_TBL_Register(TblHandlePtr[i], Name[i], TableSize[i], TableOptions, NULL);
    if (Result != CFE_SUCCESS) {
      CFE_EVS_SendEvent(EventID[i], CFE_EVS_EventType_ERROR, "%s table register failed, returned: 0x%08X", Spec[i],
                        Result);
      return Result;
    }
  }

  /* Register dump only ATS command status tables */
  for (i = 0; i < SC_NUMBER_OF_ATS; i++) {
    /* SAD: No need to check snprintf return value; TableName's buffer is large enough to safely hold
     * SC_ATS_CMD_STAT_TABLE_NAME with the added index */
    StrPrintN(TableName, CFE_MISSION_TBL_MAX_NAME_LENGTH, "%s%d", SC_ATS_CMD_STAT_TABLE_NAME, i + 1);
    Result = CFE_TBL_Register(&SC_OperData.AtsCmdStatusHandle[i], TableName, SC_MAX_ATS_CMDS * sizeof(U32),
                              TableOptions, NULL);

    if (Result != CFE_SUCCESS) {
      CFE_EVS_SendEvent(SC_REGISTER_ATS_CMD_STATUS_TABLE_ERR_EID, CFE_EVS_EventType_ERROR,
                        "ATS command status table register failed for ATS %d, returned: 0x%08X", i + 1, Result);
      return Result;
    }
  }

  return CFE_SUCCESS;
}

/*******************************************************************************/
// The RTS and ATS buffers plus the append table.
//
// **THE RTS NAME FORMAT IS `%s%03d` AND THE ATS ONE IS `%s%d`.** So RTS tables are RTS_TBL001 and
// ATS tables are ATS_TBL1 -- the zero padding is on the RTS side only, because a mission can have
// hundreds of RTSs and exactly two ATSs. A table NAME is what a ground operator types, so the two
// spellings are visible to them and not an internal detail.
//
// AND THE BUFFERING DIFFERS: RTS tables are SNGL_BUFFER, ATS and append are DBL_BUFFER. A
// double-buffered table can be loaded while the old copy is still being read, which is what lets
// an ATS be replaced while another is executing.
I32 SC_RegisterLoadableTables()
{
  I64 i;
  I64 j;
  I32 Result;
  U8 TableName[CFE_MISSION_TBL_MAX_NAME_LENGTH];

  U16 NumTables[2];
  U8 *StrFormat[2];
  U8 *Name[2];
  I16 *TblHandlePtr[2];
  I32 TableSize[2];
  U16 TableOptions[2];
  U16 EventID[2];
  U8 *Spec[2];
  // Declaring the array is fine; only a CALL through its subscript is not -- limit #31, and the
  // elements here are only ever passed to CFE_TBL_Register.
  I32 (*TblValidationFuncPtr[2])(U8 *); // CFE_TBL_CallbackFuncPtr_t

  NumTables[0] = SC_NUMBER_OF_RTS;
  NumTables[1] = SC_NUMBER_OF_ATS;
  StrFormat[0] = "%s%03d";
  StrFormat[1] = "%s%d";
  Name[0] = SC_RTS_TABLE_NAME;
  Name[1] = SC_ATS_TABLE_NAME;
  TblHandlePtr[0] = SC_OperData.RtsTblHandle;
  TblHandlePtr[1] = SC_OperData.AtsTblHandle;
  TableSize[0] = SC_RTS_BUFF_SIZE32 * SC_BYTES_IN_WORD;
  TableSize[1] = SC_ATS_BUFF_SIZE32 * SC_BYTES_IN_WORD;
  TableOptions[0] = CFE_TBL_OPT_DEFAULT | CFE_TBL_OPT_SNGL_BUFFER;
  TableOptions[1] = CFE_TBL_OPT_DBL_BUFFER;
  EventID[0] = SC_REGISTER_RTS_TBL_ERR_EID;
  EventID[1] = SC_REGISTER_ATS_TBL_ERR_EID;
  Spec[0] = "RTS";
  Spec[1] = "ATS";
  TblValidationFuncPtr[0] = &SC_ValidateRts;
  TblValidationFuncPtr[1] = &SC_ValidateAts;

  for (i = 0; i < 2; i++) {
    for (j = 0; j < NumTables[i]; j++) {
      /* SAD: No need to check snprintf return value; TableName's buffer is large enough to safely hold
       * CFE_MISSION_TBL_MAX_NAME_LENGTH with the added table identifiers */
      StrPrintN(TableName, CFE_MISSION_TBL_MAX_NAME_LENGTH, StrFormat[i], Name[i], j + 1);
      Result = CFE_TBL_Register(&TblHandlePtr[i][j], TableName, TableSize[i], TableOptions[i],
                                TblValidationFuncPtr[i]);

      if (Result != CFE_SUCCESS) {
        CFE_EVS_SendEvent(EventID[i], CFE_EVS_EventType_ERROR, "Table Registration Failed for %s %d, returned: 0x%08X",
                          Spec[i], j + 1, Result);
        return Result;
      }
    }
  }

  /* Register loadable Append ATS table */
  Result = CFE_TBL_Register(&SC_OperData.AppendTblHandle, SC_APPEND_TABLE_NAME,
                            SC_APPEND_BUFF_SIZE32 * SC_BYTES_IN_WORD, CFE_TBL_OPT_DBL_BUFFER, &SC_ValidateAppend);
  if (Result != CFE_SUCCESS) {
    CFE_EVS_SendEvent(SC_REGISTER_APPEND_TBL_ERR_EID, CFE_EVS_EventType_ERROR,
                      "Append ATS Table Registration Failed, returned: 0x%08X", Result);
    return Result;
  }

  return CFE_SUCCESS;
}

/*******************************************************************************/
// The dump-only addresses, every one of which must succeed.
//
// `TblAddr` IS AN ARRAY OF POINTERS TO POINTERS -- the address of each differently-typed member of
// SC_OperData, so one loop can fill all four. Compare SC_ManageTable in sc_cmds.HC, which does the
// same thing for one table at a time.
I32 SC_GetDumpTablePointers()
{
  I64 i;
  I32 Result;

  U8 **TblAddr[4];
  I16 TblHandle[4];
  U16 EventID[4];

  TblAddr[0] = &SC_OperData.RtsInfoTblAddr(U8 **);
  TblAddr[1] = &SC_OperData.RtsCtrlBlckAddr(U8 **);
  TblAddr[2] = &SC_OperData.AtsInfoTblAddr(U8 **);
  TblAddr[3] = &SC_OperData.AtsCtrlBlckAddr(U8 **);
  TblHandle[0] = SC_OperData.RtsInfoHandle;
  TblHandle[1] = SC_OperData.RtsCtrlBlckHandle;
  TblHandle[2] = SC_OperData.AtsInfoHandle;
  TblHandle[3] = SC_OperData.AtsCtrlBlckHandle;
  EventID[0] = SC_GET_ADDRESS_RTS_INFO_ERR_EID;
  EventID[1] = SC_GET_ADDRESS_RTS_CTRL_BLCK_ERR_EID;
  EventID[2] = SC_GET_ADDRESS_ATS_INFO_ERR_EID;
  EventID[3] = SC_GET_ADDRESS_ATS_CTRL_BLCK_ERR_EID;

  for (i = 0; i < 4; i++) {
    Result = CFE_TBL_GetAddress(TblAddr[i], TblHandle[i]);
    if (Result != CFE_SUCCESS) {
      CFE_EVS_SendEvent(EventID[i], CFE_EVS_EventType_ERROR, "Table failed Getting Address, returned: 0x%08X", Result);
      return Result;
    }
  }

  /* Get buffer address for dump only ATS command status tables */
  for (i = 0; i < SC_NUMBER_OF_ATS; i++) {
    Result = CFE_TBL_GetAddress(&SC_OperData.AtsCmdStatusTblAddr[i](U8 **), SC_OperData.AtsCmdStatusHandle[i]);
    if (Result != CFE_SUCCESS) {
      CFE_EVS_SendEvent(SC_GET_ADDRESS_ATS_CMD_STAT_ERR_EID, CFE_EVS_EventType_ERROR,
                        "ATS Cmd Status table for ATS %d failed Getting Address, returned: 0x%08X", i + 1, Result);
      return Result;
    }
  }

  return CFE_SUCCESS;
}

/*******************************************************************************/
// The loadable addresses, where NEVER_LOADED is the normal startup state -- see the file header.
//
// AND THE RTS LOOP IS THE ONLY ONE THAT ACTS ON A SUCCESSFUL LOAD. `CFE_TBL_INFO_UPDATED` means
// SC_LoadDefaultTables got a file in, so SC_LoadRts is called to initialise that RTS's info entry.
// The ATS and append loops have no equivalent because neither is loaded at startup.
I32 SC_GetLoadTablePointers()
{
  I64 i;
  I32 Result;

  /* Get buffer address for loadable ATS tables */
  for (i = 0; i < SC_NUMBER_OF_ATS; i++) {
    Result = CFE_TBL_GetAddress(&SC_OperData.AtsTblAddr[i](U8 **), SC_OperData.AtsTblHandle[i]);

    if (Result != CFE_TBL_ERR_NEVER_LOADED && Result != CFE_TBL_INFO_UPDATED) {
      CFE_EVS_SendEvent(SC_GET_ADDRESS_ATS_ERR_EID, CFE_EVS_EventType_ERROR,
                        "ATS table %d failed Getting Address, returned: 0x%08X", i + 1, Result);
      return Result;
    }
  }

  /* Get buffer address for loadable ATS Append table */
  Result = CFE_TBL_GetAddress(&SC_OperData.AppendTblAddr(U8 **), SC_OperData.AppendTblHandle);

  if (Result != CFE_TBL_ERR_NEVER_LOADED && Result != CFE_TBL_INFO_UPDATED) {
    CFE_EVS_SendEvent(SC_GET_ADDRESS_APPEND_ERR_EID, CFE_EVS_EventType_ERROR,
                      "Append ATS table failed Getting Address, returned: 0x%08X", Result);
    return Result;
  }

  /* Get buffer address for loadable RTS tables */
  for (i = 0; i < SC_NUMBER_OF_RTS; i++) {
    Result = CFE_TBL_GetAddress(&SC_OperData.RtsTblAddr[i](U8 **), SC_OperData.RtsTblHandle[i]);

    if (Result != CFE_TBL_ERR_NEVER_LOADED && Result != CFE_TBL_INFO_UPDATED) {
      CFE_EVS_SendEvent(SC_GET_ADDRESS_RTS_ERR_EID, CFE_EVS_EventType_ERROR,
                        "RTS table %d failed Getting Address, returned: 0x%08X", i + 1, Result);
      return Result;
    }

    /* Process new RTS table data */
    if (Result == CFE_TBL_INFO_UPDATED) {
      SC_LoadRts(SC_RTS_IDX_C(i));
    }
  }

  return CFE_SUCCESS;
}

/*******************************************************************************/
// Load every RTS from a file at startup, and count the ones that were not there.
//
// **A MISSING RTS FILE IS A DEBUG EVENT, NOT AN ERROR.** Each failure logs at DEBUG and the total
// is reported at INFORMATION -- so a flight system with no RTS files loads cleanly and says so
// once. NASA's comment states the policy: only RTS tables are loaded during initialisation, and
// ATS and append tables must be loaded by command.
//
// AND THE PER-FILE EVENT PRINTS `RtsIndex`, NOT `RtsIndex + 1`, while the FILENAME uses
// `RtsIndex + 1`. So "RTS table 0 failed to load" refers to the file sc_rts001.tbl. Kept
// verbatim; it is the kind of off-by-one in a diagnostic that a reader chases into the code.
U0 SC_LoadDefaultTables()
{
  U8 TableName[OS_MAX_PATH_LEN];
  I32 RtsIndex;
  I32 NotLoadedCount = 0;
  I32 Status;

  /*
  ** Currently, only RTS tables are loaded during initialization.
  **
  ** ATS and ATS Append tables must be loaded by command.
  */
  for (RtsIndex = 0; RtsIndex < SC_NUMBER_OF_RTS; RtsIndex++) {
    /* Example filename: /cf/apps/sc_rts001.tbl */
    StrPrintN(TableName, sizeof(TableName), "%s%03d.tbl", SC_RTS_FILE_NAME, RtsIndex + 1);

    Status = CFE_TBL_Load(SC_OperData.RtsTblHandle[RtsIndex], CFE_TBL_SRC_FILE, TableName);
    if (Status != CFE_SUCCESS) {
      NotLoadedCount++;

      /* send an event for each failed load */
      CFE_EVS_SendEvent(SC_RTS_LOAD_FAIL_DBG_EID, CFE_EVS_EventType_DEBUG,
                        "RTS table %d failed to load, returned: 0x%08lX", RtsIndex, Status);
    }
  }

  /* Display startup RTS not loaded count */
  CFE_EVS_SendEvent(SC_RTS_LOAD_FAIL_COUNT_INFO_EID, CFE_EVS_EventType_INFORMATION,
                    "RTS table files not loaded at initialization = %d of %d", NotLoadedCount, SC_NUMBER_OF_RTS);
}

/*******************************************************************************/
// Ask cFE to send SC a MANAGE_TABLE command whenever one of its tables needs managing.
//
// **THE `params` VALUE IS WHAT COMES BACK AS `Cmd->Payload.Parameter`**, so these thirteen
// registrations are what give sc_cmds.c's SC_ManageTableCmd its table id. The ids and the
// registrations have to agree, and nothing but this pairing enforces it -- which is why
// SC_ManageTableCmd's adjacent ranges are worth the care sc_cmds.HC gives them.
//
// THIRTEEN NOTIFICATIONS, NONE OF THEM CHECKED. CFE_TBL_NotifyByMessage returns a status and SC
// discards all thirteen. A table whose notification failed to register simply never gets managed,
// silently. Kept verbatim.
U0 SC_RegisterManageCmds()
{
  I32 i;

  I16 TblHandles[5];
  U32 params[5];

  TblHandles[0] = SC_OperData.RtsInfoHandle;
  TblHandles[1] = SC_OperData.RtsCtrlBlckHandle;
  TblHandles[2] = SC_OperData.AtsInfoHandle;
  TblHandles[3] = SC_OperData.AtsCtrlBlckHandle;
  TblHandles[4] = SC_OperData.AppendTblHandle;
  params[0] = SC_TBL_ID_RTS_INFO;
  params[1] = SC_TBL_ID_RTP_CTRL;
  params[2] = SC_TBL_ID_ATS_INFO;
  params[3] = SC_TBL_ID_ATP_CTRL;
  params[4] = SC_TBL_ID_APPEND;

  for (i = 0; i < 5; i++) {
    CFE_TBL_NotifyByMessage(TblHandles[i], CFE_SB_ValueToMsgId(SC_CMD_MID), SC_MANAGE_TABLE_CC, params[i]);
  }

  for (i = 0; i < SC_NUMBER_OF_ATS; i++) {
    /* Register for ATS cmd status table manage request commands */
    CFE_TBL_NotifyByMessage(SC_OperData.AtsCmdStatusHandle[i], CFE_SB_ValueToMsgId(SC_CMD_MID), SC_MANAGE_TABLE_CC,
                            SC_TBL_ID_ATS_CMD_0 + i);

    /* Register for ATS table manage request commands */
    CFE_TBL_NotifyByMessage(SC_OperData.AtsTblHandle[i], CFE_SB_ValueToMsgId(SC_CMD_MID), SC_MANAGE_TABLE_CC,
                            SC_TBL_ID_ATS_0 + i);
  }

  for (i = 0; i < SC_NUMBER_OF_RTS; i++) {
    /* Register for RTS table manage request commands */
    CFE_TBL_NotifyByMessage(SC_OperData.RtsTblHandle[i], CFE_SB_ValueToMsgId(SC_CMD_MID), SC_MANAGE_TABLE_CC,
                            SC_TBL_ID_RTS_0 + i);
  }
}

#endif
