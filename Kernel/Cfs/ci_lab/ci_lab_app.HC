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
// CI_LAB'S MAIN TASK -- the 1:1 translation of fsw/src/ci_lab_app.c, five functions and the
// second of CI_lab's four gated sources. This file includes nothing (HolyC limit #13).
//
// ### WHY THIS SOURCE IS GATED BEFORE THE OTHER TWO
//
// CI_lab's three remaining sources are a call cycle: app -> dispatch (CI_LAB_TaskPipe),
// dispatch -> cmds (the four handlers), cmds -> app (CI_LAB_ResetCounters_Internal and
// CI_LAB_ReadUpLink). Cutting it at app -> dispatch costs ONE stand-in -- CI_LAB_TaskPipe, in
// both driver halves -- and gating either of the others first costs four or more. The stand-in
// is retired when ci_lab_dispatch.c is gated, which is the last step.
//
// ### CI_LAB_Global IS NOT DEFINED HERE, WHICH IS A DEVIATION
//
// NASA defines the instance in this file. HolyC is single pass and the driver includes the
// headers before the sources, so an instance defined here would be undefined at every use in
// ci_lab_cmds.HC and ci_lab_dispatch.HC, which come first. ci_lab_global.HC holds it instead --
// the same forced deviation as FM, DS and the other seven. The C half has no such constraint, so
// ci_lab_app.c defines it there as NASA wrote it, and the oracle must carry no stand-in.
//
// ### THE LOOP BOUND IN CI_LAB_ReadUpLink IS UPSTREAM AND WRONG BY ONE
//
// `for (i = 0; i <= CI_LAB_PLATFORM_MAX_INGEST_PKTS; i++)` runs ELEVEN times for a configured
// maximum of ten. Kept verbatim -- it is NASA's code and the constant is named "MAX_INGEST_PKTS",
// so the off-by-one is a real upstream defect and not a translation choice. It is also invisible
// unless every receive succeeds: with a short supply the loop breaks early and ten and eleven
// look the same. The exercise budgets twelve datagrams and asserts the receive count is 11.
//
// ### THE BUFFER IS ONLY RELEASED TO SB ON SUCCESS
//
// CI_LAB_Global.NetBufPtr is cleared ONLY when CFE_SB_TransmitBuffer succeeded, because SB has
// taken ownership of the buffer at that point. On any failure the pointer is kept and the SAME
// buffer is reused on the next pass, so a bad packet does not leak an SB buffer. A translation
// that cleared it unconditionally would leak one buffer per bad packet and print identical text.
//
// And `IngestPackets++` happens BEFORE the transmit, so it counts successful DECODES, not
// successful sends -- a decoded packet that SB refuses bumps both IngestPackets and the ingest
// error event. Upstream, and the exercise shows it.
//
// ### A FAILED DECODE RAISES THE *SEND* ERROR EVENT TOO
//
// The event is keyed off `CfeStatus` after BOTH the decode and the transmit, not nested in the
// transmit's own else. So a decode failure increments IngestErrors AND raises
// CI_LAB_INGEST_SEND_ERR_EID. A translation that put the event inside an `else` of the decode
// test would read as correct and pass every static gate.
//
// ### CI_LAB_delete_callback HAS NO CALLER IN CI_lab
//
// OSAL invokes it, when the task is deleted. It is defined BEFORE CI_LAB_TaskInit, which is both
// NASA's order and what single-pass HolyC needs for `&CI_LAB_delete_callback` to be a real
// address. The driver's OS_TaskInstallDeleteHandler stores the pointer and the exercise calls it
// through that pointer; its OS_printf line is the witness, because a return code cannot tell a
// reached callback from a skipped one.

U0 CI_LAB_AppMain();
U0 CI_LAB_delete_callback();
U0 CI_LAB_TaskInit();
U0 CI_LAB_ResetCounters_Internal();
U0 CI_LAB_ReadUpLink();

/** * * * * * * * * * * * * * * * * * * * * * * * * * * * * * * * * * * * * * */
/*                                                                            */
/* Application entry point and main process loop                              */
/* Purpose: This is the Main task event loop for the Command Ingest Task      */
/*            The task handles all interfaces to the data system through      */
/*            the software bus. There is one pipeline into this task          */
/*            The task is scheduled by input into this pipeline.              */
/*            It can receive Commands over this pipeline                      */
/*            and acts accordingly to process them.                           */
/*                                                                            */
/* * * * * * * * * * * * * * * * * * * * * * * * * * * * * * *  * *  * * * * **/
U0 CI_LAB_AppMain()
{
  I32 status;
  U32 RunStatus = CFE_ES_RunStatus_APP_RUN;
  CFE_SB_Buffer *SBBufPtr;

  CFE_ES_PerfLogEntry(CI_LAB_MAIN_TASK_PERF_ID);

  CI_LAB_TaskInit();

  /*
  ** CI Runloop
  */
  while (CFE_ES_RunLoop(&RunStatus) == TRUE) {
    CFE_ES_PerfLogExit(CI_LAB_MAIN_TASK_PERF_ID);

    /* Receive SB buffer, configurable timeout */
    status = CFE_SB_ReceiveBuffer(&SBBufPtr, CI_LAB_Global.CommandPipe, CI_LAB_PLATFORM_SB_RECEIVE_TIMEOUT);

    CFE_ES_PerfLogEntry(CI_LAB_MAIN_TASK_PERF_ID);

    if (status == CFE_SUCCESS) {
      CI_LAB_TaskPipe(SBBufPtr);
    }

    /* Regardless of packet vs timeout, always process uplink queue if not scheduled */
    if (CI_LAB_Global.SocketConnected && !CI_LAB_Global.Scheduled) {
      CI_LAB_ReadUpLink();
    }
  }

  CFE_ES_ExitApp(RunStatus);
}

/*
** CI delete callback function.
** This function will be called in the event that the CI app is killed.
** It will close the network socket for CI
*/
U0 CI_LAB_delete_callback()
{
  OS_printf("CI delete callback -- Closing CI Network socket.\n");
  OS_close(CI_LAB_Global.SocketID);
}

/* * * * * * * * * * * * * * * * * * * * * * * * * * * * * * * * * * * * * *  */
/*                                                                            */
/* CI initialization                                                          */
/*                                                                            */
/* * * * * * * * * * * * * * * * * * * * * * * * * * * * * * * * * * * * * * **/
U0 CI_LAB_TaskInit()
{
  I32 status;
  U16 DefaultListenPort;
  U8 VersionString[CI_LAB_CFG_MAX_VERSION_STR_LEN];

  MemSet(&CI_LAB_Global, 0, sizeof(CI_LAB_GlobalData_t));

  CI_LAB_Global.AllowPassthrough = TRUE;

  status = CFE_EVS_Register(NULL, 0, CFE_EVS_EventFilter_BINARY);
  if (status != CFE_SUCCESS) {
    CFE_ES_WriteToSysLog("CI_LAB: Error registering for Event Services, RC = 0x%08X\n", status);
  }

  status = CFE_SB_CreatePipe(&CI_LAB_Global.CommandPipe, CI_LAB_PLATFORM_PIPE_DEPTH, "CI_LAB_CMD_PIPE");
  if (status == CFE_SUCCESS) {
    status = CFE_SB_Subscribe(CFE_SB_ValueToMsgId(CI_LAB_CMD_MID), CI_LAB_Global.CommandPipe);
    if (status != CFE_SUCCESS) {
      CFE_EVS_SendEvent(CI_LAB_SB_SUBSCRIBE_CMD_ERR_EID, CFE_EVS_EventType_ERROR,
                        "Error subscribing to SB Commands, RC = 0x%08X", status);
    }

    status = CFE_SB_Subscribe(CFE_SB_ValueToMsgId(CI_LAB_SEND_HK_MID), CI_LAB_Global.CommandPipe);
    if (status != CFE_SUCCESS) {
      CFE_EVS_SendEvent(CI_LAB_SB_SUBSCRIBE_HK_ERR_EID, CFE_EVS_EventType_ERROR,
                        "Error subscribing to SB HK Request, RC = 0x%08X", status);
    }

    status = CFE_SB_Subscribe(CFE_SB_ValueToMsgId(CI_LAB_READ_UPLINK_MID), CI_LAB_Global.CommandPipe);
    if (status != CFE_SUCCESS) {
      CFE_EVS_SendEvent(CI_LAB_SB_SUBSCRIBE_UL_ERR_EID, CFE_EVS_EventType_ERROR,
                        "Error subscribing to SB Read Uplink Request, RC = 0x%08X", status);
    }
  } else {
    CFE_EVS_SendEvent(CI_LAB_CR_PIPE_ERR_EID, CFE_EVS_EventType_ERROR,
                      "Error creating SB Command Pipe, RC = 0x%08X", status);
  }

  status = OS_SocketOpen(&CI_LAB_Global.SocketID, OS_SocketDomain_INET, OS_SocketType_DATAGRAM);
  if (status != OS_SUCCESS) {
    CFE_EVS_SendEvent(CI_LAB_SOCKETCREATE_ERR_EID, CFE_EVS_EventType_ERROR,
                      "CI: create socket failed = %d", status);
  } else {
    OS_SocketAddrInit(&CI_LAB_Global.SocketAddress, OS_SocketDomain_INET);
    DefaultListenPort = CI_LAB_MISSION_BASE_UDP_PORT + CFE_PSP_GetProcessorId() - 1;
    OS_SocketAddrSetPort(&CI_LAB_Global.SocketAddress, DefaultListenPort);

    status = OS_SocketBind(CI_LAB_Global.SocketID, &CI_LAB_Global.SocketAddress);

    if (status != OS_SUCCESS) {
      CFE_EVS_SendEvent(CI_LAB_SOCKETBIND_ERR_EID, CFE_EVS_EventType_ERROR,
                        "CI: bind socket failed = %d", status);
    } else {
      CI_LAB_Global.SocketConnected = TRUE;
      CFE_ES_WriteToSysLog("CI_LAB listening on UDP port: %u\n", DefaultListenPort);
    }
  }

  CI_LAB_ResetCounters_Internal();

  /*
  ** Install the delete handler
  */
  OS_TaskInstallDeleteHandler(&CI_LAB_delete_callback);

  CFE_MSG_Init(&CI_LAB_Global.HkTlm.TelemetryHeader.Msg, CFE_SB_ValueToMsgId(CI_LAB_HK_TLM_MID),
               sizeof(CI_LAB_HkTlm_t));

  CFE_Config_GetVersionString(VersionString, CI_LAB_CFG_MAX_VERSION_STR_LEN, "CI Lab App",
                              CI_LAB_VERSION, CI_LAB_BUILD_CODENAME, CI_LAB_LAST_OFFICIAL);

  CFE_EVS_SendEvent(CI_LAB_INIT_INF_EID, CFE_EVS_EventType_INFORMATION, "CI Lab Initialized.%s",
                    VersionString);
}

/* * * * * * * * * * * * * * * * * * * * * * * * * * * * * * * * * * * * * * **/
/*                                                                            */
/*  Purpose:                                                                  */
/*         This function resets all the global counter variables that are     */
/*         part of the task telemetry.                                        */
/*                                                                            */
/* * * * * * * * * * * * * * * * * * * * * * * *  * * * * * * *  * *  * * * * */
U0 CI_LAB_ResetCounters_Internal()
{
  /* Status of commands processed by CI task */
  CI_LAB_Global.HkTlm.Payload.CommandCounter = 0;
  CI_LAB_Global.HkTlm.Payload.CommandErrorCounter = 0;

  /* Status of packets ingested by CI task */
  CI_LAB_Global.HkTlm.Payload.IngestPackets = 0;
  CI_LAB_Global.HkTlm.Payload.IngestErrors = 0;
}

/* * * * * * * * * * * * * * * * * * * * * * * * * * * * * * * * * * * * * * **/
/*                                                                            */
/* --                                                                         */
/*                                                                            */
/* * * * * * * * * * * * * * * * * * * * * * * * * * * * * * * * * * * * * * **/
U0 CI_LAB_ReadUpLink()
{
  I64 i;
  I32 OsStatus;

  I32 CfeStatus;
  CFE_SB_Buffer *SBBufPtr;

  for (i = 0; i <= CI_LAB_PLATFORM_MAX_INGEST_PKTS; i++) {
    if (CI_LAB_Global.NetBufPtr == NULL) {
      CI_LAB_GetInputBuffer(&CI_LAB_Global.NetBufPtr, &CI_LAB_Global.NetBufSize);
    }

    if (CI_LAB_Global.NetBufPtr == NULL) {
      break;
    }

    OsStatus = OS_SocketRecvFrom(CI_LAB_Global.SocketID, CI_LAB_Global.NetBufPtr,
                                 CI_LAB_Global.NetBufSize, &CI_LAB_Global.SocketAddress,
                                 CI_LAB_PLATFORM_UPLINK_RECEIVE_TIMEOUT);
    if (OsStatus > 0) {
      CFE_ES_PerfLogEntry(CI_LAB_SOCKET_RCV_PERF_ID);
      CfeStatus = CI_LAB_DecodeInputMessage(CI_LAB_Global.NetBufPtr, OsStatus, &SBBufPtr);
      if (CfeStatus != CFE_SUCCESS) {
        CI_LAB_Global.HkTlm.Payload.IngestErrors++;
      } else {
        CI_LAB_Global.HkTlm.Payload.IngestPackets++;
        CfeStatus = CFE_SB_TransmitBuffer(SBBufPtr, FALSE);
      }
      CFE_ES_PerfLogExit(CI_LAB_SOCKET_RCV_PERF_ID);

      if (CfeStatus == CFE_SUCCESS) {
        /* Set NULL so a new buffer will be obtained next time around */
        CI_LAB_Global.NetBufPtr = NULL;
        CI_LAB_Global.NetBufSize = 0;
      } else {
        CFE_EVS_SendEvent(CI_LAB_INGEST_SEND_ERR_EID, CFE_EVS_EventType_ERROR,
                          "CI_LAB: Ingest failed, status=%d\n", CfeStatus);
      }
    } else {
      break; /* no (more) messages */
    }
  }
}
