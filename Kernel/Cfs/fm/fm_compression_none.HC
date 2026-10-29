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
// FM'S NON-IMPLEMENTED COMPRESSION API -- the 1:1 translation of
// fsw/src/fm_compression_none.c, the first of FM's seven sources.
//
// THIS FILE INCLUDES NOTHING, like every other translated app source in this port. The driver
// includes FM's headers and then its sources in dependency order; a source that re-includes a
// header the driver has already read trips HolyC limit #13, which discards everything after
// that line and silently removes the whole file's functions from the blob. ds_file.c cost a
// debugging session to that. Only cfs-inblob can see it.
//
// ### WHY THERE IS A WHOLE FILE THAT DOES NOTHING
//
// FM's CMake picks ONE of three compression backends into the build:
// fm_compression_zlib.c, fm_compression_fslib.c, or this one when FM_INCLUDE_COMPRESSION is
// FALSE -- which is the default and so what this port gates. The other two are not translated
// and must not be: module_deps.py credits a conditional group's symbols to the file the build
// actually COMPILES, and getting that wrong for this very three-way set is what the
// CONDITIONAL_DEFAULT table was added to fix.
//
// So FM_Decompress_Impl refusing is not a stub standing in for something -- IT IS THE SHIPPING
// BEHAVIOUR of the configuration this port builds, and FM_DECOM_CFE_ERR_EID is an event the
// flight software raises for real. The decompress command is accepted, queued to the child
// task, and then fails.
//
// ### FM_Compress_Impl HAS NO CALLER, IN ANY BACKEND
//
// Nothing in FM calls it; only FM_Decompress_Impl is reached, from fm_child.c:656. It is part
// of the declared interface in fm_compression.h and nothing uses it. That makes it the one
// function in this file that a differential CANNOT reach through FM's own code, so the
// exercise calls it directly -- otherwise it would count as unexercised forever, and
// run_cfs_exercised.sh would be right to say so.
//
// ### THE STATE POINTER IS AN INCOMPLETE TYPE AND IS NEVER READ
//
// Both parameters are pointers to types with no definition anywhere in this build (see
// fm_global.HC). Each function returns before looking at its State, which is exactly why the
// incomplete type is sound upstream and why aliasing the two names to U8 loses nothing here.
I32 FM_CompressionService_Init()
{
  return CFE_SUCCESS;
}

I32 FM_Decompress_Impl(FM_Decompressor_State_t *State, U8 *SrcFileName, U8 *DstFileName)
{
  return CFE_STATUS_NOT_IMPLEMENTED;
}

I32 FM_Compress_Impl(FM_Compressor_State_t *State, U8 *SrcFileName, U8 *DstFileName)
{
  return CFE_STATUS_NOT_IMPLEMENTED;
}
