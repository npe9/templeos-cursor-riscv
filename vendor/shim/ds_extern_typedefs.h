/* DELIBERATELY EMPTY, and that is what the stock build produces.
 *
 * ds_app.h and ds_table.h include "ds_extern_typedefs.h", and DS's mission_build.cmake lists it
 * in DS_MISSION_CONFIG_FILE_LIST -- but DS ships NO config/default_ds_extern_typedefs.h, and no
 * commit in DS's history ever has. That is not an upstream omission. cFE's
 * generate_configfile_set() looks for config/<prefix>_<name> for each prefix in (eds, default),
 * finds nothing, and passes an empty FALLBACK_FILE to generate_config_includefile(), which then
 * writes a guarded header containing no #include lines at all. So a non-EDS build of DS compiles
 * against an EMPTY ds_extern_typedefs.h.
 *
 * The contrast with SC is the thing to notice: SC DOES ship default_sc_extern_typedefs.h, with
 * the SC_Status enum and the SC_RtsNum_t/SC_AtsNum_t id types. DS declares no such app-specific
 * types outside its table and message headers, so for DS the file has nothing to hold.
 *
 * Only the EDS build gives it content, via config/eds_ds_*.h -- which CFE_EDS_ENABLED excludes
 * from this port along with ds_eds_dispatch.c.
 */
#ifndef DS_EXTERN_TYPEDEFS_H
#define DS_EXTERN_TYPEDEFS_H
#endif
