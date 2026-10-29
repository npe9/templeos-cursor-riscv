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
// DATA STORAGE'S TABLE MANAGEMENT -- the 1:1 translation of NASA's fsw/src/ds_table.c, all
// twenty-five functions. The FIRST of DS's five live sources, and the first source of the
// EIGHTH cFS app in this port.
//
// Three jobs live here: registering and servicing DS's two cFE tables, VALIDATING a table image
// the ground has uploaded, and maintaining the hash index that turns a MessageID into a filter
// table row. The third is what makes DS different from the seven apps before it -- see
// ds_global.HC.
//
// ### WHY ds_table.c IS GATED FIRST, AND WHY IT NEEDS NO FILESYSTEM
//
// `tools/cfs/module_deps.py --fresh DS` gives the order ds_table -> ds_file -> ds_cmds ->
// {ds_app, ds_dispatch}, with the last two a call cycle. Calibrated the same way SC's order was:
// `--fresh SC` reproduces exactly the order SC was actually gated in, which is the evidence the
// tool is not guessing.
//
// DS is "the app that needs a filesystem", and that is true of ds_file.c -- which has all seven
// of DS's file-I/O calls. **ds_table.c has ZERO**, and so do ds_cmds.c, ds_app.c and
// ds_dispatch.c. So the differential's file store does not have to grow until the second source.
//
// ### TWO LIMIT #28 SITES, AND NASA'S CASTS ARE WHERE THEY ARE
//
// `DS_FilterParms_t.FileTableIndex` and `.FilterType` are **uint8**, and NASA widens both at the
// call site:
//
//     DS_TableVerifyFileIndex((uint32)FilterParms->FileTableIndex)
//     DS_TableVerifyType((uint16)FilterParms->FilterType)
//
// In C those are conversions. In HolyC a cast RELABELS an lvalue, so `(U32)` on a one-byte field
// issues a FOUR-byte load: FileTableIndex, FilterType and the low half of Algorithm_N, all three
// of them live data. The translation MASKS instead -- `& 0xFF` -- which is the documented
// workaround for open limit #28 and produces exactly C's value. `tools/cfs/check_narrow_cast.py`
// refuses the cast form outright, so this cannot be reintroduced by accident.
//
// Neither site is reachable with a zero neighbour in a realistic table, which is the reason to
// say so here rather than trust the gate: a filter entry whose FileTableIndex is being checked
// has, by construction, a non-zero FilterType beside it.
//
// ### WHAT ELSE THE LANGUAGE FORCED
//
//   * `(CFE_TBL_CallbackFuncPtr_t)DS_TableVerifyDestFile` loses its cast. The HolyC signature IS
//     `I32 (U8 *)`, which is what CFE_TBL_Register's parameter already is, so the cast that C
//     needs to erase `const void *` has nothing left to do.
//   * `uint32 DataStoreBuffer[DS_DEST_FILE_CNT + 1] = { 0 }` becomes a declaration and an
//     explicit MemSet. Limit #27: a HolyC local initialiser carries at most 8 bytes, and this is
//     68. Two functions have it, and in BOTH the zero matters -- DS_TableCreateCDS writes the
//     buffer to the CDS whether or not it filled every element.
//   * `CFE_RESOURCEID_TEST_EQUAL` is a C macro with no HolyC form; `CFE_ResourceId_Equal` is the
//     function the rest of this port already uses. The blob import trailer is what catches the
//     mistake of leaving the macro spelling in -- it did for SC.
#ifndef DS_TABLE_HC
#define DS_TABLE_HC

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

#define DS_CDS_NAME "DS_CDS"

// --- FORWARD DECLARATIONS: ds_table.h's PROTOTYPES, AND THEY ARE LOAD-BEARING HERE -----------
//
// In C these live in ds_table.h and ds_table.c includes it, so order never comes up. HolyC is
// SINGLE PASS: a name must be declared before it is mentioned, and ds_table.c is written in
// NASA's reading order rather than a topological one -- DS_TableInit takes the ADDRESS of
// DS_TableVerifyDestFile two hundred lines before that function is defined, and the compiler
// says `Undefined variable 'DS_TableVerifyDestFile'` rather than guessing.
//
// So the whole of ds_table.h's prototype list is reproduced, in NASA's order. That is the 1:1
// choice as well as the working one: the alternative is to REORDER NASA's definitions until the
// file happens to be topologically sorted, and a translation whose function order differs from
// its original is harder to diff against it for no gain.
//
// TableDestFileUpdate and TableFilterUpdate are NOT in ds_table.h -- NASA declares them at the
// top of ds_table.c instead, local in intent but not `static`, so they keep external linkage
// and the exercise can reach them. They are declared here for exactly the reason C declares
// them there.
U0 TableDestFileUpdate();
U0 TableFilterUpdate();

I32 DS_TableInit();
U0 DS_TableManageDestFile();
U0 DS_TableManageFilter();
I32 DS_TableVerifyDestFile(U8 *TableData);
Bool DS_TableVerifyDestFileEntry(DS_DestFileEntry_t *DestFileEntry, U8 TableIndex, I32 ErrorCount);
I32 DS_TableVerifyFilter(U8 *TableData);
Bool DS_TableVerifyFilterEntry(DS_PacketEntry_t *PacketEntry, I32 TableIndex, I32 ErrorCount);
Bool DS_TableEntryUnused(U8 *TableEntry, I32 BufferSize);
Bool DS_TableVerifyFileIndex(U16 FileTableIndex);
Bool DS_TableVerifyParms(U16 Algorithm_N, U16 Algorithm_X, U16 Algorithm_O);
Bool DS_TableVerifyType(U16 TimeVsCount);
Bool DS_TableVerifyState(U16 EnableState);
Bool DS_TableVerifySize(U32 MaxFileSize);
Bool DS_TableVerifyAge(U32 MaxFileAge);
Bool DS_TableVerifyCount(U32 SequenceCount);
U0 DS_TableSubscribe();
U0 DS_TableUnsubscribe();
I32 DS_TableCreateCDS();
U0 DS_TableUpdateCDS();
U32 DS_TableHashFunction(CFE_SB_MsgId MessageID);
U0 DS_TableCreateHash();
I32 DS_TableAddMsgID(CFE_SB_MsgId MessageID, I32 FilterIndex);
I32 DS_TableFindMsgID(CFE_SB_MsgId MessageID);

/*******************************************************************************/
// DS application table initialization.
//
// REGISTRATION FAILING IS FATAL AND LOADING FAILING IS NOT, which NASA's own comment spells out:
// without handles DS can never load table data, but with handles and no data DS can limp until
// the ground or an RTS gets the tables loaded. So Result1 (registration) is returned and Result2
// (loading) is only ever reported in an event.
I32 DS_TableInit()
{
  I32 Result1;
  I32 Result2;
  Bool NeedToLoadDestTable = FALSE;
  Bool NeedToLoadFilterTable = FALSE;
  U16 TableRegisterFlags = CFE_TBL_OPT_SNGL_BUFFER | CFE_TBL_OPT_LOAD_DUMP;

  // Read with `==` at run time, not by a #if -- see ds_cfg.HC on why that matters in HolyC.
  if (DS_MAKE_TABLES_CRITICAL == 1) {
    TableRegisterFlags |= CFE_TBL_OPT_CRITICAL;
  }

  Result1 = CFE_TBL_Register(&DS_AppData.DestFileTblHandle, DS_DESTINATION_TBL_NAME, sizeof(DS_DestFileTable_t),
                             TableRegisterFlags, &DS_TableVerifyDestFile);

  if (Result1 == CFE_TBL_INFO_RECOVERED_TBL) {
    // cFE registered the table AND restored its data from the CDS, so there is nothing to load.
    NeedToLoadDestTable = FALSE;

    CFE_EVS_SendEvent(DS_INIT_TBL_CDS_EID, CFE_EVS_EventType_DEBUG, "Destination File Table data restored from CDS");
    // Not an error -- clear it so the tests below see success.
    Result1 = CFE_SUCCESS;
  } else if (Result1 == CFE_SUCCESS) {
    NeedToLoadDestTable = TRUE;
  } else {
    CFE_EVS_SendEvent(DS_INIT_TBL_ERR_EID, CFE_EVS_EventType_ERROR,
                      "Unable to register Destination File Table: Error = 0x%08X", Result1);
  }

  if (Result1 == CFE_SUCCESS) {
    Result1 = CFE_TBL_Register(&DS_AppData.FilterTblHandle, DS_FILTER_TBL_NAME, sizeof(DS_FilterTable_t),
                               TableRegisterFlags, &DS_TableVerifyFilter);

    if (Result1 == CFE_TBL_INFO_RECOVERED_TBL) {
      NeedToLoadFilterTable = FALSE;

      CFE_EVS_SendEvent(DS_INIT_TBL_CDS_EID, CFE_EVS_EventType_DEBUG, "Filter Table data restored from CDS");
      Result1 = CFE_SUCCESS;
    } else if (Result1 == CFE_SUCCESS) {
      NeedToLoadFilterTable = TRUE;
    } else {
      CFE_EVS_SendEvent(DS_INIT_TBL_ERR_EID, CFE_EVS_EventType_ERROR,
                        "Unable to register Filter Table: Error = 0x%08X", Result1);
    }
  }

  // Load the tables -- but only if registration succeeded and the data was not already restored
  // from the Critical Data Store.
  if (Result1 == CFE_SUCCESS) {
    if (NeedToLoadDestTable) {
      Result2 = CFE_TBL_Load(DS_AppData.DestFileTblHandle, CFE_TBL_SRC_FILE, DS_DEF_DEST_FILENAME);

      if (Result2 != CFE_SUCCESS) {
        CFE_EVS_SendEvent(DS_INIT_TBL_ERR_EID, CFE_EVS_EventType_ERROR,
                          "Unable to load default Destination File Table: Filename = '%s', Error = 0x%08X",
                          DS_DEF_DEST_FILENAME, Result2);
      }
    }

    if (NeedToLoadFilterTable) {
      Result2 = CFE_TBL_Load(DS_AppData.FilterTblHandle, CFE_TBL_SRC_FILE, DS_DEF_FILTER_FILENAME);

      if (Result2 != CFE_SUCCESS) {
        CFE_EVS_SendEvent(DS_INIT_TBL_ERR_EID, CFE_EVS_EventType_ERROR,
                          "Unable to load default Filter Table: Filename = '%s', Error = 0x%08X",
                          DS_DEF_FILTER_FILENAME, Result2);
      }
    }

    // Get initial table data pointers...
    DS_TableManageDestFile();
    DS_TableManageFilter();
  }

  return Result1;
}

/*******************************************************************************/
// Manage destination file table data updates.
//
// THE NULL POINTER IS THE STATE MACHINE. DestFileTblPtr NULL means "no table has ever loaded",
// and the two arms below are entirely different jobs: the first tries to acquire a first
// address, the second services dump/validate/update requests against one already held.
U0 DS_TableManageDestFile()
{
  I32 i = 0;
  I32 Result;

  // Pointer will be NULL until the first successful table load...
  if (DS_AppData.DestFileTblPtr == NULL) {
    CFE_TBL_ReleaseAddress(DS_AppData.DestFileTblHandle);
    CFE_TBL_Manage(DS_AppData.DestFileTblHandle);
    Result = CFE_TBL_GetAddress(&DS_AppData.DestFileTblPtr(U8 **), DS_AppData.DestFileTblHandle);

    if (Result == CFE_TBL_INFO_UPDATED) {
      // Got a pointer to initial table data...
      DS_AppData.DestTblLoadCounter++;

      // Keep local copies of table values that software will modify...
      for (i = 0; i < DS_DEST_FILE_CNT; i++) {
        DS_AppData.FileStatus[i].FileState = DS_AppData.DestFileTblPtr->File[i].EnableState;
        DS_AppData.FileStatus[i].FileCount = DS_AppData.DestFileTblPtr->File[i].SequenceCount;
      }

      // Store local values in the Critical Data Store (CDS)...
      DS_TableUpdateCDS();
    } else if (Result == CFE_TBL_ERR_NEVER_LOADED) {
      // Still waiting for the first table load...
      DS_AppData.DestTblErrCounter++;

      // Make sure we don't try to use the empty table buffer...
      DS_AppData.DestFileTblPtr = NULL;
    }
  } else {
    // Already have initial table data...
    Result = CFE_TBL_GetStatus(DS_AppData.DestFileTblHandle);

    if (Result == CFE_TBL_INFO_DUMP_PENDING) {
      CFE_TBL_DumpToBuffer(DS_AppData.DestFileTblHandle);
    } else if (Result == CFE_TBL_INFO_VALIDATION_PENDING) {
      CFE_TBL_Validate(DS_AppData.DestFileTblHandle);
    } else if (Result == CFE_TBL_INFO_UPDATE_PENDING) {
      DS_AppData.DestTblLoadCounter++;

      // Allow cFE to update the table data...
      CFE_TBL_ReleaseAddress(DS_AppData.DestFileTblHandle);
      CFE_TBL_Update(DS_AppData.DestFileTblHandle);
      TableDestFileUpdate();
    }
  }
}

/*******************************************************************************/
// Dest File Table update local function.
//
// NOTE THE TEST IS `>= CFE_SUCCESS`, NOT `== CFE_SUCCESS`. After an update, GetAddress returns
// CFE_TBL_INFO_UPDATED -- a positive INFO code, not zero -- so an equality test here would take
// the error arm on the normal path. The sibling above, acquiring a FIRST address, tests for
// INFO_UPDATED exactly. Two different tests for two different situations, both correct.
U0 TableDestFileUpdate()
{
  I32 i = 0;
  I32 Result;

  Result = CFE_TBL_GetAddress(&DS_AppData.DestFileTblPtr(U8 **), DS_AppData.DestFileTblHandle);

  if (Result >= CFE_SUCCESS) {
    // Keep local copies of table values that software will modify...
    for (i = 0; i < DS_DEST_FILE_CNT; i++) {
      DS_AppData.FileStatus[i].FileState = DS_AppData.DestFileTblPtr->File[i].EnableState;
      DS_AppData.FileStatus[i].FileCount = DS_AppData.DestFileTblPtr->File[i].SequenceCount;
    }

    // Store local values in the Critical Data Store (CDS)...
    DS_TableUpdateCDS();
  } else {
    CFE_EVS_SendEvent(DS_TBL_GET_ADDR_ERR_EID, CFE_EVS_EventType_ERROR,
                      "Dest File Table Error for CFE_TBL_GetAddress = 0x%08X", Result);
  }
}

/*******************************************************************************/
// Manage filter table data updates.
//
// The same shape as the destination half, with one real difference: a new filter table changes
// WHAT DS IS SUBSCRIBED TO, so the update path un-subscribes from the old table BEFORE letting
// cFE swap the buffer, and re-subscribes from the new one afterwards. Doing it in the other
// order would unsubscribe using the new table's message ids and leave the old ones subscribed.
U0 DS_TableManageFilter()
{
  I32 Result;

  // Pointer will be NULL until the first successful filter table load...
  if (DS_AppData.FilterTblPtr == NULL) {
    CFE_TBL_ReleaseAddress(DS_AppData.FilterTblHandle);
    CFE_TBL_Manage(DS_AppData.FilterTblHandle);
    Result = CFE_TBL_GetAddress(&DS_AppData.FilterTblPtr(U8 **), DS_AppData.FilterTblHandle);

    if (Result == CFE_TBL_INFO_UPDATED) {
      // Got a pointer to initial filter table data...
      DS_AppData.FilterTblLoadCounter++;

      // Subscribe to the packets in the new filter table...
      DS_TableSubscribe();

      // Create hash table for messageID's in new filter table...
      DS_TableCreateHash();
    } else if (Result == CFE_TBL_ERR_NEVER_LOADED) {
      // Still waiting for the first filter table load...
      DS_AppData.FilterTblErrCounter++;

      // Make sure we don't try to use the empty table buffer...
      DS_AppData.FilterTblPtr = NULL;
    }
  } else {
    // Already have initial filter table data...
    Result = CFE_TBL_GetStatus(DS_AppData.FilterTblHandle);

    if (Result == CFE_TBL_INFO_DUMP_PENDING) {
      CFE_TBL_DumpToBuffer(DS_AppData.FilterTblHandle);
    } else if (Result == CFE_TBL_INFO_VALIDATION_PENDING) {
      CFE_TBL_Validate(DS_AppData.FilterTblHandle);
    } else if (Result == CFE_TBL_INFO_UPDATE_PENDING) {
      DS_AppData.FilterTblLoadCounter++;

      // Un-subscribe to the packets in the old filter table...
      DS_TableUnsubscribe();

      // Allow cFE to update the filter table data...
      CFE_TBL_ReleaseAddress(DS_AppData.FilterTblHandle);
      CFE_TBL_Update(DS_AppData.FilterTblHandle);
      TableFilterUpdate();
    }
  }
}

/*******************************************************************************/
// Filter Table update local function.
U0 TableFilterUpdate()
{
  I32 Result;

  Result = CFE_TBL_GetAddress(&DS_AppData.FilterTblPtr(U8 **), DS_AppData.FilterTblHandle);

  if (Result >= CFE_SUCCESS) {
    // Subscribe to the packets in the new filter table...
    DS_TableSubscribe();

    // Create hash table for messageID's in new filter table...
    DS_TableCreateHash();
  } else {
    CFE_EVS_SendEvent(DS_TBL_GET_ADDR_ERR_EID, CFE_EVS_EventType_ERROR,
                      "Filter Table Error for CFE_TBL_GetAddress = 0x%08X", Result);
  }
}

/*******************************************************************************/
// Validate destination file table data. Registered with cFE as the table's validation callback,
// which is why the parameter is untyped.
//
// EVERY ENTRY IS COUNTED EXACTLY ONCE as unused, good or bad, and the three counts are reported
// in one INFORMATION event whether or not anything failed.
I32 DS_TableVerifyDestFile(U8 *TableData)
{
  DS_DestFileTable_t *DestFileTable = TableData(DS_DestFileTable_t *);
  I32 Result = CFE_SUCCESS;
  I32 i = 0;

  I32 CountGood = 0;
  I32 CountBad = 0;
  I32 CountUnused = 0;

  // Each entry in table will be unused, good or bad
  for (i = 0; i < DS_DEST_FILE_CNT; i++) {
    if (DS_TableEntryUnused(&DestFileTable->File[i], sizeof(DS_DestFileEntry_t)) == TRUE) {
      CountUnused++;
    } else if (DS_TableVerifyDestFileEntry(&DestFileTable->File[i], i & 0xFF, CountBad) == TRUE) {
      CountGood++;
    } else {
      CountBad++;
      Result = DS_TABLE_VERIFY_ERR;
    }
  }

  // Note that totals include each table entry plus the descriptor
  CFE_EVS_SendEvent(DS_FIL_TBL_EID, CFE_EVS_EventType_INFORMATION,
                    "Destination file table verify results: good entries = %d, bad = %d, unused = %d", CountGood,
                    CountBad, CountUnused);

  return Result;
}

/*******************************************************************************/
// Verify one destination file table entry.
//
// ErrorCount IS AN INPUT, NOT AN OUTPUT: it is the number of bad entries found SO FAR, and every
// event below is sent only when it is zero. So a table with twenty broken entries produces ONE
// event, not twenty -- the caller's running count is what suppresses the rest.
Bool DS_TableVerifyDestFileEntry(DS_DestFileEntry_t *DestFileEntry, U8 TableIndex, I32 ErrorCount)
{
  U8 *CommonErrorText = "Destination file table verify err:";
  Bool Result = TRUE;

  if (DS_TableVerifyType(DestFileEntry->FileNameType) == FALSE) {
    if (ErrorCount == 0) {
      CFE_EVS_SendEvent(DS_FIL_TBL_ERR_EID, CFE_EVS_EventType_ERROR, "%s index = %d, filename type = %d",
                        CommonErrorText, TableIndex, DestFileEntry->FileNameType);
    }
    Result = FALSE;
  } else if (DS_TableVerifyState(DestFileEntry->EnableState) == FALSE) {
    if (ErrorCount == 0) {
      CFE_EVS_SendEvent(DS_FIL_TBL_ERR_EID, CFE_EVS_EventType_ERROR, "%s index = %d, file enable state = %d",
                        CommonErrorText, TableIndex, DestFileEntry->EnableState);
    }
    Result = FALSE;
  } else if (DS_TableVerifySize(DestFileEntry->MaxFileSize) == FALSE) {
    if (ErrorCount == 0) {
      CFE_EVS_SendEvent(DS_FIL_TBL_ERR_EID, CFE_EVS_EventType_ERROR, "%s index = %d, max file size = %d",
                        CommonErrorText, TableIndex, DestFileEntry->MaxFileSize);
    }
    Result = FALSE;
  } else if (DS_TableVerifyAge(DestFileEntry->MaxFileAge) == FALSE) {
    if (ErrorCount == 0) {
      CFE_EVS_SendEvent(DS_FIL_TBL_ERR_EID, CFE_EVS_EventType_ERROR, "%s index = %d, max file age = %d",
                        CommonErrorText, TableIndex, DestFileEntry->MaxFileAge);
    }
    Result = FALSE;
  } else if (DS_TableVerifyCount(DestFileEntry->SequenceCount) == FALSE) {
    if (ErrorCount == 0) {
      CFE_EVS_SendEvent(DS_FIL_TBL_ERR_EID, CFE_EVS_EventType_ERROR, "%s index = %d, sequence count = %d",
                        CommonErrorText, TableIndex, DestFileEntry->SequenceCount);
    }
    Result = FALSE;
  }

  return Result;
}

/*******************************************************************************/
// Validate filter table data. The filter table's own validation callback.
//
// "UNUSED" IS A DIFFERENT TEST HERE THAN IN THE DESTINATION TABLE. A destination entry is unused
// when every BYTE of it is zero; a filter entry is unused when its MessageID is not a valid one.
// The filters attached to an invalid-MID entry are never examined.
I32 DS_TableVerifyFilter(U8 *TableData)
{
  DS_FilterTable_t *FilterTable = TableData(DS_FilterTable_t *);
  I32 Result = CFE_SUCCESS;
  I32 i = 0;

  I32 CountGood = 0;
  I32 CountBad = 0;
  I32 CountUnused = 0;

  // Each entry in table will be unused, good or bad
  for (i = 0; i < DS_PACKETS_IN_FILTER_TABLE; i++) {
    if (!CFE_SB_IsValidMsgId(FilterTable->Packet[i].MessageID)) {
      CountUnused++;
    } else if (DS_TableVerifyFilterEntry(&FilterTable->Packet[i], i & 0xFF, CountBad) == TRUE) {
      CountGood++;
    } else {
      CountBad++;
      Result = DS_TABLE_VERIFY_ERR;
    }
  }

  // Note that totals include each table entry plus the descriptor
  CFE_EVS_SendEvent(DS_FLT_TBL_EID, CFE_EVS_EventType_INFORMATION,
                    "Filter table verify results: good entries = %d, bad = %d, unused = %d", CountGood, CountBad,
                    CountUnused);

  return Result;
}

/*******************************************************************************/
// Verify one filter table entry -- which is really FOUR filters.
//
// THE LOOP STOPS AT THE FIRST BAD FILTER (`Result == TRUE` is part of its condition), so a packet
// entry reports at most one problem even across its four filters.
//
// **THE TWO MASKS BELOW ARE THE LIMIT #28 WORKAROUND.** NASA writes
// `(uint32)FilterParms->FileTableIndex` and `(uint16)FilterParms->FilterType` on uint8 fields;
// in HolyC a cast of a narrow lvalue widens the LOAD and would read the neighbouring filter
// fields. `& 0xFF` produces C's value from a one-byte load. See the file header.
Bool DS_TableVerifyFilterEntry(DS_PacketEntry_t *PacketEntry, I32 TableIndex, I32 ErrorCount)
{
  U8 *CommonErrorText = "Filter table verify err:";
  DS_FilterParms_t *FilterParms;
  Bool Result = TRUE;
  I32 i = 0;

  for (i = 0; (i < DS_FILTERS_PER_PACKET) && (Result == TRUE); i++) {
    FilterParms = &PacketEntry->Filter[i];

    if (DS_TableEntryUnused(FilterParms, sizeof(DS_FilterParms_t)) == FALSE) {
      // If any filter field is non-zero then all filter fields must be valid
      if (DS_TableVerifyFileIndex(FilterParms->FileTableIndex & 0xFF) == FALSE) {
        if (ErrorCount == 0) {
          CFE_EVS_SendEvent(DS_FLT_TBL_ERR_EID, CFE_EVS_EventType_ERROR,
                            "%s MID = 0x%08lX, index = %d, filter = %d, file table index = %d", CommonErrorText,
                            CFE_SB_MsgIdToValue(PacketEntry->MessageID), TableIndex, i, FilterParms->FileTableIndex);
        }
        Result = FALSE;
      } else if (DS_TableVerifyType(FilterParms->FilterType & 0xFF) == FALSE) {
        if (ErrorCount == 0) {
          CFE_EVS_SendEvent(DS_FLT_TBL_ERR_EID, CFE_EVS_EventType_ERROR,
                            "%s MID = 0x%08lX, index = %d, filter = %d, filter type = %d", CommonErrorText,
                            CFE_SB_MsgIdToValue(PacketEntry->MessageID), TableIndex, i, FilterParms->FilterType);
        }
        Result = FALSE;
      } else if (DS_TableVerifyParms(FilterParms->Algorithm_N, FilterParms->Algorithm_X, FilterParms->Algorithm_O)
                 == FALSE) {
        if (ErrorCount == 0) {
          CFE_EVS_SendEvent(DS_FLT_TBL_ERR_EID, CFE_EVS_EventType_ERROR,
                            "%s MID = 0x%08lX, index = %d, filter = %d, filter parms N = %d, X = %d, O = %d",
                            CommonErrorText, CFE_SB_MsgIdToValue(PacketEntry->MessageID), TableIndex, i,
                            FilterParms->Algorithm_N, FilterParms->Algorithm_X, FilterParms->Algorithm_O);
        }
        Result = FALSE;
      }
    }
  }

  return Result;
}

/*******************************************************************************/
// Find unused table entries -- an all-DS_UNUSED byte scan, padding included.
//
// See ds_tbl.HC: DS_UNUSED being 0 is load-bearing here, because this reads the entry as raw
// bytes and a memset table has to come back unused.
Bool DS_TableEntryUnused(U8 *TableEntry, I32 BufferSize)
{
  U8 *Buffer = TableEntry;
  Bool Result = TRUE;
  I32 i = 0;

  for (i = 0; i < BufferSize; i++) {
    if (Buffer[i] != DS_UNUSED) {
      Result = FALSE;
      break;
    }
  }

  return Result;
}

/*******************************************************************************/
// Verify destination file index.
Bool DS_TableVerifyFileIndex(U16 FileTableIndex)
{
  Bool Result = TRUE;

  if (FileTableIndex >= DS_DEST_FILE_CNT) {
    Result = FALSE;
  }

  return Result;
}

/*******************************************************************************/
// Verify the N-of-X-at-offset-O algorithm parameters.
//
// ALL-ZERO IS VALID and is tested first -- an unused filter has no parameters to be wrong. Only
// when something is non-zero do the two relationships have to hold: N <= X ("pass this many" out
// of "this many") and O < X ("at this offset" has to be inside the window).
Bool DS_TableVerifyParms(U16 Algorithm_N, U16 Algorithm_X, U16 Algorithm_O)
{
  Bool Result = TRUE;

  // Unused entries (all zero's) are valid
  if ((Algorithm_N != 0) || (Algorithm_X != 0) || (Algorithm_O != 0)) {
    if (Algorithm_N > Algorithm_X) {
      // "pass this many" cannot exceed "out of this many"
      Result = FALSE;
    } else if (Algorithm_O >= Algorithm_X) {
      // "at this offset" must be less than "out of this many"
      Result = FALSE;
    }
  }

  return Result;
}

/*******************************************************************************/
// Verify filter or filename type. Used for BOTH -- a filter's type and a filename's type are the
// same two-valued choice, count or time.
Bool DS_TableVerifyType(U16 TimeVsCount)
{
  Bool Result = TRUE;

  if ((TimeVsCount != DS_BY_COUNT) && (TimeVsCount != DS_BY_TIME)) {
    Result = FALSE;
  }

  return Result;
}

/*******************************************************************************/
// Verify file enable/disable state.
Bool DS_TableVerifyState(U16 EnableState)
{
  Bool Result = TRUE;

  if ((EnableState != DS_ENABLED) && (EnableState != DS_DISABLED)) {
    Result = FALSE;
  }

  return Result;
}

/*******************************************************************************/
// Verify file size limit.
Bool DS_TableVerifySize(U32 MaxFileSize)
{
  Bool Result = TRUE;

  if (MaxFileSize < DS_FILE_MIN_SIZE_LIMIT) {
    Result = FALSE;
  }

  return Result;
}

/*******************************************************************************/
// Verify file age limit.
Bool DS_TableVerifyAge(U32 MaxFileAge)
{
  Bool Result = TRUE;

  if (MaxFileAge < DS_FILE_MIN_AGE_LIMIT) {
    Result = FALSE;
  }

  return Result;
}

/*******************************************************************************/
// Verify sequence count.
Bool DS_TableVerifyCount(U32 SequenceCount)
{
  Bool Result = TRUE;

  if (SequenceCount > DS_MAX_SEQUENCE_COUNT) {
    Result = FALSE;
  }

  return Result;
}

/*******************************************************************************/
// Subscribe to every packet in the new filter table.
//
// DS's OWN TWO MESSAGE IDS ARE SKIPPED, because ds_app.c has already subscribed to them on the
// same pipe; subscribing twice would double-deliver every command. A filter table that lists
// DS_CMD_MID is not rejected, it is simply not acted on here.
U0 DS_TableSubscribe()
{
  DS_PacketEntry_t *FilterPackets = NULL;
  CFE_SB_MsgId MessageID;
  I32 i;

  FilterPackets = DS_AppData.FilterTblPtr->Packet;

  // Check each entry in "new" packet filter table...
  for (i = 0; i < DS_PACKETS_IN_FILTER_TABLE; i++) {
    MessageID = FilterPackets[i].MessageID;

    // Already subscribe to DS command packets...
    if (CFE_SB_IsValidMsgId(MessageID) && (CFE_SB_MsgIdToValue(MessageID) != DS_CMD_MID)
        && (CFE_SB_MsgIdToValue(MessageID) != DS_SEND_HK_MID)) {
      CFE_SB_SubscribeEx(MessageID, DS_AppData.CmdPipe, CFE_SB_DEFAULT_QOS, DS_PER_PACKET_PIPE_LIMIT);
    }
  }
}

/*******************************************************************************/
// Un-subscribe from every packet in the old filter table.
//
// THE MIRROR OF DS_TableSubscribe, AND IT MUST RUN FIRST. It reads FilterTblPtr, which still
// points at the OLD table -- DS_TableManageFilter calls this before CFE_TBL_Update swaps the
// buffer. The two functions are identical but for the call they make, deliberately so.
U0 DS_TableUnsubscribe()
{
  DS_PacketEntry_t *FilterPackets = NULL;
  CFE_SB_MsgId MessageID;
  I32 i;

  FilterPackets = DS_AppData.FilterTblPtr->Packet;

  // Check each entry in "old" packet filter table...
  for (i = 0; i < DS_PACKETS_IN_FILTER_TABLE; i++) {
    MessageID = FilterPackets[i].MessageID;

    // Do not un-subscribe to unused or DS command packets...
    if (CFE_SB_IsValidMsgId(MessageID) && (CFE_SB_MsgIdToValue(MessageID) != DS_CMD_MID)
        && (CFE_SB_MsgIdToValue(MessageID) != DS_SEND_HK_MID)) {
      CFE_SB_Unsubscribe(MessageID, DS_AppData.CmdPipe);
    }
  }
}

/*******************************************************************************/
// Create DS storage area in the Critical Data Store.
//
// THE RETURN VALUE IS ALWAYS CFE_SUCCESS. Every failure path sets DataStoreHandle to
// CFE_ES_CDS_BAD_HANDLE, sends an event and then CLEARS Result -- NASA's comment says why: "CDS
// errors are not fatal - DS can still run". So a caller cannot learn from this function whether
// the CDS works; the handle is the only record, and DS_TableUpdateCDS tests it on every call.
//
// `uint32 DataStoreBuffer[DS_DEST_FILE_CNT + 1] = { 0 }` is 68 bytes, past HolyC's 8-byte local
// initialiser limit (#27), so the zero is an explicit MemSet. It MATTERS: on the create path the
// whole buffer is written to the CDS, and only DS_DEST_FILE_CNT+1 of its elements are assigned.
I32 DS_TableCreateCDS()
{
  // Store file sequence counts and task ena/dis state in CDS
  U32 DataStoreBuffer[DS_DEST_FILE_CNT + 1];
  I32 Result;
  I32 i = 0;

  MemSet(DataStoreBuffer, 0, sizeof(DataStoreBuffer));

  // Request for CDS area from cFE Executive Services...
  Result = CFE_ES_RegisterCDS(&DS_AppData.DataStoreHandle, sizeof(DataStoreBuffer), DS_CDS_NAME);

  if (Result == CFE_SUCCESS) {
    // New CDS area - write to Critical Data Store...
    for (i = 0; i < DS_DEST_FILE_CNT; i++) {
      DataStoreBuffer[i] = DS_AppData.FileStatus[i].FileCount;
    }

    DataStoreBuffer[DS_DEST_FILE_CNT] = DS_AppData.AppEnableState;

    Result = CFE_ES_CopyToCDS(DS_AppData.DataStoreHandle, DataStoreBuffer(U8 *));
  } else if (Result == CFE_ES_CDS_ALREADY_EXISTS) {
    // Pre-existing CDS area - read from Critical Data Store...
    Result = CFE_ES_RestoreFromCDS(DataStoreBuffer(U8 *), DS_AppData.DataStoreHandle);

    if (Result == CFE_SUCCESS) {
      for (i = 0; i < DS_DEST_FILE_CNT; i++) {
        DS_AppData.FileStatus[i].FileCount = DataStoreBuffer[i];
      }

      if (DS_CDS_ENABLE_STATE == 1) {
        // Only restore enable/disable state if configured
        DS_AppData.AppEnableState = DataStoreBuffer[DS_DEST_FILE_CNT] & 0xFF;
      }
    }
  }

  if (Result != CFE_SUCCESS) {
    // CDS is broken - prevent further errors...
    DS_AppData.DataStoreHandle = CFE_ES_CDS_BAD_HANDLE;

    CFE_EVS_SendEvent(DS_INIT_CDS_ERR_EID, CFE_EVS_EventType_ERROR, "Critical Data Store access error = 0x%08X",
                      Result);
    // CDS errors are not fatal - DS can still run...
    Result = CFE_SUCCESS;
  }

  return Result;
}

/*******************************************************************************/
// Update DS storage area in the Critical Data Store.
//
// THE ENABLE STATE IS ALWAYS SAVED AND ONLY CONDITIONALLY RESTORED. DS_CDS_ENABLE_STATE gates
// the READ in DS_TableCreateCDS, never the write here -- NASA's comment says so explicitly. So
// turning the option on mid-mission finds a state already waiting in the CDS.
U0 DS_TableUpdateCDS()
{
  // Store file sequence counts and task ena/dis state in CDS
  U32 DataStoreBuffer[DS_DEST_FILE_CNT + 1];
  I32 Result;
  I32 i = 0;

  MemSet(DataStoreBuffer, 0, sizeof(DataStoreBuffer));

  // Handle is non-zero when CDS is active...
  if (!CFE_ResourceId_Equal(DS_AppData.DataStoreHandle, CFE_ES_CDS_BAD_HANDLE)) {
    // Copy file sequence counts values to the data array...
    for (i = 0; i < DS_DEST_FILE_CNT; i++) {
      DataStoreBuffer[i] = DS_AppData.FileStatus[i].FileCount;
    }

    // Always save the DS enable/disable state in the CDS...
    //  (DS_CDS_ENABLE_STATE controls restoring the state)
    DataStoreBuffer[DS_DEST_FILE_CNT] = DS_AppData.AppEnableState;

    // Update DS portion of Critical Data Store...
    Result = CFE_ES_CopyToCDS(DS_AppData.DataStoreHandle, DataStoreBuffer(U8 *));

    if (Result != CFE_SUCCESS) {
      CFE_EVS_SendEvent(DS_INIT_CDS_ERR_EID, CFE_EVS_EventType_ERROR, "Critical Data Store access error = 0x%08X",
                        Result);
      // CDS is broken - prevent further errors...
      DS_AppData.DataStoreHandle = CFE_ES_CDS_BAD_HANDLE;
    }
  }
}

/*******************************************************************************/
// Convert a MessageID to a hash table index.
//
// NASA's reasoning, kept because it explains the two constants in ds_cfg.HC: the high 5 bits of
// a 16-bit MessageID are version, packet type and secondary-header flag, so the low 11 bits
// (0x7FF) identify as many as 2048 distinct packets. Taking only the low 8 of those into a
// 256-entry table bounds any one bucket's chain at 8 links, which is why DS_TableFindMsgID's
// walk is cheap enough to run on every arriving packet.
U32 DS_TableHashFunction(CFE_SB_MsgId MessageID)
{
  return CFE_SB_MsgIdToValue(MessageID) & DS_HASH_TABLE_MASK;
}

/*******************************************************************************/
// Create and populate the hash table.
//
// BOTH ARRAYS ARE CLEARED FIRST and then rebuilt from scratch -- there is no incremental update,
// because a new filter table can move every entry. This runs on every filter table load.
U0 DS_TableCreateHash()
{
  I32 FilterIndex = 0;

  // Initialize global hash table structures...
  MemSet(DS_AppData.HashLinks, 0, sizeof(DS_AppData.HashLinks));
  MemSet(DS_AppData.HashTable, 0, sizeof(DS_AppData.HashTable));

  for (FilterIndex = 0; FilterIndex < DS_PACKETS_IN_FILTER_TABLE; FilterIndex++) {
    DS_TableAddMsgID(DS_AppData.FilterTblPtr->Packet[FilterIndex].MessageID, FilterIndex);
  }
}

/*******************************************************************************/
// Add one MessageID to the hash table; returns the bucket it landed in.
//
// THE LINK IS NOT ALLOCATED, IT IS INDEXED. `&DS_AppData.HashLinks[FilterIndex]` -- one link per
// filter table entry, so a link's position IS its filter index and nothing can run out. The
// append walks to the end of the bucket's chain, which NASA's design bounds at 8.
//
// This is the function that subscripts `HashTable[]` -- DS's only array of pointers -- and then
// follows `->Next` through the result. See ds_global.HC on why that shape is worth naming.
I32 DS_TableAddMsgID(CFE_SB_MsgId MessageID, I32 FilterIndex)
{
  I32 HashIndex = 0;
  DS_HashLink_t *NewLink = NULL;
  DS_HashLink_t *LinkList = NULL;

  // Get unused linked list entry (one link entry per filter table entry)
  NewLink = &DS_AppData.HashLinks[FilterIndex];

  // Set filter table data values for new linked list entry
  NewLink->Index = FilterIndex;
  NewLink->MessageID = MessageID;

  // Hash table function converts MID into hash table index
  HashIndex = DS_TableHashFunction(NewLink->MessageID);

  if (DS_AppData.HashTable[HashIndex] == NULL) {
    // Set first link in this hash table entry linked list
    DS_AppData.HashTable[HashIndex] = NewLink;
  } else {
    // Get start of linked list (all MID's with same hash result)
    LinkList = DS_AppData.HashTable[HashIndex];

    // Find last link
    while (LinkList->Next != NULL) {
      LinkList = LinkList->Next;
    }

    // Add new link
    LinkList->Next = NewLink;
  }

  return HashIndex;
}

/*******************************************************************************/
// Get the filter table index for a MessageID, or DS_INDEX_NONE.
//
// THE CHAIN IS NOT TRUSTED TO HOLD THE ANSWER. Every link in a bucket hashed to the same index,
// so the walk re-reads each candidate's MessageID OUT OF THE FILTER TABLE -- not out of the link
// -- and compares. The link's own MessageID is used only to build the chain.
I32 DS_TableFindMsgID(CFE_SB_MsgId MessageID)
{
  DS_PacketEntry_t *FilterPackets = NULL;
  DS_HashLink_t *HashLink = NULL;
  I32 HashTableIndex = 0;
  I32 FilterTableIndex = 0;

  // De-reference filter table packet array
  FilterPackets = DS_AppData.FilterTblPtr->Packet;

  // Set search result to "not found"
  FilterTableIndex = DS_INDEX_NONE;

  // Hash table function converts MID into hash table index
  HashTableIndex = DS_TableHashFunction(MessageID);

  // Get start of linked list (all MID's with same hash result)
  HashLink = DS_AppData.HashTable[HashTableIndex];

  // NULL when list is empty or end of list
  while (HashLink != NULL) {
    // Compare this linked list entry for matching MessageID
    if (CFE_SB_MsgIdToValue(FilterPackets[HashLink->Index].MessageID) == CFE_SB_MsgIdToValue(MessageID)) {
      // Stop the search - we found it
      FilterTableIndex = HashLink->Index;
      break;
    }

    // Max of 8 links per design
    HashLink = HashLink->Next;
  }

  return FilterTableIndex;
}

#endif
