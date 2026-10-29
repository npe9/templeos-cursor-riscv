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
// DATA STORAGE'S ENTRY POINT -- the 1:1 translation of NASA's fsw/src/ds_app.c. Three functions
// and the LAST of DS's five live sources, which closes the eighth app.
//
// ### THE MAIN LOOP'S TIMEOUT ARM IS NOT IDLE WORK
//
// DS blocks on the software bus for DS_SB_TIMEOUT (1000 ms) rather than forever, and on a
// timeout it calls DS_TableManageDestFile and DS_TableManageFilter. NASA's comment says why:
// those are normally done in the housekeeping cycle, "but if housekeeping requests are coming at
// a rate slower than 1Hz, we perform the operations here."
//
// So DS services its tables from TWO places -- the HK request and the receive timeout -- and the
// timeout exists precisely so a slow or stopped scheduler cannot stall a table load. Taken with
// the note in ds_cmds.HC that the HK request is also the file-age clock, the whole of DS's
// periodic behaviour hangs off those two paths.
//
// ### DS_AppData IS DEFINED IN ds_global.HC, NOT HERE
//
// NASA defines it in this file. The translation puts it with its type for the reason every app
// in this port has: a HolyC `extern` outside the module loader's window is a module-local dummy,
// so a global has exactly one definition. Gating this file is what RETIRES the C half's
// stand-in, and `check_oracle_globals.py` is the deadline -- with ds_app.c in SRC_C, NASA's own
// definition and the oracle's would be two tentative definitions of one object, which C merges
// silently.
//
// ### AND ONE EVENT CANNOT BE COMPARED AS TEXT
//
// DS_INIT_INF_EID formats `data at %p` with `&DS_AppData`. A real pointer differs between the
// native C half and the RISC-V half by construction, so that line can never match. The handling
// is the one this port already uses for such events (see docs/ on EVS port closure): the
// exercise closes the EVS output port around the call and asserts the SEND COUNTER moved, so the
// event is still proven to fire without its text entering the comparison.
#ifndef DS_APP_HC
#define DS_APP_HC

// --- NO #includes: an app SOURCE includes nothing, per limit #13 -----------------------------
//
// Required order, provided by the driver: ds_cfg.HC, ds_tbl.HC, ds_msg.HC, ds_global.HC,
// ds_events.HC, ds_table.HC, ds_file.HC, ds_cmds.HC, ds_dispatch.HC -- then this file.
//
// ds_dispatch.HC carries the forward declaration of DS_AppStorePacket that breaks the two files'
// call cycle, so this one needs no declarations at all.

U0 DS_AppMain();
I32 DS_AppInitialize();

/*******************************************************************************/
// DS's entry point: initialise, then loop on the software bus until ES says stop.
//
// **THE PERFORMANCE LOG BRACKETS THE WORK, NOT THE WAIT.** PerfLogExit is called BEFORE
// CFE_SB_ReceiveBuffer and PerfLogEntry immediately after it, so the blocked time is OUTSIDE the
// measured interval. A reader expecting Entry/Exit to pair up around the loop body has it
// backwards: the pair that matters is Exit-then-Entry around the receive.
//
// `Result` IS READ AFTER THE LOOP, which is why the error event can fire at all: whatever ended
// the loop left its status in it. A timeout leaves CFE_SB_TIME_OUT -- not CFE_SUCCESS -- so an
// app that exits on a RunLoop false after a timeout still reports "terminating" with that code.
U0 DS_AppMain()
{
  CFE_SB_Buffer *BufPtr = NULL;
  I32 Result;
  U32 RunStatus = CFE_ES_RunStatus_APP_RUN;

  // Performance Log (start time counter)...
  CFE_ES_PerfLogEntry(DS_APPMAIN_PERF_ID);

  // Perform application specific initialization...
  Result = DS_AppInitialize();

  if (Result != CFE_SUCCESS) {
    RunStatus = CFE_ES_RunStatus_APP_ERROR;
  }

  // Main loop until the application is terminated...
  while (CFE_ES_RunLoop(&RunStatus)) {
    // Performance Log (stop time counter)...
    CFE_ES_PerfLogExit(DS_APPMAIN_PERF_ID);

    // Wait for a message from the software bus...
    Result = CFE_SB_ReceiveBuffer(&BufPtr, DS_AppData.CmdPipe, DS_SB_TIMEOUT);

    // Performance Log (start time counter)...
    CFE_ES_PerfLogEntry(DS_APPMAIN_PERF_ID);

    if (Result == CFE_SUCCESS) {
      // Process the software bus message...
      DS_AppPipe(BufPtr);
    } else if (Result == CFE_SB_TIME_OUT) {
      // Check for table updates. This is usually done during the housekeeping cycle, but if
      // housekeeping requests are coming at a rate slower than 1Hz, we perform the operations
      // here.
      DS_TableManageDestFile();
      DS_TableManageFilter();
    } else {
      RunStatus = CFE_ES_RunStatus_APP_ERROR;
    }
  }

  if (Result != CFE_SUCCESS) {
    CFE_EVS_SendEvent(DS_EXIT_ERR_EID, CFE_EVS_EventType_CRITICAL, "Application terminating, err = 0x%08X", Result);

    CFE_ES_WriteToSysLog("DS application terminating, err = 0x%08X\n", Result);
  }

  // Performance Log (stop time counter)...
  CFE_ES_PerfLogExit(DS_APPMAIN_PERF_ID);

  // Let cFE kill the application...
  CFE_ES_ExitApp(RunStatus);
}

/*******************************************************************************/
// Register with cFE, create the pipe, subscribe, load the tables and open the CDS.
//
// **SIX STEPS CHAINED ON ONE `Result`, AND THE CHAIN IS THE ERROR HANDLING.** Each `if (Result ==
// CFE_SUCCESS)` guards the next step, so the first failure skips every later one and falls
// through to the return. There is no cleanup: a half-initialised DS is handed back to
// DS_AppMain, which turns it into CFE_ES_RunStatus_APP_ERROR and exits. Nothing un-creates the
// pipe.
//
// NOTE THE FIRST FAILURE IS THE ONLY ONE WITHOUT AN EVENT. CFE_EVS_Register failing means event
// services are unavailable, so there is nowhere to send an event about it -- NASA writes to the
// system log instead, which is the one place that still works. The next three failures send
// events, because by then EVS is registered.
//
// THE FILE HANDLES ARE SET EXPLICITLY AFTER THE MemSet. Zero is a valid OSAL id in general, so
// OS_OBJECT_ID_UNDEFINED is written into all sixteen rather than relying on the zeroing -- and
// DS_FileSetupWrite's whole "is this destination open" test is OS_ObjectIdDefined on that field.
I32 DS_AppInitialize()
{
  I32 Result;
  I32 i = 0;

  // Initialize global data structure...
  MemSet(&DS_AppData, 0, sizeof(DS_AppData_t));

  DS_AppData.AppEnableState = DS_DEF_ENABLE_STATE;
  DS_AppData.EnableMoveFiles = DS_MOVE_FILES;

  for (i = 0; i < DS_DEST_FILE_CNT; i++) {
    DS_AppData.FileStatus[i].FileHandle = OS_OBJECT_ID_UNDEFINED;
  }

  // Initialize application event filters...
  Result = CFE_EVS_Register(NULL, 0, 0);

  if (Result != CFE_SUCCESS) {
    CFE_ES_WriteToSysLog("DS App: Error registering for Event Services, RC = 0x%08X\n", Result);
  } else {
    // Create application software bus command pipe...
    Result = CFE_SB_CreatePipe(&DS_AppData.CmdPipe, DS_APP_PIPE_DEPTH, DS_APP_PIPE_NAME);

    if (Result != CFE_SUCCESS) {
      CFE_EVS_SendEvent(DS_INIT_ERR_EID, CFE_EVS_EventType_ERROR, "Unable to create input pipe, err = 0x%08X",
                        Result);
    }
  }

  if (Result == CFE_SUCCESS) {
    // Subscribe to application housekeeping request command...
    Result = CFE_SB_Subscribe(CFE_SB_ValueToMsgId(DS_SEND_HK_MID), DS_AppData.CmdPipe);

    if (Result != CFE_SUCCESS) {
      CFE_EVS_SendEvent(DS_INIT_ERR_EID, CFE_EVS_EventType_ERROR,
                        "Unable to subscribe to HK request, err = 0x%08X", Result);
    }
  }

  if (Result == CFE_SUCCESS) {
    // Subscribe to application ground command packet...
    Result = CFE_SB_Subscribe(CFE_SB_ValueToMsgId(DS_CMD_MID), DS_AppData.CmdPipe);

    if (Result != CFE_SUCCESS) {
      CFE_EVS_SendEvent(DS_INIT_ERR_EID, CFE_EVS_EventType_ERROR,
                        "Unable to subscribe to DS commands, err = 0x%08X", Result);
    }
  }

  if (Result == CFE_SUCCESS) {
    // Initialize application tables...
    Result = DS_TableInit();
  }

  if (Result == CFE_SUCCESS) {
    // Create application Critical Data Store...
    Result = DS_TableCreateCDS();
  }

  if (Result == CFE_SUCCESS) {
    // Application startup event message...
    //
    // THE `%p` HERE IS WHY THIS EVENT'S TEXT CANNOT BE COMPARED. &DS_AppData is a real address
    // and differs between the two halves by construction; see the file header for how the
    // exercise proves the event fires anyway.
    CFE_EVS_SendEvent(DS_INIT_INF_EID, CFE_EVS_EventType_INFORMATION,
                      "Application initialized, version %d.%d.%d.%d, data at %p", DS_MAJOR_VERSION,
                      DS_MINOR_VERSION, DS_REVISION, DS_MISSION_REV, &DS_AppData);
  }

  return Result;
}

/*******************************************************************************/
// The storage gate: three states a packet can be in before it ever reaches a filter.
//
// DISABLED AND IGNORED ARE DIFFERENT COUNTERS FOR DIFFERENT REASONS. DS switched off by command
// counts Disabled; DS switched on but missing EITHER table counts Ignored -- and so does a
// packet that no filter table row names, which is counted one layer down in DS_FileStorePacket.
// So IgnoredPktCounter has two sources and DisabledPktCounter has one.
//
// BOTH TABLES ARE REQUIRED, not just the filter one. The filter table says which destination a
// packet goes to and the destination table says what that destination IS, so a packet cannot be
// stored without both -- which is why the test is an OR over the two pointers.
U0 DS_AppStorePacket(CFE_SB_MsgId MessageID, CFE_SB_Buffer *BufPtr)
{
  if (DS_AppData.AppEnableState == DS_DISABLED) {
    // Application disabled - discard packet...
    DS_AppData.DisabledPktCounter++;
  } else if ((DS_AppData.FilterTblPtr == NULL) || (DS_AppData.DestFileTblPtr == NULL)) {
    // Tables not loaded - discard packet...
    DS_AppData.IgnoredPktCounter++;
  } else {
    // Store packet in file(s)...
    DS_FileStorePacket(MessageID, BufPtr);
  }
}

#endif
