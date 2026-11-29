#ifndef CCOREMARK_H
#define CCOREMARK_H

#include <stddef.h>

/* The most parallel contexts one run can use. */
#define MACPOCKET_COREMARK_MAX_CONTEXTS 64

typedef enum {
    /* Seeds 0, 0, 0x66: the run whose iterations per second is the reported score. */
    MACPOCKET_COREMARK_PERFORMANCE = 0,
    /* Seeds 0x3415, 0x3415, 0x66: checks the results against known CRCs. */
    MACPOCKET_COREMARK_VALIDATION = 1,
} macpocket_coremark_kind;

/*
 Runs CoreMark unmodified and writes its own text report (the lines `coremark` prints) into `report`.
 `iterations` 0 lets CoreMark calibrate itself to run for at least 10 seconds, as its run rules require for a
 reportable score. Only one run can execute at a time: CoreMark keeps its timer and context count in globals,
 so concurrent callers wait. Returns 0, or -1 when `contexts` or the buffer is invalid.
*/
int macpocket_coremark_run(macpocket_coremark_kind kind, unsigned contexts, unsigned iterations,
                           char *report, size_t report_capacity);

#endif
