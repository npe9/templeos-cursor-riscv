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
// FM'S COMMAND UTILITIES -- the 1:1 translation of fsw/src/fm_cmd_utils.c, FM's third source
// and the one every command handler goes through. Eighteen functions: sixteen in
// fm_cmd_utils.h plus two file-scope statics that exist only as OS_ForEachObject callbacks.
// This file includes nothing (limit #13).
//
// ### FM_GetFilenameState IS THE CENTRE OF THE APP
//
// Every ground command that names a file asks this what the name currently IS -- invalid, not in
// use, an open file, a closed file, or a directory -- and then one of the FM_Verify* wrappers
// says whether that is what the command needed. Eight of the eighteen functions here are
// one-line calls into FM_VerifyFileState with a different FM_FileStates_* value.
//
// IT NEEDS THREE THINGS OSAL CANNOT ANSWER WITH ONE CALL. `OS_stat` says whether a name is in
// use and whether it is a directory, but a closed file and an OPEN one stat identically. So NASA
// asks the OS for its object records: OS_ForEachObject hands every object to SearchOpenFileData,
// which asks OS_IdentifyObject for the type and OS_FDGetInfo for the PATH, and compares. The
// fixture's object table is ES's, hand-populated, so an exercise that wants a file seen as open
// registers its handle as an OS_OBJECT_TYPE_OS_STREAM.
//
// ### THE TWO STATICS COMMUNICATE THROUGH FILE-SCOPE STATE, AND THAT IS NASA'S DESIGN
//
// `OpenFileCount` and `FileIsOpen` are file-scope statics because OS_ForEachObject's callback
// signature has no return value -- the callback cannot report anything except by writing a
// global. FileIsOpen is reset by FM_GetFilenameState immediately before the walk; OpenFileCount
// is reset by FM_GetOpenFilesData. HolyC has no file-scope `static`, so both become plain
// globals; neither name collides with anything else in the port.
//
// ### FOUR THINGS CARRIED VERBATIM THAT ARE WORTH NAMING
//
//   * **LoadOpenFileData WRITES WITHOUT A BOUNDS CHECK.** It stores at
//     `OpenFilesData[OpenFileCount]` and then increments, with nothing comparing OpenFileCount
//     against CFE_MISSION_MAX_NUM_FILES (50) -- the size of the array in the telemetry packet.
//     More than fifty open streams would write past it. OSAL's own OS_MAX_NUM_OPEN_FILES is 50,
//     so the two bounds agree by configuration rather than by construction, and the fixture's
//     object table holds eight. Upstream, kept.
//   * **strncpy WITH n EQUAL TO THE FIELD SIZE.** `strncpy(...LogicalName, FdProp.Path,
//     CFE_MISSION_MAX_PATH_LEN)` can leave LogicalName unterminated, and the same for App. C's
//     strncpy pads with NUL only if the source is shorter, so this is safe only because
//     OS_FDGetInfo's Path is itself bounded by OS_MAX_PATH_LEN. StrNCpy reproduces C's
//     semantics, so the behaviour transfers.
//   * **FM_GetDirectorySpaceEstimate NEVER WRITES *BlockCount ON SUCCESS.** It sets *ByteCount
//     and leaves BlockCount untouched -- NASA's own comment says OSAL does not report block
//     counts "for now" -- so the caller sees whatever it had there before. fm_cmds.c zeroes the
//     report entry first, which is the only reason this is not a leak of stale telemetry.
//   * **FM_VerifyFileState DECLARES FilenameState AS uint32, NOT THE ENUM.** Its sibling
//     FM_VerifyNameValid uses FM_FileNameStates_Enum_t for the same value. Both are four bytes
//     so nothing differs; the inconsistency is upstream's.
//
// ### NO LIMIT #28 SITE IN THIS FILE
//
// The only casts here are `(int)OS_Status` on an int32 -- same width, so no relabel widens a
// load. The two narrow members that reach an event (LocalQueueCount and ChildWriteIndex) are
// passed BARE, with no cast, so the compiler loads their declared width and widens on the way
// into the vararg slot. check_narrow_cast is what refuses the other spelling.
//
// ### TWO LOCAL INITIALISERS ARE LIMIT #27 AND BECOME EXPLICIT MemSets
//
// `OS_statvfs_t FileStats = { 0 }` (24 bytes) and `os_fstat_t FileStat = { 0 }` (24 bytes). A
// HolyC local initialiser copies at most EIGHT bytes, so both are written as a declaration plus
// a MemSet -- the shape ds_table.HC uses for its 68-byte DataStoreBuffer. cfs-declinit refuses
// the other spelling, so this cannot ship wrong.

// THE PROTOTYPES. fm_cmd_utils.h's list in NASA's order, plus the two statics -- which NASA
// declares nowhere because C only needs them defined before use, and which are declared here for
// the same reason ds_table.HC declares TableDestFileUpdate and TableFilterUpdate.
U0 LoadOpenFileData(U32 ObjId, U8 *CallbackArg);
U0 SearchOpenFileData(U32 ObjId, U8 *CallbackArg);

Bool FM_VerifyOverwrite(U16 Overwrite, U32 EventID, U8 *CmdText);
U32 FM_GetOpenFilesData(FM_OpenFilesEntry_t *OpenFilesData);
U32 FM_GetFilenameState(U8 *Filename, I64 BufferSize, Bool FileInfoCmd);
U32 FM_VerifyNameValid(U8 *Name, I64 BufferSize, U32 EventID, U8 *CmdText);
Bool FM_VerifyFileState(U32 State, U8 *Filename, I64 BufferSize, U32 EventID, U8 *CmdText);
Bool FM_VerifyFileClosed(U8 *Filename, I64 BufferSize, U32 EventID, U8 *CmdText);
Bool FM_VerifyFileExists(U8 *Filename, I64 BufferSize, U32 EventID, U8 *CmdText);
Bool FM_VerifyFileNoExist(U8 *Filename, I64 BufferSize, U32 EventID, U8 *CmdText);
Bool FM_VerifyFileNotOpen(U8 *Filename, I64 BufferSize, U32 EventID, U8 *CmdText);
Bool FM_VerifyDirExists(U8 *Directory, I64 BufferSize, U32 EventID, U8 *CmdText);
Bool FM_VerifyDirNoExist(U8 *Name, I64 BufferSize, U32 EventID, U8 *CmdText);
Bool FM_VerifyChildTask(U32 EventID, U8 *CmdText);
U0 FM_InvokeChildTask();
U0 FM_AppendPathSep(U8 *Directory, U32 BufferSize);
I32 FM_GetVolumeFreeSpace(U8 *FileSys, U64 *BlockCount, U64 *ByteCount);
I32 FM_GetDirectorySpaceEstimate(U8 *Directory, U64 *BlockCount, U64 *ByteCount);

// NASA's two file-scope statics. HolyC has no file-scope `static`; see the note above on why
// they have to be globals at all.
U32 OpenFileCount = 0;
Bool FileIsOpen = FALSE;

Bool FM_VerifyOverwrite(U16 Overwrite, U32 EventID, U8 *CmdText)
{
  Bool FunctionResult = TRUE;

  // Acceptable values are true (one) and false (zero)
  if (Overwrite != TRUE && Overwrite != FALSE) {
    CFE_EVS_SendEvent(EventID, CFE_EVS_EventType_ERROR, "%s error: invalid overwrite = %d", CmdText, Overwrite);

    FunctionResult = FALSE;
  }

  return FunctionResult;
}

U0 LoadOpenFileData(U32 ObjId, U8 *CallbackArg)
{
  FM_OpenFilesEntry_t *OpenFilesData = CallbackArg;
  OS_task_prop_t TaskInfo;
  OS_file_prop_t FdProp;

  MemSet(&FdProp, 0, sizeof(OS_file_prop_t));

  if (OS_IdentifyObject(ObjId) == OS_OBJECT_TYPE_OS_STREAM) {
    if (OpenFilesData != NULL) {
      if (OS_FDGetInfo(ObjId, &FdProp) == OS_SUCCESS) {
        StrNCpy(OpenFilesData[OpenFileCount].LogicalName, FdProp.Path, CFE_MISSION_MAX_PATH_LEN);

        // Get the name of the application that opened the file
        MemSet(&TaskInfo, 0, sizeof(OS_task_prop_t));

        if (OS_TaskGetInfo(FdProp.User, &TaskInfo) == OS_SUCCESS) {
          StrNCpy(OpenFilesData[OpenFileCount].App, TaskInfo.name, CFE_MISSION_MAX_API_LEN);
        }
      }
    }

    OpenFileCount++;
  }
}

U32 FM_GetOpenFilesData(FM_OpenFilesEntry_t *OpenFilesData)
{
  OpenFileCount = 0;

  OS_ForEachObject(OS_OBJECT_CREATOR_ANY, &LoadOpenFileData, OpenFilesData);

  return OpenFileCount;
}

U0 SearchOpenFileData(U32 ObjId, U8 *CallbackArg)
{
  U8 *Fname = CallbackArg;
  OS_file_prop_t FdProp;

  MemSet(&FdProp, 0, sizeof(OS_file_prop_t));

  if (OS_IdentifyObject(ObjId) == OS_OBJECT_TYPE_OS_STREAM) {
    // Get system info for each file descriptor table entry
    // If the FD table entry is valid - then the file is open
    if (OS_FDGetInfo(ObjId, &FdProp) == OS_SUCCESS) {
      if (StrCmp(Fname, FdProp.Path) == 0) {
        FileIsOpen = TRUE;
      }
    }
  }
}

U32 FM_GetFilenameState(U8 *Filename, I64 BufferSize, Bool FileInfoCmd)
{
  os_fstat_t FileStatus;
  U32 FilenameState = FM_FileNameStates_INVALID;
  Bool FilenameIsValid = FALSE;
  I32 StringLength;

  MemSet(&FileStatus, 0, sizeof(os_fstat_t));

  if (Filename != NULL) {
    // Search Filename for a string terminator
    for (StringLength = 0; StringLength < BufferSize; StringLength++) {
      if (Filename[StringLength] == '\0')
        break;
    }

    // Verify that Filename is not empty and has a terminator
    if (StringLength > 0 && StringLength < BufferSize) {
      FilenameIsValid = TRUE;
    }
  }

  // If Filename is valid, then determine its state
  if (FilenameIsValid) {
    // Check to see if Filename is in use
    if (OS_stat(Filename, &FileStatus) == OS_SUCCESS) {
      // Filename is in use, is it also a directory?
      if (OS_FILESTAT_ISDIR(FileStatus)) {
        // Filename is a directory
        FilenameState = FM_FileNameStates_DIRECTORY;
      } else {
        // Filename is a file, but is it open?
        FilenameState = FM_FileNameStates_FILE_CLOSED;
        FileIsOpen = FALSE;

        OS_ForEachObject(OS_OBJECT_CREATOR_ANY, &SearchOpenFileData, Filename);

        if (FileIsOpen == TRUE) {
          FilenameState = FM_FileNameStates_FILE_OPEN;
        }
      }

      // Save the last modify time and file size for File Info commands
      if (FileInfoCmd) {
        FM_AppData.FileStatTime = OS_FILESTAT_TIME(FileStatus);
        FM_AppData.FileStatSize = OS_FILESTAT_SIZE(FileStatus);
        FM_AppData.FileStatMode = OS_FILESTAT_MODE(FileStatus);
      }
    } else {
      // Cannot get file stat - therefore does not exist
      FilenameState = FM_FileNameStates_NOT_IN_USE;

      // Save the last modify time and file size for File Info commands
      if (FileInfoCmd) {
        FM_AppData.FileStatSize = 0;
        FM_AppData.FileStatTime = 0;
        FM_AppData.FileStatMode = 0;
      }
    }
  }

  return FilenameState;
}

U32 FM_VerifyNameValid(U8 *Name, I64 BufferSize, U32 EventID, U8 *CmdText)
{
  U8 LocalFile[1 + CFE_MISSION_MAX_PATH_LEN];
  U32 FilenameState = FM_FileNameStates_INVALID;

  // Looking for filename state != FM_FileNameStates_INVALID
  FilenameState = FM_GetFilenameState(Name, BufferSize, TRUE);

  if (FilenameState == FM_FileNameStates_INVALID) {
    // This function provided by SB will copy the string from a fixed-size buffer,
    // and always ensures the result is null-terminated
    CFE_SB_MessageStringGet(LocalFile, Name, NULL, 1 + CFE_MISSION_MAX_PATH_LEN, BufferSize);
    CFE_EVS_SendEvent(EventID, CFE_EVS_EventType_ERROR, "%s error: invalid name: name = %s", CmdText, LocalFile);
  }

  return FilenameState;
}

Bool FM_VerifyFileState(U32 State, U8 *Filename, I64 BufferSize, U32 EventID, U8 *CmdText)
{
  Bool Result = FALSE;
  U32 FilenameState = FM_FileNameStates_INVALID;
  U32 ErrorCode = FM_FNAME_INVALID_EID_OFFSET;
  U8 *ErrorDesc = "";
  U8 LocalFile[1 + CFE_MISSION_MAX_PATH_LEN];

  // Get state of the filename
  FilenameState = FM_GetFilenameState(Filename, BufferSize, FALSE);

  switch (FilenameState) {
    case FM_FileNameStates_NOT_IN_USE:
      if (State == FM_FileStates_NOEXIST || State == FM_FileStates_NOTOPEN || State == FM_FileStates_DIR_NOEXIST) {
        Result = TRUE;
      } else {
        ErrorCode = FM_FNAME_DNE_EID_OFFSET;
        ErrorDesc = "file does not exist";
      }
      break;
    case FM_FileNameStates_FILE_OPEN:
      if (State == FM_FileStates_EXISTS) {
        Result = TRUE;
      } else if (State == FM_FileStates_NOEXIST) {
        ErrorCode = FM_FNAME_EXIST_EID_OFFSET;
        ErrorDesc = "file already exists";
      } else if (State == FM_FileStates_DIR_EXISTS) {
        ErrorCode = FM_FNAME_ISFILE_EID_OFFSET;
        ErrorDesc = "directory name exists as a file";
      } else if (State == FM_FileStates_DIR_NOEXIST) {
        ErrorCode = FM_FNAME_DNE_EID_OFFSET;
        ErrorDesc = "directory name exists as a file";
      } else {
        ErrorCode = FM_FNAME_ISOPEN_EID_OFFSET;
        ErrorDesc = "file is already open";
      }
      break;
    case FM_FileNameStates_FILE_CLOSED:
      if (State == FM_FileStates_CLOSED || State == FM_FileStates_EXISTS || State == FM_FileStates_NOTOPEN) {
        Result = TRUE;
      } else if (State == FM_FileStates_DIR_EXISTS) {
        ErrorCode = FM_FNAME_ISFILE_EID_OFFSET;
        ErrorDesc = "directory name exists as a file";
      } else if (State == FM_FileStates_DIR_NOEXIST) {
        ErrorCode = FM_FNAME_DNE_EID_OFFSET;
        ErrorDesc = "directory name exists as a file";
      } else {
        ErrorCode = FM_FNAME_EXIST_EID_OFFSET;
        ErrorDesc = "file already exists";
      }
      break;
    case FM_FileNameStates_DIRECTORY:
      if (State == FM_FileStates_DIR_EXISTS) {
        Result = TRUE;
      } else {
        ErrorCode = FM_FNAME_ISDIR_EID_OFFSET;
        ErrorDesc = "filename is a directory";
      }
      break;
    default: // FilenameState == FM_FileNameStates_INVALID
      // Insert a terminator in case the invalid string did not have one
      ErrorCode = FM_FNAME_INVALID_EID_OFFSET;
      ErrorDesc = "filename is invalid";
      break;
  }

  if (!Result) {
    // This function provided by SB will copy the string from a fixed-size buffer,
    // and always ensures the result is null-terminated
    CFE_SB_MessageStringGet(LocalFile, Filename, NULL, 1 + CFE_MISSION_MAX_PATH_LEN, BufferSize);
    CFE_EVS_SendEvent(EventID + ErrorCode, CFE_EVS_EventType_ERROR, "%s error: %s: name = %s", CmdText, ErrorDesc,
                      LocalFile);
  }

  return Result;
}

Bool FM_VerifyFileClosed(U8 *Filename, I64 BufferSize, U32 EventID, U8 *CmdText)
{
  return FM_VerifyFileState(FM_FileStates_CLOSED, Filename, BufferSize, EventID, CmdText);
}

Bool FM_VerifyFileExists(U8 *Filename, I64 BufferSize, U32 EventID, U8 *CmdText)
{
  return FM_VerifyFileState(FM_FileStates_EXISTS, Filename, BufferSize, EventID, CmdText);
}

Bool FM_VerifyFileNoExist(U8 *Filename, I64 BufferSize, U32 EventID, U8 *CmdText)
{
  return FM_VerifyFileState(FM_FileStates_NOEXIST, Filename, BufferSize, EventID, CmdText);
}

Bool FM_VerifyFileNotOpen(U8 *Filename, I64 BufferSize, U32 EventID, U8 *CmdText)
{
  return FM_VerifyFileState(FM_FileStates_NOTOPEN, Filename, BufferSize, EventID, CmdText);
}

Bool FM_VerifyDirExists(U8 *Directory, I64 BufferSize, U32 EventID, U8 *CmdText)
{
  return FM_VerifyFileState(FM_FileStates_DIR_EXISTS, Directory, BufferSize, EventID, CmdText);
}

Bool FM_VerifyDirNoExist(U8 *Name, I64 BufferSize, U32 EventID, U8 *CmdText)
{
  return FM_VerifyFileState(FM_FileStates_DIR_NOEXIST, Name, BufferSize, EventID, CmdText);
}

Bool FM_VerifyChildTask(U32 EventID, U8 *CmdText)
{
  Bool Result = FALSE;

  // Copy of child queue count that child task cannot change
  U8 LocalQueueCount = FM_AppData.HkTlm.Payload.ChildQueueCount;

  // Verify child task is active and queue interface is healthy
  if (!OS_ObjectIdDefined(FM_AppData.ChildSemaphore)) {
    CFE_EVS_SendEvent(EventID + FM_CHILD_DISABLED_EID_OFFSET, CFE_EVS_EventType_ERROR,
                      "%s error: child task is disabled", CmdText);

    // Child task disabled - cannot add another command
    Result = FALSE;
  } else if (LocalQueueCount == FM_CHILD_QUEUE_DEPTH) {
    CFE_EVS_SendEvent(EventID + FM_CHILD_Q_FULL_EID_OFFSET, CFE_EVS_EventType_ERROR,
                      "%s error: child task queue is full", CmdText);

    // Queue full - cannot add another command
    Result = FALSE;
  } else if (LocalQueueCount > FM_CHILD_QUEUE_DEPTH || FM_AppData.ChildWriteIndex >= FM_CHILD_QUEUE_DEPTH) {
    CFE_EVS_SendEvent(EventID + FM_CHILD_BROKEN_EID_OFFSET, CFE_EVS_EventType_ERROR,
                      "%s error: child task interface is broken: count = %d, index = %d", CmdText, LocalQueueCount,
                      FM_AppData.ChildWriteIndex);

    // Queue broken - cannot add another command
    Result = FALSE;
  } else {
    MemSet(&FM_AppData.ChildQueue[FM_AppData.ChildWriteIndex], 0, sizeof(FM_ChildQueueEntry_t));

    // OK to add another command to the queue
    Result = TRUE;
  }

  return Result;
}

U0 FM_InvokeChildTask()
{
  // Update callers queue index
  FM_AppData.ChildWriteIndex++;

  if (FM_AppData.ChildWriteIndex >= FM_CHILD_QUEUE_DEPTH) {
    FM_AppData.ChildWriteIndex = 0;
  }

  // Prevent parent/child updating queue counter at same time
  OS_MutSemTake(FM_AppData.ChildQueueCountSem);
  FM_AppData.HkTlm.Payload.ChildQueueCount++;
  OS_MutSemGive(FM_AppData.ChildQueueCountSem);

  // Does the child task still have a semaphore?
  if (OS_ObjectIdDefined(FM_AppData.ChildSemaphore)) {
    // Signal child task to call command handler
    OS_CountSemGive(FM_AppData.ChildSemaphore);
  }
}

U0 FM_AppendPathSep(U8 *Directory, U32 BufferSize)
{
  /*
  **  Previous verification tests ensure that the length of
  **   the string is both non-zero and less than the size
  **   of the string buffer.
  */
  I64 StringLength = 0;

  StringLength = OS_strnlen(Directory, CFE_MISSION_MAX_PATH_LEN);

  // Do nothing if string already ends with a path separator
  if (StringLength != 0 && Directory[StringLength - 1] != '/') {
    // Verify that string buffer has room for a path separator
    if (StringLength < BufferSize - 1) {
      // gcc 8+ will warn on strncat with constant of the same size as n
      // OK to use strcat since available space already confirmed
      StrCat(Directory, "/");
    }
  }
}

I32 FM_GetVolumeFreeSpace(U8 *FileSys, U64 *BlockCount, U64 *ByteCount)
{
  OS_statvfs_t FileStats; // `= { 0 }` upstream; limit #27 makes it a MemSet
  I32 OS_Status;
  I32 Result;

  MemSet(&FileStats, 0, sizeof(OS_statvfs_t));

  // Get file system free space
  OS_Status = OS_FileSysStatVolume(FileSys, &FileStats);
  if (OS_Status == OS_SUCCESS) {
    *BlockCount = FileStats.blocks_free;
    *ByteCount = FileStats.block_size * FileStats.blocks_free;

    Result = CFE_SUCCESS;
  } else {
    CFE_EVS_SendEvent(FM_OS_SYS_STAT_ERR_EID, CFE_EVS_EventType_ERROR,
                      "Could not get file system free space for %s. Returned %d", FileSys, OS_Status);

    Result = CFE_STATUS_EXTERNAL_RESOURCE_FAIL;
  }

  return Result;
}

I32 FM_GetDirectorySpaceEstimate(U8 *Directory, U64 *BlockCount, U64 *ByteCount)
{
  U32 DirId = 0;
  os_dirent_t DirEntry;
  os_fstat_t FileStat; // `= { 0 }` upstream; limit #27 makes it a MemSet
  I32 OS_Status;
  I32 Result;
  U8 FullPath[CFE_MISSION_MAX_PATH_LEN];
  U64 TotalBytes;
  I64 DirLen;

  MemSet(&FileStat, 0, sizeof(os_fstat_t));

  TotalBytes = 0;

  MemSet(&DirEntry, 0, sizeof(os_dirent_t));
  StrPrintN(FullPath, CFE_MISSION_MAX_PATH_LEN, "%s", Directory);
  DirLen = OS_strnlen(FullPath, CFE_MISSION_MAX_PATH_LEN);
  if (DirLen < CFE_MISSION_MAX_PATH_LEN - 2) {
    FullPath[DirLen] = '/';
    ++DirLen;
    FullPath[DirLen] = 0;

    // Open directory so that we can read from it
    OS_Status = OS_DirectoryOpen(&DirId, Directory);
  } else {
    OS_Status = OS_ERR_NAME_TOO_LONG;
  }

  if (OS_Status != OS_SUCCESS) {
    // Send command failure event (error)
    CFE_EVS_SendEvent(FM_DIRECTORY_ESTIMATE_ERR_EID, CFE_EVS_EventType_ERROR, "OS_DirectoryOpen err=%d, path=%s",
                      OS_Status, Directory);

    Result = CFE_STATUS_EXTERNAL_RESOURCE_FAIL;
  } else {
    // Read each directory entry and stat the files
    while (OS_DirectoryRead(DirId, &DirEntry) == OS_SUCCESS) {
      StrPrintN(&FullPath[DirLen], CFE_MISSION_MAX_PATH_LEN - DirLen, "%s", OS_DIRENTRY_NAME(DirEntry));

      OS_Status = OS_stat(FullPath, &FileStat);
      if (OS_Status != OS_SUCCESS) {
        CFE_EVS_SendEvent(FM_DIRECTORY_ESTIMATE_ERR_EID, CFE_EVS_EventType_ERROR, "OS_stat err=%d, path=%s", OS_Status,
                          FullPath);
      } else if (!OS_FILESTAT_ISDIR(FileStat)) {
        /*
         * Only need to accumulate regular file entries, not dirs.
         * Also note that OSAL does not currently report the number of
         * blocks, only the number of bytes, so that is all that this function
         * will export for now.  This could change in a future version of OSAL.
         */
        TotalBytes += FileStat.FileSize;
      }
    }

    OS_DirectoryClose(DirId);

    *ByteCount = TotalBytes;
    Result = CFE_SUCCESS;
  }

  return Result;
}
