#ifndef RV_CFS_OSAL_EARLY_HC
#define RV_CFS_OSAL_EARLY_HC
// The one part of the OSAL backend that must be included EARLY, before the portable layer.
//
// os_shared_errors.HC states the requirement and the reason: the error-name table is supplied
// by the backend, HolyC is single-pass, and an `extern` array here is a MODULE-LOCAL DUMMY
// rather than a reference to someone else's definition -- which, that file records, "read
// address 4 and faulted". So the include order stands in for what a linker would do:
//
//     #include "os_shared_errors.HC"                     // the type
//     #include "osalimpl/RVCfsOsalEarly.HC"              // THIS FILE: the table
//     #include "osapi_errors.HC"                         // the layer that walks it
//
// Everything else in the backend lives in RVCfsOsal.HC, which comes after the kernel because
// it calls kernel primitives. This file cannot, so it carries only data.
#include "../osal/os_shared_errors.HC"

// EMPTY, and that is the correct content rather than an omission. Each OS contributes the
// error names peculiar to it -- POSIX errno wrappers, VxWorks status codes -- and
// os_shared_errors.HC says in as many words that "a bare-metal target with none supplies an
// empty table". TempleOS/RISC-V has no foreign error namespace to translate: every status cFE
// sees here originates in OSAL or the PSP and is already in OS_GLOBAL_ERROR_NAME_TABLE, which
// OS_GetErrorName walks first. The NULL Name is the terminator osapi_errors.HC's walk tests
// for, so the row is required even though the table carries no names. The explicit 0 in the
// middle is the padding member, which this class spells out because an array member in an
// aggregate initializer does not parse (HOLYC_STRUCT_LIMITS.md #8).
OS_ErrorTable_Entry OS_IMPL_ERROR_NAME_TABLE[] = {
    {0, 0, NULL}};
#endif
