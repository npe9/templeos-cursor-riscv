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
// TO_LAB'S MAIN TASK -- the 1:1 translation of fsw/src/to_lab_app.c, ELEVEN functions and the
// largest of TO_lab's four gated sources. This file includes nothing (HolyC limit #13).
//
// ### EVERY ERROR EVENT HERE CARRIES NASA'S OWN LINE NUMBER, AS A LITERAL
//
// TO_lab writes `"L%d TO Can't ..."` with `__LINE__` at fourteen sites in this file alone.
// HolyC has no `__LINE__` -- it is a TempleOS `#exe` block this compiler skips -- so each one
// becomes the literal below, and **the number is the line the `__LINE__` TOKEN sits on in
// to_lab_app.c, not the line the CFE_EVS_SendEvent call starts on.** In this code the two differ
// by four to six lines at every site, so the natural transcription mistake is invisible: the text
// still reads "L201 ..." and still looks plausible.
//
// The fourteen, with the event each belongs to:
//
//     157  TBL_ERR (register)      171  TBL_ERR (load)       185  TBL_ERR (get address)
//     201  CR_PIPE_ERR             225  TLMPIPE_ERR          268  SUBSCRIBE_ERR (CmdSubscribe)
//     314  TLMOUTSOCKET_ERR        376  TLMOUTSTOP_ERR       404  TBL_PTR_NULL_ERR
//     424  TBL_BUF_LIMIT_ERR       460  UNSUBSCRIBE_ERR      510  SUBSCRIBE_ERR (from table)
//     550  SUBSCRIBE_INF           586  TBL_MANAGE_ERR
//
// check_strings compares the format string and not the argument, so nothing gates these fourteen
// numbers except an exercise that drives that exact arm.
//
// ### TO_LAB_Global IS NOT DEFINED HERE, WHICH IS A DEVIATION
//
// NASA defines the instance in this file. HolyC is single pass and the driver includes the
// headers first, so an instance here would be undefined at every use in to_lab_cmds.HC and
// to_lab_dispatch.HC, which call back into this file. to_lab_global.HC holds it instead -- the
// same forced deviation as the other ten apps.
//
// ### TO_LAB_init IS A CHAIN OF `if (status == CFE_SUCCESS)` BLOCKS, NOT A LADDER
//
// Eight of them in a row, each re-testing `status`. So a failure at any step skips every later
// step -- but **not the delete handler**: `OS_TaskInstallDeleteHandler` sits after the chain,
// unguarded, so it is installed even when initialisation failed. That is upstream and it matters,
// because TO_LAB_delete_callback then runs on a `downlink_on` that is false and closes nothing.
//
// The GetAddress step is the one irregularity, and it is NOT a defect -- which is worth writing
// down because it reads like one. GetAddress answers CFE_TBL_INFO_UPDATED (a POSITIVE status,
// not CFE_SUCCESS) for a freshly loaded table, so its own error test excludes that value and the
// block after it tests `status == CFE_SUCCESS || status == CFE_TBL_INFO_UPDATED`. The chain would
// then stop at the next plain `if (status == CFE_SUCCESS)` -- except that the block in between
// ASSIGNS `status = CFE_SB_CreatePipe(...)`, which overwrites UPDATED with SUCCESS. So the two
// command subscriptions and the telemetry pipe do happen on a first boot.
//
// The first draft of this comment claimed the opposite -- that a first-boot load skipped the
// subscriptions -- which is what reading the conditions without following the assignment gives
// you. The exercise drives both GetAddress answers.
//
// ### TO_LAB_forward_telemetry IS A do/while, AND ITS COUNTER IS WRONG BY ONE DIRECTION
//
// `PktCount++` happens on EVERY pass including the one where the receive failed, and the loop
// condition is `CfeStatus == CFE_SUCCESS && PktCount < MAX_TLM_PKTS`. So it forwards at most
// MAX_TLM_PKTS packets but counts the empty pass too -- and because it is a do/while, the receive
// is attempted once even when the pipe id is zero.
//
// **OsStatus IS WHAT CARRIES THE SEND VERDICT, AND IT IS SET IN TWO PLACES.** It is zeroed before
// the loop, set to OS_SUCCESS whenever a packet arrives and sending is not suppressed, and only
// then overwritten by OS_SocketSendTo. So if `downlink_on` is false the send is skipped and
// OsStatus stays OS_SUCCESS -- which is what stops the suppress latch from firing on a system
// that has simply not been enabled yet. A translation that initialised OsStatus inside the loop,
// or tested the send's return directly, would latch suppression on the first packet.
//
// ### TO_LAB_ManageTables PASSES A `void *` WHERE A `void **` IS MEANT
//
// NASA writes `CFE_TBL_GetAddress((void *)&TO_LAB_Global.SubsTblPtr, ...)` -- one star short of
// the parameter type, which C accepts silently because `void *` converts to anything. The
// ADDRESS is right and the cast is wrong, so it works; the translation spells the real type.

I32 TO_LAB_CmdSubscribe(U32 MsgIdValue);
U0 TO_LAB_AppMain();
U0 TO_LAB_delete_callback();
I32 TO_LAB_init();
U0 TO_LAB_process_commands();
U0 TO_LAB_openTLM();
U0 TO_LAB_forward_telemetry();
I32 TO_LAB_ValidateSubTable(U8 *TblPtr);
U16 TO_LAB_UnsubscribeFromTlmPipe();
U16 TO_LAB_UpdateSubscriptionsFromTable();
U0 TO_LAB_ManageTables();

/* * * * * * * * * * * * * * * * * * * * * * * * * * * * * * * * * * */
/*                                                                   */
/* TO_LAB_AppMain() -- Application entry point and main process loop */
/*                                                                   */
/* * * * * * * * * * * * * * * * * * * * * * * * * * * * * * * * * * */
U0 TO_LAB_AppMain()
{
  U32 RunStatus = CFE_ES_RunStatus_APP_RUN;
  I32 status;

  CFE_ES_PerfLogEntry(TO_LAB_MAIN_TASK_PERF_ID);

  status = TO_LAB_init();

  if (status != CFE_SUCCESS) {
    /*
    ** Set request to terminate main loop...
    */
    RunStatus = CFE_ES_RunStatus_APP_ERROR;
  } else {
    /* Defer subscribing until the system is operational will avoid
     * possibly seeing MsgLimit errors due to the apps sending many
     * events at start up */
    CFE_ES_WaitForStartupSync(TO_LAB_STARTUP_SYNC_TIMEOUT);
    TO_LAB_UpdateSubscriptionsFromTable();
  }

  /*
  ** TO RunLoop
  */
  while (CFE_ES_RunLoop(&RunStatus) == TRUE) {
    CFE_ES_PerfLogExit(TO_LAB_MAIN_TASK_PERF_ID);

    /* NOTE: activity in this function is indicated by TO_LAB_SOCKET_SEND_PERF_ID,
     * so it does not need to be included within TO_LAB_MAIN_TASK_PERF_ID. */
    TO_LAB_forward_telemetry();

    CFE_ES_PerfLogEntry(TO_LAB_MAIN_TASK_PERF_ID);

    TO_LAB_process_commands();

    TO_LAB_ManageTables();
  }

  CFE_ES_ExitApp(RunStatus);
}

/*
** TO delete callback function.
** This function will be called in the event that the TO app is killed.
** It will close the network socket for TO
*/
U0 TO_LAB_delete_callback()
{
  OS_printf("TO delete callback -- Closing TO Network socket.\n");
  if (TO_LAB_Global.downlink_on) {
    OS_close(TO_LAB_Global.TLMsockid);
  }
}

/* * * * * * * * * * * * * * * * * * * * * * * * * * * * * * * * * */
/*                                                                 */
/* TO_LAB_init() -- TO initialization                              */
/*                                                                 */
/* * * * * * * * * * * * * * * * * * * * * * * * * * * * * * * * * */
I32 TO_LAB_init()
{
  I32 status;
  U8 *TblPtr;
  U8 VersionString[TO_LAB_CFG_MAX_VERSION_STR_LEN];

  /* Zero out the global data structure */
  MemSet(&TO_LAB_Global, 0, sizeof(TO_LAB_GlobalData_t));

  TO_LAB_Global.AllowPassthru = TRUE;
  TO_LAB_Global.downlink_on = FALSE;

  /*
  ** Register with EVS
  */
  status = CFE_EVS_Register(NULL, 0, CFE_EVS_EventFilter_BINARY);
  if (status != CFE_SUCCESS) {
    CFE_ES_WriteToSysLog("TO_LAB: Error registering for Event Services, RC = 0x%08X\n", status);
  }

  if (status == CFE_SUCCESS) {
    /*
    ** Initialize housekeeping packet (clear user data area)...
    */
    CFE_MSG_Init(&TO_LAB_Global.HkTlm.TelemetryHeader.Msg, CFE_SB_ValueToMsgId(TO_LAB_HK_TLM_MID),
                 sizeof(TO_LAB_HkTlm_t));

    status = CFE_TBL_Register(&TO_LAB_Global.SubsTblHandle, "Subscriptions",
                              sizeof(TO_LAB_Subs_t), CFE_TBL_OPT_DEFAULT,
                              &TO_LAB_ValidateSubTable);

    if (status != CFE_SUCCESS) {
      CFE_EVS_SendEvent(TO_LAB_TBL_ERR_EID, CFE_EVS_EventType_ERROR,
                        "L%d TO Can't register table status %i", 157, status);
    }
  }

  if (status == CFE_SUCCESS) {
    status = CFE_TBL_Load(TO_LAB_Global.SubsTblHandle, CFE_TBL_SRC_FILE, "/cf/to_lab_sub.tbl");

    if (status != CFE_SUCCESS) {
      CFE_EVS_SendEvent(TO_LAB_TBL_ERR_EID, CFE_EVS_EventType_ERROR,
                        "L%d TO Can't load table status %i", 171, status);
    }
  }

  if (status == CFE_SUCCESS) {
    status = CFE_TBL_GetAddress(&TblPtr, TO_LAB_Global.SubsTblHandle);

    if (status != CFE_SUCCESS && status != CFE_TBL_INFO_UPDATED) {
      CFE_EVS_SendEvent(TO_LAB_TBL_ERR_EID, CFE_EVS_EventType_ERROR,
                        "L%d TO Can't get table addr status %i", 185, status);
    }
  }

  if (status == CFE_SUCCESS || status == CFE_TBL_INFO_UPDATED) {
    TO_LAB_Global.SubsTblPtr = TblPtr(TO_LAB_Subs_t *); /* Save returned address */

    /* Subscribe to my commands */
    status = CFE_SB_CreatePipe(&TO_LAB_Global.Cmd_pipe, TO_LAB_PLATFORM_CMD_PIPE_DEPTH,
                               "TO_LAB_CMD_PIPE");
    if (status != CFE_SUCCESS) {
      CFE_EVS_SendEvent(TO_LAB_CR_PIPE_ERR_EID, CFE_EVS_EventType_ERROR,
                        "L%d TO Can't create cmd pipe status %i", 201, status);
    }
  }

  if (status == CFE_SUCCESS) {
    status = TO_LAB_CmdSubscribe(TO_LAB_CMD_MID);
  }

  if (status == CFE_SUCCESS) {
    status = TO_LAB_CmdSubscribe(TO_LAB_SEND_HK_MID);
  }

  if (status == CFE_SUCCESS) {
    /* Create TO TLM pipe */
    status = CFE_SB_CreatePipe(&TO_LAB_Global.Tlm_pipe, TO_LAB_PLATFORM_TLM_PIPE_DEPTH,
                               "TO_LAB_TLM_PIPE");
    if (status != CFE_SUCCESS) {
      CFE_EVS_SendEvent(TO_LAB_TLMPIPE_ERR_EID, CFE_EVS_EventType_ERROR,
                        "L%d TO Can't create Tlm pipe status %i", 225, status);
    }
  }

  if (status == CFE_SUCCESS) {
    CFE_Config_GetVersionString(VersionString, TO_LAB_CFG_MAX_VERSION_STR_LEN, "TO Lab",
                                TO_LAB_VERSION, TO_LAB_BUILD_CODENAME, TO_LAB_LAST_OFFICIAL);

    CFE_EVS_SendEvent(TO_LAB_INIT_INF_EID, CFE_EVS_EventType_INFORMATION,
                      "TO Lab Initialized.%s, Awaiting enable command.", VersionString);
  }

  /*
   ** Install the delete handler
   */
  OS_TaskInstallDeleteHandler(&TO_LAB_delete_callback);

  return status;
}

/* * * * * * * * * * * * * * * * * * * * * * * * * * * * * * * * * */
/*                                                                 */
/* TO_LAB_CmdSubscribe() -- Subscribes to command message          */
/*                                                                 */
/* * * * * * * * * * * * * * * * * * * * * * * * * * * * * * * * * */
I32 TO_LAB_CmdSubscribe(U32 MsgIdValue)
{
  I32 status;
  status = CFE_SB_Subscribe(CFE_SB_ValueToMsgId(MsgIdValue), TO_LAB_Global.Cmd_pipe);

  if (status != CFE_SUCCESS) {
    CFE_EVS_SendEvent(TO_LAB_SUBSCRIBE_ERR_EID, CFE_EVS_EventType_ERROR,
                      "L%d TO Can't subscribe to stream 0x%x status %i", 268, MsgIdValue, status);
  }

  return status;
}

/* * * * * * * * * * * * * * * * * * * * * * * * * * * * * * * * * */
/*                                                                 */
/* TO_LAB_process_commands() -- Process command pipe message       */
/*                                                                 */
/* * * * * * * * * * * * * * * * * * * * * * * * * * * * * * * * * */
U0 TO_LAB_process_commands()
{
  CFE_SB_Buffer *SBBufPtr;
  I32 Status;

  /* Exit command processing loop if no message received. */
  while (1) {
    Status = CFE_SB_ReceiveBuffer(&SBBufPtr, TO_LAB_Global.Cmd_pipe, CFE_SB_POLL);
    if (Status != CFE_SUCCESS) {
      break;
    }

    TO_LAB_TaskPipe(SBBufPtr);
  }
}

/* * * * * * * * * * * * * * * * * * * * * * * * * * * * * * * * * */
/*                                                                 */
/* TO_LAB_openTLM() -- Open TLM                                    */
/*                                                                 */
/* * * * * * * * * * * * * * * * * * * * * * * * * * * * * * * * * */
U0 TO_LAB_openTLM()
{
  I32 status;

  status = OS_SocketOpen(&TO_LAB_Global.TLMsockid, OS_SocketDomain_INET, OS_SocketType_DATAGRAM);
  if (status != OS_SUCCESS) {
    CFE_EVS_SendEvent(TO_LAB_TLMOUTSOCKET_ERR_EID, CFE_EVS_EventType_ERROR,
                      "L%d, TO TLM socket error: %d", 314, status);
  }

  /*---------------- Add static arp entries ----------------*/
}

/* * * * * * * * * * * * * * * * * * * * * * * * * * * * * * * * * */
/*                                                                 */
/* TO_LAB_forward_telemetry() -- Forward telemetry                 */
/*                                                                 */
/* * * * * * * * * * * * * * * * * * * * * * * * * * * * * * * * * */
U0 TO_LAB_forward_telemetry()
{
  OS_SockAddr_t d_addr;
  I32 OsStatus;
  I32 CfeStatus;
  CFE_SB_Buffer *SBBufPtr;
  U8 *NetBufPtr;
  I64 NetBufSize;
  U32 PktCount = 0;
  U16 PortNum = TO_LAB_MISSION_TLM_PORT + CFE_PSP_GetProcessorId() - 1;

  OS_SocketAddrInit(&d_addr, OS_SocketDomain_INET);
  OS_SocketAddrSetPort(&d_addr, PortNum);
  OS_SocketAddrFromString(&d_addr, TO_LAB_Global.tlm_dest_IP);
  OsStatus = 0;

  do {
    CfeStatus = CFE_SB_ReceiveBuffer(&SBBufPtr, TO_LAB_Global.Tlm_pipe,
                                     TO_LAB_PLATFORM_TLM_PIPE_TIMEOUT);

    if (CfeStatus == CFE_SUCCESS && TO_LAB_Global.suppress_sendto == FALSE) {
      OsStatus = OS_SUCCESS;

      if (TO_LAB_Global.downlink_on == TRUE) {
        CFE_ES_PerfLogEntry(TO_LAB_SOCKET_SEND_PERF_ID);

        CfeStatus = TO_LAB_EncodeOutputMessage(SBBufPtr, &NetBufPtr, &NetBufSize);

        if (CfeStatus != CFE_SUCCESS) {
          CFE_EVS_SendEvent(TO_LAB_ENCODE_ERR_EID, CFE_EVS_EventType_ERROR,
                            "Error packing output: %d\n", CfeStatus);
        } else {
          OsStatus = OS_SocketSendTo(TO_LAB_Global.TLMsockid, NetBufPtr, NetBufSize, &d_addr);
        }

        CFE_ES_PerfLogExit(TO_LAB_SOCKET_SEND_PERF_ID);
      }

      if (OsStatus < 0) {
        CFE_EVS_SendEvent(TO_LAB_TLMOUTSTOP_ERR_EID, CFE_EVS_EventType_ERROR,
                          "L%d TO sendto error %d. Tlm output suppressed\n", 376, OsStatus);
        TO_LAB_Global.suppress_sendto = TRUE;
      }
    }
    /* If CFE_SB_status != CFE_SUCCESS, then no packet was received from CFE_SB_ReceiveBuffer() */

    PktCount++;
  } while (CfeStatus == CFE_SUCCESS && PktCount < TO_LAB_PLATFORM_MAX_TLM_PKTS);
}

/* * * * * * * * * * * * * * * * * * * * * * * * * * * * * * * * * */
/*                                                                 */
/* TO_LAB_ValidateSubTable() -- Validate subscription table input  */
/*                                                                 */
/* * * * * * * * * * * * * * * * * * * * * * * * * * * * * * * * * */
I32 TO_LAB_ValidateSubTable(U8 *TblPtr)
{
  TO_LAB_Subs_t *SubsTblPtr;
  TO_LAB_Sub_t *SubEntry;
  I32 ValidationStatus = CFE_SUCCESS; /* default to success unless error is found */
  U16 TableIndex;

  if (TblPtr == NULL) {
    CFE_EVS_SendEvent(TO_LAB_TBL_PTR_NULL_ERR_EID, CFE_EVS_EventType_ERROR,
                      "L%d TO Lab Table Validation Error: null table pointer input", 404);
    ValidationStatus = CFE_STATUS_VALIDATION_FAILURE;
  } else {
    /* Loop through table entries and validate each entry */
    SubsTblPtr = TblPtr(TO_LAB_Subs_t *);
    for (TableIndex = 0; TableIndex < TO_LAB_MISSION_MAX_SUBSCRIPTIONS; TableIndex++) {
      SubEntry = &SubsTblPtr->Subs[TableIndex];
      if (!CFE_SB_IsValidMsgId(SubEntry->Stream)) {
        /* An invalid MsgId indicates the end of the table */
        break;
      } else if (SubEntry->BufLimit > TO_LAB_PLATFORM_TLM_PIPE_DEPTH) {
        CFE_EVS_SendEvent(TO_LAB_TBL_BUF_LIMIT_ERR_EID, CFE_EVS_EventType_ERROR,
                          "L%d TO Lab Table Validation Error: entry %u buf limit %u above max %u",
                          424, TableIndex, SubEntry->BufLimit, TO_LAB_PLATFORM_TLM_PIPE_DEPTH);
        ValidationStatus = CFE_STATUS_VALIDATION_FAILURE;
      }
    }
  }

  return ValidationStatus;
}

/* * * * * * * * * * * * * * * * * * * * * * * * * * * * * * * * * */
/*                                                                 */
/* TO_LAB_UnsubscribeFromTlmPipe() -- Unsubscribe from telem pipe  */
/*                                                                 */
/* * * * * * * * * * * * * * * * * * * * * * * * * * * * * * * * * */
U16 TO_LAB_UnsubscribeFromTlmPipe()
{
  I32 UnsubscribeResult;
  U16 ActiveSubsIndex;
  U32 *MsgIdPtr;
  U16 UnsubscribeCount = 0;

  /* Loop through table entries and attempt to subscribe to each packet */
  for (ActiveSubsIndex = 0; ActiveSubsIndex < TO_LAB_MISSION_MAX_SUBSCRIPTIONS; ActiveSubsIndex++) {
    MsgIdPtr = &TO_LAB_Global.ActiveSubs[ActiveSubsIndex];
    if (CFE_SB_IsValidMsgId(*MsgIdPtr)) {
      UnsubscribeResult = CFE_SB_Unsubscribe(*MsgIdPtr, TO_LAB_Global.Tlm_pipe);
      if (UnsubscribeResult != CFE_SUCCESS) {
        CFE_EVS_SendEvent(TO_LAB_UNSUBSCRIBE_ERR_EID, CFE_EVS_EventType_ERROR,
                          "L%d TO Lab can't unsubscribe from stream 0x%x status %i", 460,
                          CFE_SB_MsgIdToValue(*MsgIdPtr), UnsubscribeResult);
      } else {
        TO_LAB_Global.ActiveSubs[ActiveSubsIndex] = CFE_SB_ValueToMsgId(0);
        ++UnsubscribeCount;
      }
    }
  }

  /*
  ** At this point, there should be no active subscriptions on the tlm pipe from table configs
  */
  TO_LAB_Global.ActiveSubCount = 0;

  return UnsubscribeCount;
}

/* * * * * * * * * * * * * * * * * * * * * * * * * * * * * * * * * */
/*                                                                 */
/* TO_LAB_UpdateSubscriptionsFromTable() -- Update Subscriptions   */
/*                                                                 */
/* * * * * * * * * * * * * * * * * * * * * * * * * * * * * * * * * */
U16 TO_LAB_UpdateSubscriptionsFromTable()
{
  I32 SubscribeResult;
  U16 TableIndex;
  TO_LAB_Sub_t *SubEntry;
  U16 NumberOfSubscriptions = 0;
  Bool PrevEntryInvalid = FALSE;
  U8 NumInvalidEntries = 0;

  /* Clear previous subscriptions */
  TO_LAB_UnsubscribeFromTlmPipe();

  /* Loop through table entries and attempt to subscribe to each packet */
  for (TableIndex = 0; TableIndex < TO_LAB_MISSION_MAX_SUBSCRIPTIONS; TableIndex++) {
    SubEntry = &TO_LAB_Global.SubsTblPtr->Subs[TableIndex];
    if (CFE_SB_IsValidMsgId(SubEntry->Stream)) {
      SubscribeResult = CFE_SB_SubscribeEx(SubEntry->Stream, TO_LAB_Global.Tlm_pipe,
                                           SubEntry->Flags, SubEntry->BufLimit);
      if (SubscribeResult != CFE_SUCCESS) {
        CFE_EVS_SendEvent(TO_LAB_SUBSCRIBE_ERR_EID, CFE_EVS_EventType_ERROR,
                          "L%d TO Can't subscribe to stream 0x%x status %i", 510,
                          CFE_SB_MsgIdToValue(SubEntry->Stream), SubscribeResult);
      } else {
        TO_LAB_Global.ActiveSubs[NumberOfSubscriptions] = SubEntry->Stream;
        ++NumberOfSubscriptions;
      }

      /* A valid TO Subscriptions table entry followed an invalid entry */
      if (PrevEntryInvalid) {
        CFE_ES_WriteToSysLog("Entry with stream ID 0x%04X was preceded by %d invalid entries",
                             CFE_SB_MsgIdToValue(SubEntry->Stream), NumInvalidEntries);

        PrevEntryInvalid = FALSE;
        NumInvalidEntries = 0;
      }
    } else {
      PrevEntryInvalid = TRUE;
      NumInvalidEntries++;

      CFE_EVS_SendEvent(TO_LAB_SUBSCRIBE_DBG_EID, CFE_EVS_EventType_DEBUG,
                        "TO was unable to subscribe to stream 0x%04X at entry %d",
                        CFE_SB_MsgIdToValue(SubEntry->Stream), TableIndex + 1);
    }
  }

  /* Update interal count of active subscriptions */
  TO_LAB_Global.ActiveSubCount = NumberOfSubscriptions;

  CFE_EVS_SendEvent(TO_LAB_SUBSCRIBE_INF_EID, CFE_EVS_EventType_INFORMATION,
                    "L%d TO Lab subscribed to %u messages from the table", 550,
                    NumberOfSubscriptions);

  return NumberOfSubscriptions;
}

/* * * * * * * * * * * * * * * * * * * * * * * * * * * * * * * * * */
/*                                                                 */
/* TO_LAB_ManageTables() -- Manage Subscription Table              */
/*                                                                 */
/* * * * * * * * * * * * * * * * * * * * * * * * * * * * * * * * * */
U0 TO_LAB_ManageTables()
{
  I32 Result;

  /*
  ** Must release loadable table pointers before allowing updates
  */
  CFE_TBL_ReleaseAddress(TO_LAB_Global.SubsTblHandle);
  CFE_TBL_Manage(TO_LAB_Global.SubsTblHandle);

  /*
  ** Re-acquire the pointers and check for new table data
  */
  Result = CFE_TBL_GetAddress((&TO_LAB_Global.SubsTblPtr)(U8 **), TO_LAB_Global.SubsTblHandle);

  if (Result == CFE_TBL_INFO_UPDATED) {
    /* Update subscriptions */
    TO_LAB_UpdateSubscriptionsFromTable();
  } else if (Result != CFE_SUCCESS) {
    CFE_EVS_SendEvent(TO_LAB_TBL_MANAGE_ERR_EID, CFE_EVS_EventType_ERROR,
                      "L%d Error getting new table address, RC=0x%08X", 586, Result);
  }
}

/************************/
/*  End of File Comment */
/************************/
