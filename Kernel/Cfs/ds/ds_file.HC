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
// DATA STORAGE'S FILE LAYER -- the 1:1 translation of NASA's fsw/src/ds_file.c, all thirteen
// functions. The SECOND of DS's five live sources, and the one that does the app's actual job:
// a packet arrives, a filter decides whether to keep it, and this file appends it to one of
// sixteen destination files, rolling each over on size or age and moving finished ones to a
// downlink directory.
//
// ### THIS IS THE FIRST SOURCE IN THE PORT THAT NEEDS A FILESYSTEM, AND THE FIXTURE GREW FOR IT
//
// All seven of DS's file-I/O calls are here; ds_table.c, ds_cmds.c, ds_app.c and ds_dispatch.c
// have none. The differential's file store was ONE buffer with one position and an ignored
// handle until this source arrived -- every open file was the same file, which held for seven
// apps and could not hold for DS.
//
// **DS_FileUpdateHeader IS THE FUNCTION THAT FORCED IT.** It seeks back to sizeof(CFE_FS_Header_t)
// in ONE destination to rewrite that file's close timestamp, while the other destinations are
// open and being appended to. With a shared position that seek moves a different file's write
// point, and BOTH HALVES WOULD HAVE AGREED ABOUT THE CORRUPTION. The store is now keyed by path
// with a position per handle; tests/cfs/oracle_ccsdspri.c carries the design and the measurements
// behind it, and fs_block_multifile is the witness that it is not a shared buffer wearing a new
// name.
//
// ### THREE C STRING FUNCTIONS HAD TO BE WRITTEN, BECAUSE DS BUILDS FILENAMES OUT OF THEM
//
// DS_FileCreateName assembles "path + base + sequence + extension" with strlen, strncat, strcpy
// and CFE_SB_MessageStringGet, and DS_FileCloseDest splits a path with strrchr and rejoins it
// with strcat. TempleOS has StrCpy, StrLen, StrCmp and StrNCmp; it has no strcat, no strncat and
// nothing that finds a LAST occurrence (StrOcc counts them -- Kernel/StrA.HC:462). So StrCat,
// StrNCat and StrRChr are additions in Kernel/Cfs/CfsStr.HC, written to C's semantics INCLUDING
// the edges, and `str_block` in the driver compares all three against libc rather than against
// themselves. A wrong one would corrupt a filename subtly instead of failing.
//
// ### WHAT ELSE THE LANGUAGE FORCED
//
//   * **DS_FileWriteHeader's locals are hoisted out of its `if`.** NASA declares them inside
//     `if (DS_FILE_HEADER_TYPE == DS_FILE_HEADER_CFE)`, which is a run-time test of two
//     constants (1 == 1) and therefore always true. Hoisting changes no behaviour and no scope
//     that matters.
//   * **DS_FileCreateSequence's twelve `#define`s are hoisted above the function.** NASA puts
//     them in the middle of its body; C's preprocessor does not scope a macro to a block either,
//     so this is the same program with the declarations where a reader can find them.
//   * **DS_FileTransmit's `&((DS_FileCompletePkt_t *)PktBuf)->Payload` becomes a typed local.**
//     A cast immediately followed by an arrow is the shape open limit #17 (call-arrow-member)
//     punishes; a hoisted pointer is the documented workaround and is what every other such site
//     in this port does.
//   * NASA's `(uint16)` casts on PacketTime fields are DROPPED rather than translated. See
//     DS_IsPacketFiltered.
#ifndef DS_FILE_HC
#define DS_FILE_HC

// --- NO #includes, AND THAT IS THE DISCIPLINE RATHER THAN AN OMISSION --------------------
//
// An app SOURCE in this port includes NOTHING; the driver includes the app's headers and then
// its sources in dependency order. Every one of SC's eight sources is written this way and so
// is MD's, MM's, CS's, LC's, HK's and HS's -- only a HEADER names its dependencies.
//
// **THE REASON IS LIMIT #13, AND IT COST A FULL SMOKE RUN TO SEE.** A unit that re-includes a
// sibling the driver has already read loses EVERYTHING AFTER THAT LINE, silently -- the include
// guard does not save it, because the truncation is about text volume and not about the guard.
// This file originally re-included the five headers it uses, which the driver had already read,
// and `cfs-inblob` reported all thirteen of its functions MISSING FROM THE BLOB: the source
// compiled, every static gate passed, and the code was simply not there. That gate names limit
// #13 as the usual cause in its own failure text, which is how it was found in one step.

// --- ds_file.c's own file-scope constants ----------------------------------------------------
//
// THE FILTER TYPE CONSTANTS ARE A SECOND SPELLING OF DS_BY_COUNT AND DS_BY_TIME, with the same
// values (1 and 2). NASA defines both sets and uses this pair only inside DS_IsPacketFiltered,
// comparing against a field the TABLE fills with the other pair. They agree, and the duplication
// is upstream's; it is reproduced rather than collapsed because collapsing it would hide that
// the function tests a different name from the one its caller stores.
#define DS_PKT_SEQUENCE_BASED_FILTER_TYPE 1
#define DS_PKT_TIME_BASED_FILTER_TYPE     2

#define DS_16_MSB_SUBSECS_SHIFT 16
#define DS_11_LSB_SECONDS_MASK  0x07FF
#define DS_11_LSB_SECONDS_SHIFT 4
#define DS_4_MSB_SUBSECS_MASK   0xF000
#define DS_4_MSB_SUBSECS_SHIFT  12

/*******************************************************************************/
// DS's OWN FILE HEADER, written immediately after the cFE one at the start of every data file.
// 76 bytes, declared in ds_file.h -- which is why it lives here rather than in ds_msg.HC:
// check_defines.py pairs a translated file with the NASA header of the same BASENAME, so
// ds_file.h's one type belongs with ds_file.c's translation.
//
// **CloseSeconds AND CloseSubsecs ARE WRITTEN TWICE, AND THAT IS THE POINT OF
// DS_FileUpdateHeader.** The create writes this header with both fields ZERO, because the close
// time is not knowable then; DS_FileUpdateHeader later seeks back to sizeof(CFE_FS_Header_t) --
// which is exactly where CloseSeconds begins -- and overwrites the pair with the real time. So
// the seek offset and this structure's first field are the same fact stated twice, and a change
// to either without the other silently corrupts every stored file's timestamp.
//
// NASA leaves CloseSubsecs without a doc comment while every other field has one; reproduced as
// it is.
class DS_FileHeader_t
{
  U32 CloseSeconds; // time when the file was closed                        offset 0
  U32 CloseSubsecs; //                                                      offset 4

  U16 FileTableIndex; // destination file table index                       offset 8
  U16 FileNameType;   // count vs time                                     offset 10

  U8 FileName[DS_TOTAL_FNAME_BUFSIZE]; // on-board filename                 offset 12
};

// --- FORWARD DECLARATIONS: ds_file.h's prototypes --------------------------------------------
//
// HolyC is single pass and ds_file.c is written in NASA's reading order: DS_FileStorePacket
// calls DS_FileSetupWrite three hundred lines before it is defined, and DS_FileSetupWrite calls
// DS_FileUpdateHeader, DS_FileCloseDest and DS_FileCreateDest, all of which come later. In C
// ds_file.h covers that; here the prototype list is reproduced, which keeps the function order
// identical to NASA's and leaves the file diffable against it.
Bool DS_IsPacketFiltered(CFE_MSG_Message *MessagePtr, U16 FilterType, U16 Algorithm_N, U16 Algorithm_X,
                         U16 Algorithm_O);
U0 DS_FileStorePacket(CFE_SB_MsgId MessageID, CFE_SB_Buffer *BufPtr);
U0 DS_FileSetupWrite(I32 FileIndex, CFE_SB_Buffer *BufPtr);
U0 DS_FileWriteData(I32 FileIndex, U8 *FileData, U32 DataLength);
U0 DS_FileWriteHeader(I32 FileIndex);
U0 DS_FileWriteError(U32 FileIndex, U32 DataLength, I32 WriteResult);
U0 DS_FileCreateDest(U32 FileIndex);
U0 DS_FileCreateName(U32 FileIndex);
U0 DS_FileCreateSequence(U8 *Buffer, U32 Type, U32 Count);
U0 DS_FileUpdateHeader(I32 FileIndex);
U0 DS_FileCloseDest(I32 FileIndex);
U0 DS_FileTestAge(U32 ElapsedSeconds);
U0 DS_FileTransmit(DS_AppFileStatus_t *FileStatus);

/*******************************************************************************/
// Apply the common filter algorithm to a software bus packet.
//
// N of every X, starting at offset O -- and every input error means the packet is FILTERED, not
// passed, so a malformed table entry drops data rather than flooding a file.
//
// ### THE TIME-BASED FILTER VALUE IS AN 11+4 BIT MERGE, AND IT IS THE ONE PLACE IN DS WHERE
// ### HolyC's SHIFT PRECEDENCE COULD HAVE CHANGED THE ANSWER SILENTLY
//
// `<<` is the TIGHTEST binary operator in HolyC and nearly the loosest in C, so a mixed
// expression means different things in the two languages. Every shift below is its statement's
// ONLY binary operator, which is why NASA's four-step form survives translation unchanged:
// extract, mask, shift, merge. Collapsing them into one expression -- which reads better and is
// what a C programmer would write -- is exactly what would break here.
// check_shift_parens.py counts these.
//
// ### AND NASA'S TWO `(uint16)` CASTS ARE DROPPED, NOT TRANSLATED
//
// `Seconds = (uint16)PacketTime.Seconds;` and `Subsecs = (uint16)(PacketTime.Subseconds >> 16);`
// narrow a uint32 to a uint16 variable. In C the cast is what does the narrowing. In HolyC the
// STORE does it -- Seconds and Subsecs are U16 variables, two bytes each -- so the cast has no
// work left, and writing one anyway would be a relabel of the SOURCE (limit #28) that reads the
// wrong width. Dropping it is the faithful translation; `& 0xFFFF` would also be correct and is
// not used because there is nothing to mask.
Bool DS_IsPacketFiltered(CFE_MSG_Message *MessagePtr, U16 FilterType, U16 Algorithm_N, U16 Algorithm_X,
                         U16 Algorithm_O)
{
  // Algorithm_N = the filter will pass this many packets
  // Algorithm_X = out of every group of this many packets
  // Algorithm_O = starting at this offset within the group
  Bool PacketIsFiltered = FALSE;
  CFE_TIME_SysTime PacketTime;
  U16 PacketValue;
  U16 Seconds;
  U16 Subsecs;
  U16 SeqCnt = 0;

  MemSet(&PacketTime, 0, sizeof(CFE_TIME_SysTime));

  // Verify input values (all errors = packet is filtered)...
  if (Algorithm_X == 0) {
    // Group size of zero will result in divide by zero...
    PacketIsFiltered = TRUE;
  } else if (Algorithm_N == 0) {
    // Pass count of zero will result in zero packets...
    PacketIsFiltered = TRUE;
  } else if (Algorithm_N > Algorithm_X) {
    // Pass count cannot exceed group size...
    PacketIsFiltered = TRUE;
  } else if (Algorithm_O >= Algorithm_X) {
    // Group offset must be less than group size...
    PacketIsFiltered = TRUE;
  } else if ((FilterType != DS_PKT_TIME_BASED_FILTER_TYPE) && (FilterType != DS_PKT_SEQUENCE_BASED_FILTER_TYPE)) {
    // Invalid - unknown filter type...
    PacketIsFiltered = TRUE;
  } else {
    if (FilterType == DS_PKT_SEQUENCE_BASED_FILTER_TYPE) {
      // Create packet filter value from packet sequence count...
      CFE_MSG_GetSequenceCount(MessagePtr, &SeqCnt);
      PacketValue = SeqCnt;
    } else {
      // Create packet filter value from packet timestamp...
      CFE_MSG_GetMsgTime(MessagePtr, &PacketTime);

      // Get the least significant 11 bits of timestamp seconds...
      Seconds = PacketTime.Seconds;
      Seconds = Seconds & DS_11_LSB_SECONDS_MASK;

      // Get the most significant 4 bits of timestamp subsecs...
      Subsecs = PacketTime.Subseconds >> DS_16_MSB_SUBSECS_SHIFT;
      Subsecs = Subsecs & DS_4_MSB_SUBSECS_MASK;

      // Shift seconds and subsecs to allow merge...
      Seconds = Seconds << DS_11_LSB_SECONDS_SHIFT;
      Subsecs = Subsecs >> DS_4_MSB_SUBSECS_SHIFT;

      // Merge seconds and subsecs to create packet filter value...
      PacketValue = Seconds | Subsecs;
    }

    // Apply the filter algorithm (common for both filter types)...
    if (PacketValue < Algorithm_O) {
      // Value is less than offset of passed range...
      PacketIsFiltered = TRUE;
    } else if (((PacketValue - Algorithm_O) % Algorithm_X) < Algorithm_N) {
      // This packet was passed by the filter algorithm...
      PacketIsFiltered = FALSE;
    } else {
      // This packet was filtered by the filter algorithm...
      PacketIsFiltered = TRUE;
    }
  }

  return PacketIsFiltered;
}

/*******************************************************************************/
// Store a packet in file(s) -- plural, and that is the point.
//
// ONE PACKET CAN GO TO FOUR DESTINATIONS, each on its own filter schedule, which is why the loop
// runs over all DS_FILTERS_PER_PACKET entries instead of stopping at the first match. PassedFilter
// is set if ANY of the four accepted it, so the packet is counted once however many files it
// landed in.
U0 DS_FileStorePacket(CFE_SB_MsgId MessageID, CFE_SB_Buffer *BufPtr)
{
  DS_PacketEntry_t *PacketEntry = NULL;
  DS_FilterParms_t *FilterParms = NULL;
  Bool PassedFilter = FALSE;
  Bool FilterResult = FALSE;
  I32 FilterIndex = 0;
  I32 FileIndex = 0;
  I32 i = 0;

  // Convert packet MessageID to packet filter table index...
  FilterIndex = DS_TableFindMsgID(MessageID);

  // Ignore packets not listed in the packet filter table...
  if (FilterIndex == DS_INDEX_NONE) {
    DS_AppData.IgnoredPktCounter++;
  } else {
    PacketEntry = &DS_AppData.FilterTblPtr->Packet[FilterIndex];
    PassedFilter = FALSE;

    // Each packet has multiple filters for multiple files...
    for (i = 0; i < DS_FILTERS_PER_PACKET; i++) {
      FilterParms = &PacketEntry->Filter[i];

      // Ignore unused and invalid filters...
      if ((FilterParms->Algorithm_N != DS_UNUSED) && (FilterParms->FileTableIndex < DS_DEST_FILE_CNT)) {
        FileIndex = FilterParms->FileTableIndex;
        // Ignore disabled destination files...
        if (DS_AppData.FileStatus[FileIndex].FileState == DS_ENABLED) {
          // Apply filter algorithm to the packet...
          FilterResult = DS_IsPacketFiltered(BufPtr(CFE_MSG_Message *), FilterParms->FilterType,
                                             FilterParms->Algorithm_N, FilterParms->Algorithm_X,
                                             FilterParms->Algorithm_O);
          if (FilterResult == FALSE) {
            // Write unfiltered packets to destination file...
            DS_FileSetupWrite(FileIndex, BufPtr);
            PassedFilter = TRUE;
          }
        }
      }
    }

    // Count packet as passed if any filters passed...
    if (PassedFilter) {
      DS_AppData.PassedPktCounter++;
    } else {
      DS_AppData.FilteredPktCounter++;
    }
  }
}

/*******************************************************************************/
// Prepare to write packet data to a file.
//
// THE FIRST PACKET AFTER A ROLL-OVER IS WRITTEN WITHOUT A SIZE TEST, and NASA's comment says
// why: it avoids a deadlock where MaxFileSize is smaller than one packet and no packet would
// ever fit, so the file would be created and closed forever without storing anything.
U0 DS_FileSetupWrite(I32 FileIndex, CFE_SB_Buffer *BufPtr)
{
  DS_DestFileEntry_t *DestFile = &DS_AppData.DestFileTblPtr->File[FileIndex];
  DS_AppFileStatus_t *FileStatus = &DS_AppData.FileStatus[FileIndex];
  Bool OpenNewFile = FALSE;
  I64 PacketLength = 0;

  // Create local pointers for array indexed data...
  CFE_MSG_GetSize(&BufPtr->Msg, &PacketLength);

  if (!OS_ObjectIdDefined(FileStatus->FileHandle)) {
    // 1st packet since destination enabled or file closed...
    OpenNewFile = TRUE;
  } else {
    // Test size of existing destination file...
    if ((FileStatus->FileSize + PacketLength) > DestFile->MaxFileSize) {
      // This packet would cause file to exceed max size limit...
      DS_FileUpdateHeader(FileIndex);
      DS_FileCloseDest(FileIndex);
      OpenNewFile = TRUE;
    } else {
      // File size is OK - write packet data to file...
      DS_FileWriteData(FileIndex, BufPtr(U8 *), PacketLength);
    }
  }

  if (OpenNewFile) {
    // Either the file did not exist or we closed it because of the size limit test above...
    DS_FileCreateDest(FileIndex);

    if (OS_ObjectIdDefined(FileStatus->FileHandle)) {
      // By writing the first packet without first performing a size limit test, we avoid issues
      // resulting from having the max file size set less than the size of one packet...
      DS_FileWriteData(FileIndex, BufPtr(U8 *), PacketLength);
    }
  }

  // If the write did not occur due to I/O error (create or write) then current state = file
  // closed and destination disabled...
}

/*******************************************************************************/
// Write data to a destination file.
//
// A SHORT WRITE IS AN ERROR, NOT A PARTIAL SUCCESS: the comparison is `Result == DataLength`, so
// anything else closes the file and disables the destination. That is what makes the simulated
// store's fs_wr_left knob reach this path.
U0 DS_FileWriteData(I32 FileIndex, U8 *FileData, U32 DataLength)
{
  DS_AppFileStatus_t *FileStatus = &DS_AppData.FileStatus[FileIndex];
  I32 Result;

  // Let cFE manage the file I/O...
  Result = OS_write(FileStatus->FileHandle, FileData, DataLength);
  if (Result == DataLength) {
    // Success - update file size and data rate counters...
    DS_AppData.FileWriteCounter++;

    FileStatus->FileSize += DataLength;
    FileStatus->FileGrowth += DataLength;
  } else {
    // Error - send event, close file and disable destination...
    DS_FileWriteError(FileIndex, DataLength, Result);
  }
}

/*******************************************************************************/
// Write the header to a destination file -- a cFE primary header then DS's own secondary one.
//
// THE LOCALS ARE HOISTED OUT OF NASA'S `if`. NASA declares them inside
// `if (DS_FILE_HEADER_TYPE == DS_FILE_HEADER_CFE)`, which is a run-time comparison of two
// constants that are both 1, so the branch is always taken and the scope never mattered. The
// `if` itself is kept, because it is the configuration switch and a reader should see it.
U0 DS_FileWriteHeader(I32 FileIndex)
{
  DS_DestFileEntry_t *DestFile;
  DS_AppFileStatus_t *FileStatus;
  CFE_FS_Header_t CFE_FS_Header;
  DS_FileHeader_t DS_FileHeader;
  I32 Result;

  if (DS_FILE_HEADER_TYPE == DS_FILE_HEADER_CFE) {
    DestFile = &DS_AppData.DestFileTblPtr->File[FileIndex];
    FileStatus = &DS_AppData.FileStatus[FileIndex];

    // Initialize selected parts of the cFE file header...
    CFE_FS_InitHeader(&CFE_FS_Header, DS_FILE_HDR_DESCRIPTION, DS_FILE_HDR_SUBTYPE);

    // Let cFE finish the init and write the primary header...
    Result = CFE_FS_WriteHeader(FileStatus->FileHandle, &CFE_FS_Header);

    if (Result == sizeof(CFE_FS_Header_t)) {
      // Success - update file size and data rate counters...
      DS_AppData.FileWriteCounter++;

      FileStatus->FileSize += sizeof(CFE_FS_Header_t);
      FileStatus->FileGrowth += sizeof(CFE_FS_Header_t);

      // Initialize the DS file header...
      MemSet(&DS_FileHeader, 0, sizeof(DS_FileHeader_t));
      DS_FileHeader.FileTableIndex = FileIndex;
      DS_FileHeader.FileNameType = DestFile->FileNameType;
      StrNCpy(DS_FileHeader.FileName, FileStatus->FileName, DS_TOTAL_FNAME_BUFSIZE);

      // Manually write the secondary header...
      Result = OS_write(FileStatus->FileHandle, &DS_FileHeader, sizeof(DS_FileHeader_t));

      if (Result == sizeof(DS_FileHeader_t)) {
        // Success - update file size and data rate counters...
        DS_AppData.FileWriteCounter++;

        FileStatus->FileSize += sizeof(DS_FileHeader_t);
        FileStatus->FileGrowth += sizeof(DS_FileHeader_t);
      } else {
        // Error - send event, close file and disable destination...
        DS_FileWriteError(FileIndex, sizeof(DS_FileHeader_t), Result);
      }
    } else {
      // Error - send event, close file and disable destination...
      DS_FileWriteError(FileIndex, sizeof(CFE_FS_Header_t), Result);
    }
  }
}

/*******************************************************************************/
// File write error handler: event, close, DISABLE.
//
// DISABLING IS THE POINT. A destination whose write failed is not retried on the next packet --
// FileState goes to DS_DISABLED and only a ground command re-enables it, so a broken filesystem
// costs one event rather than one per packet.
U0 DS_FileWriteError(U32 FileIndex, U32 DataLength, I32 WriteResult)
{
  DS_AppFileStatus_t *FileStatus = &DS_AppData.FileStatus[FileIndex];

  // Send event, close file and disable destination...
  DS_AppData.FileWriteErrCounter++;

  CFE_EVS_SendEvent(DS_WRITE_FILE_ERR_EID, CFE_EVS_EventType_ERROR,
                    "FILE WRITE error: result = %d, length = %d, dest = %d, name = '%s'", WriteResult, DataLength,
                    FileIndex, FileStatus->FileName);

  DS_FileCloseDest(FileIndex);

  FileStatus->FileState = DS_DISABLED;
}

/*******************************************************************************/
// Create a destination file.
//
// THE SEQUENCE COUNT ADVANCES ONLY ON A SUCCESSFUL CREATE *AND* a BY_COUNT filename -- and it
// wraps to the TABLE's SequenceCount rather than to zero, so a mission can reserve a starting
// number. Every advance writes the Critical Data Store, which is what makes the count survive a
// processor reset.
U0 DS_FileCreateDest(U32 FileIndex)
{
  DS_DestFileEntry_t *DestFile = &DS_AppData.DestFileTblPtr->File[FileIndex];
  DS_AppFileStatus_t *FileStatus = &DS_AppData.FileStatus[FileIndex];
  I32 Result;
  U32 LocalFileHandle = OS_OBJECT_ID_UNDEFINED;

  // Create filename from "path + base + sequence count + extension"...
  DS_FileCreateName(FileIndex);

  if (FileStatus->FileName[0] != 0) {
    // Success - create a new destination file...
    Result = OS_OpenCreate(&LocalFileHandle, FileStatus->FileName, OS_FILE_FLAG_CREATE | OS_FILE_FLAG_TRUNCATE,
                           OS_READ_WRITE);

    if (Result != OS_SUCCESS) {
      // Error - send event, disable destination and reset filename...
      DS_AppData.FileWriteErrCounter++;

      CFE_EVS_SendEvent(DS_CREATE_FILE_ERR_EID, CFE_EVS_EventType_ERROR,
                        "FILE CREATE error: result = %d, dest = %d, name = '%s'", Result, FileIndex,
                        FileStatus->FileName);

      MemSet(FileStatus->FileName, 0, DS_TOTAL_FNAME_BUFSIZE);

      // Something needs to get fixed before we try again...
      FileStatus->FileState = DS_DISABLED;
    } else {
      // Success - store the file handle...
      DS_AppData.FileWriteCounter++;

      FileStatus->FileHandle = LocalFileHandle;

      // Initialize and write config specific file header...
      DS_FileWriteHeader(FileIndex);

      // Update sequence count if have one and write successful...
      if (OS_ObjectIdDefined(FileStatus->FileHandle) && (DestFile->FileNameType == DS_BY_COUNT)) {
        FileStatus->FileCount++;
        if (FileStatus->FileCount > DS_MAX_SEQUENCE_COUNT) {
          FileStatus->FileCount = DestFile->SequenceCount;
        }

        // Update Critical Data Store (CDS)...
        DS_TableUpdateCDS();
      }
    }
  }
}

/*******************************************************************************/
// Create a destination filename: path + base + sequence + extension.
//
// **Workname IS TWICE DS_TOTAL_FNAME_BUFSIZE ON PURPOSE, and NASA's comment turns on it.** The
// four table fields can sum to 156 characters while a qualified filename holds 64, so the name is
// assembled in a buffer that CANNOT overflow and the length is checked once at the end. "There's
// always space since Workname is twice the size of Pathname" is NASA's own note beside the
// separator insert, and it is only true because of that doubling.
//
// THE STRING WORK IS WHERE THREE NEW PRIMITIVES ARE NEEDED. strlen -> StrLen, strcpy -> StrCpy
// and strncat -> StrNCat, the last of which did not exist and is now in CfsStr.HC with C's
// semantics: `n` bounds SRC, not the destination, and a terminator is always written. Spelling it
// as a StrNCpy instead -- the available function with the closest name -- would both lose the
// append and NUL-pad the tail.
//
// sizeof(Workname) and sizeof(DestFile->Pathname) become the constants they resolve to, because
// HolyC does not parse `sizeof` through a member reached by a pointer.
U0 DS_FileCreateName(U32 FileIndex)
{
  DS_DestFileEntry_t *DestFile = &DS_AppData.DestFileTblPtr->File[FileIndex];
  DS_AppFileStatus_t *FileStatus = &DS_AppData.FileStatus[FileIndex];
  I32 TotalLength = 0;

  U8 Workname[2 * DS_TOTAL_FNAME_BUFSIZE];
  U8 Sequence[DS_TOTAL_FNAME_BUFSIZE];

  // Copy in path
  CFE_SB_MessageStringGet(Workname, DestFile->Pathname, NULL, DS_TOTAL_FNAME_BUFSIZE, DS_PATHNAME_BUFSIZE);
  TotalLength = StrLen(Workname);

  if (TotalLength > 0) {
    // Add separator if needed
    if (Workname[TotalLength - 1] != DS_PATH_SEPARATOR) {
      // There's always space since Workname is twice the size of Pathname
      Workname[TotalLength] = DS_PATH_SEPARATOR;

      // Increment TotalLength
      TotalLength++;
    }

    // Add base name
    CFE_SB_MessageStringGet(&Workname[TotalLength], DestFile->Basename, NULL,
                            2 * DS_TOTAL_FNAME_BUFSIZE - TotalLength, DS_BASENAME_BUFSIZE);
    TotalLength = StrLen(Workname);

    // Create the sequence portion of the filename
    DS_FileCreateSequence(Sequence, DestFile->FileNameType, FileStatus->FileCount);

    // Sequence is always null terminated so can use strncat
    StrNCat(&Workname[TotalLength], Sequence, 2 * DS_TOTAL_FNAME_BUFSIZE - TotalLength - 1);
    TotalLength = StrLen(Workname);

    // Only add extension if not empty
    if (DestFile->Extension[0] != '\0') {
      // Add a "." character (if needed) before appending the extension
      if (DestFile->Extension[0] != '.') {
        StrNCat(Workname, ".", 2 * DS_TOTAL_FNAME_BUFSIZE - StrLen(Workname) - 1);
        TotalLength++;
      }

      // Append the extension portion to the path/base+sequence portion
      CFE_SB_MessageStringGet(&Workname[TotalLength], DestFile->Extension, NULL,
                              2 * DS_TOTAL_FNAME_BUFSIZE - TotalLength, DS_EXTENSION_BUFSIZE);
    }

    // Confirm working name fits
    if (StrLen(Workname) < DS_TOTAL_FNAME_BUFSIZE) {
      StrCpy(FileStatus->FileName, Workname);
    } else {
      // Error - send event and disable destination
      CFE_EVS_SendEvent(DS_FILE_NAME_ERR_EID, CFE_EVS_EventType_ERROR,
                        "FILE NAME error: dest = %d, path = '%s', base = '%s', seq = '%s', ext = '%s'", FileIndex,
                        DestFile->Pathname, DestFile->Basename, Sequence, DestFile->Extension);
      DS_AppData.FileStatus[FileIndex].FileState = DS_DISABLED;
    }
  } else {
    // Send event and disable for invalid path
    CFE_EVS_SendEvent(DS_FILE_CREATE_EMPTY_PATH_ERR_EID, CFE_EVS_EventType_ERROR,
                      "FILE NAME error: Path empty. dest = %d, path = '%s'", FileIndex, DestFile->Pathname);
    DS_AppData.FileStatus[FileIndex].FileState = DS_DISABLED;
  }
}

// --- DS_FileCreateSequence's INDEX CONSTANTS, hoisted out of its body ------------------------
//
// NASA puts these twelve `#define`s in the MIDDLE of DS_FileCreateSequence, between its two
// branches. C's preprocessor does not scope a macro to a block, so they are file-scope there
// too and moving them changes nothing; they are here so a reader can find them, and because a
// `#define` inside a function body is a shape this port has no other instance of.
//
// THE TWO LAYOUTS ARE THE WHOLE ALGORITHM. cFE prints a time as "YYYY-DDD-HH:MM:SS.sssss" and DS
// wants "YYYYDDDHHMMSS", so the conversion is five moves LEFT within one buffer, dropping the
// separators and the subseconds. The index pairs are what say how far each field travels.
#define CFE_YYYY_INDEX 0
#define CFE_DDD_INDEX  5
#define CFE_HH_INDEX   9
#define CFE_MM_INDEX   12
#define CFE_SS_INDEX   15
#define CFE_ssss_INDEX 18

#define DS_YYYY_INDEX 0
#define DS_DDD_INDEX  4
#define DS_HH_INDEX   7
#define DS_MM_INDEX   9
#define DS_SS_INDEX   11
#define DS_TERM_INDEX 13

/*******************************************************************************/
// Build the sequence portion of a filename, from a count or from the time.
//
// THE COUNT BRANCH WRITES EXACTLY DS_SEQUENCE_DIGITS DIGITS, least significant first, by
// repeated %10 -- so it is zero-padded by construction and a count of 7 becomes "00000007".
// DS_MAX_SEQUENCE_COUNT is 99999999, exactly eight nines, which is why the field can never
// overflow and why DS_TableVerifyCount exists to keep it so.
//
// THE TIME BRANCH REWRITES ITS OWN BUFFER IN PLACE, left to right, and the order of the five
// moves matters: each field is copied to a LOWER index than it came from, so a forward pass
// cannot overwrite a field it has not yet read.
U0 DS_FileCreateSequence(U8 *Buffer, U32 Type, U32 Count)
{
  CFE_TIME_SysTime TimeToPrint;

  U32 SequenceCount = 0;
  U32 NumericDigit = 0;

  I32 BufferIndex = 0;

  // Build the sequence portion of the filename (time or count)...
  if (Type == DS_BY_COUNT) {
    // Get copy of sequence count that can be modified...
    SequenceCount = Count;

    // Extract each digit (least significant digit first)...
    for (BufferIndex = DS_SEQUENCE_DIGITS - 1; BufferIndex >= 0; BufferIndex--) {
      // Extract this digit and prepare for next digit...
      NumericDigit = SequenceCount % 10;
      SequenceCount = SequenceCount / 10;

      // Store this digit as ASCII in sequence string buffer...
      Buffer[BufferIndex] = '0' + NumericDigit;
    }

    // Add string terminator...
    Buffer[DS_SEQUENCE_DIGITS] = '\0';
  } else if (Type == DS_BY_TIME) {
    MemSet(Buffer, 0, CFE_TIME_PRINTED_STRING_SIZE);

    // Filename is based on seconds from current time...
    TimeToPrint = CFE_TIME_GetTime();

    // Convert time value to cFE format text string...
    CFE_TIME_Print(Buffer, TimeToPrint);

    // Convert cFE time string to DS time string by moving the cFE chars to the left to remove
    // extra stuff...

    // Step 1: Leave "year" (YYYY) alone - it is already OK...

    // Step 2: Move "day of year" (DDD) next to (YYYY)...
    Buffer[DS_DDD_INDEX + 0] = Buffer[CFE_DDD_INDEX + 0];
    Buffer[DS_DDD_INDEX + 1] = Buffer[CFE_DDD_INDEX + 1];
    Buffer[DS_DDD_INDEX + 2] = Buffer[CFE_DDD_INDEX + 2];

    // Step 3: Move "hour of day" (HH) next to (DDD)...
    Buffer[DS_HH_INDEX + 0] = Buffer[CFE_HH_INDEX + 0];
    Buffer[DS_HH_INDEX + 1] = Buffer[CFE_HH_INDEX + 1];

    // Step 4: Move "minutes" (MM) next to (HH)...
    Buffer[DS_MM_INDEX + 0] = Buffer[CFE_MM_INDEX + 0];
    Buffer[DS_MM_INDEX + 1] = Buffer[CFE_MM_INDEX + 1];

    // Step 5: Move "seconds" (SS) next to (MM)...
    Buffer[DS_SS_INDEX + 0] = Buffer[CFE_SS_INDEX + 0];
    Buffer[DS_SS_INDEX + 1] = Buffer[CFE_SS_INDEX + 1];

    // Step 6: Skip "subsecs" (ssss) - not in DS format...

    // Step 7: Add string terminator...
    Buffer[DS_TERM_INDEX] = '\0';
  } else {
    // Bad filename type, init buffer as empty...
    Buffer[0] = '\0';
  }
}

/*******************************************************************************/
// Update a destination file's header -- the close timestamp, written back over the one the
// create wrote.
//
// **THIS IS THE FUNCTION THE FILE STORE WAS REBUILT FOR.** It seeks to sizeof(CFE_FS_Header_t)
// in ONE destination while the other fifteen may be open and being appended to, and overwrites
// four bytes there. With a single shared position -- which is what the differential's store had
// for seven apps -- that seek moves whichever file was written last, and the timestamp lands in
// a stranger's data. Nothing about the transcript would have said so.
//
// THE SEEK'S RETURN IS CHECKED AGAINST THE OFFSET, not against zero: OS_lseek returns the new
// position, so `Result == sizeof(CFE_FS_Header_t)` is how a successful seek is recognised.
U0 DS_FileUpdateHeader(I32 FileIndex)
{
  DS_AppFileStatus_t *FileStatus;
  CFE_TIME_SysTime CurrentTime;
  I32 Result;

  if (DS_FILE_HEADER_TYPE == DS_FILE_HEADER_CFE) {
    // Update CFE specific header fields...
    FileStatus = &DS_AppData.FileStatus[FileIndex];
    CurrentTime = CFE_TIME_GetTime();

    Result = OS_lseek(FileStatus->FileHandle, sizeof(CFE_FS_Header_t), OS_SEEK_SET);

    if (Result == sizeof(CFE_FS_Header_t)) {
      // update file close time
      Result = OS_write(FileStatus->FileHandle, &CurrentTime, sizeof(CFE_TIME_SysTime));

      if (Result == sizeof(CFE_TIME_SysTime)) {
        DS_AppData.FileUpdateCounter++;
      } else {
        DS_AppData.FileUpdateErrCounter++;
      }
    } else {
      DS_AppData.FileUpdateErrCounter++;
    }
  }
}

/*******************************************************************************/
// Close a destination file, and move it to the downlink directory if one is configured.
//
// THE MOVE IS BEST EFFORT AND LEAVES THE DESTINATION ENABLED. All three failure paths -- no
// slash in the filename, the combined name too long, or OS_mv itself failing -- send an event and
// carry on, because a full downlink directory is not a reason to stop storing data.
//
// AND THE REPORTED FILENAME IS UPDATED EVEN WHEN THE MOVE FAILED. The snprintf past the three
// error arms copies PathName into FileStatus->FileName unconditionally, so the telemetry names
// where the file was MEANT to go. That is upstream's behaviour and it is kept.
//
// strrchr -> StrRChr and strcat -> StrCat, neither of which TempleOS has; see CfsStr.HC. The
// StrCat is UNBOUNDED exactly as C's is, and it is safe here only because the line above it
// checks PathLength + StrLen(FileName) against DS_TOTAL_FNAME_BUFSIZE.
U0 DS_FileCloseDest(I32 FileIndex)
{
  DS_AppFileStatus_t *FileStatus = &DS_AppData.FileStatus[FileIndex];
  I32 OS_result;
  I32 PathLength;
  U8 *FileName;
  U8 PathName[DS_TOTAL_FNAME_BUFSIZE];

  // First, close the file...
  OS_close(FileStatus->FileHandle);

  if (DS_AppData.EnableMoveFiles == DS_ENABLED) {
    // Move file only if table has a downlink directory name...
    if (DS_AppData.DestFileTblPtr->File[FileIndex].Movename[0] != '\0') {
      // Make sure directory name does not end with slash character...
      CFE_SB_MessageStringGet(PathName, DS_AppData.DestFileTblPtr->File[FileIndex].Movename, NULL,
                              DS_TOTAL_FNAME_BUFSIZE, DS_PATHNAME_BUFSIZE);
      PathLength = StrLen(PathName);
      if (PathName[PathLength - 1] == '/') {
        PathName[PathLength - 1] = '\0';
        PathLength--;
      }

      // Get a pointer to slash character before the filename...
      FileName = StrRChr(FileStatus->FileName, '/');

      if (FileName != NULL) {
        // Verify that directory name plus filename is not too large...
        if ((PathLength + StrLen(FileName)) < DS_TOTAL_FNAME_BUFSIZE) {
          // Append the filename (with slash) to the directory name...
          StrCat(PathName, FileName);

          // Use OS function to move/rename the file...
          OS_result = OS_mv(FileStatus->FileName, PathName);

          if (OS_result != OS_SUCCESS) {
            // Error - send event but leave destination enabled...
            CFE_EVS_SendEvent(DS_MOVE_FILE_ERR_EID, CFE_EVS_EventType_ERROR,
                              "FILE MOVE error: src = '%s', tgt = '%s', result = %d", FileStatus->FileName, PathName,
                              OS_result);
          }
        } else {
          // Error - send event but leave destination enabled...
          CFE_EVS_SendEvent(DS_MOVE_FILE_ERR_EID, CFE_EVS_EventType_ERROR,
                            "FILE MOVE error: dir name = '%s', filename = '%s'", PathName, FileName);
        }
      } else {
        // Error - send event but leave destination enabled...
        CFE_EVS_SendEvent(DS_MOVE_FILE_ERR_EID, CFE_EVS_EventType_ERROR,
                          "FILE MOVE error: dir name = '%s', filename = 'NULL'", PathName);
      }

      // Update the path name for reporting
      StrPrintN(FileStatus->FileName, DS_TOTAL_FNAME_BUFSIZE, "%s", PathName);
    }
  }

  // Transmit file information telemetry...
  DS_FileTransmit(FileStatus);

  // Reset status for this destination file...
  FileStatus->FileHandle = OS_OBJECT_ID_UNDEFINED;
  FileStatus->FileAge = 0;
  FileStatus->FileSize = 0;

  // Remove previous filename from status data...
  MemSet(FileStatus->FileName, 0, DS_TOTAL_FNAME_BUFSIZE);
}

/*******************************************************************************/
// Age every open file, and close the ones that are too old.
//
// THE TABLE POINTER IS CHECKED FIRST and NASA's comment says why: MaxFileAge lives in the
// destination file table, so without a loaded table there is nothing to compare an age against.
// A NULL check that looks defensive is load-bearing -- this runs from the housekeeping request
// handler on every cycle, loaded table or not.
U0 DS_FileTestAge(U32 ElapsedSeconds)
{
  U32 FileIndex = 0;

  // Called from HK request command handler (elapsed = platform config)
  if (DS_AppData.DestFileTblPtr != NULL) {
    // Cannot test file age without destination file table...
    for (FileIndex = 0; FileIndex < DS_DEST_FILE_CNT; FileIndex++) {
      // Update age of open files...
      if (OS_ObjectIdDefined(DS_AppData.FileStatus[FileIndex].FileHandle)) {
        DS_AppData.FileStatus[FileIndex].FileAge += ElapsedSeconds;

        if (DS_AppData.FileStatus[FileIndex].FileAge >= DS_AppData.DestFileTblPtr->File[FileIndex].MaxFileAge) {
          // Close files that exceed maximum file age...
          DS_FileUpdateHeader(FileIndex);
          DS_FileCloseDest(FileIndex);
        }
      }
    }
  }
}

/*******************************************************************************/
// Transmit a completed file's information as telemetry.
//
// **THE CAST-THEN-ARROW IS HOISTED.** NASA writes
// `FileInfo = &((DS_FileCompletePkt_t *)PktBuf)->Payload;` -- a cast immediately followed by an
// arrow, which is the shape open limit #17 punishes: HolyC resolves the arrow against the
// expression it was given rather than the cast's target. A typed local is the documented
// workaround and makes the two steps separate.
//
// OpenState IS NOT STORED ANYWHERE -- it is set to DS_CLOSED here because this packet is only
// ever sent from DS_FileCloseDest. DS_AppFileStatus_t has no OpenState field; the telemetry twin
// DS_FileInfo_t does, and the value is derived at the one moment it can be known.
U0 DS_FileTransmit(DS_AppFileStatus_t *FileStatus)
{
  CFE_SB_Buffer *PktBuf;
  DS_FileInfo_t *FileInfo;
  DS_FileCompletePkt_t *CompletePkt;

  // Get a Message block of memory and initialize it
  PktBuf = CFE_SB_AllocateMessageBuffer(sizeof(DS_FileCompletePkt_t));

  // Process destination file info data...
  if (PktBuf != NULL) {
    CFE_MSG_Init(&PktBuf->Msg, CFE_SB_ValueToMsgId(DS_COMP_TLM_MID), sizeof(DS_FileCompletePkt_t));

    CompletePkt = PktBuf(DS_FileCompletePkt_t *);
    FileInfo = &CompletePkt->Payload;

    // Set file age and size...
    FileInfo->FileAge = FileStatus->FileAge;
    FileInfo->FileSize = FileStatus->FileSize;
    // Set file growth rate (computed when process last HK request)...
    FileInfo->FileRate = FileStatus->FileRate;
    // Set current filename sequence count...
    FileInfo->SequenceCount = FileStatus->FileCount;
    // Set file enable/disable state...
    FileInfo->EnableState = FileStatus->FileState;
    // Set file closed state...
    FileInfo->OpenState = DS_CLOSED;
    // Set current open filename...
    StrPrintN(FileInfo->FileName, DS_TOTAL_FNAME_BUFSIZE, "%s", FileStatus->FileName);

    // send file info telemetry...
    // NOTE: Timestamping is automatically handled by SB/Msg modules when "IsOrigination" is set
    // to true.
    CFE_SB_TransmitBuffer(PktBuf, TRUE);
  }
}

#endif
