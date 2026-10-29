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
// FM'S MONITOR TABLE UTILITIES -- the 1:1 translation of fsw/src/fm_table_utils.c.
//
// Two functions: register the table at startup, and validate a buffer cFE is about to accept.
// This file includes nothing; the driver supplies FM's headers (limit #13).
//
// ### THE VALIDATION CALLBACK'S CAST IS DROPPED, AND FM'S IS NOT DS'S
//
// NASA writes `(CFE_TBL_CallbackFuncPtr_t)FM_ValidateTable`, and the cast is REAL work in C:
// CFE_TBL_Register's parameter takes `const void *` while FM_ValidateTable takes
// `FM_MonitorTable_t *`, so without it the call does not compile. DS needed no such cast
// because DS_TableVerifyDestFile already takes `const void *`.
//
// In HolyC the cast has nothing to erase -- the parameter is a function pointer and HolyC does
// not check the pointee type -- so it becomes a plain `&FM_ValidateTable`, the same spelling
// ds_table.HC uses. What is worth noticing is that the cast is the ONLY thing making FM's
// stricter signature legal upstream: cFE calls back through the `const void *` type, so NASA is
// relying on the two pointers having the same representation. They do, and the port inherits
// that assumption rather than introducing it.
//
// ### `++EntryPtr` ON A CLASS POINTER
//
// NASA walks the table by incrementing a `FM_MonitorTableEntry_t *` rather than subscripting.
// HolyC scales pointer arithmetic by the pointee like C does, so this is carried verbatim -- and
// it is worth stating because [[holyc-ptr-arith-needs-casts]] records the opposite case, where a
// cast NASA wrote had to be KEPT or the scaling changed. Here there is no cast to keep.
//
// ### THE LOOP BOUND IS AN OSAL CONSTANT ON A cFE-SIZED FIELD
//
// `Name` is declared `char[CFE_MISSION_MAX_PATH_LEN]` (64) and NASA scans it to
// `OS_MAX_PATH_LEN`. Those are two independent mission settings that both happen to be 64 in
// this configuration, so the scan stops exactly at the end of the field. A mission that raised
// OS_MAX_PATH_LEN would make this read past `Name` into the next entry, and one that lowered it
// would let an unterminated name validate. Carried verbatim -- the coincidence is upstream's,
// and both halves of this port read the same osconfig.h, so the differential cannot see it.
//
// ### LIMIT #28 IS LIVE HERE, ONCE
//
// `(unsigned int)EntryPtr->Type` widens a `uint8` LVALUE, which in HolyC reads FOUR bytes from
// Type's address -- picking up Enabled and the first two bytes of Name. The event would print a
// number built partly out of the file system path. It is hoisted to a local, which is the
// standing workaround, and the bad-type arm is DRIVEN by the exercise so the value is compared
// rather than assumed: this is the shape that 83 uses of it in SC were found by RUNNING.
// ### THE PROTOTYPES, BECAUSE HOLYC IS SINGLE PASS
//
// FM_TableInit takes `&FM_ValidateTable` and NASA defines FM_ValidateTable SECOND, so without a
// forward declaration the compiler says "Undefined variable 'FM_ValidateTable'" -- which is what
// it did. The whole of fm_table_utils.h's prototype list is reproduced, in NASA's order, the way
// ds_table.HC does it: the alternative is to REORDER NASA's definitions until the file happens
// to be topologically sorted, and a translation whose function order differs from its original is
// harder to diff against it for no gain.
I32 FM_TableInit();
I32 FM_ValidateTable(FM_MonitorTable_t *TablePtr);

I32 FM_TableInit()
{
  I32 Status;

  // Register the file system free space table - this must succeed!
  Status = CFE_TBL_Register(&FM_AppData.MonitorTableHandle, FM_TABLE_CFE_NAME, sizeof(FM_MonitorTable_t),
                            CFE_TBL_OPT_SNGL_BUFFER | CFE_TBL_OPT_LOAD_DUMP, &FM_ValidateTable);

  if (Status == CFE_SUCCESS) {
    // Make an attempt to load the default table data - OK if this fails.
    // NASA's `(void)` on this call is a CodeSonar suppression for an ignored return value; a
    // HolyC call statement discards its value anyway, so there is nothing to write.
    CFE_TBL_Load(FM_AppData.MonitorTableHandle, CFE_TBL_SRC_FILE, FM_TABLE_DEF_NAME);
  }

  return Status;
}

I32 FM_ValidateTable(FM_MonitorTable_t *TablePtr)
{
  I32 Result = CFE_SUCCESS;
  I32 NameLength;
  I32 i = 0;

  I32 CountGood = 0;
  I32 CountBad = 0;
  I32 CountUnused = 0;

  FM_MonitorTableEntry_t *EntryPtr;
  U32 BadType; // the hoist that keeps limit #28 off EntryPtr->Type

  // Verify the table pointer is valid
  if (TablePtr == NULL) {
    CFE_EVS_SendEvent(FM_TABLE_VERIFY_NULL_PTR_ERR_EID, CFE_EVS_EventType_ERROR,
                      "Free Space Table verify error - null pointer detected");

    return FM_TABLE_VALIDATION_ERR;
  }

  /*
  ** Free space table data verification
  **
  ** -- table entries must be enabled or disabled or unused
  **
  ** -- enabled table entries may be disabled by command
  ** -- disabled table entries may be enabled by command
  ** -- unused table entries cannot be modified by command
  **
  ** -- enabled or disabled entries must have a valid file system name
  **
  ** -- file system name for unused entries is ignored
  */
  EntryPtr = TablePtr->Entries;
  for (i = 0; i < FM_TABLE_ENTRY_COUNT; i++) {
    // Validate file system name if state is enabled or disabled
    if (EntryPtr->Type == FM_MonitorTableEntry_Type_VOLUME_FREE_SPACE
        || EntryPtr->Type == FM_MonitorTableEntry_Type_DIRECTORY_ESTIMATE) {
      // Search file system name buffer for a string terminator
      for (NameLength = 0; NameLength < OS_MAX_PATH_LEN; NameLength++) {
        if (EntryPtr->Name[NameLength] == '\0')
          break;
      }

      if (NameLength == 0) {
        // Error - must have a non-zero file system name length
        CountBad++;

        // Send event describing first error only
        if (CountBad == 1) {
          CFE_EVS_SendEvent(FM_TABLE_VERIFY_EMPTY_ERR_EID, CFE_EVS_EventType_ERROR,
                            "Free Space Table verify error: index = %d, empty name string", i);
        }
      } else if (NameLength == OS_MAX_PATH_LEN) {
        // Error - file system name does not have a string terminator
        CountBad++;

        // Send event describing first error only
        if (CountBad == 1) {
          CFE_EVS_SendEvent(FM_TABLE_VERIFY_TOOLONG_ERR_EID, CFE_EVS_EventType_ERROR,
                            "Free Space Table verify error: index = %d, name too long", i);
        }
      } else {
        // Maintain count of good in-use table entries
        CountGood++;
      }
    } else if (EntryPtr->Type == FM_MonitorTableEntry_Type_UNUSED) {
      // Ignore (but count) unused table entries
      CountUnused++;
    } else {
      // Error - table entry state is invalid
      CountBad++;

      // Send event describing first error only
      if (CountBad == 1) {
        // NASA writes `(unsigned int)EntryPtr->Type` inline. Limit #28 makes that read four
        // bytes from a one-byte field, so the width change happens on the way INTO this local.
        BadType = EntryPtr->Type;
        CFE_EVS_SendEvent(FM_TABLE_VERIFY_BAD_STATE_ERR_EID, CFE_EVS_EventType_ERROR,
                          "Table verify error: index = %d, invalid type = %u", i, BadType);
      }
    }

    ++EntryPtr;
  }

  // Display verify results
  CFE_EVS_SendEvent(FM_TABLE_VERIFY_EID, CFE_EVS_EventType_INFORMATION,
                    "Free Space Table verify results: good entries = %d, bad = %d, unused = %d", CountGood,
                    CountBad, CountUnused);

  if (CountBad != 0)
    Result = FM_TABLE_VALIDATION_ERR;

  return Result;
}
