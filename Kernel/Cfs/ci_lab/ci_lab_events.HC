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
// COMMAND INGEST LAB'S EVENT IDS -- the 1:1 translation of fsw/inc/ci_lab_eventids.h.
//
// Seventeen literals, dense from 0 to 14 and then **15 IS MISSING**: the list jumps from
// SB_SUBSCRIBE_UL_ERR_EID (14) to CMD_LEN_ERR_EID (16). Nothing upstream explains the gap and
// nothing reserves it; it is kept as written, because an id is a wire value the ground filters on
// and renumbering it would be a protocol change dressed as tidying. CI_lab has no
// CI_LAB_EVENT_COUNTS or similar, so no constant here is derived from the count.
//
// CI_LAB_INGEST_INF_EID (7) is defined upstream and **no gated source sends it**: the only
// sender is ci_lab_eds_decode.c, which this configuration excludes (EDS is off; see
// module_deps.py's cmake_configuration_excludes). It is translated anyway, because a 1:1 header
// is a 1:1 header -- but check_defines will pair it and nothing will exercise it, which is the
// honest state of affairs and not an oversight.
#ifndef CI_LAB_EVENTS_HC
#define CI_LAB_EVENTS_HC
#define CI_LAB_RESERVED_EID             0
#define CI_LAB_SOCKETCREATE_ERR_EID     1
#define CI_LAB_SOCKETBIND_ERR_EID       2
#define CI_LAB_INIT_INF_EID             3
#define CI_LAB_MID_ERR_EID              4
#define CI_LAB_NOOP_INF_EID             5
#define CI_LAB_RESET_INF_EID            6
#define CI_LAB_INGEST_INF_EID           7  // EDS decoder only -- not sent in this configuration
#define CI_LAB_INGEST_LEN_ERR_EID       8
#define CI_LAB_INGEST_ALLOC_ERR_EID     9
#define CI_LAB_INGEST_SEND_ERR_EID      10
#define CI_LAB_CR_PIPE_ERR_EID          11
#define CI_LAB_SB_SUBSCRIBE_CMD_ERR_EID 12
#define CI_LAB_SB_SUBSCRIBE_HK_ERR_EID  13
#define CI_LAB_SB_SUBSCRIBE_UL_ERR_EID  14
// 15 does not exist upstream.
#define CI_LAB_CMD_LEN_ERR_EID          16
#define CI_LAB_CC_ERR_EID               17
#endif
