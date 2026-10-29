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
// FM'S CHILD TASK -- the 1:1 translation of fsw/src/fm_child.c, FM's largest source and the one
// that does the actual work. Twenty-one functions. This file includes nothing (limit #13).
//
// ### EVERYTHING FM ACTUALLY DOES HAPPENS HERE, ON A LOWER-PRIORITY TASK
//
// fm_cmds.c only verifies and enqueues. The child task takes one entry at a time off a
// three-deep queue and performs it: the copy, the move, the directory walk, the CRC. The split
// exists because a ground command must not block the main loop -- a directory listing stats
// every entry and sleeps every FM_CHILD_STAT_SLEEP_FILECOUNT files, which could take seconds.
//
// THE HANDSHAKE IS A COUNTING SEMAPHORE PLUS A MUTEX-GUARDED COUNT. The parent gives
// ChildSemaphore and increments ChildQueueCount under ChildQueueCountSem; the child takes the
// semaphore, processes ChildQueue[ChildReadIndex], and decrements the count under the same mutex.
// FM_ChildLoop TERMINATES ONLY by a take failure or a broken handshake -- an empty queue or a
// read index past the end are both fatal to the task, not retried.
//
// ### THE FIXTURE MAKES THIS DRIVABLE WITHOUT A SCHEDULER, AND THAT WAS CHECKED FIRST
//
// `OS_TaskCreate` RECORDS the entry point and does not call it, so FM_ChildInit returns without
// running the loop inline and FM_ChildTask can be driven on its own. `OS_TaskExit` RETURNS, so
// CFE_ES_ExitChildTask returns and FM_ChildTask returns -- the same thing CFE_ES_ExitApp needed
// for DS. And `OS_CountSemTake` never blocks, so FM_ChildLoop's exit depends entirely on FM's own
// bookkeeping: with an empty queue it leaves after one pass. Had the fixture's Take blocked, or
// had anything re-raised ChildQueueCount, the loop would spin forever IDENTICALLY IN BOTH HALVES
// -- a four-minute timeout rather than a diff, which is the shape FS_DIR_READ_MAX guards against
// on the directory side.
//
// ### THE HAZARDS, COUNTED BEFORE A LINE WAS WRITTEN
//
//   * **TWO limit #28 sites, and they are the only two in all of FM.**
//     `(int)FM_AppData.ChildReadIndex` (a uint8) in FM_ChildLoop and
//     `(int)CmdArgs->CommandCode` (a uint16) in FM_ChildProcess. A widening cast of a narrow
//     lvalue reads four bytes from its address in HolyC, so both are hoisted to a local. The
//     other five `(int)` casts in this file are on uint32 members -- same width, no relabel.
//   * **FOUR limit #27 local initialisers**, all `char x[N] = "\0"` or `= ""`, which in C
//     zero-fills the WHOLE array. Each becomes a declaration plus an explicit MemSet.
//     `Filename[2 * CFE_MISSION_MAX_PATH_LEN]` keeps its DOUBLE bound: it holds a directory and
//     an entry name concatenated, and collapsing it to one path length would overflow.
//   * **ONE limit #9 site**, `sizeof(ListEntry->EntryName)`, which becomes the named constant.
//   * ZERO pointer `+=`, zero `&arr[i] +`, zero shifts, zero `fn(...)->m`, zero by-value class
//     parameters. That list is the result of grepping for each shape rather than waiting for the
//     differential -- which is what fm_cmds.c's `+=` defect cost.
//
// ### NASA'S `#ifndef OS_DIRENTRY_NAME` FALLBACK IS DROPPED DELIBERATELY
//
// fm_child.c opens with a compatibility shim that defines OS_DIRENTRY_NAME as `(x).d_name` when
// OSAL has not. OSAL HAS, in osapi-dir.h, so the block is dead in the real build -- and
// `d_name` is not a member of `os_dirent_t` at all, so carrying it would define a macro that
// cannot compile if anything used it. The driver supplies OS_DIRENTRY_NAME.
//
// FM_QUEUE_SEM_NAME is also defined in fm_child.c rather than in a config header; it is carried
// in fm_cfg.HC with a note, because it is the one name in FM a mission cannot override.

// THE PROTOTYPES. fm_child.h's list in NASA's order, and HERE THEY ARE NOT OPTIONAL:
// FM_ChildInit passes `FM_ChildTask` to CFE_ES_CreateChildTask and FM_ChildProcess switches to
// thirteen handlers, all defined later in the file.
I32 FM_ChildInit();
U0 FM_ChildTask();
U0 FM_ChildLoop();
U0 FM_ChildProcess();
U0 FM_ChildCopyCmd(FM_ChildQueueEntry_t *CmdArgs);
U0 FM_ChildMoveCmd(FM_ChildQueueEntry_t *CmdArgs);
U0 FM_ChildRenameCmd(FM_ChildQueueEntry_t *CmdArgs);
U0 FM_ChildDeleteCmd(FM_ChildQueueEntry_t *CmdArgs);
U0 FM_ChildDeleteAllFilesCmd(FM_ChildQueueEntry_t *CmdArgs);
U0 FM_ChildDecompressFileCmd(FM_ChildQueueEntry_t *CmdArgs);
U0 FM_ChildConcatFilesCmd(FM_ChildQueueEntry_t *CmdArgs);
U0 FM_ChildFileInfoCmd(FM_ChildQueueEntry_t *CmdArgs);
U0 FM_ChildCreateDirectoryCmd(FM_ChildQueueEntry_t *CmdArgs);
U0 FM_ChildDeleteDirectoryCmd(FM_ChildQueueEntry_t *CmdArgs);
U0 FM_ChildDirListFileCmd(FM_ChildQueueEntry_t *CmdArgs);
U0 FM_ChildDirListPktCmd(FM_ChildQueueEntry_t *CmdArgs);
U0 FM_ChildSetPermissionsCmd(FM_ChildQueueEntry_t *CmdArgs);
Bool FM_ChildDirListFileInit(U32 *FileHandlePtr, U8 *Directory, U8 *Filename);
U0 FM_ChildDirListFileLoop(U32 DirId, U32 FileHandle, U8 *Directory, U8 *DirWithSep, U8 *Filename,
                           U8 GetSizeTimeMode);
I32 FM_ChildSizeTimeMode(U8 *Filename, U32 *FileSize, U32 *FileTime, U32 *FileMode);
U0 FM_ChildSleepStat(U8 *Filename, FM_DirListEntry_t *DirListData, I32 *FilesTillSleep,
                     Bool GettingSize);

I32 FM_ChildInit()
{
  I32 TaskTextLen = CFE_MISSION_MAX_PATH_LEN;
  U8 TaskText[CFE_MISSION_MAX_PATH_LEN]; // `= "\0"` upstream; limit #27 makes it a MemSet
  I32 Result = CFE_SUCCESS;
  U32 TaskEID = 0;

  MemSet(TaskText, 0, CFE_MISSION_MAX_PATH_LEN);

  // Create counting semaphore (given by parent to wake-up child)
  Result = OS_CountSemCreate(&FM_AppData.ChildSemaphore, FM_CHILD_SEM_NAME, 0, 0);
  if (Result != CFE_SUCCESS) {
    TaskEID = FM_CHILD_INIT_SEM_ERR_EID;
    StrNCpy(TaskText, "create semaphore failed", TaskTextLen - 1);
    TaskText[TaskTextLen - 1] = '\0';
  } else {
    // Create mutex semaphore (protect access to ChildQueueCount)
    Result = OS_MutSemCreate(&FM_AppData.ChildQueueCountSem, FM_QUEUE_SEM_NAME, 0);

    if (Result != CFE_SUCCESS) {
      TaskEID = FM_CHILD_INIT_QSEM_ERR_EID;
      StrNCpy(TaskText, "create queue count semaphore failed", TaskTextLen - 1);
      TaskText[TaskTextLen - 1] = '\0';
    } else {
      // Create child task (low priority command handler)
      Result = CFE_ES_CreateChildTask(&FM_AppData.ChildTaskID, FM_CHILD_TASK_NAME, &FM_ChildTask, NULL,
                                      FM_CHILD_TASK_STACK_SIZE, FM_CHILD_TASK_PRIORITY, 0);
      if (Result != CFE_SUCCESS) {
        TaskEID = FM_CHILD_INIT_CREATE_ERR_EID;
        StrNCpy(TaskText, "create task failed", TaskTextLen - 1);
        TaskText[TaskTextLen - 1] = '\0';
      }
    }
  }

  if (Result != CFE_SUCCESS) {
    CFE_EVS_SendEvent(TaskEID, CFE_EVS_EventType_ERROR, "Child Task initialization error: %s: result = %d", TaskText,
                      Result);
  }

  return Result;
}

U0 FM_ChildTask()
{
  U8 *TaskText = "Child Task";

  /*
  ** The child task runs until the parent dies (normal end) or
  **  until it encounters a fatal error (semaphore error, etc.)...
  */
  CFE_EVS_SendEvent(FM_CHILD_INIT_EID, CFE_EVS_EventType_INFORMATION, "%s initialization complete", TaskText);

  // Child task process loop
  FM_ChildLoop();

  // Clear the semaphore ID
  FM_AppData.ChildSemaphore = 0;

  // This call allows cFE to clean-up system resources
  CFE_ES_ExitChildTask();
}

U0 FM_ChildLoop()
{
  U8 *TaskText = "Child Task termination error: ";
  I32 Result = CFE_SUCCESS;
  I64 ReadIndex; // the hoist that keeps limit #28 off FM_AppData.ChildReadIndex

  while (Result == CFE_SUCCESS) {
    // Pend on the "handshake" semaphore
    Result = OS_CountSemTake(FM_AppData.ChildSemaphore);

    // Mark the period when this task is active
    CFE_ES_PerfLogEntry(FM_CHILD_TASK_PERF_ID);

    if (Result == CFE_SUCCESS) {
      // Make sure the parent/child handshake is not broken
      if (FM_AppData.HkTlm.Payload.ChildQueueCount == 0) {
        FM_AppData.HkTlm.Payload.ChildCommandErrorCounter++;
        CFE_EVS_SendEvent(FM_CHILD_TERM_EMPTYQ_ERR_EID, CFE_EVS_EventType_ERROR, "%s empty queue", TaskText);

        // Set result that will terminate child task run loop
        Result = OS_ERROR;
      } else if (FM_AppData.ChildReadIndex >= FM_CHILD_QUEUE_DEPTH) {
        FM_AppData.HkTlm.Payload.ChildCommandErrorCounter++;
        // NASA writes `(int)FM_AppData.ChildReadIndex` inline on a uint8; limit #28 makes that
        // read four bytes, so the width change happens on the way into this local.
        ReadIndex = FM_AppData.ChildReadIndex;
        CFE_EVS_SendEvent(FM_CHILD_TERM_QIDX_ERR_EID, CFE_EVS_EventType_ERROR,
                          "%s invalid queue index: index = %d", TaskText, ReadIndex);

        // Set result that will terminate child task run loop
        Result = OS_ERROR;
      } else {
        // Invoke the child task command handler
        FM_ChildProcess();
      }
    } else {
      CFE_EVS_SendEvent(FM_CHILD_TERM_SEM_ERR_EID, CFE_EVS_EventType_ERROR,
                        "%s semaphore take failed: result = %d", TaskText, Result);
    }

    CFE_ES_PerfLogExit(FM_CHILD_TASK_PERF_ID);
  }
}

U0 FM_ChildProcess()
{
  U8 *TaskText = "Child Task";
  FM_ChildQueueEntry_t *CmdArgs = &FM_AppData.ChildQueue[FM_AppData.ChildReadIndex];
  I64 BadCC; // the hoist that keeps limit #28 off CmdArgs->CommandCode

  // Invoke the command-specific handler
  switch (CmdArgs->CommandCode) {
    case FM_COPY_FILE_CC:
      FM_ChildCopyCmd(CmdArgs);
      break;

    case FM_MOVE_FILE_CC:
      FM_ChildMoveCmd(CmdArgs);
      break;

    case FM_RENAME_FILE_CC:
      FM_ChildRenameCmd(CmdArgs);
      break;

    case FM_DELETE_FILE_CC:
      FM_ChildDeleteCmd(CmdArgs);
      break;

    case FM_DELETE_ALL_FILES_CC:
      FM_ChildDeleteAllFilesCmd(CmdArgs);
      break;

    case FM_DECOMPRESS_FILE_CC:
      FM_ChildDecompressFileCmd(CmdArgs);
      break;

    case FM_CONCAT_FILES_CC:
      FM_ChildConcatFilesCmd(CmdArgs);
      break;

    case FM_CREATE_DIRECTORY_CC:
      FM_ChildCreateDirectoryCmd(CmdArgs);
      break;

    case FM_DELETE_DIRECTORY_CC:
      FM_ChildDeleteDirectoryCmd(CmdArgs);
      break;

    case FM_GET_FILE_INFO_CC:
      FM_ChildFileInfoCmd(CmdArgs);
      break;

    case FM_GET_DIR_LIST_FILE_CC:
      FM_ChildDirListFileCmd(CmdArgs);
      break;

    case FM_GET_DIR_LIST_PKT_CC:
      FM_ChildDirListPktCmd(CmdArgs);
      break;

    case FM_SET_PERMISSIONS_CC:
      FM_ChildSetPermissionsCmd(CmdArgs);
      break;

    default:
      FM_AppData.HkTlm.Payload.ChildCommandErrorCounter++;
      // NASA writes `(int)CmdArgs->CommandCode` inline on a uint16; limit #28 again.
      BadCC = CmdArgs->CommandCode;
      CFE_EVS_SendEvent(FM_CHILD_EXE_ERR_EID, CFE_EVS_EventType_ERROR,
                        "%s execution error: invalid command code: cc = %d", TaskText, BadCC);
      break;
  }

  // Update the handshake queue read index
  FM_AppData.ChildReadIndex++;

  if (FM_AppData.ChildReadIndex >= FM_CHILD_QUEUE_DEPTH) {
    FM_AppData.ChildReadIndex = 0;
  }

  // Prevent parent/child updating queue counter at same time
  OS_MutSemTake(FM_AppData.ChildQueueCountSem);
  FM_AppData.HkTlm.Payload.ChildQueueCount--;
  OS_MutSemGive(FM_AppData.ChildQueueCountSem);
}

U0 FM_ChildCopyCmd(FM_ChildQueueEntry_t *CmdArgs)
{
  U8 *CmdText = "Copy File";
  I32 OS_Status = OS_SUCCESS;

  // Report current child task activity
  FM_AppData.HkTlm.Payload.ChildCurrentCC = CmdArgs->CommandCode;

  // Note the order of the arguments to OS_cp (src,tgt)
  OS_Status = OS_cp(CmdArgs->Source1, CmdArgs->Target);

  if (OS_Status != OS_SUCCESS) {
    FM_AppData.HkTlm.Payload.ChildCommandErrorCounter++;

    // Send command failure event (error)
    CFE_EVS_SendEvent(FM_COPY_OS_ERR_EID, CFE_EVS_EventType_ERROR,
                      "%s error: OS_cp failed: result = %d, src = %s, tgt = %s", CmdText, OS_Status, CmdArgs->Source1,
                      CmdArgs->Target);
  } else {
    FM_AppData.HkTlm.Payload.ChildCommandCounter++;

    // Send command completion event (info)
    CFE_EVS_SendEvent(FM_COPY_CMD_INF_EID, CFE_EVS_EventType_INFORMATION, "%s command: src = %s, tgt = %s", CmdText,
                      CmdArgs->Source1, CmdArgs->Target);
  }

  // Report previous child task activity
  FM_AppData.HkTlm.Payload.ChildPreviousCC = CmdArgs->CommandCode;
  FM_AppData.HkTlm.Payload.ChildCurrentCC = 0;
}

U0 FM_ChildMoveCmd(FM_ChildQueueEntry_t *CmdArgs)
{
  U8 *CmdText = "Move File";
  I32 OS_Status = OS_SUCCESS;

  // Report current child task activity
  FM_AppData.HkTlm.Payload.ChildCurrentCC = CmdArgs->CommandCode;

  OS_Status = OS_mv(CmdArgs->Source1, CmdArgs->Target);

  if (OS_Status != OS_SUCCESS) {
    FM_AppData.HkTlm.Payload.ChildCommandErrorCounter++;

    // Send command failure event (error)
    CFE_EVS_SendEvent(FM_MOVE_OS_ERR_EID, CFE_EVS_EventType_ERROR,
                      "%s error: OS_mv failed: result = %d, src = %s, tgt = %s", CmdText, OS_Status, CmdArgs->Source1,
                      CmdArgs->Target);
  } else {
    FM_AppData.HkTlm.Payload.ChildCommandCounter++;

    // Send command completion event (info)
    CFE_EVS_SendEvent(FM_MOVE_CMD_INF_EID, CFE_EVS_EventType_INFORMATION, "%s command: src = %s, tgt = %s", CmdText,
                      CmdArgs->Source1, CmdArgs->Target);
  }

  // Report previous child task activity
  FM_AppData.HkTlm.Payload.ChildPreviousCC = CmdArgs->CommandCode;
  FM_AppData.HkTlm.Payload.ChildCurrentCC = 0;
}

U0 FM_ChildRenameCmd(FM_ChildQueueEntry_t *CmdArgs)
{
  U8 *CmdText = "Rename File";
  I32 OS_Status = OS_SUCCESS;

  // Report current child task activity
  FM_AppData.HkTlm.Payload.ChildCurrentCC = CmdArgs->CommandCode;

  OS_Status = OS_rename(CmdArgs->Source1, CmdArgs->Target);

  if (OS_Status != OS_SUCCESS) {
    FM_AppData.HkTlm.Payload.ChildCommandErrorCounter++;

    // Send command failure event (error)
    CFE_EVS_SendEvent(FM_RENAME_OS_ERR_EID, CFE_EVS_EventType_ERROR,
                      "%s error: OS_rename failed: result = %d, src = %s, tgt = %s", CmdText, OS_Status,
                      CmdArgs->Source1, CmdArgs->Target);
  } else {
    FM_AppData.HkTlm.Payload.ChildCommandCounter++;

    // Send command completion event (info)
    CFE_EVS_SendEvent(FM_RENAME_CMD_INF_EID, CFE_EVS_EventType_INFORMATION, "%s command: src = %s, tgt = %s", CmdText,
                      CmdArgs->Source1, CmdArgs->Target);
  }

  // Report previous child task activity
  FM_AppData.HkTlm.Payload.ChildPreviousCC = CmdArgs->CommandCode;
  FM_AppData.HkTlm.Payload.ChildCurrentCC = 0;
}

U0 FM_ChildDeleteCmd(FM_ChildQueueEntry_t *CmdArgs)
{
  U8 *CmdText = "Delete File";
  I32 OS_Status = OS_SUCCESS;

  // Report current child task activity
  FM_AppData.HkTlm.Payload.ChildCurrentCC = CmdArgs->CommandCode;

  OS_Status = OS_remove(CmdArgs->Source1);

  if (OS_Status != OS_SUCCESS) {
    FM_AppData.HkTlm.Payload.ChildCommandErrorCounter++;

    // Send command failure event (error)
    CFE_EVS_SendEvent(FM_DELETE_OS_ERR_EID, CFE_EVS_EventType_ERROR,
                      "%s error: OS_remove failed: result = %d, file = %s", CmdText, OS_Status, CmdArgs->Source1);
  } else {
    FM_AppData.HkTlm.Payload.ChildCommandCounter++;

    // Send command completion event (info)
    CFE_EVS_SendEvent(FM_DELETE_CMD_INF_EID, CFE_EVS_EventType_INFORMATION, "%s command: file = %s", CmdText,
                      CmdArgs->Source1);
  }

  // Report previous child task activity
  FM_AppData.HkTlm.Payload.ChildPreviousCC = CmdArgs->CommandCode;
  FM_AppData.HkTlm.Payload.ChildCurrentCC = 0;
}

U0 FM_ChildDeleteAllFilesCmd(FM_ChildQueueEntry_t *CmdArgs)
{
  U8 *CmdText = "Delete All Files";
  U32 DirId = 0;
  os_dirent_t DirEntry;
  I32 OS_Status;
  U32 FilenameState;
  U32 NameLength;
  U32 DeleteCount = 0;
  U32 FilesNotDeletedCount = 0;
  U32 DirectoriesSkippedCount = 0;
  // `= ""` upstream; limit #27 makes it a MemSet. THE DOUBLE BOUND IS NASA'S AND IS KEPT: this
  // holds a directory and an entry name concatenated, so one path length would overflow.
  U8 Filename[2 * CFE_MISSION_MAX_PATH_LEN];

  /*
  ** Command argument usage for this command:
  **
  **  CmdArgs->CommandCode = FM_DELETE_ALL_FILES_CC
  **  CmdArgs->Source1     = directory name
  **  CmdArgs->Source2     = directory name plus separator
  */
  U8 *Directory = CmdArgs->Source1;
  U8 *DirWithSep = CmdArgs->Source2;

  MemSet(Filename, 0, 2 * CFE_MISSION_MAX_PATH_LEN);
  MemSet(&DirEntry, 0, sizeof(os_dirent_t));

  // Report current child task activity
  FM_AppData.HkTlm.Payload.ChildCurrentCC = CmdArgs->CommandCode;

  // Open directory so that we can read from it
  OS_Status = OS_DirectoryOpen(&DirId, Directory);

  if (OS_Status != OS_SUCCESS) {
    FM_AppData.HkTlm.Payload.ChildCommandErrorCounter++;

    // Send command failure event (error)
    CFE_EVS_SendEvent(FM_DELETE_ALL_OS_ERR_EID, CFE_EVS_EventType_ERROR,
                      "%s error: OS_DirectoryOpen failed: dir = %s", CmdText, Directory);
  } else {
    // Read each directory entry and delete the files
    while (OS_DirectoryRead(DirId, &DirEntry) == OS_SUCCESS) {
      /*
      ** Ignore the "." and ".." directory entries
      */
      if (StrCmp(OS_DIRENTRY_NAME(DirEntry), FM_THIS_DIRECTORY) != 0
          && StrCmp(OS_DIRENTRY_NAME(DirEntry), FM_PARENT_DIRECTORY) != 0) {
        // Construct full path filename.
        // **THIS IS THE FIRST PLACE IN THE PORT THAT USES StrPrintN'S RETURN VALUE** -- its own
        // header says so. It is snprintf's: the length that WOULD have been written, so it can
        // exceed the buffer, which is exactly what the truncation test below needs.
        NameLength = StrPrintN(Filename, 2 * CFE_MISSION_MAX_PATH_LEN, "%s%s", DirWithSep,
                               OS_DIRENTRY_NAME(DirEntry));

        if (NameLength >= CFE_MISSION_MAX_PATH_LEN) {
          FilesNotDeletedCount++;
        } else {
          // What kind of directory entry is this?
          FilenameState = FM_GetFilenameState(Filename, CFE_MISSION_MAX_PATH_LEN, FALSE);

          // FilenameState cannot have a value beyond five macros in cases below
          switch (FilenameState) {
            case FM_FileNameStates_INVALID:
              FilesNotDeletedCount++;
              break;

            case FM_FileNameStates_NOT_IN_USE:
              /* This result is very unlikely - the */
              /*   name existed a moment ago when   */
              /*   the directory entry was read but */
              /*   now the call to OS_stat() failed */
              /*   implying that the entry is gone  */
              FilesNotDeletedCount++;
              break;

            case FM_FileNameStates_DIRECTORY:
              DirectoriesSkippedCount++;
              break;

            case FM_FileNameStates_FILE_OPEN:
              FilesNotDeletedCount++;
              break;

            case FM_FileNameStates_FILE_CLOSED:
              OS_Status = OS_remove(Filename);
              if (OS_Status == OS_SUCCESS) {
                /*
                ** After deleting the file, rewind the directory
                ** to keep the file system from getting confused
                */
                OS_DirectoryRewind(DirId);

                // Increment delete count
                DeleteCount++;
              } else {
                FilesNotDeletedCount++;
              }

              break;
            default:
              FilesNotDeletedCount++;
              break;
          } // end switch statement
        }
      } // end if "." or ".." directory entries
    }   // End while OS_ReadDirectory

    OS_DirectoryClose(DirId);

    // Send command completion event (info)
    CFE_EVS_SendEvent(FM_DELETE_ALL_CMD_INF_EID, CFE_EVS_EventType_INFORMATION,
                      "%s command: deleted %d files: dir = %s", CmdText, DeleteCount, Directory);
    FM_AppData.HkTlm.Payload.ChildCommandCounter++;

    if (FilesNotDeletedCount > 0) {
      // If errors occurred, report generic event(s)
      CFE_EVS_SendEvent(FM_DELETE_ALL_FILES_ND_WARNING_EID, CFE_EVS_EventType_INFORMATION,
                        "%s command: one or more files could not be deleted. Files may be open : dir = %s", CmdText,
                        Directory);
      FM_AppData.HkTlm.Payload.ChildCommandWarningCounter++;
    }

    if (DirectoriesSkippedCount > 0) {
      // If errors occurred, report generic event(s)
      CFE_EVS_SendEvent(FM_DELETE_ALL_SKIP_WARNING_EID, CFE_EVS_EventType_INFORMATION,
                        "%s command: one or more directories skipped : dir = %s", CmdText, Directory);
      FM_AppData.HkTlm.Payload.ChildCommandWarningCounter++;
    }
  } // end if OS_Status != OS_SUCCESS

  // Report previous child task activity
  FM_AppData.HkTlm.Payload.ChildPreviousCC = CmdArgs->CommandCode;
  FM_AppData.HkTlm.Payload.ChildCurrentCC = 0;
}

U0 FM_ChildDecompressFileCmd(FM_ChildQueueEntry_t *CmdArgs)
{
  U8 *CmdText = "Decompress File";
  I32 CFE_Status = CFE_SUCCESS;

  // Report current child task activity
  FM_AppData.HkTlm.Payload.ChildCurrentCC = CmdArgs->CommandCode;

  // Decompress source file into target file.
  // IN THIS BUILD THIS ALWAYS FAILS, and that is the shipping behaviour rather than a stub:
  // fm_compression_none.c's FM_Decompress_Impl returns CFE_STATUS_NOT_IMPLEMENTED, so
  // FM_DECOM_CFE_ERR_EID is the only arm a flight system with FM_INCLUDE_COMPRESSION=FALSE can
  // reach. The success arm is reachable here only by dialling the backend, which this port does
  // not gate.
  CFE_Status = FM_Decompress_Impl(FM_AppData.DecompressorStatePtr, CmdArgs->Source1, CmdArgs->Target);

  if (CFE_Status != CFE_SUCCESS) {
    FM_AppData.HkTlm.Payload.ChildCommandErrorCounter++;

    // Send command failure event (error)
    CFE_EVS_SendEvent(FM_DECOM_CFE_ERR_EID, CFE_EVS_EventType_ERROR,
                      "%s error: CFE_FS_Decompress failed: result = %d, src = %s, tgt = %s", CmdText, CFE_Status,
                      CmdArgs->Source1, CmdArgs->Target);
  } else {
    FM_AppData.HkTlm.Payload.ChildCommandCounter++;

    // Send command completion event (info)
    CFE_EVS_SendEvent(FM_DECOM_CMD_INF_EID, CFE_EVS_EventType_INFORMATION, "%s command: src = %s, tgt = %s", CmdText,
                      CmdArgs->Source1, CmdArgs->Target);
  }

  // Report previous child task activity
  FM_AppData.HkTlm.Payload.ChildPreviousCC = CmdArgs->CommandCode;
  FM_AppData.HkTlm.Payload.ChildCurrentCC = 0;
}

U0 FM_ChildConcatFilesCmd(FM_ChildQueueEntry_t *CmdArgs)
{
  U8 *CmdText = "Concat Files";
  Bool ConcatResult = FALSE;
  Bool CopyInProgress;
  I32 LoopCount;
  I32 OS_Status;
  U32 FileHandleSrc = 0;
  U32 FileHandleTgt = 0;
  I32 BytesRead;
  I32 BytesWritten;

  // Report current child task activity
  FM_AppData.HkTlm.Payload.ChildCurrentCC = CmdArgs->CommandCode;

  // Copy source file #1 to the target file
  OS_Status = OS_cp(CmdArgs->Source1, CmdArgs->Target);

  if (OS_Status != OS_SUCCESS) {
    FM_AppData.HkTlm.Payload.ChildCommandErrorCounter++;

    // Send command failure event (error)
    CFE_EVS_SendEvent(FM_CONCAT_OSCPY_ERR_EID, CFE_EVS_EventType_ERROR,
                      "%s error: OS_cp failed: result = %d, src = %s, tgt = %s", CmdText, OS_Status, CmdArgs->Source1,
                      CmdArgs->Target);
  } else {
    // Open source file #2
    OS_Status = OS_OpenCreate(&FileHandleSrc, CmdArgs->Source2, OS_FILE_FLAG_NONE, OS_READ_ONLY);

    if (OS_Status != OS_SUCCESS) {
      FM_AppData.HkTlm.Payload.ChildCommandErrorCounter++;

      // Send command failure event (error)
      CFE_EVS_SendEvent(FM_CONCAT_OPEN_SRC2_ERR_EID, CFE_EVS_EventType_ERROR,
                        "%s error: OS_OpenCreate failed: result = %d, src2 = %s", CmdText, OS_Status,
                        CmdArgs->Source2);
    } else {
      // Open target file
      OS_Status = OS_OpenCreate(&FileHandleTgt, CmdArgs->Target, OS_FILE_FLAG_NONE, OS_READ_WRITE);

      if (OS_Status != OS_SUCCESS) {
        FM_AppData.HkTlm.Payload.ChildCommandErrorCounter++;

        // Send command failure event (error)
        CFE_EVS_SendEvent(FM_CONCAT_OPEN_TGT_ERR_EID, CFE_EVS_EventType_ERROR,
                          "%s error: OS_OpenCreate failed: result = %d, tgt = %s", CmdText, OS_Status,
                          CmdArgs->Target);
      } else {
        // Append source file #2 to target file
        // Seek to end of target file
        OS_lseek(FileHandleTgt, 0, OS_SEEK_END);
        CopyInProgress = TRUE;
        LoopCount = 0;

        while (CopyInProgress) {
          BytesRead = OS_read(FileHandleSrc, FM_AppData.ChildBuffer, FM_CHILD_FILE_BLOCK_SIZE);

          if (BytesRead == 0) {
            // Success - finished reading source file #2
            CopyInProgress = FALSE;
            ConcatResult = TRUE;

            FM_AppData.HkTlm.Payload.ChildCommandCounter++;

            // Send command completion event (info)
            CFE_EVS_SendEvent(FM_CONCAT_CMD_INF_EID, CFE_EVS_EventType_INFORMATION,
                              "%s command: src1 = %s, src2 = %s, tgt = %s", CmdText, CmdArgs->Source1,
                              CmdArgs->Source2, CmdArgs->Target);
          } else if (BytesRead < 0) {
            CopyInProgress = FALSE;
            FM_AppData.HkTlm.Payload.ChildCommandErrorCounter++;

            // Send command failure event (error)
            CFE_EVS_SendEvent(FM_CONCAT_OSRD_ERR_EID, CFE_EVS_EventType_ERROR,
                              "%s error: OS_read failed: result = %d, file = %s", CmdText, BytesRead,
                              CmdArgs->Source2);
          } else {
            // Write source file #2 to target file
            BytesWritten = OS_write(FileHandleTgt, FM_AppData.ChildBuffer, BytesRead);

            if (BytesWritten != BytesRead) {
              CopyInProgress = FALSE;
              FM_AppData.HkTlm.Payload.ChildCommandErrorCounter++;

              // Send command failure event (error)
              CFE_EVS_SendEvent(FM_CONCAT_OSWR_ERR_EID, CFE_EVS_EventType_ERROR,
                                "%s error: OS_write failed: result = %d, expected = %d", CmdText, BytesWritten,
                                BytesRead);
            }

            // Avoid CPU hogging
            LoopCount++;
            if (LoopCount == FM_CHILD_FILE_LOOP_COUNT) {
              // Give up the CPU
              CFE_ES_PerfLogExit(FM_CHILD_TASK_PERF_ID);
              OS_TaskDelay(FM_CHILD_FILE_SLEEP_MS);
              CFE_ES_PerfLogEntry(FM_CHILD_TASK_PERF_ID);
              LoopCount = 0;
            }
          }
        }
        // Close target file
        OS_close(FileHandleTgt);
      }
      // Close source file #2
      OS_close(FileHandleSrc);
    }

    if (ConcatResult == FALSE) {
      // Remove partial target file after concat error
      OS_remove(CmdArgs->Target);
    }
  }

  // Report previous child task activity
  FM_AppData.HkTlm.Payload.ChildPreviousCC = CmdArgs->CommandCode;
  FM_AppData.HkTlm.Payload.ChildCurrentCC = 0;
}

U0 FM_ChildFileInfoCmd(FM_ChildQueueEntry_t *CmdArgs)
{
  U8 *CmdText = "Get File Info";
  Bool GettingCRC;
  U32 CurrentCRC = 0;
  I32 LoopCount = 0;
  I32 BytesRead;
  U32 FileHandle = 0;
  I32 Status;
  I64 InfoState; // hoists for the two narrow members the events print
  I64 InfoCRC;

  FM_FileInfoPkt_Payload_t *ReportPtr;

  // Report current child task activity
  FM_AppData.HkTlm.Payload.ChildCurrentCC = CmdArgs->CommandCode;

  /*
  ** Command argument usage for this command:
  **
  **  CmdArgs->CommandCode   = FM_GET_DIR_LIST_FILE_CC
  **  CmdArgs->Source1       = name of directory or file
  **  CmdArgs->FileInfoState = state of directory or file
  **  CmdArgs->FileInfoSize  = file size, else zero
  **  CmdArgs->FileInfoTime  = last modify time
  */

  // Initialize file info packet (set all data to zero)
  CFE_MSG_Init(&FM_AppData.FileInfoPkt.TelemetryHeader.Msg, CFE_SB_ValueToMsgId(FM_FILE_INFO_TLM_MID),
               sizeof(FM_FileInfoPkt_t));

  ReportPtr = &FM_AppData.FileInfoPkt.Payload;

  // Report directory or filename state, name, size and time.
  // The cast here NARROWS a uint32 to a uint8 and so is not a limit #28 site -- #28 is about
  // WIDENING a narrow lvalue. It is carried because it is NASA's and because truncating is the
  // intent: Status is one byte in the packet.
  ReportPtr->Status = CmdArgs->FileInfoState(U8);
  StrPrintN(ReportPtr->Name, CFE_MISSION_MAX_PATH_LEN, "%s", CmdArgs->Source1);

  ReportPtr->Size = CmdArgs->FileInfoSize;
  ReportPtr->LastModifiedTime = CmdArgs->FileInfoTime;
  ReportPtr->Permissions = CmdArgs->Mode;

  // Validate CRC algorithm.
  // NASA COMPARES AGAINST `DEFAULT_FM_INTERFACE_IGNORE_CRC` AND NEVER AGAINST FM_IGNORE_CRC --
  // reaching past its own public constant to the value behind it. Carried verbatim; see fm_cfg.HC.
  if (CmdArgs->FileInfoCRC != DEFAULT_FM_INTERFACE_IGNORE_CRC) {
    if (CmdArgs->FileInfoState != FM_FileNameStates_FILE_CLOSED) {
      // Can only calculate CRC for closed files
      FM_AppData.HkTlm.Payload.ChildCommandWarningCounter++;

      InfoState = CmdArgs->FileInfoState;
      CFE_EVS_SendEvent(FM_GET_FILE_INFO_STATE_WARNING_EID, CFE_EVS_EventType_INFORMATION,
                        "%s warning: unable to compute CRC: invalid file state = %d, file = %s", CmdText, InfoState,
                        CmdArgs->Source1);

      CmdArgs->FileInfoCRC = DEFAULT_FM_INTERFACE_IGNORE_CRC;
    } else if (CmdArgs->FileInfoCRC != CFE_ES_CrcType_CRC_8 && CmdArgs->FileInfoCRC != CFE_ES_CrcType_CRC_16
               && CmdArgs->FileInfoCRC != CFE_ES_CrcType_CRC_32) {
      // Can only calculate CRC using known algorithms
      FM_AppData.HkTlm.Payload.ChildCommandWarningCounter++;

      InfoCRC = CmdArgs->FileInfoCRC;
      CFE_EVS_SendEvent(FM_GET_FILE_INFO_TYPE_WARNING_EID, CFE_EVS_EventType_INFORMATION,
                        "%s warning: unable to compute CRC: invalid CRC type = %d, file = %s", CmdText, InfoCRC,
                        CmdArgs->Source1);

      CmdArgs->FileInfoCRC = DEFAULT_FM_INTERFACE_IGNORE_CRC;
    }
  }

  // Compute CRC
  if (CmdArgs->FileInfoCRC != DEFAULT_FM_INTERFACE_IGNORE_CRC) {
    Status = OS_OpenCreate(&FileHandle, CmdArgs->Source1, OS_FILE_FLAG_NONE, OS_READ_ONLY);

    if (Status != OS_SUCCESS) {
      FM_AppData.HkTlm.Payload.ChildCommandWarningCounter++;

      // Send CRC failure event (warning)
      CFE_EVS_SendEvent(FM_GET_FILE_INFO_OPEN_ERR_EID, CFE_EVS_EventType_ERROR,
                        "%s warning: unable to compute CRC: OS_OpenCreate result = %d, file = %s", CmdText, Status,
                        CmdArgs->Source1);

      GettingCRC = FALSE;
    } else {
      GettingCRC = TRUE;
    }

    while (GettingCRC) {
      BytesRead = OS_read(FileHandle, FM_AppData.ChildBuffer, FM_CHILD_FILE_BLOCK_SIZE);

      if (BytesRead == 0) {
        // Finished reading file
        GettingCRC = FALSE;
        OS_close(FileHandle);

        // Add CRC to telemetry packet
        ReportPtr->CRC_Computed = TRUE;
        ReportPtr->CRC = CurrentCRC;
      } else if (BytesRead < 0) {
        // Error reading file
        CurrentCRC = 0;
        GettingCRC = FALSE;
        OS_close(FileHandle);

        // Send CRC failure event (warning)
        FM_AppData.HkTlm.Payload.ChildCommandWarningCounter++;
        CFE_EVS_SendEvent(FM_GET_FILE_INFO_READ_WARNING_EID, CFE_EVS_EventType_INFORMATION,
                          "%s warning: unable to compute CRC: OS_read result = %d, file = %s", CmdText, BytesRead,
                          CmdArgs->Source1);
      } else {
        // Continue CRC calculation
        CurrentCRC = CFE_ES_CalculateCRC(FM_AppData.ChildBuffer, BytesRead, CurrentCRC, CmdArgs->FileInfoCRC);
      }

      // Avoid CPU hogging
      if (GettingCRC) {
        LoopCount++;
        if (LoopCount == FM_CHILD_FILE_LOOP_COUNT) {
          // Give up the CPU
          CFE_ES_PerfLogExit(FM_CHILD_TASK_PERF_ID);
          OS_TaskDelay(FM_CHILD_FILE_SLEEP_MS);
          CFE_ES_PerfLogEntry(FM_CHILD_TASK_PERF_ID);
          LoopCount = 0;
        }
      }
    }

    ReportPtr->CRC = CurrentCRC;
  }

  // Timestamp and send file info telemetry packet
  CFE_SB_TimeStampMsg(&FM_AppData.FileInfoPkt.TelemetryHeader.Msg);
  CFE_SB_TransmitMsg(&FM_AppData.FileInfoPkt.TelemetryHeader.Msg, TRUE);

  FM_AppData.HkTlm.Payload.ChildCommandCounter++;

  // Send command completion event (info)
  CFE_EVS_SendEvent(FM_GET_FILE_INFO_CMD_INF_EID, CFE_EVS_EventType_INFORMATION, "%s command: file = %s", CmdText,
                    CmdArgs->Source1);

  // Report previous child task activity
  FM_AppData.HkTlm.Payload.ChildPreviousCC = CmdArgs->CommandCode;
  FM_AppData.HkTlm.Payload.ChildCurrentCC = 0;
}

U0 FM_ChildCreateDirectoryCmd(FM_ChildQueueEntry_t *CmdArgs)
{
  U8 *CmdText = "Create Directory";
  I32 OS_Status = OS_SUCCESS;

  // Report current child task activity
  FM_AppData.HkTlm.Payload.ChildCurrentCC = CmdArgs->CommandCode;

  OS_Status = OS_mkdir(CmdArgs->Source1, 0);

  if (OS_Status != OS_SUCCESS) {
    FM_AppData.HkTlm.Payload.ChildCommandErrorCounter++;

    // Send command failure event (error)
    CFE_EVS_SendEvent(FM_CREATE_DIR_OS_ERR_EID, CFE_EVS_EventType_ERROR,
                      "%s error: OS_mkdir failed: result = %d, dir = %s", CmdText, OS_Status, CmdArgs->Source1);
  } else {
    FM_AppData.HkTlm.Payload.ChildCommandCounter++;

    // Send command completion event (info)
    CFE_EVS_SendEvent(FM_CREATE_DIR_CMD_INF_EID, CFE_EVS_EventType_INFORMATION, "%s command: src = %s", CmdText,
                      CmdArgs->Source1);
  }

  // Report previous child task activity
  FM_AppData.HkTlm.Payload.ChildPreviousCC = CmdArgs->CommandCode;
  FM_AppData.HkTlm.Payload.ChildCurrentCC = 0;
}

U0 FM_ChildDeleteDirectoryCmd(FM_ChildQueueEntry_t *CmdArgs)
{
  U8 *CmdText = "Delete Directory";
  Bool RemoveTheDir = TRUE;
  U32 DirId = 0;
  os_dirent_t DirEntry;
  I32 OS_Status = OS_SUCCESS;

  MemSet(&DirEntry, 0, sizeof(os_dirent_t));

  // Report current child task activity
  FM_AppData.HkTlm.Payload.ChildCurrentCC = CmdArgs->CommandCode;

  // Open the dir so we can see if it is empty
  OS_Status = OS_DirectoryOpen(&DirId, CmdArgs->Source1);

  if (OS_Status != OS_SUCCESS) {
    CFE_EVS_SendEvent(FM_DELETE_OPENDIR_OS_ERR_EID, CFE_EVS_EventType_ERROR,
                      "%s error: OS_DirectoryOpen failed: dir = %s", CmdText, CmdArgs->Source1);

    RemoveTheDir = FALSE;
    FM_AppData.HkTlm.Payload.ChildCommandErrorCounter++;
  } else {
    // Look for a directory entry that is not "." or "..".
    // THIS IS WHY THE SIMULATED OS_DirectoryRead MUST EMIT "." AND "..": the test for an empty
    // directory is "nothing else came back", so a reader that emitted nothing at all would make
    // every directory removable and FM_DELETE_DIR_EMPTY_ERR_EID unreachable.
    while (OS_DirectoryRead(DirId, &DirEntry) == OS_SUCCESS && RemoveTheDir == TRUE) {
      if (StrCmp(OS_DIRENTRY_NAME(DirEntry), FM_THIS_DIRECTORY) != 0
          && StrCmp(OS_DIRENTRY_NAME(DirEntry), FM_PARENT_DIRECTORY) != 0) {
        CFE_EVS_SendEvent(FM_DELETE_DIR_EMPTY_ERR_EID, CFE_EVS_EventType_ERROR,
                          "%s error: directory is not empty: dir = %s", CmdText, CmdArgs->Source1);

        RemoveTheDir = FALSE;
        FM_AppData.HkTlm.Payload.ChildCommandErrorCounter++;
      }
    }

    OS_DirectoryClose(DirId);
  }

  if (RemoveTheDir) {
    // Remove the directory
    OS_Status = OS_rmdir(CmdArgs->Source1);

    if (OS_Status != OS_SUCCESS) {
      // Send command failure event (error)
      CFE_EVS_SendEvent(FM_DELETE_RMDIR_OS_ERR_EID, CFE_EVS_EventType_ERROR,
                        "%s error: OS_rmdir failed: result = %d, dir = %s", CmdText, OS_Status, CmdArgs->Source1);

      FM_AppData.HkTlm.Payload.ChildCommandErrorCounter++;
    } else {
      // Send command completion event (info)
      CFE_EVS_SendEvent(FM_DELETE_DIR_CMD_INF_EID, CFE_EVS_EventType_INFORMATION, "%s command: src = %s", CmdText,
                        CmdArgs->Source1);

      FM_AppData.HkTlm.Payload.ChildCommandCounter++;
    }
  }

  // Report previous child task activity
  FM_AppData.HkTlm.Payload.ChildPreviousCC = CmdArgs->CommandCode;
  FM_AppData.HkTlm.Payload.ChildCurrentCC = 0;
}

U0 FM_ChildDirListFileCmd(FM_ChildQueueEntry_t *CmdArgs)
{
  U8 *CmdText = "Directory List to File";
  Bool Result;
  U32 FileHandle = 0;
  U32 DirId = 0;
  I32 Status = 0;

  // Report current child task activity
  FM_AppData.HkTlm.Payload.ChildCurrentCC = CmdArgs->CommandCode;

  /*
  ** Command argument usage for this command:
  **
  **  CmdArgs->CommandCode = FM_GET_DIR_LIST_FILE_CC
  **  CmdArgs->Source1     = directory name
  **  CmdArgs->Source2     = directory name plus separator
  **  CmdArgs->Target      = output filename
  */

  // Open directory for reading directory list
  Status = OS_DirectoryOpen(&DirId, CmdArgs->Source1);

  if (Status != OS_SUCCESS) {
    FM_AppData.HkTlm.Payload.ChildCommandErrorCounter++;

    // Send command failure event (error)
    CFE_EVS_SendEvent(FM_GET_DIR_FILE_OSOPENDIR_ERR_EID, CFE_EVS_EventType_ERROR,
                      "%s error: OS_DirectoryOpen failed: dir = %s", CmdText, CmdArgs->Source1);
  } else {
    // Create output file, write placeholder for statistics, etc.
    Result = FM_ChildDirListFileInit(&FileHandle, CmdArgs->Source1, CmdArgs->Target);
    if (Result == TRUE) {
      // Read directory listing and write contents to output file
      FM_ChildDirListFileLoop(DirId, FileHandle, CmdArgs->Source1, CmdArgs->Source2, CmdArgs->Target,
                              CmdArgs->GetSizeTimeMode);

      // Close output file
      OS_close(FileHandle);
    }

    // Close directory list access handle
    OS_DirectoryClose(DirId);
  }

  // Report previous child task activity
  FM_AppData.HkTlm.Payload.ChildPreviousCC = CmdArgs->CommandCode;
  FM_AppData.HkTlm.Payload.ChildCurrentCC = 0;
}

U0 FM_ChildDirListPktCmd(FM_ChildQueueEntry_t *CmdArgs)
{
  U8 *CmdText = "Directory List to Packet";
  U8 LogicalName[CFE_MISSION_MAX_PATH_LEN]; // `= "\0"` upstream; limit #27 makes it a MemSet
  Bool StillProcessing;
  U32 DirId = 0;
  os_dirent_t DirEntry;
  I32 ListIndex;
  FM_DirListEntry_t *ListEntry = NULL;
  I64 PathLength;
  I64 EntryLength;
  I32 FilesTillSleep = FM_CHILD_STAT_SLEEP_FILECOUNT;
  I32 Status;
  I64 Offset; // hoist: DirListOffset is a uint32 the completion event prints

  FM_DirListPkt_Payload_t *ReportPtr;

  MemSet(LogicalName, 0, CFE_MISSION_MAX_PATH_LEN);
  MemSet(&DirEntry, 0, sizeof(os_dirent_t));

  // Report current child task activity
  FM_AppData.HkTlm.Payload.ChildCurrentCC = CmdArgs->CommandCode;

  /*
  ** Command argument usage for this command:
  **
  **  CmdArgs->CommandCode   = FM_GET_DIR_LIST_PKT_CC
  **  CmdArgs->Source1       = directory name
  **  CmdArgs->Source2       = directory name plus separator
  **  CmdArgs->DirListOffset = index of 1st reported dir entry
  */
  PathLength = OS_strnlen(CmdArgs->Source2, CFE_MISSION_MAX_PATH_LEN);

  // Open source directory for reading directory list
  Status = OS_DirectoryOpen(&DirId, CmdArgs->Source1);

  if (Status != OS_SUCCESS) {
    FM_AppData.HkTlm.Payload.ChildCommandErrorCounter++;

    // Send command failure event (error)
    CFE_EVS_SendEvent(FM_GET_DIR_PKT_OS_ERR_EID, CFE_EVS_EventType_ERROR,
                      "%s error: OS_DirectoryOpen failed: dir = %s", CmdText, CmdArgs->Source1);
  } else {
    // Initialize the directory list telemetry packet
    CFE_MSG_Init(&FM_AppData.DirListPkt.TelemetryHeader.Msg, CFE_SB_ValueToMsgId(FM_DIR_LIST_TLM_MID),
                 sizeof(FM_DirListPkt_t));

    ReportPtr = &FM_AppData.DirListPkt.Payload;

    StrPrintN(ReportPtr->DirectoryName, CFE_MISSION_MAX_PATH_LEN, "%s", CmdArgs->Source1);
    ReportPtr->FirstFileIndex = CmdArgs->DirListOffset;

    StillProcessing = TRUE;
    while (StillProcessing == TRUE) {
      // Read next directory entry
      Status = OS_DirectoryRead(DirId, &DirEntry);

      if (Status != OS_SUCCESS) {
        // Stop reading directory - no more entries
        StillProcessing = FALSE;
      } else if (StrCmp(OS_DIRENTRY_NAME(DirEntry), FM_THIS_DIRECTORY) != 0
                 && StrCmp(OS_DIRENTRY_NAME(DirEntry), FM_PARENT_DIRECTORY) != 0) {
        // Do not count the "." and ".." directory entries
        ReportPtr->TotalFiles++;

        // Start collecting directory entries at command-specified offset
        // Stop collecting directory entries when telemetry packet is full
        if (ReportPtr->TotalFiles > ReportPtr->FirstFileIndex
            && ReportPtr->FilesInPacket < FM_DIR_LIST_PKT_ENTRIES) {
          // Create a shorthand access to the packet list entry
          ListIndex = ReportPtr->FilesInPacket;
          ListEntry = &ReportPtr->FileList[ListIndex];

          EntryLength = OS_strnlen(OS_DIRENTRY_NAME(DirEntry), CFE_MISSION_MAX_FILE_LEN);

          // Verify combined directory plus filename length.
          // `sizeof(LogicalName)` is a LOCAL array, so HolyC's sizeof takes it; the one just
          // below, on `ListEntry->EntryName`, is through a POINTER and is limit #9 -- a parse
          // error -- so it becomes the named bound the field is declared with.
          if (PathLength + EntryLength < CFE_MISSION_MAX_PATH_LEN) {
            // Add filename to directory listing telemetry packet
            StrPrintN(ListEntry->EntryName, CFE_MISSION_MAX_PATH_LEN, "%s", OS_DIRENTRY_NAME(DirEntry));

            // Build filename - Directory already has path separator
            MemCpy(LogicalName, CmdArgs->Source2, PathLength);
            MemCpy(&LogicalName[PathLength], OS_DIRENTRY_NAME(DirEntry), EntryLength);
            LogicalName[PathLength + EntryLength] = '\0';

            FM_ChildSleepStat(LogicalName, ListEntry, &FilesTillSleep, CmdArgs->GetSizeTimeMode);

            // Add another entry to the telemetry packet
            ReportPtr->FilesInPacket++;
          } else {
            FM_AppData.HkTlm.Payload.ChildCommandWarningCounter++;

            // Send command warning event (info)
            CFE_EVS_SendEvent(FM_GET_DIR_PKT_WARNING_EID, CFE_EVS_EventType_INFORMATION,
                              "%s warning: dir + entry is too long: dir = %s, entry = %s", CmdText, CmdArgs->Source2,
                              OS_DIRENTRY_NAME(DirEntry));
          }
        }
      }
    }

    OS_DirectoryClose(DirId);

    // Timestamp and send directory listing telemetry packet
    CFE_SB_TimeStampMsg(&FM_AppData.DirListPkt.TelemetryHeader.Msg);
    CFE_SB_TransmitMsg(&FM_AppData.DirListPkt.TelemetryHeader.Msg, TRUE);

    // Send command completion event (info)
    Offset = CmdArgs->DirListOffset;
    CFE_EVS_SendEvent(FM_GET_DIR_PKT_CMD_INF_EID, CFE_EVS_EventType_INFORMATION,
                      "%s command: offset = %d, dir = %s", CmdText, Offset, CmdArgs->Source1);

    FM_AppData.HkTlm.Payload.ChildCommandCounter++;
  }

  // Report previous child task activity
  FM_AppData.HkTlm.Payload.ChildPreviousCC = CmdArgs->CommandCode;
  FM_AppData.HkTlm.Payload.ChildCurrentCC = 0;
}

// **THE ONE HANDLER THAT NEVER SETS ChildCurrentCC.** Every other one of the thirteen opens by
// reporting the code it is running and closes by moving it to ChildPreviousCC; this one only does
// the second half, so while it runs the housekeeping packet says the child is idle. Upstream
// asymmetry, carried verbatim -- and visible in the transcript, because the exercise reads
// ChildCurrentCC and ChildPreviousCC after every handler.
U0 FM_ChildSetPermissionsCmd(FM_ChildQueueEntry_t *CmdArgs)
{
  I32 OS_Status;
  U8 *CmdText = "Set Permissions";
  I64 Mode; // hoist: Mode is a uint32 both events print

  OS_Status = OS_chmod(CmdArgs->Source1, CmdArgs->Mode);
  Mode = CmdArgs->Mode;

  if (OS_Status == OS_SUCCESS) {
    FM_AppData.HkTlm.Payload.ChildCommandCounter++;

    // Send command completion event (info)
    CFE_EVS_SendEvent(FM_SET_PERM_CMD_INF_EID, CFE_EVS_EventType_INFORMATION,
                      "%s command: file = %s, access = %d", CmdText, CmdArgs->Source1, Mode);
  } else {
    FM_AppData.HkTlm.Payload.ChildCommandErrorCounter++;

    // Send OS error message
    CFE_EVS_SendEvent(FM_SET_PERM_OS_ERR_EID, CFE_EVS_EventType_ERROR,
                      "%s command: OS_chmod error, RC=0x%08X, file = %s, access = %d", CmdText, OS_Status,
                      CmdArgs->Source1, Mode);
  }

  // Report previous child task activity
  FM_AppData.HkTlm.Payload.ChildPreviousCC = CmdArgs->CommandCode;
  FM_AppData.HkTlm.Payload.ChildCurrentCC = 0;
}

Bool FM_ChildDirListFileInit(U32 *FileHandlePtr, U8 *Directory, U8 *Filename)
{
  U8 *CmdText = "Directory List to File";
  Bool CommandResult = TRUE;
  CFE_FS_Header_t FileHeader;
  U32 FileHandle = 0;
  I32 BytesWritten;
  I32 Status;

  // Initialize the standard cFE File Header for the Directory Listing File
  CFE_FS_InitHeader(&FileHeader, CmdText, FM_DIR_LIST_FILE_SUBTYPE);

  // Create directory listing output file
  Status = OS_OpenCreate(&FileHandle, Filename, OS_FILE_FLAG_CREATE | OS_FILE_FLAG_TRUNCATE, OS_READ_WRITE);

  if (Status == OS_SUCCESS) {
    // Write the standard CFE file header
    BytesWritten = CFE_FS_WriteHeader(FileHandle, &FileHeader);
    if (BytesWritten == sizeof(CFE_FS_Header_t)) {
      // Initialize directory statistics structure
      MemSet(&FM_AppData.DirListFileStats, 0, sizeof(FM_DirListFileStats_t));
      StrNCpy(FM_AppData.DirListFileStats.DirName, Directory, CFE_MISSION_MAX_PATH_LEN - 1);
      FM_AppData.DirListFileStats.DirName[CFE_MISSION_MAX_PATH_LEN - 1] = '\0';

      // Write blank FM directory statistics structure as a placeholder
      BytesWritten = OS_write(FileHandle, &FM_AppData.DirListFileStats, sizeof(FM_DirListFileStats_t));
      if (BytesWritten == sizeof(FM_DirListFileStats_t)) {
        // Return output file handle
        *FileHandlePtr = FileHandle;
      } else {
        CommandResult = FALSE;
        FM_AppData.HkTlm.Payload.ChildCommandErrorCounter++;

        // Send command failure event (error)
        CFE_EVS_SendEvent(FM_GET_DIR_FILE_WRBLANK_ERR_EID, CFE_EVS_EventType_ERROR,
                          "%s error: OS_write blank stats failed: result = %d, expected = %u", CmdText, BytesWritten,
                          sizeof(FM_DirListFileStats_t));
      }
    } else {
      CommandResult = FALSE;
      FM_AppData.HkTlm.Payload.ChildCommandErrorCounter++;

      // Send command failure event (error)
      CFE_EVS_SendEvent(FM_GET_DIR_FILE_WRHDR_ERR_EID, CFE_EVS_EventType_ERROR,
                        "%s error: CFE_FS_WriteHeader failed: result = %d, expected = %u", CmdText, BytesWritten,
                        sizeof(CFE_FS_Header_t));
    }

    // Close output file after write error
    if (CommandResult == FALSE) {
      OS_close(FileHandle);
    }
  } else {
    CommandResult = FALSE;
    FM_AppData.HkTlm.Payload.ChildCommandErrorCounter++;

    // Send command failure event (error)
    CFE_EVS_SendEvent(FM_GET_DIR_FILE_OSCREAT_ERR_EID, CFE_EVS_EventType_ERROR,
                      "%s error: OS_OpenCreate failed: result = %d, file = %s", CmdText, Status, Filename);
  }

  return CommandResult;
}

U0 FM_ChildDirListFileLoop(U32 DirId, U32 FileHandle, U8 *Directory, U8 *DirWithSep, U8 *Filename,
                           U8 GetSizeTimeMode)
{
  U8 *CmdText = "Directory List to File";
  I64 WriteLength = sizeof(FM_DirListEntry_t);
  Bool ReadingDirectory = TRUE;
  Bool CommandResult = TRUE;
  U32 DirEntries = 0;
  U32 FileEntries = 0;
  I64 EntryLength;
  I64 PathLength;
  I32 BytesWritten;
  I32 FilesTillSleep = FM_CHILD_STAT_SLEEP_FILECOUNT;
  I32 Status;
  U8 TempName[CFE_MISSION_MAX_PATH_LEN]; // `= "\0"` upstream; limit #27 makes it a MemSet
  os_dirent_t DirEntry;
  FM_DirListEntry_t DirListData;

  MemSet(TempName, 0, CFE_MISSION_MAX_PATH_LEN);
  MemSet(&DirEntry, 0, sizeof(os_dirent_t));

  PathLength = OS_strnlen(DirWithSep, CFE_MISSION_MAX_PATH_LEN);

  // Until end of directory entries or output file write error
  while (CommandResult == TRUE && ReadingDirectory == TRUE) {
    Status = OS_DirectoryRead(DirId, &DirEntry);

    // Normal loop end - no more directory entries
    if (Status != OS_SUCCESS) {
      ReadingDirectory = FALSE;
    } else if (StrCmp(OS_DIRENTRY_NAME(DirEntry), FM_THIS_DIRECTORY) != 0
               && StrCmp(OS_DIRENTRY_NAME(DirEntry), FM_PARENT_DIRECTORY) != 0) {
      // Do not count the "." and ".." files
      DirEntries++;

      // Count all files - write limited number
      if (FileEntries < FM_DIR_LIST_FILE_ENTRIES) {
        EntryLength = OS_strnlen(OS_DIRENTRY_NAME(DirEntry), CFE_MISSION_MAX_FILE_LEN);

        /*
         * DirListData.EntryName and TempName are both CFE_MISSION_MAX_PATH_LEN, DirEntry name is
         * CFE_MISSION_MAX_FILE_LEN, so limiting test is PathLength and EntryLength together
         */
        if (PathLength + EntryLength < sizeof(TempName)) {
          // Build qualified directory entry name
          MemCpy(TempName, DirWithSep, PathLength);
          MemCpy(&TempName[PathLength], OS_DIRENTRY_NAME(DirEntry), EntryLength);
          TempName[PathLength + EntryLength] = '\0';

          /*
           * Populate directory list file entry -
           * Note this is guaranteed to be null-terminated due to the memset()
           * this will leave at least one null char after the string.
           */
          MemSet(&DirListData, 0, sizeof(FM_DirListEntry_t));
          StrNCpy(DirListData.EntryName, OS_DIRENTRY_NAME(DirEntry), sizeof(DirListData.EntryName) - 1);

          FM_ChildSleepStat(TempName, &DirListData, &FilesTillSleep, GetSizeTimeMode);

          // Write directory list file entry to output file
          BytesWritten = OS_write(FileHandle, &DirListData, WriteLength);

          if (BytesWritten == WriteLength) {
            FileEntries++;
          } else {
            CommandResult = FALSE;
            FM_AppData.HkTlm.Payload.ChildCommandErrorCounter++;

            // Send command failure event (error)
            CFE_EVS_SendEvent(FM_GET_DIR_FILE_WRENTRY_ERR_EID, CFE_EVS_EventType_ERROR,
                              "%s error: OS_write entry failed: result = %d, expected = %d", CmdText, BytesWritten,
                              WriteLength);
          }
        } else {
          FM_AppData.HkTlm.Payload.ChildCommandWarningCounter++;

          // Send command failure event (error)
          CFE_EVS_SendEvent(FM_GET_DIR_FILE_WARNING_EID, CFE_EVS_EventType_INFORMATION,
                            "%s error: combined directory and entry name too long: dir = %s, entry = %s", CmdText,
                            Directory, OS_DIRENTRY_NAME(DirEntry));
        }
      }
    }
  }

  // Update directory statistics in output file
  if (CommandResult == TRUE && DirEntries != 0) {
    // Update entries found in directory vs entries written to file
    FM_AppData.DirListFileStats.DirEntries = DirEntries;
    FM_AppData.DirListFileStats.FileEntries = FileEntries;

    // Back up to the start of the statistics data
    OS_lseek(FileHandle, sizeof(CFE_FS_Header_t), OS_SEEK_SET);

    // Write an updated version of the statistics data
    WriteLength = sizeof(FM_DirListFileStats_t);
    BytesWritten = OS_write(FileHandle, &FM_AppData.DirListFileStats, WriteLength);

    if (BytesWritten != WriteLength) {
      CommandResult = FALSE;
      FM_AppData.HkTlm.Payload.ChildCommandErrorCounter++;

      // Send command failure event (error)
      CFE_EVS_SendEvent(FM_GET_DIR_FILE_UPSTATS_ERR_EID, CFE_EVS_EventType_ERROR,
                        "%s error: OS_write update stats failed: result = %d, expected = %d", CmdText, BytesWritten,
                        WriteLength);
    }
  }

  // Send command completion event (info)
  if (CommandResult == TRUE) {
    FM_AppData.HkTlm.Payload.ChildCommandCounter++;

    CFE_EVS_SendEvent(FM_GET_DIR_FILE_CMD_INF_EID, CFE_EVS_EventType_INFORMATION,
                      "%s command: wrote %d of %d names: dir = %s, filename = %s", CmdText, FileEntries, DirEntries,
                      Directory, Filename);
  }
}

I32 FM_ChildSizeTimeMode(U8 *Filename, U32 *FileSize, U32 *FileTime, U32 *FileMode)
{
  I32 Result = OS_SUCCESS;
  os_fstat_t FileStatus;

  MemSet(&FileStatus, 0, sizeof(os_fstat_t));

  Result = OS_stat(Filename, &FileStatus);

  if (Result != OS_SUCCESS) {
    *FileSize = 0;
    *FileTime = 0;
    *FileMode = 0;
  } else {
    *FileTime = OS_FILESTAT_TIME(FileStatus);
    *FileSize = OS_FILESTAT_SIZE(FileStatus);
    *FileMode = OS_FILESTAT_MODE(FileStatus);
  }

  return Result;
}

// **`GetSizeTimeMode == true` MEANS EXACTLY ONE, NOT "NON-ZERO".** The field is a uint8 the
// ground fills and the parameter is declared `bool`, so a command that sends 2 gets the ELSE arm
// and its sizes are zeroed. Upstream, carried: FM_VerifyOverwrite checks its own flag against
// both 0 and 1 and rejects anything else, and nothing does that for this one.
U0 FM_ChildSleepStat(U8 *Filename, FM_DirListEntry_t *DirListData, I32 *FilesTillSleep, Bool GetSizeTimeMode)
{
  // Check if command requested size and time
  if (GetSizeTimeMode == TRUE) {
    if (*FilesTillSleep <= 0) {
      CFE_ES_PerfLogExit(FM_CHILD_TASK_PERF_ID);
      OS_TaskDelay(FM_CHILD_STAT_SLEEP_MS);
      CFE_ES_PerfLogEntry(FM_CHILD_TASK_PERF_ID);
      *FilesTillSleep = FM_CHILD_STAT_SLEEP_FILECOUNT;
    }

    // Get file size, date, and mode
    FM_ChildSizeTimeMode(Filename, &DirListData->Size, &DirListData->ModifyTime, &DirListData->Permissions);

    *FilesTillSleep = *FilesTillSleep - 1;
  } else {
    DirListData->Size = 0;
    DirListData->ModifyTime = 0;
    DirListData->Permissions = 0;
  }
}
