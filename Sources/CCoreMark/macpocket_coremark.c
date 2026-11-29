/* MacPocket entry point around CoreMark's own main(). Porting glue; the benchmark files are unmodified. */
#include <pthread.h>
#include <stdio.h>
#include <string.h>
#include "CCoreMark.h"
#include "coremark.h"
#include "macpocket_coremark_internal.h"

int macpocket_coremark_main(int argc, char *argv[]);

static pthread_mutex_t run_lock = PTHREAD_MUTEX_INITIALIZER;
static char *report_buffer;
static size_t report_capacity_bytes;
static size_t report_length;

int
macpocket_coremark_append_report(const char *format, va_list arguments)
{
    if (report_buffer == NULL || report_length + 1 >= report_capacity_bytes)
        return 0;
    size_t available = report_capacity_bytes - report_length;
    int written = vsnprintf(report_buffer + report_length, available, format, arguments);
    if (written < 0)
        return written;
    report_length += ((size_t)written < available) ? (size_t)written : available - 1;
    return written;
}

int
macpocket_coremark_run(macpocket_coremark_kind kind, unsigned contexts, unsigned iterations,
                       char *report, size_t report_capacity)
{
    if (contexts == 0 || contexts > MACPOCKET_COREMARK_MAX_CONTEXTS || report == NULL || report_capacity < 2)
        return -1;

    /* CoreMark's argument order: seed1 seed2 seed3 iterations. "1 0 0" selects the validation seeds,
       "0 0 0" the performance seeds (see core_main.c). */
    char seed1[4], iteration_text[16];
    snprintf(seed1, sizeof seed1, "%d", kind == MACPOCKET_COREMARK_VALIDATION ? 1 : 0);
    snprintf(iteration_text, sizeof iteration_text, "%u", iterations);
    char program[] = "coremark", zero_a[] = "0", zero_b[] = "0";
    char *argv[] = { program, seed1, zero_a, zero_b, iteration_text, NULL };

    pthread_mutex_lock(&run_lock);
    report[0] = '\0';
    report_buffer = report;
    report_capacity_bytes = report_capacity;
    report_length = 0;
    default_num_contexts = contexts;
    macpocket_coremark_main(5, argv);
    report_buffer = NULL;
    pthread_mutex_unlock(&run_lock);
    return 0;
}
