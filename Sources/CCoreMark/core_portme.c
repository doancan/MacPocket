/*
MacPocket port of CoreMark for macOS on Apple silicon. Porting file; see core_portme.h.
Based on the upstream posix port (Copyright 2018 EEMBC, Apache License 2.0, original author Shay Gal-on).
*/
#include <stdarg.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <pthread/qos.h>
#include "coremark.h"
#include "macpocket_coremark_internal.h"

void *
portable_malloc(size_t size)
{
    return malloc(size);
}

void
portable_free(void *p)
{
    free(p);
}

/* Nanosecond ticks from the monotonic clock: wall-clock adjustments cannot change a measurement. */
#define EE_TICKS_PER_SEC 1000000000ULL

static uint64_t start_time_val, stop_time_val;

void
start_time(void)
{
    start_time_val = clock_gettime_nsec_np(CLOCK_MONOTONIC_RAW);
}

void
stop_time(void)
{
    stop_time_val = clock_gettime_nsec_np(CLOCK_MONOTONIC_RAW);
}

CORE_TICKS
get_time(void)
{
    return (CORE_TICKS)(stop_time_val - start_time_val);
}

secs_ret
time_in_secs(CORE_TICKS ticks)
{
    return ((secs_ret)ticks) / (secs_ret)EE_TICKS_PER_SEC;
}

ee_u32 default_num_contexts = 1;

void
portable_init(core_portable *p, int *argc, char *argv[])
{
    (void)argc;
    (void)argv;
    if (sizeof(ee_ptr_int) != sizeof(ee_u8 *))
    {
        ee_printf("ERROR! Please define ee_ptr_int to a type that holds a pointer!\n");
    }
    if (sizeof(ee_u32) != 4)
    {
        ee_printf("ERROR! Please define ee_u32 to a 32b unsigned type!\n");
    }
    p->portable_id = 1;
}

void
portable_fini(core_portable *p)
{
    p->portable_id = 0;
}

ee_u8
core_start_parallel(core_results *res)
{
    /* The same scheduling class as the calling thread, so a single context lands on a performance core. */
    pthread_attr_t attributes;
    pthread_attr_init(&attributes);
    pthread_attr_set_qos_class_np(&attributes, QOS_CLASS_USER_INITIATED, 0);
    int status = pthread_create(&(res->port.thread), &attributes, iterate, (void *)res);
    pthread_attr_destroy(&attributes);
    return (ee_u8)status;
}

ee_u8
core_stop_parallel(core_results *res)
{
    void *retval;
    return (ee_u8)pthread_join(res->port.thread, &retval);
}

int
ee_printf(const char *fmt, ...)
{
    va_list arguments;
    va_start(arguments, fmt);
    int written = macpocket_coremark_append_report(fmt, arguments);
    va_end(arguments);
    return written;
}
