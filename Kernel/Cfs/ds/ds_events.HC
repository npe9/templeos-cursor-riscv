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
// DATA STORAGE'S EVENT IDS -- the 1:1 translation of NASA's fsw/inc/ds_eventids.h.
//
// All fifty-nine, in NASA's order, with NASA's own \brief on each. The whole header is carried
// rather than the subset the gated sources happen to use, which is the rule every app in this
// port follows: a translation that defines only what it currently needs stops compiling the
// moment the next source is gated, and check_defines.py has no way to tell a constant that is
// missing from one that is not needed yet.
//
// ### THE NUMBERS ARE SPARSE, AND THE GAPS ARE NASA'S
//
// The range is 1..74 and only 59 are defined: 4, 5, 9, 17, 18, 19, 20 and 23..30 are unassigned.
// Those fifteen holes are retired events from earlier DS releases, and they are the reason this
// file is written out longhand instead of generated from a count -- nothing about the list is
// derivable, so every value has to come from the header.
//
// ### READING THE SUFFIXES
//
// Almost every command has a PAIR: `DS_<THING>_CMD_EID` for the success and
// `DS_<THING>_CMD_ERR_EID` for the rejection, and the two are adjacent odd/even numbers. The
// exceptions are worth knowing because they are where the pattern would mislead:
//
//   * DS_FIL_TBL_EID / DS_FLT_TBL_EID are the two table VALIDATION results -- "FIL" is the
//     destination FILE table and "FLT" is the packet FILTER table. Three letters apart, opposite
//     tables, and both are INFORMATION events reporting good/bad/unused counts.
//   * DS_MID_ERR_EID is not a command failure at all: it fires when a packet arrives whose
//     MessageID is in no filter table entry.
//   * DS_TBL_GET_ADDR_ERR_EID, the highest and newest, is shared by BOTH tables -- the text
//     ("Dest File Table..." vs "Filter Table...") is what distinguishes them, not the id.
#ifndef DS_EVENTS_HC
#define DS_EVENTS_HC

#define DS_INIT_INF_EID                     1  // DS Initialization Event ID
#define DS_INIT_ERR_EID                     2  // DS Initialization Failed Event ID
#define DS_EXIT_ERR_EID                     3  // DS App Termination Event ID
#define DS_INIT_CDS_ERR_EID                 6  // DS Critical Data Store Initialization Failed Event ID
#define DS_INIT_TBL_CDS_EID                 7  // DS Critical Data Store Table Restore Event ID
#define DS_INIT_TBL_ERR_EID                 8  // DS Initialize Table Failed Event ID
#define DS_FIL_TBL_EID                     10  // DS Destination Table Validation Results Event ID
#define DS_FIL_TBL_ERR_EID                 11  // DS Destination Table Validation Failed Event ID
#define DS_FLT_TBL_EID                     12  // DS Filter Table Validation Results Event ID
#define DS_FLT_TBL_ERR_EID                 13  // DS Filter Table Validation Failed Event ID
#define DS_FILE_NAME_ERR_EID               14  // DS File Name Failed Event ID
#define DS_CREATE_FILE_ERR_EID             15  // DS File Create Failed Event ID
#define DS_WRITE_FILE_ERR_EID              16  // DS File Write Failed Event ID
#define DS_CC_ERR_EID                      21  // DS Invalid Command Code Event ID
#define DS_HKREQ_LEN_ERR_EID               22  // DS Housekeeping Request Invalid Length Event ID
#define DS_NOOP_INF_EID                    31  // DS No-op Command Event ID
#define DS_NOOP_CMD_ERR_EID                32  // DS No-op Command Invalid Length Event ID
#define DS_RESET_INF_EID                   33  // DS Reset Counters Command Event ID
#define DS_RESET_CMD_ERR_EID               34  // DS Reset Counters Command Invalid Length Event ID
#define DS_ENADIS_CMD_EID                  35  // DS Application Enable/Disable State Command Event ID
#define DS_ENADIS_CMD_ERR_EID              36  // DS Application Enable/Disable State Command Invalid Event ID
#define DS_FILE_CMD_EID                    37  // DS Set Filter File Index Command Event ID
#define DS_FILE_CMD_ERR_EID                38  // DS Set Filter File Index Command Invalid Event ID
#define DS_FTYPE_CMD_EID                   39  // DS Set Filter Type Command Event ID
#define DS_FTYPE_CMD_ERR_EID               40  // DS Set Filter Type Command Invalid Event ID
#define DS_PARMS_CMD_EID                   41  // DS Set Filter Parameters Command Event ID
#define DS_PARMS_CMD_ERR_EID               42  // DS Set Filter Parameters Command Invalid Event ID
#define DS_NTYPE_CMD_EID                   43  // DS Set Filename Type Command Event ID
#define DS_NTYPE_CMD_ERR_EID               44  // DS Set Filename Type Command Invalid Event ID
#define DS_STATE_CMD_EID                   45  // DS Set File Enable/Disable State Command Event ID
#define DS_STATE_CMD_ERR_EID               46  // DS Set File Enable/Disable State Command Invalid Event ID
#define DS_PATH_CMD_EID                    47  // DS Set Filename Path Command Event ID
#define DS_PATH_CMD_ERR_EID                48  // DS Set Filename Path Command Invalid Event ID
#define DS_BASE_CMD_EID                    49  // DS Set File Basename Command Event ID
#define DS_BASE_CMD_ERR_EID                50  // DS Set File Basename Command Invalid Event ID
#define DS_EXT_CMD_EID                     51  // DS Set Filename Extension Command Event ID
#define DS_EXT_CMD_ERR_EID                 52  // DS Set Filename Extension Command Invalid Event ID
#define DS_SIZE_CMD_EID                    53  // DS Set Max File Size Command Event ID
#define DS_SIZE_CMD_ERR_EID                54  // DS Set Max File Size Command Invalid Event ID
#define DS_AGE_CMD_EID                     55  // DS Set Max File Age Command Event ID
#define DS_AGE_CMD_ERR_EID                 56  // DS Set Max File Age Command Invalid Event ID
#define DS_SEQ_CMD_EID                     57  // DS Set Sequence Count Command Event ID
#define DS_SEQ_CMD_ERR_EID                 58  // DS Set Sequence Count Command Invalid Event ID
#define DS_CLOSE_CMD_EID                   59  // DS Close Destination File Command Event ID
#define DS_CLOSE_CMD_ERR_EID               60  // DS Close Destination File Command Invalid Event ID
#define DS_MOVE_FILE_ERR_EID               61  // DS File Move Failed Event ID
#define DS_GET_FILE_INFO_CMD_EID           62  // DS Get File Info Command Event ID
#define DS_GET_FILE_INFO_CMD_ERR_EID       63  // DS Get File Info Command Invalid Event ID
#define DS_ADD_MID_CMD_EID                 64  // DS Add Message ID to Filter Table Command Event ID
#define DS_ADD_MID_CMD_ERR_EID             65  // DS Add Message ID to Filter Table Command Invalid Event ID
#define DS_CLOSE_ALL_CMD_EID               66  // DS Close All Destination Files Command Event ID
#define DS_CLOSE_ALL_CMD_ERR_EID           67  // DS Close All Destination Files Command Invalid Event ID
#define DS_FILE_CREATE_EMPTY_PATH_ERR_EID  68  // DS File Create Invalid Name Event ID
#define DS_APPHK_FILTER_TBL_ERR_EID        69  // DS Filter Table Name Invalid Event ID
#define DS_APPHK_FILTER_TBL_PRINT_ERR_EID  70  // DS Filter Table Name Create Failed Event ID
#define DS_REMOVE_MID_CMD_EID              71  // DS Remove Message ID from Filter Table Command Event ID
#define DS_REMOVE_MID_CMD_ERR_EID          72  // DS Remove Message ID from Filter Table Command Invalid Event ID
#define DS_MID_ERR_EID                     73  // DS Dropped incoming message due to unrecognized MID
#define DS_TBL_GET_ADDR_ERR_EID            74  // CFE_TBL_GetAddress returns an error

#endif
