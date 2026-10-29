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
// FM'S ENTRY POINT -- the 1:1 translation of fsw/src/fm_app.c, the LAST of FM's seven sources.
// Two functions and the definition of FM_AppData. This file includes nothing (limit #13).
//
// **THE DEFINITION OF FM_AppData IS WHY THE ORACLE'S STAND-IN HAD TO GO** -- though in THIS half
// the instance lives in fm_global.HC rather than here, because HolyC is single pass and this is
// the last file the driver includes. See the note at the bottom of fm_global.HC.
// Until this source
// was gated the C half of the differential defined the instance itself, with a comment saying it
// would be removed when fm_app.c arrived. A comment is not a gate: two of those promises had
// already rotted, and `CFE_Status_t FM_AppData;` with no initialiser is a TENTATIVE DEFINITION
// that MERGES with NASA's silently, leaving nothing to say which object the exercise was reading.
// check_oracle_globals.py is what refuses it, by name, the moment this file joins SRC_C.
//
// ### THE MAIN LOOP IS DRIVABLE BECAUSE TWO THINGS RETURN THAT DO NOT ON A REAL SYSTEM
//
// FM_AppMain runs until CFE_ES_RunLoop says stop and then calls CFE_ES_ExitApp, which on flight
// hardware never returns. In this fixture CFE_ES_RunLoop answers from a counter and
// CFE_ES_ExitApp returns for an app of type CORE -- logging `Cannot Exit CORE Application`, which
// is the witness that it was reached. That is the same arrangement DS needed.
//
// ### FM_AppInit's NESTING IS NASA'S, INCLUDING THE COMMENT ABOUT IT
//
// The first three steps nest three deep and then NASA writes `/* Keep indentation from getting
// too deep */` and starts a fresh `if (Result == CFE_SUCCESS)`. So the function has TWO
// top-level chains rather than one, and a failure in the first chain falls through the second
// without entering it. Carried exactly, because the structure is what decides which events fire.
//
// **FM_CompressionService_Init IS CALLED UNCONDITIONALLY AND ITS RESULT IS DISCARDED**, after
// both chains, even when initialisation has already failed. In this build it returns CFE_SUCCESS
// and does nothing, so the two compression state pointers stay NULL -- see fm_global.HC.

I32 FM_AppInit();
U0 FM_AppMain();

U0 FM_AppMain()
{
  U32 RunStatus = CFE_ES_RunStatus_APP_RUN;
  CFE_SB_Buffer *BufPtr = NULL;
  I32 Result = CFE_SUCCESS;

  // Performance Log (start time counter)
  CFE_ES_PerfLogEntry(FM_APPMAIN_PERF_ID);

  /*
  ** Perform application specific initialization...
  */
  Result = FM_AppInit();

  /*
  ** Check for start-up error...
  */
  if (Result != CFE_SUCCESS) {
    /*
    ** Set request to terminate main loop...
    */
    RunStatus = CFE_ES_RunStatus_APP_ERROR;
  }

  /*
  ** Main process loop...
  */
  while (CFE_ES_RunLoop(&RunStatus) == TRUE) {
    // Performance Log (stop time counter)
    CFE_ES_PerfLogExit(FM_APPMAIN_PERF_ID);

    // Wait for the next Software Bus message
    Result = CFE_SB_ReceiveBuffer(&BufPtr, FM_AppData.CmdPipe, FM_SB_TIMEOUT);

    // Performance Log (start time counter)
    CFE_ES_PerfLogEntry(FM_APPMAIN_PERF_ID);

    if (Result == CFE_SUCCESS) {
      if (BufPtr != NULL) {
        // Process Software Bus message
        FM_TaskPipe(BufPtr);
      } else {
        // Software Bus thought it succeeded but provided a bad pointer
        CFE_EVS_SendEvent(FM_SB_RECEIVE_NULL_PTR_ERR_EID, CFE_EVS_EventType_ERROR,
                          "Main loop error: SB returned NULL pointer on success");

        // Set request to terminate main loop
        RunStatus = CFE_ES_RunStatus_APP_ERROR;
      }
    } else if (Result != CFE_SB_TIME_OUT && Result != CFE_SB_NO_MESSAGE) {
      // Process Software Bus error
      CFE_EVS_SendEvent(FM_SB_RECEIVE_ERR_EID, CFE_EVS_EventType_ERROR,
                        "Main loop error: SB receive: result = 0x%08X", Result);

      // Set request to terminate main loop
      RunStatus = CFE_ES_RunStatus_APP_ERROR;
    }
  }

  /*
  ** Send an event describing the reason for the termination...
  */
  CFE_EVS_SendEvent(FM_EXIT_ERR_EID, CFE_EVS_EventType_ERROR, "Application terminating: result = 0x%08X", Result);

  /*
  ** In case cFE Event Services is not working...
  */
  CFE_ES_WriteToSysLog("FM application terminating: result = 0x%08X\n", Result);

  /*
  ** Performance Log (stop time counter)...
  */
  CFE_ES_PerfLogExit(FM_APPMAIN_PERF_ID);

  /*
  ** Let cFE kill the task (and any child tasks)...
  */
  CFE_ES_ExitApp(RunStatus);
}

I32 FM_AppInit()
{
  U8 *ErrText = "Initialization error:";
  I32 Result = CFE_SUCCESS;

  // Initialize global data
  MemSet(&FM_AppData, 0, sizeof(FM_AppData_t));

  // Initialize housekeeping telemetry message
  CFE_MSG_Init(&FM_AppData.HkTlm.TelemetryHeader.Msg, CFE_SB_ValueToMsgId(FM_HK_TLM_MID), sizeof(FM_HkTlm_t));

  // Register for event services
  Result = CFE_EVS_Register(NULL, 0, CFE_EVS_EventFilter_BINARY);

  if (Result != CFE_SUCCESS) {
    CFE_ES_WriteToSysLog("FM App: Error registering for Event Services, RC = 0x%08X\n", Result);
  } else {
    // Create Software Bus message pipe
    Result = CFE_SB_CreatePipe(&FM_AppData.CmdPipe, FM_APP_PIPE_DEPTH, FM_APP_PIPE_NAME);
    if (Result != CFE_SUCCESS) {
      CFE_EVS_SendEvent(FM_CR_PIPE_ERR_EID, CFE_EVS_EventType_ERROR, "%s create SB input pipe: result = 0x%08X",
                        ErrText, Result);
    } else {
      // Subscribe to Housekeeping request commands
      Result = CFE_SB_Subscribe(CFE_SB_ValueToMsgId(FM_SEND_HK_MID), FM_AppData.CmdPipe);

      if (Result != CFE_SUCCESS) {
        CFE_EVS_SendEvent(FM_STARTUP_SUBSCRIB_HK_ERR_EID, CFE_EVS_EventType_ERROR,
                          "%s subscribe to HK request: result = 0x%08X", ErrText, Result);
      }
    }
  }

  // Keep indentation from getting too deep
  if (Result == CFE_SUCCESS) {
    // Subscribe to FM ground command packets
    Result = CFE_SB_Subscribe(CFE_SB_ValueToMsgId(FM_CMD_MID), FM_AppData.CmdPipe);

    if (Result != CFE_SUCCESS) {
      CFE_EVS_SendEvent(FM_STARTUP_SUBSCRIB_GCMD_ERR_EID, CFE_EVS_EventType_ERROR,
                        "%s subscribe to FM commands: result = 0x%08X", ErrText, Result);
    } else {
      // Initialize FM tables
      Result = FM_TableInit();

      if (Result != CFE_SUCCESS) {
        CFE_EVS_SendEvent(FM_STARTUP_TABLE_INIT_ERR_EID, CFE_EVS_EventType_ERROR,
                          "%s register free space table: result = 0x%08X", ErrText, Result);
      } else {
        // Create low priority child task.
        // ITS RESULT IS DISCARDED: FM_ChildInit raises its own event on each of its three
        // failures and FM_AppInit does not look. A child task that failed to start leaves
        // ChildSemaphore undefined, and FM_VerifyChildTask is what then refuses every command
        // that needs it -- so the app runs, reports healthy startup, and rejects the work.
        FM_ChildInit();

        // Application startup event message
        CFE_EVS_SendEvent(FM_INIT_INF_EID, CFE_EVS_EventType_INFORMATION,
                          "Initialization complete: version %d.%d.%d.%d", FM_MAJOR_VERSION, FM_MINOR_VERSION,
                          FM_REVISION, FM_MISSION_REV);
      }
    }
  }

  FM_CompressionService_Init();

  return Result;
}
